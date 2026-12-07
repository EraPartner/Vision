import Foundation
public import VisionNativeCore

/// The native recipients service of ADR-275: the screens' `RecipientsService` served from the
/// in-process `RecipientsArea` and its match patterns — the payee page and mutations, the
/// merge/unmerge, and the match-rule CRUD and preview — Swift values in and out, `DomainError`
/// failures, no envelope, no path, no status. The mutations schedule the same
/// materialized-view refill the routes do.
public struct BackendRecipientsService: RecipientsService, Sendable {
    private let database: BackendDatabase
    private let views: MaterializedViewRefresher

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, views: dependencies.views)
    }

    init(database: BackendDatabase, views: MaterializedViewRefresher) {
        self.database = database
        self.views = views
    }

    public func payeePage(_ query: PayeePageQuery, offset: Int, limit: Int) async throws -> PayeePage {
        let filters = RecipientsArea.ListFilters(
            limit: JavaScriptInteger(value: Double(limit)), offset: JavaScriptInteger(value: Double(offset)),
            name: nil, search: query.search, sortBy: query.sortBy, sortDir: query.sortDir,
            defaultCategoryId: nil, active: query.active, uncategorized: query.uncategorized ?? false)
        return try await call { session in
            let page = try RecipientsArea.list(session, filters).data
                .decode(OpenAPIOperations.GetRecipients.Response.self)
            return PayeePage(items: page.items, total: page.total)
        }
    }

    public func createPayee(name: String, notes: String?) async throws -> Bool {
        let body = try NativeRequest.body(OpenAPI.RecipientCreate(name: name, notes: notes))
        return try await call { session in
            try RecipientsArea.create(session, try RecipientsArea.parse(RecipientsArea.createSchema, try Self.parsed(body))).data
                .decode(OpenAPIOperations.CreateRecipient.Response.self).created
        }
    }

    public func updatePayee(id: RecipientID, patch: PayeePatch) async throws {
        let body = try NativeRequest.body(patch)
        try await call { session in
            guard
                try RecipientsArea.update(
                    session, id,
                    try RecipientsArea.changes(
                        try RecipientsArea.parse(RecipientsArea.updateSchema, try Self.parsed(body))))
                    != nil
            else { throw BackendHTTPError.notFound("Recipient not found") }
        }
        views.schedule()
    }

    public func deletePayee(id: RecipientID) async throws {
        try await call { session in
            _ = try RecipientsArea.remove(session, id)
        }
        views.schedule()
    }

    public func mergePayees(primaryId: RecipientID, aliasIds: [RecipientID]) async throws -> PayeeMergeResult {
        let body = try NativeRequest.body(["alias_ids": aliasIds.map(\.rawValue)])
        let result = try await call { session -> PayeeMergeResult in
            let parsed = try RecipientsArea.parse(RecipientsArea.mergeSchema, try Self.parsed(body))
            var aliases: [RecipientID] = []
            if case .array(let items)? = parsed["alias_ids"] {
                for value in items {
                    guard case .number(let number) = value, let raw = Int(exactly: number) else { continue }
                    aliases.append(RecipientID(rawValue: raw))
                }
            }
            return try RecipientsArea.merge(session, primaryId, aliases).data.decode(PayeeMergeResult.self)
        }
        views.schedule()
        return result
    }

    public func unmergePayee(id: RecipientID) async throws {
        try await call { session in
            _ = try RecipientsArea.unmerge(session, id)
        }
        views.schedule()
    }

    public func matchRules(recipientId: RecipientID) async throws -> [OpenAPI.RecipientPattern] {
        try await call { session in
            try RecipientPatterns.list(session, recipientId).data
                .decode(OpenAPIOperations.GetRecipientPatterns.Response.self).items
        }
    }

    public func createMatchRule(recipientId: RecipientID, body: MatchRuleBody) async throws {
        let data = try NativeRequest.body(body)
        try await call { session in
            _ = try RecipientPatterns.create(
                session, recipientId,
                try RecipientsArea.parse(RecipientPatterns.createSchema, try Self.parsed(data)))
        }
    }

    public func updateMatchRule(
        recipientId: RecipientID, patternId: RecipientPatternID, patch: MatchRulePatch
    ) async throws {
        let data = try NativeRequest.body(patch)
        try await call { session in
            _ = try RecipientPatterns.update(
                session, patternId, try RecipientsArea.parse(RecipientPatterns.updateSchema, try Self.parsed(data)))
        }
    }

    public func deleteMatchRule(recipientId: RecipientID, patternId: RecipientPatternID) async throws {
        try await call { session in
            _ = try RecipientPatterns.remove(session, patternId)
        }
    }

    public func previewMatchRule(
        recipientId: RecipientID, pattern: String, kind: MatchRuleKind, caseSensitive: Bool
    ) async throws -> Int {
        let body = try NativeRequest.body(
            OpenAPIOperations.PreviewRecipientPattern.Body(
                pattern: pattern, patternKind: .init(rawValue: kind.rawValue), caseSensitive: caseSensitive))
        return try await call { session in
            let parsed = try RecipientsArea.parse(
                RecipientPatterns.previewSchema, try Self.parsed(body))
            let preview = try RecipientPatterns.preview(
                session, pattern: parsed["pattern"]?.stringValue ?? "",
                kind: parsed["pattern_kind"]?.stringValue ?? RecipientPatternKind.literalPrefix,
                caseSensitive: parsed["case_sensitive"] == .bool(true))
            return try preview.json.decode(OpenAPIOperations.PreviewRecipientPattern.Response.self).matchCount
        }
    }

    // MARK: - The seam's helpers

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }

    static func parsed(_ body: Data) throws -> JSValue? {
        try RequestBody.parseJavaScript(body)
    }
}
