import Foundation
import VisionNativeCore

/// An enriched `recipients` row (`enrichedRecipientRowSchema` of `database/rows/catalog.ts`).
struct RecipientRow: Equatable, Sendable {
    let id: RecipientID
    let name: String
    let normalizedName: String
    let defaultCategoryId: CategoryID?
    let primaryRecipientId: RecipientID?
    let notes: String?
    let isActive: Bool
    let createdAt: Instant?
    let updatedAt: Instant
    let defaultCategoryName: String?
    let primaryBankAccount: String?
    let primaryRecipientName: String?
    let aliasCount: Int

    init(_ row: SQLRow) throws {
        id = RecipientID(rawValue: try row.integerId("id"))
        name = try row.text("name")
        normalizedName = try row.text("normalized_name")
        defaultCategoryId = try CategoryRow.optionalId(row, "default_category_id")
        if try row.optionalInt64("primary_recipient_id") != nil {
            primaryRecipientId = RecipientID(rawValue: try row.integerId("primary_recipient_id"))
        } else {
            primaryRecipientId = nil
        }
        notes = try row.optionalText("notes")
        isActive = try row.bool("is_active")
        if try row.optionalText("created_at") != nil {
            createdAt = try row.instant("created_at")
        } else {
            createdAt = nil
        }
        updatedAt = try row.instant("updated_at")
        defaultCategoryName = try row.optionalText("default_category_name")
        primaryBankAccount = try row.optionalText("primary_bank_account")
        primaryRecipientName = try row.optionalText("primary_recipient_name")
        aliasCount = Int(try row.int64("alias_count"))
    }

    /// The row as the screens hold it.
    var screenValue: OpenAPI.Recipient {
        OpenAPI.Recipient(
            id: id, name: name, primaryBankAccount: primaryBankAccount, defaultCategoryId: defaultCategoryId,
            defaultCategoryName: defaultCategoryName, primaryRecipientId: primaryRecipientId,
            primaryRecipientName: primaryRecipientName, aliasCount: aliasCount, notes: notes, isActive: isActive,
            createdAt: createdAt, updatedAt: updatedAt, links: [])
    }

    var json: [String: JSONValue] {
        func text(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        return [
            "id": .int(id.rawValue), "name": .string(name), "normalized_name": .string(normalizedName),
            "default_category_id": defaultCategoryId.map { JSONValue.int($0.rawValue) } ?? .null,
            "primary_recipient_id": primaryRecipientId.map { JSONValue.int($0.rawValue) } ?? .null,
            "notes": text(notes), "is_active": .bool(isActive),
            "created_at": createdAt.map { JSONValue.string($0.text) } ?? .null,
            "updated_at": .string(updatedAt.text), "default_category_name": text(defaultCategoryName),
            "primary_bank_account": text(primaryBankAccount), "primary_recipient_name": text(primaryRecipientName),
            "alias_count": .int(aliasCount),
        ]
    }
}

/// `routes/recipients.ts`, `repositories/recipientRepository.ts`,
/// `services/recipientMergeService.ts` and `services/recipientPatternService.ts` for the
/// operations the app calls: the list, one recipient, create, update, delete, merge and
/// unmerge, and the match patterns. The clusters, aliases and bank-account routes are not in
/// the generated client and stay on Bun.
///
/// Regex patterns are read in JavaScript's dialect and match with Swift `Regex`
/// (`RecipientPatternRegex`, ADR-277).
enum RecipientsArea {
    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase
    ) {
        backend.serve(OpenAPIOperations.GetRecipients.self) { request in
            let filters = try RecipientsArea.listFilters(request)
            return try await database.run { session in try RecipientsArea.list(session, filters) }
        }
        backend.serve(OpenAPIOperations.GetRecipient.self) { request in
            let id = try RecipientsArea.pathId(request)
            return try await database.run { try RecipientsArea.detail($0, id) }
        }
        backend.serve(OpenAPIOperations.CreateRecipient.self) { request in
            let body = try RecipientsArea.parse(createSchema, try RequestBody.parseWire(request.body))
            return try await database.run { session in try RecipientsArea.create(session, body) }
        }
        backend.serve(OpenAPIOperations.UpdateRecipient.self) { request in
            let id = try RecipientsArea.pathId(request)
            let body = try RecipientsArea.parse(updateSchema, try RequestBody.parseWire(request.body))
            let result = try await database.run { session in
                guard let updated = try RecipientsArea.update(session, id, RecipientsArea.changes(body)) else {
                    throw BackendHTTPError.notFound("Recipient not found")
                }
                return Answer(value: updated.screenValue, data: .object(RecipientsArea.withLinks(updated.json)))
            }
            return result
        }
        backend.serve(OpenAPIOperations.DeleteRecipient.self) { request in
            let id = try RecipientsArea.pathId(request)
            let result = try await database.run { session in try RecipientsArea.remove(session, id) }
            return result
        }
        backend.serve(OpenAPIOperations.MergeRecipient.self) { request in
            let id = try RecipientsArea.pathId(request)
            let body = try RecipientsArea.parse(mergeSchema, try RequestBody.parseWire(request.body))
            let aliasIds = (body["alias_ids"].flatMap { value -> [WireValue]? in
                if case .array(let items) = value { return items }
                return nil
            } ?? []).compactMap { value -> RecipientID? in
                guard case .number(let number) = value, let raw = Int(exactly: number) else { return nil }
                return RecipientID(rawValue: raw)
            }
            let result = try await database.run { session in try RecipientsArea.merge(session, id, aliasIds) }
            return result
        }
        backend.serve(OpenAPIOperations.UnmergeRecipient.self) { request in
            let id = try RecipientsArea.pathId(request)
            let result = try await database.run { session in try RecipientsArea.unmerge(session, id) }
            return result
        }
        RecipientPatterns.register(&backend, database: database)
    }

