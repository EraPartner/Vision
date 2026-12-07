public import VisionNativeCore

/// The native categories service of ADR-275: the screens' `CategoriesService` served from the
/// in-process `CategoriesArea` — the tree, the node create/update/status/delete/merge — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The mutations
/// schedule the same materialized-view refill the routes do.
///
/// The screen bodies become the typed request inputs directly (ADR-276): the trim and length
/// rules the wire schema enforced are checked here as typed values, not parsed back out of
/// JSON through the zod codec (which stays on the parity envelope only).
public struct BackendCategoriesService: CategoriesService, Sendable {
    private let database: BackendDatabase
    private let views: MaterializedViewRefresher

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, views: dependencies.views)
    }

    init(database: BackendDatabase, views: MaterializedViewRefresher) {
        self.database = database
        self.views = views
    }

    public func categoryTree() async throws -> [OpenAPI.CategoryNode] {
        try await call { session in
            try CategoriesArea.tree(session).data.decode(CategoryTreeRequest.Response.self).items
        }
    }

    public func createCategoryNode(_ body: CategoryNodeBody) async throws {
        let input = try Self.nodeCreate(body)
        try await call { session in
            _ = try CategoriesArea.createNode(session, input)
        }
        views.schedule()
    }

    public func updateCategoryNode(id: CategoryID, body: CategoryNodeBody) async throws {
        let input = try Self.nodeUpdate(body)
        try await call { session in
            _ = try CategoriesArea.updateNode(session, id: id, segment: String(id.rawValue), input)
        }
        views.schedule()
    }

    public func setCategoryActive(id: CategoryID, isActive: Bool) async throws {
        let input = OpenAPI.CategoryNodeUpdate(isActive: isActive)
        try await call { session in
            _ = try CategoriesArea.updateNode(session, id: id, segment: String(id.rawValue), input)
        }
        views.schedule()
    }

    public func deleteCategoryNode(id: CategoryID) async throws {
        try await call { session in
            _ = try CategoriesArea.deleteNode(session, id: id, segment: String(id.rawValue))
        }
        views.schedule()
    }

    public func mergeCategoryNode(sourceId: CategoryID, targetId: CategoryID) async throws {
        if sourceId == targetId { throw DomainError.validation("Source and target must differ") }
        try await call { session in
            _ = try CategoriesArea.mergeNodes(session, source: sourceId, target: targetId)
        }
        views.schedule()
    }

    // MARK: - The seam's helpers

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }

    /// The name rule the wire schema enforced (`z.string().trim().min(1).max(100)`): trimmed,
    /// 1 to 100 UTF-16 units.
    static func validatedName(_ name: String) throws -> String {
        let trimmed = JavaScriptWhitespace.trim(name)
        guard (1...100).contains(trimmed.utf16.count) else {
            throw DomainError.validation("Category name must contain 1 to 100 characters")
        }
        return trimmed
    }

    /// The description rule the wire schema enforced: at most 500 UTF-16 units.
    static func validatedDescription(_ text: String?) throws -> String? {
        guard let text else { return nil }
        guard text.utf16.count <= 500 else {
            throw DomainError.validation("Category description must be at most 500 characters")
        }
        return text
    }

    /// The screens' node body as the typed create input.
    static func nodeCreate(_ body: CategoryNodeBody) throws -> OpenAPI.CategoryNodeCreate {
        OpenAPI.CategoryNodeCreate(
            name: try Self.validatedName(body.name),
            parentId: body.parentId,
            description: try Self.validatedDescription(body.description))
    }

    /// The screens' node body as the typed update input: an explicit `null` parent or
    /// description is a clear (a root move, an empty description), as the body encodes.
    static func nodeUpdate(_ body: CategoryNodeBody) throws -> OpenAPI.CategoryNodeUpdate {
        OpenAPI.CategoryNodeUpdate(
            name: try Self.validatedName(body.name),
            parentId: .init(clearingIfNil: body.parentId),
            description: .init(clearingIfNil: try Self.validatedDescription(body.description)))
    }
}
