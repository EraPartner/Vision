public import Foundation
public import VisionNativeCore

/// The native categories service of ADR-275: the screens' `CategoriesService` served from the
/// in-process `CategoriesArea` — the tree, the node create/update/status/delete/merge — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The mutations
/// schedule the same materialized-view refill the routes do.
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
        let input = try Self.nodeUpdate(try NativeRequest.body(body))
        try await call { session in
            _ = try CategoriesArea.updateNode(session, id: id, segment: String(id.rawValue), input)
        }
        views.schedule()
    }

    public func setCategoryActive(id: CategoryID, isActive: Bool) async throws {
        let parsed = try CategoriesArea.parse(
            CategoriesArea.nodeUpdateSchema,
            try RequestBody.parseJavaScript(try NativeRequest.body(["is_active": isActive])))
        let input = try CategoriesArea.nodeUpdateBody(parsed)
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

    static func nodeCreate(_ body: CategoryNodeBody) throws -> OpenAPI.CategoryNodeCreate {
        let parsed = try CategoriesArea.parse(
            CategoriesArea.nodeCreateSchema, try RequestBody.parseJavaScript(try NativeRequest.body(body)))
        return try CategoriesArea.nodeCreateBody(parsed)
    }

    static func nodeUpdate(_ data: Data) throws -> OpenAPI.CategoryNodeUpdate {
        let parsed = try CategoriesArea.parse(
            CategoriesArea.nodeUpdateSchema, try RequestBody.parseJavaScript(data))
        return try CategoriesArea.nodeUpdateBody(parsed)
    }
}
