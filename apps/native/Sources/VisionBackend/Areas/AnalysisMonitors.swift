import Foundation
import VisionNativeCore

/// The monitor CRUD of `routes/analysisMonitors.ts` and
/// `services/analysisMonitorService.ts`: the list with the latest observation embedded
/// (`selectMonitors`' `json_object` LATERAL), the threshold and dossier creates with
/// their target, frozen and declared-column checks, the patch with its condition-change
/// resets, the observation history, and the notification inbox with its idempotent read.
///
/// `checkAnalysisMonitor` runs in-process too (`Analysis/AnalysisMonitorChecks.swift`):
/// the lease claim, the saved-analysis run through the ported executor with its
/// threshold classification, the dossier evidence hash, and the observation state
/// machine. The service throws plain errors the production error handler answers
/// generically, so every failure the client sees is the status's generic message —
/// the corpus pins that — including the 500 a threshold outside the decimal pattern
/// raises (the schema's refine crashes, as zod 4 runs it past the failed regex).
enum AnalysisMonitors {
    /// The production handler's generic answer for a service failure: the status's
    /// reason phrase and its code.
    static func failure(_ status: Int) -> any Error {
        switch status {
        case 404:
            return BackendHTTPError(status: 404, code: "NOT_FOUND", message: "Not Found")
        case 409:
            return BackendHTTPError(status: 409, code: "CONFLICT", message: "Conflict")
        case 500:
            return BackendHTTPError(
                status: 500, code: "INTERNAL_SERVER_ERROR",
                message: "An internal server error occurred. Please try again later.")
        default:
            return BackendHTTPError(status: 400, code: "VALIDATION_ERROR", message: "Bad Request")
        }
    }

    /// The decimal pattern of the monitor threshold: a crash past it, as the refine is.
    private static func isDecimalThreshold(_ text: String) -> Bool {
        var body = Substring(text)
        if body.hasPrefix("-") { body = body.dropFirst() }
        let bytes = Array(body.utf8)
        guard !bytes.isEmpty else { return false }
        var index = 0
        if bytes[0] == 48 {
            index = 1
        } else if (49...57).contains(bytes[0]) {
            while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
        } else {
            return false
        }
        if index == bytes.count { return true }
        guard bytes[index] == 46 else { return false }
        index += 1
        guard index < bytes.count else { return false }
        while index < bytes.count, (48...57).contains(bytes[index]) { index += 1 }
        return index == bytes.count
    }

    /// The threshold of a create or patch body: the zod shape's 400s, and a 400 that names the
    /// expected form for a malformed decimal such as `1,50`, where Bun crashed with a 500
    /// (Astra audit-102 #102, Swift only).
    static func threshold(_ value: WireValue?) throws -> String? {
        guard let value else { return nil }
        guard case .string(let text) = value else { throw failure(400) }
        if text.utf8.count > 100 { throw failure(400) }
        if !isDecimalThreshold(text) { throw BackendHTTPError.validation(thresholdMessage) }
        return text
    }

    static let thresholdMessage = "threshold: Enter a decimal number with a dot, such as 1.50"

    /// `z.uuid()` of a path id: the route's `parseInput` issue.
    static func uuidPath(_ request: InProcessRequest, _ name: String) throws -> String {
        guard let id = request.pathParameters[name], isUUID(id) else {
            throw BackendHTTPError.validation("id: Invalid input: expected string to be a valid UUID")
        }
        return id
    }

    /// A UUID in the shape the database checks for (`vision_uuid_ok`).
    static func isUUID(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 36 else { return false }
        for (index, byte) in bytes.enumerated() {
            switch index {
            case 8, 13, 18, 23:
                guard byte == 45 else { return false }
            default:
                guard (48...57).contains(byte) || (97...102).contains(byte) || (65...70).contains(byte) else {
                    return false
                }
            }
        }
        return true
    }

