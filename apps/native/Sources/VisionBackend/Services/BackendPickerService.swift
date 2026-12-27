public import VisionNativeCore

/// The lists every form and filter picks from, and the command palette's search (ADR-275). Each
/// one is a read of the service that owns the records.
public struct BackendPickerService: PickerDataService, NativeCommandPaletteService, Sendable {
    private let recipients: BackendRecipientsService
    private let accounts: BackendAccountsService
    private let categories: BackendCategoriesService
    private let tags: NativeTagsService
    private let research: BackendResearchService

    /// How many payees the palette shows.
    private static let paletteRecipientLimit = 5

    public init(dependencies: InProcessBackend.AppDependencies) {
        recipients = BackendRecipientsService(dependencies: dependencies)
        accounts = BackendAccountsService(dependencies: dependencies)
        categories = BackendCategoriesService(dependencies: dependencies)
        tags = NativeTagsService(database: dependencies.database)
        research = BackendResearchService(dependencies: dependencies)
    }

    // MARK: - The pickers

    /// The hidden payees too: a record that has one keeps showing it.
    public func recipients(search: String?, limit: Int) async throws -> [OpenAPI.Recipient] {
        try await recipients.payeePage(PayeePageQuery(active: false, search: search), offset: 0, limit: limit).items
    }

    public func recipient(id: RecipientID) async throws -> OpenAPI.Recipient {
        try await recipients.payee(id: id)
    }

    public func accounts() async throws -> [OpenAPI.Account] {
        try await accounts.accounts(active: "true")
    }

    public func categories() async throws -> [OpenAPI.CategoryNode] {
        try await categories.categoryTree()
    }

    public func tags() async throws -> [OpenAPI.Tag] {
        try await tags.tags()
    }

    public func createTag(slug: String, color: String?) async throws {
        try await tags.createTag(slug: slug, color: color)
    }

    // MARK: - The command palette

    public func paletteRecipients(query: String) async throws -> [OpenAPI.Recipient] {
        try await recipients.payeePage(
            PayeePageQuery(active: true, search: query), offset: 0, limit: Self.paletteRecipientLimit
        ).items
    }

    public func paletteQuote(symbol: String) async throws -> ResearchQuote? {
        try await research.marketQuotes(symbols: [symbol], detail: "basic").first
    }
}
