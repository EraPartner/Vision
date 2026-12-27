import Foundation
public import VisionNativeCore

extension APIClient: PickerDataService {
    public func recipients(search: String?, limit: Int) async throws -> [OpenAPI.Recipient] {
        try await send(OpenAPIOperations.GetRecipients(limit: limit, search: search, active: false)).items
    }

    public func recipient(id: RecipientID) async throws -> OpenAPI.Recipient {
        try await send(OpenAPIOperations.GetRecipient(id: id))
    }

    public func accounts() async throws -> [OpenAPI.Account] {
        try await send(OpenAPIOperations.GetAccounts(active: "true")).items
    }

    public func categories() async throws -> [OpenAPI.CategoryNode] {
        // The generated `GetCategoryTree` decodes `data` as the whole envelope (see
        // `CategoryTreeRequest`), so the tree is read through the hand-written request.
        try await send(CategoryTreeRequest()).items
    }

    public func tags() async throws -> [OpenAPI.Tag] {
        try await send(OpenAPIOperations.GetTags(active: "true")).items
    }

    public func createTag(slug: String, color: String?) async throws {
        _ = try await send(OpenAPIOperations.CreateTag(body: OpenAPI.TagCreate(slug: slug, color: color)))
    }
}
