import Foundation
import VisionNativeCore

/// The match-pattern routes of `routes/recipients.ts` over `services/recipientPatternService.ts`:
/// list, create, preview, update and delete. Patterns do not feed the dashboard tables, so
/// none of them schedules a refresh.
enum RecipientPatterns {
    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetRecipientPatterns.self) { request in
            let id = try RecipientsArea.pathId(request)
            return try await database.run { session in try RecipientPatterns.list(session, id) }
        }
        backend.serve(OpenAPIOperations.CreateRecipientPattern.self) { request in
            let id = try RecipientsArea.pathId(request)
            let body = try RecipientsArea.parse(createSchema, try RequestBody.parseWire(request.body))
            return try await database.run { session in try RecipientPatterns.create(session, id, body) }
        }
        backend.serve(OpenAPIOperations.PreviewRecipientPattern.self) { request in
            _ = try RecipientsArea.pathId(request)
            let body = try RecipientsArea.parse(previewSchema, try RequestBody.parseWire(request.body))
            let pattern = body["pattern"]?.stringValue ?? ""
            let kind = body["pattern_kind"]?.stringValue ?? RecipientPatternKind.literalPrefix
            let caseSensitive = body["case_sensitive"] == .bool(true)
            return try await database.run { session in
                let preview = try RecipientPatterns.preview(
                    session, pattern: pattern, kind: kind, caseSensitive: caseSensitive)
                return HandlerResult(data: preview.json)
            }
        }
        backend.serve(OpenAPIOperations.UpdateRecipientPattern.self) { request in
            let patternId = try RecipientPatterns.patternParams(request)
            let body = try RecipientsArea.parse(updateSchema, try RequestBody.parseWire(request.body))
            return try await database.run { session in
                try RecipientPatterns.update(session, patternId, body)
                return HandlerResult(data: .object(["patternId": .int(patternId.rawValue)]))
            }
        }
        backend.serve(OpenAPIOperations.DeleteRecipientPattern.self) { request in
            let patternId = try RecipientPatterns.patternParams(request)
            return try await database.run { session in try RecipientPatterns.remove(session, patternId) }
        }
    }

    // MARK: - Request input

    /// `patternParams`: `id` then `patternId`, both `idSchema()`.
    static func patternParams(_ request: InProcessRequest) throws -> RecipientPatternID {
        var issues: [String] = []
        _ = RecipientsArea.idValue(request.pathParameters["id"], "id", issues: &issues)
        let patternId = RecipientsArea.idValue(request.pathParameters["patternId"], "patternId", issues: &issues)
        guard issues.isEmpty, let patternId else {
            throw BackendHTTPError.validation(issues.joined(separator: "; "))
        }
        return RecipientPatternID(rawValue: patternId)
    }

    /// `z.int32()`: an integer from -2^31 to 2^31 - 1.
    static let int32 = ValidationSchema.checked(
        .number,
        [
            ValidationCheck(when: nil) { value in
                guard case .number(let number)? = value else { return [] }
                guard number.isFinite, number.rounded(.towardZero) == number else {
                    return [ValidationIssue(message: "Invalid input: expected int, received number", stops: true)]
                }
                if number < -2_147_483_648 {
                    return [ValidationIssue(message: "Too small: expected number to be >=-2147483648", continues: true)]
                }
                if number > 2_147_483_647 {
                    return [ValidationIssue(message: "Too big: expected number to be <=2147483647", continues: true)]
                }
                return []
            }
        ])

    static let kind = ValidationSchema.enumeration(RecipientPatternKind.all)

    /// `createPatternBody`: on create, null means "use the default".
    static let createSchema = ValidationSchema.object(
        [
            ("pattern", RecipientsArea.requiredString), ("pattern_kind", kind.nullish),
            ("case_sensitive", ValidationSchema.boolean.nullish), ("priority", int32.nullish), ("notes", ValidationSchema.string.nullable.optional),
        ], .strip)

    static let previewSchema = ValidationSchema.object(
        [
            ("pattern", RecipientsArea.requiredString), ("pattern_kind", kind.nullish),
            ("case_sensitive", ValidationSchema.boolean.nullish),
        ], .strip)

    /// `updatePatternBody`: these columns are NOT NULL, so null stays a 400.
    static let updateSchema = ValidationSchema.object(
        [
            ("pattern", ValidationSchema.string.optional), ("pattern_kind", kind.optional), ("case_sensitive", ValidationSchema.boolean.optional),
            ("priority", int32.optional), ("notes", ValidationSchema.string.nullable.optional), ("is_active", ValidationSchema.boolean.optional),
        ], .strip)

    // MARK: - Validation and matching

    /// `validatePattern`: the 400 of an empty, overlong, backtracking-prone or uncompilable
    /// pattern.
    static func validate(pattern: String, kind: String, caseSensitive: Bool) throws {
        if pattern.isEmpty || TextWhitespace.trim(pattern).isEmpty {
            throw BackendHTTPError.validation("Pattern must not be empty")
        }
        if pattern.utf16.count > 500 { throw BackendHTTPError.validation("Pattern must not exceed 500 characters") }
        if kind == RecipientPatternKind.regex, RecipientPatternRegex.hasRedosRisk(pattern) {
            throw BackendHTTPError.validation(
                "Regex pattern contains nested quantifiers or quantified alternation that could cause catastrophic backtracking"
            )
        }
        if let message = RecipientPatternRegex.compileError(
            RecipientText.patternSource(pattern, kind: kind), ignoresCase: !caseSensitive)
        {
            throw BackendHTTPError.validation("Invalid pattern: \(message)")
        }
    }

    struct Preview {
        let ids: [Int]
        let truncated: Bool?

        var json: JSONValue {
            var fields: [String: JSONValue] = ["matchCount": .int(ids.count), "recipientIds": .array(ids.map { .int($0) })]
            if let truncated { fields["truncated"] = .bool(truncated) }
            return .object(fields)
        }
    }

    /// `PREVIEW_REGEX_SCAN_CAP`.
    static let previewScanCap = 10_000

    /// `previewPatternMatches`: the active recipients whose upper-cased name matches. Regex
    /// patterns match with `RecipientPatternRegex` over at most 10,000 rows; the others as SQL AREs.
    /// Always without case: the names are stored in capitals, so a case-sensitive pattern as the
    /// bank writes it would match none.
    static func preview(_ session: BackendSession, pattern: String, kind: String, caseSensitive: Bool) throws
        -> Preview
    {
        try validate(pattern: pattern, kind: kind, caseSensitive: caseSensitive)
        if kind == RecipientPatternKind.regex {
            let rows = try session.rows(
                "SELECT id, name FROM recipients WHERE is_active = 1 ORDER BY id LIMIT ?", [.integer(Int64(previewScanCap + 1))])
            let truncated = rows.count > previewScanCap
            let scanned = Array(rows.prefix(previewScanCap))
            let names = try scanned.map { try $0.text("name") }
            let matches = RecipientPatternRegex.test(pattern, ignoresCase: true, names, upperCased: true)
            var ids: [Int] = []
            for (row, matched) in zip(scanned, matches) where matched { ids.append(try row.integerId("id")) }
            return Preview(ids: ids, truncated: truncated)
        }
        let source = RecipientText.patternSource(pattern, kind: kind)
        let rows = try session.rows(
            "SELECT id FROM recipients WHERE is_active = 1 AND regexp_i(UPPER(name), ?)", [.text(source)])
        return Preview(ids: try rows.map { try $0.integerId("id") }, truncated: nil)
    }

    // MARK: - Routes

    static func list(_ session: BackendSession, _ recipient: RecipientID) throws -> HandlerResult {
        let rows = try session.rows(
            """
            SELECT p.id, p.pattern, p.pattern_kind, p.case_sensitive, p.priority, p.is_active, p.source, p.notes,
                   p.created_at, p.updated_at, coalesce(r.needs_review, 0) AS needs_review
              FROM recipient_match_patterns p
              LEFT JOIN recipient_pattern_reviews r ON r.pattern_id = p.id
             WHERE p.recipient_id = ? ORDER BY p.priority ASC, p.id ASC
            """, [recipient.sqlValue])
        let items = try rows.map { row -> JSONValue in
            var fields: [String: JSONValue] = [
                "id": .int(try row.integerId("id")), "pattern": .string(try row.text("pattern")),
                "pattern_kind": .string(try row.text("pattern_kind")),
                "case_sensitive": .bool(try row.bool("case_sensitive")), "priority": .int(Int(try row.int64("priority"))),
                "is_active": .bool(try row.bool("is_active")), "source": .string(try row.text("source")),
                "notes": try row.optionalText("notes").map(JSONValue.string) ?? .null,
                "created_at": .string(try row.instant("created_at").text),
                "updated_at": .string(try row.instant("updated_at").text),
            ]
            // Present only on a pattern the regex engine review flagged (ADR-277).
            if try row.bool("needs_review") { fields["needs_review"] = .bool(true) }
            return .object(fields)
        }
        return HandlerResult(data: .object(["items": .array(items), "total": .int(items.count)]))
    }

    /// The typed create input (ADR-276): the form's rule without the wire parse; a nil note
    /// stores none (the form's `null`), a nil priority the column's default.
    struct CreateInput: Equatable, Sendable {
        var pattern: String
        var kind: MatchRuleKind
        var caseSensitive: Bool
        var priority: Int?
        var notes: String?

        init(pattern: String, kind: MatchRuleKind, caseSensitive: Bool, priority: Int? = nil, notes: String? = nil) {
            self.pattern = pattern
            self.kind = kind
            self.caseSensitive = caseSensitive
            self.priority = priority
            self.notes = notes
        }
    }

    /// The typed update input: a nil field is no change, `.some(nil)` notes clears the note.
    struct UpdateInput: Equatable, Sendable {
        var pattern: String?
        var kind: MatchRuleKind?
        var caseSensitive: Bool?
        var priority: Int?
        var notes: String??
        var isActive: Bool?

        init(
            pattern: String? = nil, kind: MatchRuleKind? = nil, caseSensitive: Bool? = nil,
            priority: Int? = nil, notes: String?? = nil, isActive: Bool? = nil
        ) {
            self.pattern = pattern
            self.kind = kind
            self.caseSensitive = caseSensitive
            self.priority = priority
            self.notes = notes
            self.isActive = isActive
        }
    }

    /// The wire-parsed object as the typed create input.
    static func createInput(_ body: WireObject) -> CreateInput {
        var priority: Int?
        if case .number(let number)? = body["priority"] { priority = IntegralDouble.saturating(number) }
        return CreateInput(
            pattern: body["pattern"]?.stringValue ?? "",
            kind: (body["pattern_kind"]?.stringValue).flatMap { MatchRuleKind(rawValue: $0) } ?? .literalPrefix,
            caseSensitive: body["case_sensitive"] == .bool(true),
            priority: priority,
            notes: body["notes"]?.stringValue)
    }

    /// The wire-parsed object as the typed update input.
    static func updateInput(_ body: WireObject) -> UpdateInput {
        func flag(_ key: String) -> Bool? {
            if case .bool(let value)? = body[key] { return value }
            return nil
        }
        var priority: Int?
        if case .number(let number)? = body["priority"] { priority = IntegralDouble.saturating(number) }
        var notes: String??
        if let value = body["notes"] { notes = value == .null ? .some(nil) : .some(value.stringValue) }
        return UpdateInput(
            pattern: body["pattern"]?.stringValue,
            kind: (body["pattern_kind"]?.stringValue).flatMap { MatchRuleKind(rawValue: $0) },
            caseSensitive: flag("case_sensitive"),
            priority: priority,
            notes: notes,
            isActive: flag("is_active"))
    }

    /// `createPattern`: 201 with the new id.
    static func create(_ session: BackendSession, _ recipient: RecipientID, _ input: CreateInput) throws -> HandlerResult {
        try validate(pattern: input.pattern, kind: input.kind.rawValue, caseSensitive: input.caseSensitive)
        let priority = SQLValue.integer(input.priority.map(Int64.init) ?? 100)
        return try session.transaction {
            guard
                let row = try session.row(
                    """
                    INSERT INTO recipient_match_patterns (recipient_id, pattern, pattern_kind, case_sensitive, priority,
                      source, notes) VALUES (?, ?, ?, ?, ?, 'user', ?) RETURNING id
                    """,
                    [
                        recipient.sqlValue, .text(input.pattern), .text(input.kind.rawValue),
                        .integer(input.caseSensitive ? 1 : 0), priority,
                        input.notes.map(SQLValue.text) ?? .null,
                    ])
            else { throw SQLRowDecodingError(column: "id", problem: "recipient pattern insert returned no row") }
            try RecipientPatternReview.markChecked(session, patternId: try row.int64("id"))
            return HandlerResult(status: 201, data: .object(["id": .int(try row.integerId("id"))]))
        }
    }

    /// The wire-parsed object, as the route reads it (the parity path).
    static func create(_ session: BackendSession, _ recipient: RecipientID, _ body: WireObject) throws -> HandlerResult {
        try create(session, recipient, createInput(body))
    }

    /// `updatePattern`: a change to the definition is validated merged with the stored row.
    /// `DELETE /:patternId` (the typed core behind the route, ADR-275).
    static func remove(_ session: BackendSession, _ patternId: RecipientPatternID) throws -> HandlerResult {
        _ = try session.rows("DELETE FROM recipient_match_patterns WHERE id = ?", [patternId.sqlValue])
        return HandlerResult.noContent
    }

    static func update(_ session: BackendSession, _ patternId: RecipientPatternID, _ input: UpdateInput) throws {
        if input.pattern != nil || input.kind != nil || input.caseSensitive != nil {
            guard
                let stored = try session.row(
                    "SELECT pattern, pattern_kind, case_sensitive FROM recipient_match_patterns WHERE id = ?",
                    [patternId.sqlValue])
            else { throw BackendHTTPError.notFound("Pattern \(patternId.rawValue) not found") }
            let caseSensitive = try input.caseSensitive ?? stored.bool("case_sensitive")
            try validate(
                pattern: try input.pattern ?? stored.text("pattern"),
                kind: try (input.kind?.rawValue) ?? stored.text("pattern_kind"),
                caseSensitive: caseSensitive)
        }
        var changes: [(String, SQLValue)] = []
        if let pattern = input.pattern { changes.append(("pattern", .text(pattern))) }
        if let kind = input.kind { changes.append(("pattern_kind", .text(kind.rawValue))) }
        if let caseSensitive = input.caseSensitive { changes.append(("case_sensitive", .integer(caseSensitive ? 1 : 0))) }
        if let priority = input.priority { changes.append(("priority", .integer(Int64(priority)))) }
        if let isActive = input.isActive { changes.append(("is_active", .integer(isActive ? 1 : 0))) }
        if let notes = input.notes { changes.append(("notes", notes.map(SQLValue.text) ?? .null)) }
        if changes.isEmpty { return }
        try session.transaction {
            _ = try session.rows(
                "UPDATE recipient_match_patterns SET \(changes.map { "\($0.0) = ?" }.joined(separator: ", ")), updated_at = now() WHERE id = ?",
                changes.map(\.1) + [patternId.sqlValue])
            if input.pattern != nil || input.kind != nil || input.caseSensitive != nil {
                try RecipientPatternReview.markChecked(session, patternId: Int64(patternId.rawValue))
            }
        }
    }

    /// The wire-parsed object, as the route reads it (the parity path).
    static func update(_ session: BackendSession, _ patternId: RecipientPatternID, _ body: WireObject) throws {
        try update(session, patternId, updateInput(body))
    }
}