    // MARK: - Request input

    /// `idSchema()`'s 400: `<key>: must be a positive integer`.
    static func idValue(_ raw: String?, _ key: String, issues: inout [String]) -> Int? {
        guard let raw, let id = RequestID.valid(.string(raw)) else {
            issues.append("\(key): must be a positive integer")
            return nil
        }
        return Int(id)
    }

    /// `parseInput(recipientIdParams, req.params)`.
    static func pathId(_ request: InProcessRequest) throws -> RecipientID {
        RecipientID(rawValue: try RequestID.pathParameter(request))
    }

    static func parse(_ schema: ValidationSchema, _ body: WireValue?) throws -> WireObject {
        try CategoriesArea.parse(schema, body)
    }

    static func withLinks(_ fields: [String: JSONValue]) -> [String: JSONValue] {
        var data = fields
        data["links"] = .array([])
        return data
    }

    /// `requiredString`: absent or `''` is missing, anything else not a string is the type 400.
    static let requiredString = ValidationSchema.transform(.unknown) { value, issues in
        guard let value else {
            issues.append(ValidationIssue(message: "Missing required field"))
            return nil
        }
        guard case .string(let text) = value else {
            issues.append(ValidationIssue(message: "must be a string"))
            return nil
        }
        if text.isEmpty {
            issues.append(ValidationIssue(message: "Missing required field", continues: true))
            return nil
        }
        return value
    }

    /// `nullableEntityId`: null, or `idSchema()` piped into the brand; a union failure is the
    /// bare `Invalid input`.
    static let nullableCategoryId = ValidationSchema.transform(.unknown) { value, issues in
        guard let value, value != .null else { return value }
        guard let id = RequestID.valid(value) else {
            issues.append(ValidationIssue(message: "Invalid input"))
            return nil
        }
        return .number(id)
    }.optional

    static let optionalText = ValidationSchema.string.nullable.optional

    static let createSchema = ValidationSchema.object(
        [("name", requiredString), ("default_category_id", nullableCategoryId), ("notes", optionalText)], .strip)

    static let updateSchema = ValidationSchema.object(
        [
            ("name", optionalText), ("default_category_id", nullableCategoryId), ("notes", optionalText),
            ("is_active", ValidationSchema.boolean.nullable.optional),
        ], .strip)

    private static let aliasMessage = "Missing required field: alias_ids (array of recipient IDs)"

    /// `z.array(recipientIdSchema(), { error }).min(1, error)`.
    static let mergeSchema = ValidationSchema.object(
        [
            (
                "alias_ids",
                ValidationSchema.transform(.unknown) { value, issues in
                    guard case .array(let items)? = value else {
                        issues.append(ValidationIssue(message: aliasMessage))
                        return nil
                    }
                    var output: [WireValue] = []
                    for (index, item) in items.enumerated() {
                        if let id = RequestID.valid(item) {
                            output.append(.number(id))
                        } else {
                            issues.append(
                                ValidationIssue(path: [.index(index)], message: "must be a positive integer", continues: true))
                        }
                    }
                    if items.isEmpty { issues.append(ValidationIssue(message: aliasMessage, continues: true)) }
                    return issues.isEmpty ? .array(output) : nil
                }
            )
        ], .strip)

    // MARK: - GET /api/recipients

    struct ListFilters: Sendable {
        var limit: IntegralDouble
        var offset: IntegralDouble
        var name: String?
        var search: String?
        var sortBy: String?
        var sortDir: String?
        var defaultCategoryId: CategoryID?
        var active: Bool
        var uncategorized: Bool
    }

    static func detail(_ session: BackendSession, _ id: RecipientID) throws -> Answer<OpenAPI.Recipient> {
        guard let recipient = try getById(session, id) else {
            throw BackendHTTPError.notFound("Recipient not found")
        }
        return Answer(value: recipient.screenValue, data: .object(withLinks(recipient.json)))
    }

