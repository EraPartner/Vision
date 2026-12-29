public import Foundation
import Observation

@MainActor @Observable public final class ResearchScreens: Sendable {
    public let home: ResearchHomeModel
    public let markets: ResearchMarketsModel
    public let lookup: ResearchMarketLookupModel
    public let watchlist: ResearchWatchlistModel
    public let watchlistAdd: ResearchWatchlistAddModel
    public let compare: ResearchCompareModel
    public var didMutatePortfolio: (@MainActor () async -> Void)?
    public var didMutateWatchlist: (@MainActor () async -> Void)?
    public private(set) var revision = 0
    public var isOnline = true {
        didSet {
            home.isOnline = isOnline
            markets.isOnline = isOnline
            lookup.isOnline = isOnline
            watchlist.isOnline = isOnline
            compare.isOnline = isOnline
            home.search.isOnline = isOnline
            lookup.search.isOnline = isOnline
            compare.search.isOnline = isOnline
        }
    }
    @ObservationIgnored private let cache: ResearchReadCache
    @ObservationIgnored private var activeDestination: Destination?
    @ObservationIgnored private var visitRevision = UUID()
    public init(service: any ResearchService, cache: ResearchReadCache? = nil) {
        let cache = cache ?? ResearchReadCache()
        self.cache = cache
        home = ResearchHomeModel(service: service, cache: cache)
        markets = ResearchMarketsModel(service: service, cache: cache)
        lookup = ResearchMarketLookupModel(service: service, cache: cache)
        watchlistAdd = ResearchWatchlistAddModel(service: service)
        watchlist = ResearchWatchlistModel(service: service, add: watchlistAdd, cache: cache)
        compare = ResearchCompareModel(service: service, cache: cache)
        lookup.action.didMutate = { [weak self] in await self?.didMutatePortfolio?() }
        watchlist.didMutate = { [weak self] in await self?.watchlistChanged(refreshCurrent: false) }
        watchlistAdd.didMutate = { [weak self] in await self?.watchlistChanged(refreshCurrent: true) }
    }
    public func configure(settings: NativeAppSettings) {
        lookup.configure(settings: settings)
        watchlist.configure(settings: settings)
    }
    public func didAppear(_ destination: Destination) async { await load(destination) }
    public func load(_ destination: Destination, force: Bool = false) async {
        if activeDestination.map({ !$0.isSameScreen(as: destination) }) ?? true {
            if let previous = activeDestination { disappear(screen: previous.screen) }
            visitRevision = UUID()
            if destination.screen == .researchHome { home.beginVisit() }
            if destination.screen == .researchMarkets { markets.beginVisit() }
        }
        activeDestination = destination
        let visit = visitRevision
        switch destination {
        case .researchHome: await home.load(force: force)
        case .researchMarkets: await markets.load(force: force)
        case .researchMarketLookup(let state): await lookup.load(state, force: force)
        case .researchWatchlist: await watchlist.load(force: force)
        case .researchCompare(let state): await compare.load(state, force: force)
        case .home, .transactions, .owes, .accounts, .accountDetail, .plannedPayments, .categories, .recipients,
            .statistics, .tax, .importExport, .importReview, .portfolio, .portfolioHoldings, .rebalance, .netWorth,
            .portfolioTax, .portfolioImport, .portfolioImportReview, .analysis, .analysisMonitors, .researchForecast,
            .researchChartBuilder, .researchDossiers, .aiChat, .adminOverview, .databaseMaintenance, .tableEditor,
            .providerHealth, .endpointLiveness, .exchangeRates:
            return
        }
        guard visit == visitRevision else { return }
    }
    public func didDisappear(screen: NativeScreen) {
        guard activeDestination?.screen == screen else { return }
        visitRevision = UUID()
        activeDestination = nil
        disappear(screen: screen)
    }
    private func disappear(screen: NativeScreen?) {
        switch screen {
        case .researchHome: home.didDisappear()
        case .researchMarkets: markets.didDisappear()
        case .researchMarketLookup:
            lookup.didDisappear()
            if !watchlistAdd.isSubmitting { watchlistAdd.close() }
        case .researchWatchlist: watchlist.didDisappear()
        case .researchCompare: compare.didDisappear()
        case nil, .home?, .statistics?, .tax?, .portfolio?, .portfolioHoldings?, .rebalance?, .netWorth?,
            .portfolioTax?, .portfolioImport?, .portfolioImportReview?, .analysis?, .analysisMonitors?,
            .researchForecast?, .researchChartBuilder?, .researchDossiers?, .aiChat?, .adminOverview?,
            .databaseMaintenance?, .tableEditor?, .providerHealth?, .endpointLiveness?, .exchangeRates?,
            .plannedPayments?, .importExport?, .importReview?, .transactions?, .owes?, .accounts?, .accountDetail?,
            .categories?, .recipients?:
            break
        }
        cache.abandonReads()
    }
    public func invalidate() {
        revision += 1
        guard let destination = activeDestination else { return }
        switch destination.screen {
        case .researchHome: home.invalidate()
        case .researchMarkets: markets.invalidate()
        case .researchMarketLookup: lookup.invalidate()
        case .researchWatchlist: watchlist.invalidate()
        case .researchCompare: compare.invalidate()
        case .home, .statistics, .tax, .portfolio, .portfolioHoldings, .rebalance, .netWorth, .portfolioTax,
            .portfolioImport, .portfolioImportReview, .analysis, .analysisMonitors, .researchForecast,
            .researchChartBuilder, .researchDossiers, .aiChat, .adminOverview, .databaseMaintenance, .tableEditor,
            .providerHealth, .endpointLiveness, .exchangeRates, .plannedPayments, .importExport, .importReview,
            .transactions, .owes, .accounts, .accountDetail, .categories, .recipients:
            return
        }
        EventTask.start { [weak self] in
            guard let self, activeDestination == destination else { return }
            await load(destination, force: true)
        }
    }
    public func portfolioDataDidChange() {
        revision += 1
        markets.invalidate()
        lookup.portfolioDataDidChange()
        if activeDestination?.screen == .researchMarkets {
            EventTask.start { [weak self] in
                guard let self, activeDestination?.screen == .researchMarkets else { return }
                await markets.refreshHoldings()
            }
        }
    }
    private func watchlistChanged(refreshCurrent: Bool) async {
        revision += 1
        home.invalidateWatchlist()
        watchlist.invalidate()
        await didMutateWatchlist?()
        if let destination = activeDestination {
            if destination.screen == .researchHome {
                await home.load()
            } else if destination.screen == .researchWatchlist, refreshCurrent {
                await watchlist.refreshAfterAdd()
            }
        }
    }
}
