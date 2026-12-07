public import VisionNativeCore

/// The native recipients service of ADR-275: the screens' `RecipientsService` served from the
/// in-process `RecipientsArea` and its match patterns — the payee page and mutations, the
/// merge/unmerge, and the match-rule CRUD and preview — Swift values in and out, `DomainError`
/// failures, no envelope, no path, no status. The mutations schedule the same
/// materialized-view refill the routes do.
///
/// The screen bodies become the areas' typed inputs directly (ADR-276): the wire schemas' rules
/// are checked as typed values here; the zod codecs stay on the parity envelope only.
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
        guard !name.isEmpty else { throw DomainError.validation("Missing required field") }
        let input = RecipientsArea.CreateInput(name: name, notes: notes.map { .some($0) })
        return try await call { session in
            try RecipientsArea.create(session, input).data
                .decode(OpenAPIOperations.CreateRecipient.Response.self).created
        }
    }

    public func updatePayee(id: RecipientID, patch: PayeePatch) async throws {
        try await call { session in
            guard try RecipientsArea.update(session, id, try RecipientsArea.changes(patch)) != nil else {
                throw BackendHTTPError.notFound("Recipient not found")
            }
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
        guard !aliasIds.isEmpty else {
            throw DomainError.validation("Missing required field: alias_ids (array of recipient IDs)")
        }
        let result = try await call { session in
            try RecipientsArea.merge(session, primaryId, aliasIds).data.decode(PayeeMergeResult.self)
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
        let input = RecipientPatterns.CreateInput(
            pattern: body.pattern, kind: body.kind, caseSensitive: body.caseSensitive,
            priority: body.priority, notes: body.notes)
        try await call { session in
            _ = try RecipientPatterns.create(session, recipientId, input)
        }
    }

    public func updateMatchRule(
        recipientId: RecipientID, patternId: RecipientPatternID, patch: MatchRulePatch
    ) async throws {
        let input = RecipientPatterns.UpdateInput(
            pattern: patch.pattern, kind: patch.kind, caseSensitive: patch.caseSensitive,
            priority: patch.priority, notes: patch.notes, isActive: patch.isActive)
        try await call { session in
            _ = try RecipientPatterns.update(session, patternId, input)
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
        try await call { session in
            let preview = try RecipientPatterns.preview(
                session, pattern: pattern, kind: kind.rawValue, caseSensitive: caseSensitive)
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
}