    /// `listQuery`: `singleQueryString` fields refuse a repeated key, in the schema's order.
    static func listFilters(_ request: InProcessRequest) throws -> ListFilters {
        var issues: [String] = []
        func single(_ key: String) -> String? {
            let values = request.queryItems.filter { $0.name == key }
            if values.count > 1 {
                issues.append("\(key): must be a single value")
                return nil
            }
            return values.first.map { $0.value ?? "" }
        }
        let name = single("name")
        let search = single("search")
        let sortBy = single("sort_by")
        // lint:allow string-literal-compare the query parameter's own name
        let sortValues = request.queryItems.filter { $0.name == "sort_dir" }
        let sortDir = sortValues.count == 1 ? sortValues[0].value : nil
        var defaultCategoryId: CategoryID?
        // lint:allow string-literal-compare the query parameter's own name
        let categoryValues = request.queryItems.filter { $0.name == "default_category_id" }
        if categoryValues.count > 1 || (categoryValues.count == 1 && !(categoryValues[0].value ?? "").isEmpty) {
            let raw = categoryValues.count == 1 ? categoryValues[0].value : nil
            if let id = idValue(raw, "default_category_id", issues: &issues) {
                defaultCategoryId = CategoryID(rawValue: id)
            }
        }
        if !issues.isEmpty { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        let ordered = sortDir.flatMap { RecipientsArea.sortDirections.contains($0) ? $0 : nil }
        return ListFilters(
            limit: .clamped(request.query("limit"), min: 1, max: 1000, fallback: 50),
            offset: .clamped(request.query("offset"), min: 0, fallback: 0),
            name: name.flatMap { $0.isEmpty ? nil : $0 },
            search: search.flatMap { $0.isEmpty ? nil : String(decoding: Array($0.utf16.prefix(200)), as: UTF16.self) },
            sortBy: sortBy.flatMap { $0.isEmpty ? nil : $0 }, sortDir: ordered, defaultCategoryId: defaultCategoryId,
            active: QueryInput.boolean(request.query("active"), default: true),
            uncategorized: QueryInput.boolean(request.query("uncategorized"), default: false))
    }

    static let sortDirections: Set<String> = ["asc", "desc"]

    /// `RECIPIENT_SORT_COLUMNS`.
    static let sortColumns: [String: String] = [
        "name": "r.name",
        "default_category_name": "CASE WHEN c.id IS NOT NULL THEN c.path_name ELSE NULL END",
        "primary_bank_account": "primary_bank_account",
        "alias_count": "alias_count",
        "notes": "r.notes",
        "is_active": "r.is_active",
    ]

    /// `Object.prototype`'s methods: a lookup of one in `RECIPIENT_SORT_COLUMNS` finds a
    /// function, which SQLite cannot bind (a 500). `__proto__` finds the prototype object,
    /// which binds as NULL, so it sorts like an unknown key.
    static let prototypeKeys: Set<String> = [
        "constructor", "__defineGetter__", "__defineSetter__", "hasOwnProperty", "__lookupGetter__",
        "__lookupSetter__", "isPrototypeOf", "propertyIsEnumerable", "toString", "valueOf", "toLocaleString",
    ]

    struct UnbindableSortColumn: Error {}

    /// `ENRICHED_RECIPIENTS`.
    static let enriched = """
              SELECT r.*,
                     CASE WHEN c.id IS NOT NULL THEN c.path_name ELSE NULL END AS default_category_name,
                     (
                       SELECT rba.account_number
                       FROM recipient_bank_accounts rba
                       WHERE rba.recipient_id = r.id AND rba.is_active = true
                       ORDER BY rba.is_primary DESC
                       LIMIT 1
                     ) AS primary_bank_account,
                     pr.name AS primary_recipient_name,
                     COALESCE(ac.alias_count, 0) AS alias_count
              FROM recipients r
              LEFT JOIN categories c ON r.default_category_id = c.id
              LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
              LEFT JOIN (
                SELECT primary_recipient_id, count(*) AS alias_count
                FROM recipients
                WHERE primary_recipient_id IS NOT NULL
                GROUP BY primary_recipient_id
              ) ac ON ac.primary_recipient_id = r.id
        """

    /// `buildWhereClause`.
    static func whereClause(_ filters: ListFilters) -> (String, [SQLValue]) {
        var conditions = ["1=1"]
        var arguments: [SQLValue] = []
        if filters.active { conditions.append("r.is_active = true") }
        if let name = filters.name {
            conditions.append("r.name REGEXP ?")
            arguments.append(.text(RecipientText.unicodeIlikeRegex(SQLText.contains(name))))
        }
        if filters.uncategorized {
            conditions.append(
                """
                r.default_category_id IS NULL
                             AND EXISTS (
                               SELECT 1 FROM transactions t
                               WHERE t.recipient_id = r.id
                                 AND t.is_active = true
                                 AND t.is_transfer = false
                                 AND t.currency IS NOT NULL
                             )
                """)
        } else if let category = filters.defaultCategoryId {
            conditions.append(
                "r.default_category_id IN (SELECT category_id FROM category_ancestors WHERE ancestor_id = ?)")
            arguments.append(category.sqlValue)
        }
        if let search = filters.search {
            let pattern = SQLValue.text(RecipientText.unicodeIlikeRegex(SQLText.contains(search)))
            conditions.append(
                """
                (
                      r.name REGEXP ? OR
                      r.notes REGEXP ? OR
                      c.path_name REGEXP ? OR
                      EXISTS (SELECT 1 FROM recipient_bank_accounts rba WHERE rba.recipient_id = r.id AND rba.account_number REGEXP ?)
                    )
                """)
            // The category path, which a rename keeps current, not the legacy general/detail
            // text (Astra report 1, finding 54).
            arguments += Array(repeating: pattern, count: 4)
        }
        return ("WHERE " + conditions.joined(separator: " AND "), arguments)
    }

    /// `getAll` and `getCount`.
    static func list(_ session: BackendSession, _ filters: ListFilters) throws -> Answer<OpenAPI.RecipientList> {
        let (clause, arguments) = whereClause(filters)
        var orderBy = "r.name ASC"
        if let sortBy = filters.sortBy {
            if prototypeKeys.contains(sortBy) { throw UnbindableSortColumn() }
            if let column = sortColumns[sortBy] {
                // lint:allow string-literal-compare the sort parameter's own word
                let direction = filters.sortDir == "desc" ? "DESC NULLS FIRST" : "ASC NULLS LAST"
                orderBy = "\(column) \(direction), r.name ASC"
            }
        }
        let rows = try session.rows(
            "\(enriched)\n      \(clause)\n      ORDER BY \(orderBy) LIMIT ? OFFSET ?",
            arguments + [filters.limit.sqlValue, filters.offset.sqlValue]
        ).map(RecipientRow.init)
        guard
            let count = try session.row(
                """
                SELECT count(*) AS count FROM recipients r
                      LEFT JOIN categories c ON r.default_category_id = c.id
                      \(clause)
                """, arguments)
        else { throw SQLRowDecodingError(column: "count", problem: "no recipient count row") }
        let total = Int(try count.int64("count"))
        return Answer(
            value: OpenAPI.RecipientList(
                total: total, limit: try filters.limit.screenValue(), offset: try filters.offset.screenValue(),
                items: rows.map(\.screenValue), links: []),
            data: .object([
                "items": .array(rows.map { .object(withLinks($0.json)) }), "total": .int(total),
                "limit": filters.limit.json, "offset": filters.offset.json, "links": .array([]),
            ]))
    }

    /// Every active recipient by name, read a page at a time: the native pickers search them
    /// locally, so a fixed first page hid later payees (Astra report 11 #19, #20).
    static func allActive(_ session: BackendSession) throws -> [OpenAPI.Recipient] {
        var items: [OpenAPI.Recipient] = []
        while true {
            let filters = ListFilters(
                limit: IntegralDouble(value: 1000), offset: IntegralDouble(value: Double(items.count)),
                name: nil, search: nil, sortBy: nil, sortDir: nil, defaultCategoryId: nil,
                active: true, uncategorized: false)
            let page = try list(session, filters).value
            items += page.items
            if page.items.isEmpty || items.count >= page.total { break }
        }
        return items
    }

    static func getById(_ session: BackendSession, _ id: RecipientID) throws -> RecipientRow? {
        try session.row("\(enriched)\n      WHERE r.id = ?", [id.sqlValue]).map(RecipientRow.init)
    }

    // MARK: - Writes

    static let systemName = "SYSTEM"

    /// The reserved payee name answers 400 with the reason, as `docs/api/recipients.md`
    /// documents, not a masked 500 (Astra report 1, finding 55).
    static func assertNotSystem(_ name: String) throws {
        if RecipientText.normalizeForMatching(name) == RecipientText.normalizeForMatching(systemName) {
            throw BackendHTTPError.validation("\(systemName) is reserved for server-generated transactions")
        }
    }

    /// A name with nothing to match on, such as a space or a full stop, is no name. Swift only.
    static func assertNamed(_ name: String) throws {
        if RecipientText.normalizeForMatching(name).isEmpty { throw BackendHTTPError.validation("Payee name is required") }
    }

    /// The typed create input (ADR-276): `createOrGet`'s body without the wire parse. The
    /// absent/null/value triples stay: `.some(nil)` is the wire's explicit `null`, `nil` an
    /// absent key.
    struct CreateInput: Equatable, Sendable {
        var name: String
        var defaultCategoryId: CategoryID??
        var notes: String??

        init(name: String, defaultCategoryId: CategoryID?? = nil, notes: String?? = nil) {
            self.name = name
            self.defaultCategoryId = defaultCategoryId
            self.notes = notes
        }
    }

    /// The wire-parsed object as the typed input.
    static func createInput(_ body: WireObject) -> CreateInput {
        func category(_ value: WireValue?) -> CategoryID?? {
            guard let value, value != .null, case .number(let number) = value, let raw = Int(exactly: number) else {
                return value == nil ? nil : .some(nil)
            }
            return .some(CategoryID(rawValue: raw))
        }
        func notes(_ value: WireValue?) -> String?? {
            guard let value else { return nil }
            return value == .null ? .some(nil) : .some(value.stringValue)
        }
        return CreateInput(
            name: body["name"]?.stringValue ?? "",
            defaultCategoryId: category(body["default_category_id"]),
            notes: notes(body["notes"]))
    }

    /// The wire-parsed object, as the routes read it (the parity path).
    static func create(_ session: BackendSession, _ body: WireObject) throws -> Answer<OpenAPIOperations.CreateRecipient.Response> {
        try create(session, createInput(body))
    }

    /// `createOrGet`, then the default category and notes; 201 when created. One transaction,
    /// so a refused category leaves no payee behind (finding 14); an existing payee only has
    /// an empty category or note filled, never overwritten (finding 53).
    static func create(_ session: BackendSession, _ input: CreateInput) throws
        -> Answer<OpenAPIOperations.CreateRecipient.Response>
    {
        let name = input.name
        let upperName = TextWhitespace.trim(name.uppercased())
        let normalized = RecipientText.normalizeForMatching(name)
        try assertNotSystem(name)
        let category = input.defaultCategoryId
        let notes = input.notes
        if let category, let category {
            guard try session.row("SELECT id FROM categories WHERE id = ?", [category.sqlValue]) != nil else {
                throw BackendHTTPError.validation("Default category not found")
            }
        }
        return try session.transaction { () throws -> Answer<OpenAPIOperations.CreateRecipient.Response> in
            let (recipientId, created) = try createOrGetId(session, upperName: upperName, normalized: normalized)
            // Only nil if the row vanished between the upsert and the read.
            guard let recipient = try getById(session, recipientId) else {
                throw BackendHTTPError.notFound("Recipient not found")
            }
            var final = recipient
            var changes: [(String, SQLValue)] = []
            if created {
                if (category.map { $0 != nil } ?? false) || (notes.map { $0 != nil } ?? false) {
                    if let category { changes.append(("default_category_id", category.map { $0.sqlValue } ?? .null)) }
                    if let notes { changes.append(("notes", notes.map(SQLValue.text) ?? .null)) }
                }
            } else {
                if let category, let category, recipient.defaultCategoryId == nil {
                    changes.append(("default_category_id", category.sqlValue))
                }
                if let notes, let notes, TextWhitespace.trim(recipient.notes ?? "").isEmpty {
                    changes.append(("notes", .text(notes)))
                }
            }
            if !changes.isEmpty { final = try update(session, recipient.id, changes) ?? recipient }
            let shown = final.screenValue
            let wire = final.json
            return Answer(
                status: created ? 201 : 200,
                value: .init(
                    id: shown.id, name: shown.name, primaryBankAccount: shown.primaryBankAccount,
                    defaultCategoryId: shown.defaultCategoryId, defaultCategoryName: shown.defaultCategoryName,
                    primaryRecipientId: shown.primaryRecipientId, primaryRecipientName: shown.primaryRecipientName,
                    aliasCount: shown.aliasCount, notes: shown.notes, isActive: shown.isActive, createdAt: shown.createdAt,
                    updatedAt: shown.updatedAt, links: [], created: created),
                data: .object(withLinks(wire).merging(["created": .bool(created)]) { $1 }))
        }
    }

    /// The existing row's id without a write, else the insert's (or the concurrent winner's).
    static func createOrGetId(_ session: BackendSession, upperName: String, normalized: String) throws
        -> (RecipientID, Bool)
    {
        if let existing = try session.row("SELECT id FROM recipients WHERE normalized_name = ?", [.text(normalized)]) {
            return (RecipientID(rawValue: try existing.integerId("id")), false)
        }
        return try session.transaction { () throws -> (RecipientID, Bool) in
            if let inserted = try session.row(
                """
                INSERT INTO recipients (name, normalized_name, is_active) VALUES (?, ?, 1)
                ON CONFLICT (normalized_name) DO NOTHING RETURNING id
                """, [.text(upperName), .text(normalized)])
            {
                return (RecipientID(rawValue: try inserted.integerId("id")), true)
            }
            guard let winner = try session.row("SELECT id FROM recipients WHERE normalized_name = ?", [.text(normalized)])
            else { throw SQLRowDecodingError(column: "id", problem: "recipient upsert found no row") }
            return (RecipientID(rawValue: try winner.integerId("id")), false)
        }
    }

    static func sqlValue(_ value: WireValue) -> SQLValue {
        switch value {
        case .null: return .null
        case .bool(let flag): return .integer(flag ? 1 : 0)
        case .number(let number): return Int64(exactly: number).map(SQLValue.integer) ?? .real(number)
        case .string(let text): return .text(text)
        case .array, .object: return .text(value.jsonText)
        }
    }

    /// `DELETE /:id`: no row deleted is a 404 (the typed core behind the route, ADR-275). A payee
    /// that something else uses stays, with a 409 that says why. The schema refuses this for
    /// transactions, planned payments and bank accounts, but would delete the payee's shared
    /// expenses, and with them what is still owed and paid.
    static func remove(_ session: BackendSession, _ id: RecipientID) throws -> HandlerResult {
        let removed = try session.transaction { () throws -> SQLRow? in
            if try session.row("SELECT 1 AS found FROM transaction_splits WHERE recipient_id = ? LIMIT 1", [id.sqlValue])
                != nil
            {
                throw BackendHTTPError.conflict(
                    "This payee has shared expenses, so it cannot be deleted. "
                        + "Merge it into another payee, or delete its splits first.")
            }
            do {
                return try session.row("DELETE FROM recipients WHERE id = ? RETURNING id", [id.sqlValue])
            } catch let error where CategoriesArea.isCode(error, "23503", "23001") {
                throw BackendHTTPError.conflict(
                    "This payee is still used by transactions, planned payments or bank accounts, "
                        + "so it cannot be deleted. Reassign those or merge the payee first.")
            }
        }
        guard removed != nil else { throw BackendHTTPError.notFound("Recipient not found") }
        return HandlerResult.noContent
    }

    /// `POST /:id/unmerge` (the typed core behind the route, ADR-275).
    static func unmerge(_ session: BackendSession, _ id: RecipientID) throws -> HandlerResult {
        guard
            try session.row(
                "UPDATE recipients SET primary_recipient_id = NULL, updated_at = now() WHERE id = ? RETURNING id",
                [id.sqlValue]) != nil
        else { throw BackendHTTPError.notFound("Recipient not found") }
        return HandlerResult(data: .object(withLinks(try getById(session, id)?.json ?? [:])))
    }

    /// `recipientRepository.update`'s change list from the screen patch (ADR-276): an
    /// explicit `null` default category clears it, an absent field leaves the column
    /// unchanged, a name also rewrites `normalized_name`.
    static func changes(_ patch: PayeePatch) throws -> [(String, SQLValue)] {
        var changes: [(String, SQLValue)] = []
        if let name = patch.name {
            try assertNamed(name)
            try assertNotSystem(name)
            changes.append(("name", .text(TextWhitespace.trim(name.uppercased()))))
            changes.append(("normalized_name", .text(RecipientText.normalizeForMatching(name))))
        }
        if let category = patch.defaultCategoryId {
            changes.append(("default_category_id", category.map { $0.sqlValue } ?? .null))
        }
        if let notes = patch.notes { changes.append(("notes", .text(notes))) }
        if let flag = patch.isActive { changes.append(("is_active", .integer(flag ? 1 : 0))) }
        return changes
    }

    /// The update body as `recipientRepository.update` reads it: null name and is_active leave
    /// the column unchanged, a name also rewrites `normalized_name`.
    static func changes(_ body: WireObject) throws -> [(String, SQLValue)] {
        var changes: [(String, SQLValue)] = []
        if case .string(let name)? = body["name"] {
            try assertNamed(name)
            try assertNotSystem(name)
            changes.append(("name", .text(TextWhitespace.trim(name.uppercased()))))
            changes.append(("normalized_name", .text(RecipientText.normalizeForMatching(name))))
        }
        if let category = body["default_category_id"] { changes.append(("default_category_id", sqlValue(category))) }
        if let notes = body["notes"] { changes.append(("notes", sqlValue(notes))) }
        if case .bool(let flag)? = body["is_active"] { changes.append(("is_active", .integer(flag ? 1 : 0))) }
        return changes
    }

    static let nameColumns: Set<String> = ["name", "normalized_name"]

    /// `recipientRepository.update`: the enriched row, or nil when absent. Swift only: a name
    /// another payee has is a 409 that says so, and a new name leaves the old one behind as an alias.
    static func update(_ session: BackendSession, _ id: RecipientID, _ changes: [(String, SQLValue)]) throws
        -> RecipientRow?
    {
        if changes.isEmpty { return try getById(session, id) }
        return try session.transaction { () throws -> RecipientRow? in
            guard let stored = try session.row("SELECT name, normalized_name FROM recipients WHERE id = ?", [id.sqlValue])
            else { return nil }
            let old = (name: try stored.text("name"), form: try stored.text("normalized_name"))
            // The inline edit always sends the name. One that did not change is left alone: another
            // payee can hold the form it has today (`RecipientText.renormalizeOnce`).
            let values = Dictionary(uniqueKeysWithValues: changes)
            let isRenamed = values["name"].map { $0 != .text(old.name) } ?? false
            let written = isRenamed ? changes : changes.filter { !nameColumns.contains($0.0) }
            let alias = isRenamed ? try freeAlias(session, of: id, form: values["normalized_name"] ?? .null) : nil
            do {
                try session.write(
                    "UPDATE recipients SET \(written.map { "\($0.0) = ?, " }.joined())updated_at = now() WHERE id = ?",
                    written.map(\.1) + [id.sqlValue])
            } catch let error where CategoriesArea.isCode(error, "23505") {
                throw BackendHTTPError.conflict("Another payee already has this name. Merge the two instead.")
            }
            if isRenamed { try keepOldName(session, old, of: id, alias: alias) }
            return try getById(session, id)
        }
    }

    /// The payee's own alias that holds `form`, with its form given up for the payee: a payee can
    /// take the name of one of its aliases, such as the one it had before.
    private static func freeAlias(_ session: BackendSession, of id: RecipientID, form: SQLValue) throws -> RecipientID? {
        // Stored forms are upper case, so this one is free.
        try session.row(
            "UPDATE recipients SET normalized_name = 'renamed ' || id WHERE normalized_name = ? AND primary_recipient_id = ? RETURNING id",
            [form, id.sqlValue]
        ).map { RecipientID(rawValue: try $0.integerId("id")) }
    }

    /// The bank goes on using the text it always used. So the old name of a payee an import knows
    /// stays as an alias of it, as after a merge, and the next import finds the payee again
    /// instead of making a new one. `alias` is the row whose name the payee took, which gets the
    /// old name.
    private static func keepOldName(
        _ session: BackendSession, _ old: (name: String, form: String), of id: RecipientID, alias: RecipientID?
    ) throws {
        if let alias {
            try session.write(
                """
                UPDATE recipients SET name = ?, normalized_name = ?, default_category_id = NULL, updated_at = now()
                 WHERE id = ?
                """, [.text(old.name), .text(old.form), alias.sqlValue])
            return
        }
        let form = RecipientText.normalizeForMatching(old.name)
        if form.isEmpty { return }
        try session.write(
            """
            INSERT INTO recipients (name, normalized_name, primary_recipient_id, is_active)
            SELECT ?2, ?3, COALESCE(primary_recipient_id, id), is_active FROM recipients
             WHERE id = ?1
               AND (primary_recipient_id IS NOT NULL
                    OR EXISTS (SELECT 1 FROM transactions WHERE recipient_id = ?1 AND import_batch_id IS NOT NULL)
                    OR EXISTS (SELECT 1 FROM import_staging_rows WHERE resolved_recipient_id = ?1))
            ON CONFLICT (normalized_name) DO NOTHING
            """, [id.sqlValue, .text(old.name), .text(form)])
    }

    // MARK: - POST /api/recipients/{id}/merge

    struct Reassigned {
        var transactions = 0
        var splits = 0
        var planned = 0
        var bankAccounts = 0

        var json: JSONValue {
            .object([
                "transactions": .int(transactions), "splits": .int(splits), "planned": .int(planned),
                "bankAccounts": .int(bankAccounts),
            ])
        }
    }

    /// `JSON.stringify(ids)` for `json_each`.
    static func jsonIds(_ ids: [RecipientID]) -> SQLValue {
        .text("[" + ids.map { String($0.rawValue) }.joined(separator: ",") + "]")
    }

    /// The number of rows one statement with `RETURNING id` wrote.
    static func count(_ session: BackendSession, _ sql: String, _ arguments: [SQLValue]) throws -> Int {
        try session.rows(sql, arguments).count
    }

    /// `mergeRecipients`: one transaction repoints every reference of the aliases to the
    /// primary and marks them as its aliases.
    static func mergeAtomic(_ session: BackendSession, _ primary: RecipientID, _ aliasIds: [RecipientID]) throws
        -> ([RecipientID], Reassigned)
    {
        let ids = aliasIds.filter { $0 != primary }
        if ids.isEmpty { return ([], Reassigned()) }
        return try session.transaction { () throws -> ([RecipientID], Reassigned) in
            let lockIds = Array(Set([primary] + ids)).sorted()
            let participants = try session.rows(
                """
                SELECT id, primary_recipient_id FROM recipients
                 WHERE id IN (SELECT value FROM json_each(?)) ORDER BY id
                """, [jsonIds(lockIds)])
            guard let row = try participants.first(where: { try $0.integerId("id") == primary.rawValue }) else {
                throw BackendHTTPError.notFound("Primary recipient not found")
            }
            if try row.optionalInt64("primary_recipient_id") != nil {
                throw BackendHTTPError.conflict("Primary recipient is now an alias. Use its primary instead.")
            }
            let aliases = jsonIds(ids)
            try keepCategories(session, primary, aliases: aliases)
            var reassigned = Reassigned()
            reassigned.transactions = try count(
                session,
                """
                UPDATE transactions SET recipient_id = ?, updated_at = now()
                 WHERE recipient_id IN (SELECT value FROM json_each(?)) RETURNING id
                """, [primary.sqlValue, aliases])
            reassigned.splits = try count(
                session,
                """
                UPDATE transaction_splits SET recipient_id = ?, updated_at = now()
                 WHERE recipient_id IN (SELECT value FROM json_each(?)) RETURNING id
                """, [primary.sqlValue, aliases])
            if try session.row(
                "SELECT 1 AS present FROM pragma_table_info('planned_transactions') WHERE name = 'recipient_id' LIMIT 1")
                != nil
            {
                reassigned.planned = try count(
                    session,
                    """
                    UPDATE planned_transactions SET recipient_id = ?, updated_at = now()
                     WHERE recipient_id IN (SELECT value FROM json_each(?)) RETURNING id
                    """, [primary.sqlValue, aliases])
            }
            _ = try session.rows(
                """
                DELETE FROM recipient_bank_accounts
                 WHERE recipient_id IN (SELECT value FROM json_each(?))
                   AND EXISTS (SELECT keep.id FROM recipient_bank_accounts AS keep
                                WHERE keep.recipient_id = ?
                                  AND keep.account_number = recipient_bank_accounts.account_number)
                """, [aliases, primary.sqlValue])
            // A payee has at most one primary account (uq_recipient_primary_account): the moved
            // accounts arrive as secondary, and the first alias primary takes over only when
            // the primary payee has none (Astra report 1, finding 13).
            let aliasPrimary = try session.row(
                """
                SELECT id FROM recipient_bank_accounts
                 WHERE recipient_id IN (SELECT value FROM json_each(?)) AND is_primary ORDER BY id LIMIT 1
                """, [aliases])
            reassigned.bankAccounts = try count(
                session,
                """
                UPDATE recipient_bank_accounts SET recipient_id = ?, is_primary = 0, updated_at = now()
                 WHERE recipient_id IN (SELECT value FROM json_each(?)) RETURNING id
                """, [primary.sqlValue, aliases])
            if let aliasPrimary {
                _ = try session.rows(
                    """
                    UPDATE recipient_bank_accounts SET is_primary = 1, updated_at = now()
                     WHERE id = ? AND NOT EXISTS (SELECT 1 FROM recipient_bank_accounts
                                                   WHERE recipient_id = ? AND is_primary)
                    """, [.integer(try aliasPrimary.int64("id")), primary.sqlValue])
            }
            let merged = try session.rows(
                """
                UPDATE recipients SET primary_recipient_id = ?, updated_at = now()
                 WHERE id IN (SELECT value FROM json_each(?)) AND id <> ? RETURNING id
                """, [primary.sqlValue, aliases, primary.sqlValue]
            ).map { RecipientID(rawValue: try $0.integerId("id")) }
            _ = try session.rows(
                """
                UPDATE recipients SET primary_recipient_id = ?, updated_at = now()
                 WHERE primary_recipient_id IN (SELECT value FROM json_each(?)) AND id <> ?
                """, [primary.sqlValue, aliases, primary.sqlValue])
            return (merged, reassigned)
        }
    }

    /// A row without a category of its own has its payee's default. So before the rows of the
    /// aliases move, a primary without a default takes the first one of the aliases, unless rows of
    /// its own would get that category too, and the rows whose default is another category get that
    /// category themselves: a merge changes no category. Swift only.
    static func keepCategories(_ session: BackendSession, _ primary: RecipientID, aliases: SQLValue) throws {
        // The payees whose rows follow the default of the primary.
        let kept = """
            SELECT id FROM recipients WHERE id = ?1 OR (primary_recipient_id = ?1 AND default_category_id IS NULL)
            """
        try session.write(
            """
            UPDATE recipients SET default_category_id = first.category_id, updated_at = now()
              FROM (SELECT default_category_id AS category_id FROM recipients
                     WHERE id IN (SELECT value FROM json_each(?2)) AND default_category_id IS NOT NULL
                     ORDER BY id LIMIT 1) AS first
             WHERE id = ?1 AND default_category_id IS NULL
               AND NOT EXISTS (SELECT 1 FROM transactions
                                WHERE category_id IS NULL AND category_is_none = 0 AND recipient_id IN (\(kept)))
               AND NOT EXISTS (SELECT 1 FROM planned_transactions
                                WHERE category_id IS NULL AND recipient_id IN (\(kept)))
            """, [primary.sqlValue, aliases])
        // A payee merged into one of the aliases keeps its rows, so only the default it had from
        // that alias is written.
        let previous = """
            SELECT COALESCE(r.default_category_id, pr.default_category_id)
              FROM recipients r LEFT JOIN recipients pr ON pr.id = r.primary_recipient_id
             WHERE r.id = recipient_id
               AND (r.id IN (SELECT value FROM json_each(?2))
                    OR (r.default_category_id IS NULL AND pr.id IN (SELECT value FROM json_each(?2))))
            """
        for (table, open) in [
            ("transactions", "category_id IS NULL AND category_is_none = 0"),
            ("planned_transactions", "category_id IS NULL"),
        ] {
            try session.write(
                """
                UPDATE \(table) SET category_id = (\(previous)), updated_at = now()
                 WHERE \(open)
                   AND recipient_id IN (SELECT id FROM recipients
                                         WHERE id IN (SELECT value FROM json_each(?2))
                                            OR primary_recipient_id IN (SELECT value FROM json_each(?2)))
                   AND COALESCE((\(previous)), -1)
                       NOT IN (-1, (SELECT COALESCE(default_category_id, -1) FROM recipients WHERE id = ?1))
                """, [primary.sqlValue, aliases])
        }
    }

    /// The merge route: the primary must exist and not be an alias; the answer carries the
    /// primary, the merged ids, the reassigned counts, its aliases and a pattern suggestion.
    static func merge(_ session: BackendSession, _ primaryId: RecipientID, _ aliasIds: [RecipientID]) throws
        -> Answer<PayeeMergeResult>
    {
        guard let primary = try getById(session, primaryId) else {
            throw BackendHTTPError.notFound("Primary recipient not found")
        }
        if primary.primaryRecipientId != nil {
            throw BackendHTTPError.validation(
                "Cannot merge into a recipient that is itself an alias. Use its primary instead.")
        }
        let (merged, reassigned) = try mergeAtomic(session, primaryId, aliasIds)
        guard let updated = try getById(session, primaryId) else {
            throw BackendHTTPError.notFound("Primary recipient not found")
        }
        let aliases = try session.rows(
            "SELECT id, name FROM recipients r WHERE r.primary_recipient_id = ? ORDER BY r.name", [primaryId.sqlValue])
        var aliasItems: [(id: Int, name: String)] = []
        var mergedNames: [String] = []
        let mergedSet = Set(merged)
        for alias in aliases {
            let id = try alias.integerId("id")
            let name = try alias.text("name")
            aliasItems.append((id, name))
            if mergedSet.contains(RecipientID(rawValue: id)) { mergedNames.append(name) }
        }
        var suggestion: PayeeMergeResult.Suggestion?
        var confidence = ""
        if let suggested = RecipientText.suggestPattern([updated.name] + mergedNames),
            let preview = try? RecipientPatterns.preview(
                session, pattern: suggested.pattern, kind: RecipientPatternKind.literalPrefix, caseSensitive: false)
        {
            suggestion = .init(
                pattern: suggested.pattern, kind: RecipientPatternKind.literalPrefix, matchCount: preview.matchCount)
            confidence = suggested.confidence
        }
        let (aliasRows, shown, shownConfidence) = (aliasItems, suggestion, confidence)
        return Answer(
            value: PayeeMergeResult(
                primary: .init(id: updated.id, name: updated.name), mergedIds: merged, suggestion: suggestion),
            data: .object([
                "primary": .object(withLinks(updated.json)), "merged_ids": .array(merged.map { .int($0.rawValue) }),
                "reassigned": reassigned.json, "aliases": .array(aliasRows.map { .object(["id": .int($0.id), "name": .string($0.name)]) }),
                "patternSuggestion": shown.map {
                    .object([
                        "pattern": .string($0.pattern), "kind": .string($0.kind), "matchCount": .int($0.matchCount),
                        "confidence": .string(shownConfidence),
                    ])
                } ?? .null,
            ]))
    }
}
