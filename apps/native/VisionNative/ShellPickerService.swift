import VisionBackend
import VisionNativeCore

/// The app's `PickerDataService` (ADR-275 phase 1): the tag methods go to the in-process
/// backend area directly (`NativeTagsService`); the recipients, accounts and categories lists
/// still go through the generated client until their areas move onto native services. Each
/// area that lands drops one forwarding method, until the bridge is the native
/// implementation whole.
struct ShellPickerService: PickerDataService, Sendable {
    private let client: APIClient
    private let tags: NativeTagsService

    init(client: APIClient, tags: NativeTagsService) {
        self.client = client
        self.tags = tags
    }

    func recipients(search: String?, limit: Int) async throws -> [OpenAPI.Recipient] {
        try await client.recipients(search: search, limit: limit)
    }

    func recipient(id: RecipientID) async throws -> OpenAPI.Recipient {
        try await client.recipient(id: id)
    }

    func accounts() async throws -> [OpenAPI.Account] {
        try await client.accounts()
    }

    func categories() async throws -> [OpenAPI.CategoryNode] {
        try await client.categories()
    }

    func tags() async throws -> [OpenAPI.Tag] {
        try await tags.tags()
    }

    func createTag(slug: String, color: String?) async throws {
        try await tags.createTag(slug: slug, color: color)
    }
}
