import Foundation

/// The API calls of `/categories` (apps/frontend/src/lib/api/categories.ts), so tests can use
/// a fake.
public protocol CategoriesService: Sendable {
    /// `getCategoryTree()`: every node, active or not.
    func categoryTree() async throws -> [OpenAPI.CategoryNode]
    /// `createCategoryNode({ name, parentId, description })`.
    func createCategoryNode(_ body: CategoryNodeBody) async throws
    /// `updateCategoryNode(id, { name, parentId, description })` (the dialog's edit).
    func updateCategoryNode(id: CategoryID, body: CategoryNodeBody) async throws
    /// `updateCategoryNode(id, { is_active })` (Mark inactive / Mark active and their Undo).
    func setCategoryActive(id: CategoryID, isActive: Bool) async throws
    /// `deleteCategoryNode(id)`.
    func deleteCategoryNode(id: CategoryID) async throws
    /// `mergeCategoryNode(sourceId, targetId)`.
    func mergeCategoryNode(sourceId: CategoryID, targetId: CategoryID) async throws
}

/// The body `CategoryNodeDialog` sends on create and edit: `{ name, parentId, description }`
/// with `parentId: null` for a root and `description: null` for an empty description, which
/// the generated bodies (they drop a `nil`) cannot express. On an edit, `parentId: null`
/// moves the node to the root.
public struct CategoryNodeBody: Equatable, Sendable, Encodable {
    public let name: String
    public let parentId: CategoryID?
    public let description: String?

    public init(name: String, parentId: CategoryID?, description: String?) {
        self.name = name
        self.parentId = parentId
        self.description = description
    }

    enum CodingKeys: String, CodingKey {
        case name
        case parentId
        case description
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        if let parentId {
            try container.encode(parentId, forKey: .parentId)
        } else {
            try container.encodeNil(forKey: .parentId)
        }
        if let description {
            try container.encode(description, forKey: .description)
        } else {
            try container.encodeNil(forKey: .description)
        }
    }
}

// MARK: - Hand-written requests