    /// `pageQuerySchema`: `z.string().pipe(z.coerce.number().int().min/max)`, the
    /// repeated key comma-joined as the routes read it.
    static func page(_ request: InProcessRequest, name: String) throws -> (limit: Int, offset: Int) {
        func number(_ field: String, lower: Int, upper: Int, fallback: Int) throws -> Int {
            let values = request.queryItems.filter { $0.name == field }.map { $0.value ?? "" }
            guard let text = values.first else { return fallback }
            let coerced = NumberText.fromString(text)
            guard coerced.isFinite else {
                throw BackendHTTPError.validation(
                    "\(field): Invalid input: expected number, received NaN")
            }
            guard coerced == coerced.rounded() else {
                throw BackendHTTPError.validation(
                    "\(field): Invalid input: expected int, received \(coerced)")
            }
            guard Double(lower) <= coerced, coerced <= Double(upper) else {
                if coerced < Double(lower) {
                    throw BackendHTTPError.validation(
                        "\(field): Too small: expected number to be >=\(lower)")
                }
                throw BackendHTTPError.validation("\(field): Too big: expected number to be <=\(upper)")
            }
            return Int(coerced)
        }
        let limit = try number("limit", lower: 1, upper: 200, fallback: 50)
        let offset = try number("offset", lower: 0, upper: 1_000_000, fallback: 0)
        return (limit, offset)
    }

    // MARK: - The rows

    /// The latest observation embedded as the LATERAL join's `json_object` built it:
    /// the jsonb columns as JSON, `checked_at` as the stored text.
    private static let observationSelect = """
        SELECT json_object('id', o.id, 'monitor_id', o.monitor_id, 'status', o.status,
            'previous_value', o.previous_value, 'current_value', o.current_value,
            'previous_evidence_version', o.previous_evidence_version,
            'current_evidence_version', o.current_evidence_version,
            'analysis_definition_version', o.analysis_definition_version,
            'analysis_run_id', o.analysis_run_id, 'historical_analysis_run_id', o.historical_analysis_run_id,
            'analysis_run_status', o.analysis_run_status,
            'analysis_window_json', json(o.analysis_window_json), 'coverage_json', json(o.coverage_json),
            'reason_code', o.reason_code, 'reason', o.reason, 'checked_at', o.checked_at)
          FROM analysis_monitor_observations o
         WHERE o.monitor_id = m.id ORDER BY o.checked_at DESC, o.id DESC LIMIT 1
        """

    /// `mapMonitor`: the monitor row with its target availability and latest observation.
    private static func monitor(_ row: SQLRow) throws -> JSONValue {
        let kind = try row.text("kind")
        var json: [String: JSONValue] = [
            "id": .string(try row.text("id")),
            "kind": .string(kind),
            "title": .string(try row.text("title")),
            "enabled": .bool(try row.bool("enabled")),
            "savedAnalysisId": (try row.optionalText("saved_analysis_id")).map(JSONValue.string) ?? .null,
            "dossierId": (try row.optionalText("dossier_id")).map(JSONValue.string) ?? .null,
            "historicalTargetId": .string(try row.text("historical_target_id")),
            "targetLabel": .string(try row.text("target_label")),
            "targetAvailable": .bool(
                kind == "analysis-threshold"  // lint:allow string-literal-compare the TypeScript monitor service's own field, kind and status spellings
                    ? try row.optionalText("saved_analysis_id") != nil
                    : try row.optionalText("dossier_id") != nil),
            "fieldId": (try row.optionalText("field_id")).map(JSONValue.string) ?? .null,
            "operator": (try row.optionalText("operator")).map(JSONValue.string) ?? .null,
            "threshold": (try row.optionalText("threshold")).map(JSONValue.string) ?? .null,
            "intervalMinutes": .int(Int(try row.int64("interval_minutes"))),
            "cooldownMinutes": .int(Int(try row.int64("cooldown_minutes"))),
            "nextDueAt": try optionalDate(row, "next_due_at"),
            "lastCheckedAt": try optionalDate(row, "last_checked_at"),
            "lastStatus": (try row.optionalText("last_status")).map(JSONValue.string) ?? .null,
            "createdAt": .string(try row.instant("created_at").text),
            "updatedAt": .string(try row.instant("updated_at").text),
        ]
        if let embedded = try row.optionalText("last_observation::json") {
            json["lastObservation"] = observationObject(WireValue.parse(embedded))
        } else {
            json["lastObservation"] = .null
        }
        return .object(json)
    }

    /// A nullable `TIMESTAMPTZ_TEXT` column as `res.json` writes the `Date` the reader
    /// made of it, or null.
    private static func optionalDate(_ row: SQLRow, _ column: String) throws -> JSONValue {
        guard let text = try row.optionalText(column) else { return .null }
        guard let iso = SQLRow.isoMilliseconds(fromCanonical: text) else {
            throw SQLRowDecodingError(column: column, problem: "\(text) is not a canonical timestamp")
        }
        return .string(iso)
    }

