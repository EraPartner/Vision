import Foundation
import VisionNativeCore

public extension InProcessBackend {
    /// The backend's services as one graph (ADR-286). The envelope routes, the native screen
    /// services, the boot jobs and the warmup all take them from here, so they share one set of
    /// provider keys, quotas, price and research caches, model state, follow-up timers and
    /// response caches. A service that builds its own copy would miss the others' changes.
    struct AppDependencies: Sendable {
        public let database: BackendDatabase
        let caches: BackendResponseCaches
        let followUps: LedgerFollowUps
        let network: ProviderNetwork
        let keys: ResearchProviderKeyService
        let prices: PricesService
        let quotes: QuoteRefresher
        let market: MarketLookupService
        let research: ResearchStack
        let ai: AiChatStack
        let chat: AiChatService
        let investigations: AiInvestigationService
        let maintenance = AdminDatabaseArea.State()

        public init(database: BackendDatabase, fetcher: any ProviderFetching = URLSessionProviderFetcher()) {
            self.init(database: database, fetcher: fetcher, caches: BackendResponseCaches())
        }

        init(
            database: BackendDatabase, fetcher: any ProviderFetching = URLSessionProviderFetcher(),
            caches: BackendResponseCaches, localTimeZone: TimeZone = .current
        ) {
            self.database = database
            self.caches = caches
            network = ProviderNetwork(fetcher, database: database)
            followUps = LedgerFollowUps(
                database: database, rates: FxBackfill.importDeps(database, network.fetcher(for: .exchangeRates)))
            keys = ResearchProviderKeyService(database: database)
            prices = PricesService(
                fetcher: network.fetcher(for: .marketData), rates: network.fetcher(for: .exchangeRates))
            quotes = QuoteRefresher(database: database, service: prices)
            market = MarketLookupService(fetcher: network.fetcher(for: .marketData), database: database)
            research = ResearchStack(
                database: database, fetcher: network.fetcher(for: .marketData), keys: keys,
                localTimeZone: localTimeZone)
            ai = AiChatStack(fetcher: network.ollama)
            chat = AiChatService(database: database, stack: ai, research: research, market: market)
            investigations = AiInvestigationService(database: database, stack: ai, research: research, market: market)
        }
    }
}
