import VisionNativeCore

public extension InProcessBackend {
    /// The backend's services as one graph (ADR-286). The envelope routes, the native screen
    /// services, the boot jobs and the warmup all take them from here, so they share one set of
    /// provider keys, quotas, price and research caches, model state, follow-up timers and
    /// response caches. A service that builds its own copy would miss the others' changes.
    struct AppDependencies: Sendable {
        public let database: BackendDatabase
        let caches: BackendResponseCaches
        let views: MaterializedViewRefresher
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

        public init(database: BackendDatabase, fetcher: any ProviderFetching = URLSessionProviderFetcher()) {
            let rates = ProviderNetwork(fetcher, database: database).fetcher(for: .exchangeRates)
            self.init(
                database: database, fetcher: fetcher,
                views: MaterializedViewRefresher(database: database, rates: FxBackfill.importDeps(database, rates)))
        }

        init(
            database: BackendDatabase, fetcher: any ProviderFetching = URLSessionProviderFetcher(),
            views: MaterializedViewRefresher, caches: BackendResponseCaches = BackendResponseCaches()
        ) {
            self.database = database
            self.caches = caches
            self.views = views
            followUps = LedgerFollowUps(database: database, views: views)
            network = ProviderNetwork(fetcher, database: database)
            keys = ResearchProviderKeyService(database: database)
            prices = PricesService(
                fetcher: network.fetcher(for: .marketData), rates: network.fetcher(for: .exchangeRates))
            quotes = QuoteRefresher(database: database, service: prices)
            market = MarketLookupService(fetcher: network.fetcher(for: .marketData), database: database)
            research = ResearchStack(database: database, fetcher: network.fetcher(for: .marketData), keys: keys)
            ai = AiChatStack(fetcher: network.ollama)
            chat = AiChatService(database: database, stack: ai, research: research, market: market)
            investigations = AiInvestigationService(database: database, stack: ai, research: research, market: market)
        }
    }
}