    /// `mapObservation` of the embedded JSON object (the stored timestamp text).
    private static func observationObject(_ value: WireValue?) -> JSONValue {
        guard let value, case .object(let keys) = value else { return .null }
        func id(_ name: String) -> JSONValue { keys[name]?.envelopeValue ?? .null }
        return .object([
            "id": id("id"),
            "monitorId": id("monitor_id"),
            "status": id("status"),
            "previousValue": id("previous_value"),
            "currentValue": id("current_value"),
            "previousEvidenceVersion": id("previous_evidence_version"),
            "currentEvidenceVersion": id("current_evidence_version"),
            "analysisDefinitionVersion": id("analysis_definition_version"),
            "analysisRunId": id("analysis_run_id"),
            "historicalAnalysisRunId": id("historical_analysis_run_id"),
            "analysisRunStatus": id("analysis_run_status"),
            "analysisWindow": id("analysis_window_json"),
            "coverage": id("coverage_json"),
            "reasonCode": id("reason_code"),
            "reason": id("reason"),
            "checkedAt": id("checked_at"),
        ])
    }

    /// `mapObservation` of an observation table row (the driver's parsed timestamp).
    static func observation(_ row: SQLRow) throws -> JSONValue {
        .object([
            "id": .string(try row.text("id")),
            "monitorId": .string(try row.text("monitor_id")),
            "status": .string(try row.text("status")),
            "previousValue": (try row.optionalText("previous_value")).map(JSONValue.string) ?? .null,
            "currentValue": (try row.optionalText("current_value")).map(JSONValue.string) ?? .null,
            "previousEvidenceVersion": (try row.optionalInt64("previous_evidence_version"))
                .map { .int(Int($0)) } ?? .null,
            "currentEvidenceVersion": (try row.optionalInt64("current_evidence_version"))
                .map { .int(Int($0)) } ?? .null,
            "analysisDefinitionVersion": (try row.optionalInt64("analysis_definition_version"))
                .map { .int(Int($0)) } ?? .null,
            "analysisRunId": (try row.optionalText("analysis_run_id")).map(JSONValue.string) ?? .null,
            "historicalAnalysisRunId": (try row.optionalText("historical_analysis_run_id"))
                .map(JSONValue.string) ?? .null,
            "analysisRunStatus": (try row.optionalText("analysis_run_status")).map(JSONValue.string) ?? .null,
            "analysisWindow": try jsonbDocument(row, "analysis_window_json"),
            "coverage": try jsonbDocument(row, "coverage_json"),
            "reasonCode": .string(try row.text("reason_code")),
            "reason": .string(try row.text("reason")),
            "checkedAt": .string(try row.instant("checked_at").text),
        ])
    }

    /// A stored jsonb document echoed as `JSON.parse` reads it; SQL NULL stays null.
    static func jsonbDocument(_ row: SQLRow, _ column: String) throws -> JSONValue {
        guard let text = try row.optionalText(column) else { return .null }
        return WireValue.parse(text)?.envelopeValue ?? .null
    }

    /// `mapNotification`.
    private static func notification(_ row: SQLRow) throws -> JSONValue {
        .object([
            "id": .string(try row.text("id")),
            "monitorId": .string(try row.text("monitor_id")),
            "observationId": .string(try row.text("observation_id")),
            "kind": .string(try row.text("kind")),
            "title": .string(try row.text("title")),
            "reasonCode": .string(try row.text("reason_code")),
            "reason": .string(try row.text("reason")),
            "previousValue": (try row.optionalText("previous_value")).map(JSONValue.string) ?? .null,
            "currentValue": (try row.optionalText("current_value")).map(JSONValue.string) ?? .null,
            "createdAt": .string(try row.instant("created_at").text),
            "readAt": try optionalDate(row, "read_at"),
        ])
    }

    /// `getMonitor`: the mapped row or the service's 404.
    private static func monitor(_ session: BackendSession, id: String) throws -> JSONValue {
        guard let row = try session.row(
            """
            SELECT m.*, (\(observationSelect)) AS "last_observation::json"
            FROM analysis_monitors AS m WHERE m.id = ?
            """,
            [.text(id)]
        ) else { throw failure(404) }
        return try monitor(row)
    }

