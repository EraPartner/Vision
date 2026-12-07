public import Foundation
public import VisionNativeCore

/// The native tags service of ADR-275: the screens' `TagsService` served straight from the
/// in-process `TagsArea` — Swift values in and out, `DomainError` failures, no envelope, no
/// path, no status. The generated client keeps serving the same area for the parity replay.
public struct NativeTagsService: TagsService, Sendable {
    private let database: BackendDatabase

    public init(database: BackendDatabase) {
        self.database = database
    }

    /// The active tags, in the picker's order.
    public func tags() async throws -> [OpenAPI.Tag] {
        try await database.run { session in
            try TagsArea.activeTags(session).map(Self.tag)
        }
    }

    /// `createTag({ slug, color })`: the create-or-reactivate of the route, typed.
    public func createTag(slug: String, color: String?) async throws {
        _ = try await database.run { session in
            try TagsArea.createTag(session, slug: slug, color: color)
        }
    }

    /// A stored row as the screens hold the tag (the generated model's fields, without the
    /// JSON detour).
    static func tag(_ row: TagRow) -> OpenAPI.Tag {
        OpenAPI.Tag(
            id: row.id, slug: row.slug, color: row.color, isActive: row.isActive,
            createdAt: row.createdAt, updatedAt: row.updatedAt)
    }
}
