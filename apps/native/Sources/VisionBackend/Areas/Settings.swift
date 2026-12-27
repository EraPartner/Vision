import Foundation
import VisionNativeCore

/// `routes/settings.ts` and `repositories/settingsRepository.ts` for the operations the app
/// calls: the list, one key, and the conditional single and bulk saves. `DELETE /:key` is not
/// in the generated client, so it stays on Bun.
///
/// Values are handled as JavaScript holds them (`WireValue`): a write stores
/// `vision_jsonb(JSON.stringify(value))` and the optimistic-concurrency baseline compares
/// canonical jsonb text, so the text must be JavaScript's. Bun keeps no cache over
/// `user_settings` that a write clears (ADR-270 decision 4).
enum SettingsArea {
    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetSettings.self) { request in
            // lint:allow string-literal-compare the query parameter's own name
            let withBaselines = try SettingsArea.listQuery(request.queryItems.filter { $0.name == "withBaselines" })
            return try await database.run { session in
                HandlerResult(data: try SettingsArea.list(session, withBaselines: withBaselines).envelopeValue)
            }
        }
        backend.serve(OpenAPIOperations.GetSetting.self) { request in
            let key = request.pathParameters["key"] ?? ""
            return try await database.run { session in
                HandlerResult(data: try SettingsArea.get(session, key: key).envelopeValue)
            }
        }
        backend.serve(OpenAPIOperations.SaveSetting.self) { request in
            let key = request.pathParameters["key"] ?? ""
            try SettingsArea.checkWriteKey(key)
            let (value, expected) = try SettingsArea.putBody(try RequestBody.parseWire(request.body))
            let validated = try SettingsArea.validate(key: key, value: value)
            return try await database.run { session -> HandlerResult in
                let saved = try SettingsArea.replace(session, key: key, value: validated, expected: expected)
                return HandlerResult(data: saved.envelopeValue)
            }
        }
        backend.serve(OpenAPIOperations.SaveSettings.self) { request in
            let (settings, expected) = try SettingsArea.bulkBody(try RequestBody.parseWire(request.body))
            var validated = WireObject()
            for (key, value) in settings.entries { validated[key] = try SettingsArea.validate(key: key, value: value) }
            let entries = validated
            try await database.run { session in
                try SettingsArea.replaceMany(session, entries, expected: expected)
            }
            return HandlerResult(data: .object(["saved": .int(entries.count)]))
        }
    }

    /// A `{ key, value, expected }` record as the screens hold it. The value is a stored JSON
    /// document of the setting's own shape, so it stays a JSON value (ADR-292).
    static func screenRecord(_ record: WireValue) throws -> OpenAPI.Setting {
        guard let fields = record.objectValue, let key = fields["key"]?.stringValue, let value = fields["value"],
            let baseline = Expectation(fields["expected"])
        else { throw DomainError.internal("the setting record lost its shape") }
        return OpenAPI.Setting(
            key: key, value: value.envelopeValue,
            expected: baseline.value.map { .existsTrue(.init(exists: true, value: $0.envelopeValue)) }
                ?? .existsFalse(.init(exists: false)))
    }

    /// The baseline a conditional write expects: `{ exists: false }` or `{ exists: true, value }`.
    struct Expectation: Sendable {
        let value: WireValue?

        var json: WireValue {
            guard let value else { return .object(WireObject([("exists", .bool(false))])) }
            return .object(WireObject([("exists", .bool(true)), ("value", value)]))
        }

        /// `isSettingExpectation`: a plain object whose keys are only `exists` (a boolean) and
        /// `value`, with `value` present exactly when `exists` is true.
        init?(_ raw: WireValue?) {
            guard let object = raw?.objectValue, case .bool(let exists)? = object["exists"],
                // lint:allow string-literal-compare the two keys of an expectation
                object.keys.allSatisfy({ $0 == "exists" || $0 == "value" }), object.has("value") == exists
            else { return nil }
            value = exists ? object["value"] : nil
        }

        init(stored value: WireValue?) { self.value = value }

        static let absent = Expectation(stored: nil)
    }

    // MARK: - Request validation

    /// `listQuerySchema`: an absent `withBaselines`, or exactly "true" or "false" (a repeated
    /// parameter is an array, which fails too).
    static func listQuery(_ items: [URLQueryItem]) throws -> Bool {
        guard !items.isEmpty else { return false }
        let value: String? = items.count == 1 ? items[0].value ?? "" : nil
        guard let flag = value.flatMap(Bool.init) else {
            throw BackendHTTPError.validation("withBaselines must be true or false")
        }
        return flag
    }

    private static let forbiddenKeys: Set<String> = ["__proto__", "constructor", "prototype"]

    /// `assertSettingKeyLength`: the forbidden prototype keys, then 100 UTF-16 units at most.
    static func checkKeyShape(_ key: String, naming: Bool) throws {
        if forbiddenKeys.contains(key) { throw BackendHTTPError.validation("Setting key '\(key)' is not allowed") }
        if key.utf16.count > 100 {
            throw BackendHTTPError.validation(
                naming ? "Setting key '\(key)' too long (max 100 chars)" : "Setting key too long (max 100 chars)")
        }
    }

    /// `assertKnownSettingKey`.
    static func checkKnown(_ key: String) throws {
        guard SettingSchemas.knownKeys.contains(key) else {
            throw BackendHTTPError.validation(
                "Unknown setting key '\(key)'. Known keys: \(SettingSchemas.knownKeysText)")
        }
    }

    /// `writeKeyParamsSchema`.
    static func checkWriteKey(_ key: String) throws {
        try checkKeyShape(key, naming: false)
        try checkKnown(key)
    }

    /// `putSettingBodySchema`: a body that is not an object reads as `{}`; both messages are
    /// reported, value first.
    static func putBody(_ body: WireValue?) throws -> (WireValue, Expectation) {
        let object = body?.objectValue ?? WireObject()
        var messages: [String] = []
        let value = object["value"]
        if value == nil { messages.append("Missing \"value\" in request body") }
        let expected = Expectation(object["expected"])
        if expected == nil { messages.append("Missing or invalid expected setting baseline") }
        guard let value, let expected else { throw BackendHTTPError.validation(messages.joined(separator: "; ")) }
        return (value, expected)
    }

    /// `bulkSettingsBodySchema`: the `settings` guard (an object of known keys), the `expected`
    /// guard (an object), and only when both pass, one valid baseline per settings key.
    static func bulkBody(_ body: WireValue?) throws -> (WireObject, [String: Expectation]) {
        let object = body?.objectValue ?? WireObject()
        var messages: [String] = []
        var settings: WireObject?
        if let candidate = object["settings"]?.objectValue {
            do {
                for key in candidate.keys {
                    try checkKeyShape(key, naming: true)
                    try checkKnown(key)
                }
                settings = candidate
            } catch let error as BackendHTTPError {
                messages.append(error.message)
            }
        } else {
            messages.append("Body must be a JSON object of key→value pairs")
        }
        let expectedObject = object["expected"]?.objectValue
        if expectedObject == nil { messages.append("Missing expected settings baselines") }
        guard let settings, let expectedObject else {
            throw BackendHTTPError.validation(messages.joined(separator: "; "))
        }
        var expected: [String: Expectation] = [:]
        for key in settings.keys {
            guard let baseline = Expectation(expectedObject[key]) else {
                throw BackendHTTPError.validation("Missing or invalid expected setting baseline")
            }
            expected[key] = baseline
        }
        return (settings, expected)
    }

    /// `validateSettingValue`: the schema's output for a schema'd key, else the value as sent.
    static func validate(key: String, value: WireValue) throws -> WireValue {
        guard let schema = SettingSchemas.schemas[key] else { return value }
        switch schema.parse(value) {
        case .success(let output): return output ?? value
        case .failure(let failure): throw BackendHTTPError.validation("Invalid \(key): \(failure.message)")
        }
    }

    // MARK: - Reads

    /// A stored jsonb text as `JSON.parse` reads it.
    static func stored(_ row: SQLRow) throws -> WireValue {
        let text = try row.text("value")
        guard let value = WireValue.parse(text) else {
            throw SQLRowDecodingError(column: "value", problem: "not JSON")
        }
        return value
    }

    /// `reviveLegacyJsonString`: a string value of a key that is not string-valued is parsed
    /// as JSON when it parses.
    static func revive(key: String, _ value: WireValue) -> WireValue {
        guard case .string(let text) = value, key != "cost_basis_method" else { return value }
        return WireValue.parse(text) ?? value
    }

    /// `GET /api/settings`: every row by key, with the stored baselines on request.
    /// With `keys`, only those settings: their snapshots can be large, and the others need
    /// not be parsed.
    static func list(_ session: BackendSession, withBaselines: Bool, keys: [String]? = nil) throws -> WireValue {
        let rows: [SQLRow]
        if let keys {
            rows = try session.rows(
                "SELECT key, value FROM user_settings WHERE key IN (SELECT value FROM json_each(?)) ORDER BY key",
                [.text(WireValue.array(keys.map(WireValue.string)).jsonText)])
        } else {
            rows = try session.rows("SELECT key, value FROM user_settings ORDER BY key")
        }
        var settings = WireObject()
        var expected = WireObject()
        for row in rows {
            let key = try row.text("key")
            let value = try stored(row)
            settings[key] = revive(key: key, value)
            expected[key] = Expectation(stored: value).json
        }
        guard withBaselines else { return .object(settings) }
        return .object(WireObject([("settings", .object(settings)), ("expected", .object(expected))]))
    }

    /// `GET /api/settings/:key`: the stored value, else the key's default, else a 404.
    static func get(_ session: BackendSession, key: String) throws -> WireValue {
        if let row = try session.row("SELECT value FROM user_settings WHERE key = ?", [.text(key)]) {
            let value = try stored(row)
            return .object(
                WireObject([
                    ("key", .string(key)), ("value", revive(key: key, value)),
                    ("expected", Expectation(stored: value).json),
                ]))
        }
        guard let fallback = SettingSchemas.defaults[key] else {
            throw BackendHTTPError.notFound("Setting '\(key)' not found")
        }
        return .object(
            WireObject([
                ("key", .string(key)), ("value", fallback), ("expected", Expectation.absent.json),
            ]))
    }

    // MARK: - Writes

    static let conflictMessage = "Settings changed. Reload before saving again."

    /// `replace`: an update guarded by the baseline's canonical jsonb text, or an insert that
    /// does nothing when the key exists; no row written is a 409.
    static func replace(_ session: BackendSession, key: String, value: WireValue, expected: Expectation) throws -> WireValue {
        let written: SQLRow?
        if let baseline = expected.value {
            written = try session.row(
                """
                UPDATE user_settings SET value = vision_jsonb(?), updated_at = NOW() \
                WHERE key = ? AND value = vision_jsonb(?) RETURNING key
                """,
                [.text(value.jsonText), .text(key), .text(baseline.jsonText)])
        } else {
            written = try session.row(
                """
                INSERT INTO user_settings (key, value, updated_at) VALUES (?, vision_jsonb(?), NOW()) \
                ON CONFLICT (key) DO NOTHING RETURNING key
                """,
                [.text(key), .text(value.jsonText)])
        }
        guard written != nil else { throw BackendHTTPError.conflict(conflictMessage) }
        return .object(
            WireObject([
                ("key", .string(key)), ("value", value), ("expected", Expectation(stored: value).json),
            ]))
    }

    /// One setting as the native services answer it: its value and concurrency baseline.
    static func record(_ session: BackendSession, key: String) throws -> OpenAPI.Setting {
        try screenRecord(try get(session, key: key))
    }

    /// The native services' save of one setting. It writes once: a second `replace` with the same
    /// baseline would conflict with the first and report a failure for a save that landed (Astra
    /// report 9 #6).
    static func save(
        _ session: BackendSession, key: String, value: JSONValue, expected: JSONValue
    ) throws -> OpenAPI.Setting {
        try checkWriteKey(key)
        guard let baseline = Expectation(WireValue(expected)) else {
            throw DomainError.validation("Missing or invalid expected setting baseline")
        }
        let validated = try validate(key: key, value: WireValue(value))
        return try screenRecord(try replace(session, key: key, value: validated, expected: baseline))
    }

    /// `replaceMany`: every key in sorted order in one transaction, all or nothing.
    static func replaceMany(_ session: BackendSession, _ settings: WireObject, expected: [String: Expectation]) throws {
        try session.transaction {
            for key in settings.keys.sorted() {
                guard let value = settings[key], let baseline = expected[key] else {
                    throw SQLRowDecodingError(column: key, problem: "missing expected baseline")
                }
                _ = try replace(session, key: key, value: value, expected: baseline)
            }
        }
    }
}