    /// `declaresNumericColumn`: the definition's declared numeric result column.
    private static func declaresNumericColumn(_ definition: JSONValue?, _ fieldId: String) -> Bool {  // lint:allow raw-id the TypeScript monitor service's own field, kind and status spellings
        guard let columns = definition?["expectedResult"]?["columns"]?.arrayValue else { return false }
        return columns.contains { column in
            guard case .object(let entry) = column else { return false }
            return entry["id"]?.stringValue == fieldId
                && ["decimal", "number", "integer", "currency"].contains(entry["type"]?.stringValue ?? "")
        }
    }

    // MARK: - The routes

    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, research: ResearchStack
    ) {
        backend.serve(OpenAPIOperations.ListAnalysisMonitors.self) { request in
            let page = try AnalysisMonitors.page(request, name: "list")
            return try await database.run { session in
                try AnalysisMonitors.list(session, page: page)
            }
        }
        backend.serve(OpenAPIOperations.CreateAnalysisMonitor.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await database.run { session in
                try AnalysisMonitors.create(session, body: body)
            }
        }
        backend.serve(OpenAPIOperations.PatchAnalysisMonitor.self) { request in
            let id = try AnalysisMonitors.uuidPath(request, "id")
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await database.run { session in
                try AnalysisMonitors.patch(session, id: id, body: body)
            }
        }
        backend.serve(OpenAPIOperations.DeleteAnalysisMonitor.self) { request in
            let id = try AnalysisMonitors.uuidPath(request, "id")
            return try await database.run { session in
                try AnalysisMonitors.delete(session, id: id)
            }
        }
        backend.serve(OpenAPIOperations.ListAnalysisMonitorObservations.self) { request in
            let id = try AnalysisMonitors.uuidPath(request, "id")
            let page = try AnalysisMonitors.page(request, name: "observations")
            return try await database.run { session in
                try AnalysisMonitors.observations(session, id: id, page: page)
            }
        }
        backend.serve(OpenAPIOperations.ListAnalysisMonitorNotifications.self) { request in
            let page = try AnalysisMonitors.page(request, name: "notifications")
            return try await database.run { session in
                try AnalysisMonitors.notifications(session, page: page)
            }
        }
        backend.serve(OpenAPIOperations.ReadAnalysisMonitorNotification.self) { request in
            let id = try AnalysisMonitors.uuidPath(request, "id")
            return try await database.run { session in
                try AnalysisMonitors.read(session, id: id)
            }
        }
        backend.serve(OpenAPIOperations.CheckAnalysisMonitor.self) { request in
            let id = try AnalysisMonitors.uuidPath(request, "id")
            let plans = try await database.run { session in
                AnalysisMonitorChecks.financialPlans(session, monitorIds: [id])
            }
            return try await AnalysisFinancialDatasets.withBenchmarks(plans, research: research) {
                try await database.run { session in
                    guard let observation = try AnalysisMonitorChecks.check(session, id: id) else {
                        throw AnalysisMonitors.failure(409)
                    }
                    return HandlerResult(data: observation)
                }
            }
        }
    }

    /// `GET /monitors`: created_at descending, the screen and the total.
    static func list(_ session: BackendSession, page: (limit: Int, offset: Int)) throws -> HandlerResult {
        let rows = try session.rows(
            """
            SELECT m.*, (\(observationSelect)) AS "last_observation::json"
            FROM analysis_monitors AS m
            ORDER BY m.created_at DESC, m.id DESC LIMIT ? OFFSET ?
            """,
            [.integer(Int64(page.limit)), .integer(Int64(page.offset))]
        ).map { try monitor($0) }
        let total = try count(session, "SELECT CAST(count(*) AS TEXT) AS n FROM analysis_monitors")
        return HandlerResult(
            data: .object([
                "items": .array(rows), "total": .int(total),
                "limit": .int(page.limit), "offset": .int(page.offset),
            ]))
    }

    /// The `count n` row as a number.
    private static func count(_ session: BackendSession, _ sql: String, _ arguments: [SQLValue] = []) throws -> Int {
        guard let row = try session.row(sql, arguments) else { return 0 }
        return Int(try row.text("n")) ?? 0
    }

    /// `POST /monitors`: the threshold or dossier monitor over an existing target.
    static func create(_ session: BackendSession, body: WireValue) throws -> HandlerResult {
        guard case .object(let keys) = body else { throw failure(400) }
        let kind = keys["kind"]?.stringValue
        let title = (keys["title"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...200).contains(title.utf16.count) else { throw failure(400) }
        let interval = try intField(keys["intervalMinutes"], 15, 10080, 1440)
        let cooldown = try intField(keys["cooldownMinutes"], 0, 10080, 1440)
        let id = UUID().uuidString.lowercased()
        if kind == "analysis-threshold" {  // lint:allow string-literal-compare the TypeScript monitor service's own field, kind and status spellings
            guard let savedAnalysisId = keys["savedAnalysisId"]?.stringValue, isUUID(savedAnalysisId) else {
                throw failure(400)
            }
            guard let fieldId = keys["fieldId"]?.stringValue, (1...100).contains(fieldId.utf8.count) else {
                throw failure(400)
            }
            guard keys["operator"]?.stringValue == "above" || keys["operator"]?.stringValue == "below" else {  // lint:allow string-literal-compare the TypeScript monitor service's own field, kind and status spellings
                throw failure(400)
            }
            let thresholdValue = try threshold(keys["threshold"])
            guard let target = try session.row(
                "SELECT id, name, refresh_mode FROM saved_analyses WHERE id = ?", [.text(savedAnalysisId)])
            else { throw failure(404) }
            if try target.text("refresh_mode") == "frozen" { throw failure(400) }  // lint:allow string-literal-compare the TypeScript monitor service's own field, kind and status spellings
            let definition = try session.row(
                """
                SELECT v.definition_json FROM saved_analyses AS a
                INNER JOIN saved_analysis_definition_versions AS v
                  ON v.saved_analysis_id = a.id AND v.version = a.current_version
                WHERE a.id = ?
                """,
                [.text(try target.text("id"))]
            ).flatMap { row in try jsonbDocument(row, "definition_json") }
            guard declaresNumericColumn(definition, fieldId) else { throw failure(400) }
            try session.write(
                """
                INSERT INTO analysis_monitors (id, kind, title, saved_analysis_id, dossier_id,
                  historical_target_id, target_label, field_id, operator, threshold,
                  interval_minutes, cooldown_minutes) VALUES (?, 'analysis-threshold', ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?)
                """,
                [
                    .text(id), .text(title), .text(try target.text("id")), .text(try target.text("id")),
                    .text(try target.text("name")), .text(fieldId),
                    .text(keys["operator"]?.stringValue ?? "above"),
                    .text(thresholdValue ?? ""), .integer(Int64(interval)), .integer(Int64(cooldown)),
                ])
        } else if kind == "dossier-evidence" {  // lint:allow string-literal-compare the TypeScript monitor service's own field, kind and status spellings
            guard let dossierId = keys["dossierId"]?.stringValue, isUUID(dossierId) else {
                throw failure(400)
            }
            guard let target = try session.row(
                "SELECT id, title FROM research_dossiers WHERE id = ?", [.text(dossierId)])
            else { throw failure(404) }
            try session.write(
                """
                INSERT INTO analysis_monitors (id, kind, title, saved_analysis_id, dossier_id,
                  historical_target_id, target_label, field_id, operator, threshold,
                  interval_minutes, cooldown_minutes) VALUES (?, 'dossier-evidence', ?, NULL, ?, ?, ?, NULL, NULL, NULL, ?, ?)
                """,
                [
                    .text(id), .text(title), .text(try target.text("id")), .text(try target.text("id")),
                    .text(try target.text("title")), .integer(Int64(interval)), .integer(Int64(cooldown)),
                ])
        } else {
            throw failure(400)
        }
        return HandlerResult(status: 201, data: try monitor(session, id: id))
    }

    /// A `z.number().int().min().max()` body field with its default.
    private static func intField(_ value: WireValue?, _ lower: Int, _ upper: Int, _ fallback: Int) throws -> Int {
        guard let value else { return fallback }
        guard case .number(let number) = value, number == number.rounded(), number.isFinite else {
            throw failure(400)
        }
        guard Double(lower) <= number, number <= Double(upper) else { throw failure(400) }
        return Int(number)
    }

    /// `PATCH /monitors/:id`: the strict field set with its condition-change resets.
    static func patch(_ session: BackendSession, id: String, body: WireValue) throws -> HandlerResult {
        guard case .object(let keys) = body, !keys.keys.isEmpty else { throw failure(400) }
        var changes: [String: WireValue] = [:]
        for key in keys.keys where !patchFields.contains(key) { throw failure(400) }
        if keys.has("title") {
            let title = (keys["title"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard (1...200).contains(title.utf16.count) else { throw failure(400) }
            changes["title"] = .string(title)
        }
        if keys.has("enabled") {
            guard case .bool(let enabled) = keys["enabled"] else { throw failure(400) }
            changes["enabled"] = .bool(enabled)
        }
        if keys.has("fieldId") {
            guard let fieldId = keys["fieldId"]?.stringValue, (1...100).contains(fieldId.utf8.count) else {
                throw failure(400)
            }
            changes["fieldId"] = .string(fieldId)
        }
        if keys.has("operator") {
            guard ["above", "below"].contains(keys["operator"]?.stringValue ?? "") else { throw failure(400) }
            changes["operator"] = keys["operator"] ?? .null
        }
        if keys.has("threshold") {
            changes["threshold"] = .string(try threshold(keys["threshold"]) ?? "")
        }
        if keys.has("intervalMinutes") {
            changes["intervalMinutes"] = .number(Double(try intField(keys["intervalMinutes"], 15, 10080, 1440)))
        }
        if keys.has("cooldownMinutes") {
            changes["cooldownMinutes"] = .number(Double(try intField(keys["cooldownMinutes"], 0, 10080, 1440)))
        }
        let updated: Void = try session.transaction {
            guard let current = try session.row(
                "SELECT kind, field_id, operator, threshold FROM analysis_monitors WHERE id = ?", [.text(id)])
            else { throw failure(404) }
            let kind = try current.text("kind")
            if kind != "analysis-threshold",
                changes.keys.contains("fieldId") || changes.keys.contains("operator")
                    || changes.keys.contains("threshold")
            {
                throw failure(400)
            }
            if let fieldId = changes["fieldId"]?.stringValue, kind == "analysis-threshold" {  // lint:allow string-literal-compare the TypeScript monitor service's own field, kind and status spellings
                let definition = try session.row(
                    """
                    SELECT v.definition_json FROM analysis_monitors AS m
                    INNER JOIN saved_analyses AS a ON a.id = m.saved_analysis_id
                    INNER JOIN saved_analysis_definition_versions AS v
                      ON v.saved_analysis_id = a.id AND v.version = a.current_version
                    WHERE m.id = ?
                    """,
                    [.text(id)]
                ).flatMap { row in try jsonbDocument(row, "definition_json") }
                guard declaresNumericColumn(definition, fieldId) else { throw failure(400) }
            }
            // The form sends the whole rule with every edit: only a condition that differs starts a
            // new baseline, so a rename or another interval keeps a waiting alert.
            func differs(_ key: String, _ column: String) throws -> Bool {
                guard let text = changes[key]?.stringValue else { return false }
                return try text != current.optionalText(column)
            }
            let conditionChanged = try differs("fieldId", "field_id") || differs("operator", "operator")
                || (changes["threshold"]?.stringValue).map {
                    // "100" and "100.0" are one threshold.
                    try !PrecisionDecimal.from($0).eq(PrecisionDecimal.from(current.optionalText("threshold")))
                } ?? false
            try session.write(
                """
                UPDATE analysis_monitors SET
                  title = COALESCE(?, title), enabled = COALESCE(?, enabled),
                  field_id = COALESCE(?, field_id), operator = COALESCE(?, operator),
                  threshold = COALESCE(?, threshold),
                  interval_minutes = COALESCE(?, interval_minutes),
                  cooldown_minutes = COALESCE(?, cooldown_minutes),
                  next_due_at = CASE WHEN ? OR (? AND NOT enabled) THEN now()
                    ELSE min(next_due_at, coalesce(add_interval(now(), ?), next_due_at)) END,
                  active_episode_key = CASE WHEN ? THEN NULL ELSE active_episode_key END,
                  pending_signature = CASE WHEN ? THEN NULL ELSE pending_signature END,
                  pending_since = CASE WHEN ? THEN NULL ELSE pending_since END,
                  condition_revision = condition_revision + (CASE WHEN ? THEN 1 ELSE 0 END),
                  updated_at = now()
                WHERE id = ?
                """,
                [
                    textOrNull(changes["title"]), boolOrNull(changes["enabled"]),
                    textOrNull(changes["fieldId"]), textOrNull(changes["operator"]),
                    textOrNull(changes["threshold"]),
                    intOrNull(changes["intervalMinutes"]), intOrNull(changes["cooldownMinutes"]),
                    .integer(conditionChanged ? 1 : 0),
                    .integer(changes["enabled"] == .bool(true) ? 1 : 0),
                    // A shorter interval counts from now, not from the next check of the longer one.
                    changes["intervalMinutes"].map { .text("\($0.wireString) minutes") } ?? .null,
                    .integer(conditionChanged ? 1 : 0), .integer(conditionChanged ? 1 : 0),
                    .integer(conditionChanged ? 1 : 0), .integer(conditionChanged ? 1 : 0),
                    .text(id),
                ])
        }
        _ = updated
        return HandlerResult(data: try monitor(session, id: id))
    }

    /// The patch schema's own keys.
    private static let patchFields: Set<String> = [
        "title", "enabled", "fieldId", "operator", "threshold", "intervalMinutes", "cooldownMinutes",
    ]

    private static func textOrNull(_ value: WireValue?) -> SQLValue {
        guard case .string(let text)? = value else { return .null }
        return .text(text)
    }

    private static func boolOrNull(_ value: WireValue?) -> SQLValue {
        guard case .bool(let flag)? = value else { return .null }
        return .integer(flag ? 1 : 0)
    }

    private static func intOrNull(_ value: WireValue?) -> SQLValue {
        guard case .number(let number)? = value, let whole = Int64(exactly: number) else { return .null }
        return .integer(whole)
    }

    /// `DELETE /monitors/:id`: 204, or the 404 without a row.
    static func delete(_ session: BackendSession, id: String) throws -> HandlerResult {
        let deleted = try session.write(
            "DELETE FROM analysis_monitors WHERE id = ?", [.text(id)])
        guard deleted > 0 else { throw failure(404) }
        return HandlerResult(status: 204, data: .null)
    }

    /// `GET /monitors/:id/observations`: the history, checked_at descending.
    static func observations(
        _ session: BackendSession, id: String, page: (limit: Int, offset: Int)
    ) throws -> HandlerResult {
        _ = try monitor(session, id: id)
        let rows = try session.rows(
            """
            SELECT * FROM analysis_monitor_observations WHERE monitor_id = ?
            ORDER BY checked_at DESC, id DESC LIMIT ? OFFSET ?
            """,
            [.text(id), .integer(Int64(page.limit)), .integer(Int64(page.offset))]
        ).map { try observation($0) }
        let total = try count(
            session,
            "SELECT CAST(count(*) AS TEXT) AS n FROM analysis_monitor_observations WHERE monitor_id = ?",
            [.text(id)])
        return HandlerResult(
            data: .object([
                "items": .array(rows), "total": .int(total),
                "limit": .int(page.limit), "offset": .int(page.offset),
            ]))
    }

    /// `GET /monitors/notifications`: the inbox with its unread count.
    static func notifications(_ session: BackendSession, page: (limit: Int, offset: Int)) throws -> HandlerResult {
        let rows = try session.rows(
            """
            SELECT * FROM analysis_monitor_notifications
            ORDER BY created_at DESC, id DESC LIMIT ? OFFSET ?
            """,
            [.integer(Int64(page.limit)), .integer(Int64(page.offset))]
        ).map { try notification($0) }
        let counts = try session.row(
            """
            SELECT CAST(count(*) AS TEXT) AS total,
              CAST(count(*) FILTER (WHERE read_at IS NULL) AS TEXT) AS unread
            FROM analysis_monitor_notifications
            """)
        return HandlerResult(
            data: .object([
                "items": .array(rows),
                "total": .int(Int(try counts?.text("total") ?? "0") ?? 0),
                "unreadCount": .int(Int(try counts?.text("unread") ?? "0") ?? 0),
                "limit": .int(page.limit), "offset": .int(page.offset),
            ]))
    }

    /// The inbox's unread count alone, for the sidebar badge (consolidated-95 #13).
    static func unreadCount(_ session: BackendSession) throws -> Int {
        let counts = try session.row(
            "SELECT count(*) AS unread FROM analysis_monitor_notifications WHERE read_at IS NULL")
        return Int(try counts?.int64("unread") ?? 0)
    }

    /// `POST /monitors/notifications/:id/read`: the idempotent read stamp.
    static func read(_ session: BackendSession, id: String) throws -> HandlerResult {
        guard let row = try session.row(
            """
            UPDATE analysis_monitor_notifications SET read_at = coalesce(read_at, now())
            WHERE id = ? RETURNING *
            """,
            [.text(id)]
        ) else { throw failure(404) }
        return HandlerResult(data: try notification(row))
    }
}
