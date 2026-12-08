import Foundation

@testable import VisionNativeCore

/// Test harness (ADR-278): tests that were written against link text build a
/// `DestinationURL.Link` from that text through the codec, and read it back from its canonical
/// spelling. Screens themselves only see typed state.
extension DestinationURL.Link {
    /// The codec's decode; `nil` for a link the codec refuses.
    init?(raw: String) {
        guard let link = DestinationURL.decode(raw) else { return nil }
        self = link
    }

    /// A link from a path and query items, form-encoded the way a hand-written link would be.
    init(path: String, query: [URLQueryItem] = []) {
        let raw = query.isEmpty ? path : path + "?" + query.map(Self.pair).joined(separator: "&")
        guard let link = DestinationURL.decode(raw) else { preconditionFailure("not a link: \(raw)") }
        self = link
    }

    /// The query of the canonical spelling.
    var query: [URLQueryItem] {
        guard let query = string.split(separator: "?", maxSplits: 1).dropFirst().first else { return [] }
        return query.split(separator: "&").map { pair in
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            func text(_ raw: Substring) -> String {
                let spaced = raw.replacingOccurrences(of: "+", with: " ")
                return spaced.removingPercentEncoding ?? spaced
            }
            return URLQueryItem(name: text(parts[0]), value: parts.count > 1 ? text(parts[1]) : "")
        }
    }

    /// The link with one query value set, decoded again through the codec.
    func setting(_ name: String, to value: String) -> DestinationURL.Link {
        Self(path: path, query: query.filter { $0.name != name } + [URLQueryItem(name: name, value: value)])
    }

    /// The link without a query value, decoded again through the codec.
    func removing(_ name: String) -> DestinationURL.Link {
        Self(path: path, query: query.filter { $0.name != name })
    }

    private static func pair(_ item: URLQueryItem) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        func escape(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text }
        return escape(item.name) + "=" + escape(item.value ?? "")
    }
}

/// Test fixtures: screens that tests drive with a link load the typed state it decodes to.
extension RebalanceModel {
    func load(route: DestinationURL.Link, settings: NativeAppSettings, force: Bool = false) async {
        guard case .rebalance(let draft) = route.destination else { preconditionFailure("not Rebalance") }
        await load(draft: draft, settings: settings, force: force)
    }
}

extension NetWorthModel {
    func load(currency: CurrencyCode, pageSize: Int, route: DestinationURL.Link, force: Bool = false) async {
        guard case .netWorth(let period) = route.destination else { preconditionFailure("not Net worth") }
        await load(currency: currency, pageSize: pageSize, period: period, force: force)
    }
}

extension PortfolioModel {
    func load(currency: CurrencyCode, route: DestinationURL.Link, force: Bool = false) async {
        guard let view = route.destination.portfolioView else { preconditionFailure("not a portfolio page") }
        await load(currency: currency, period: view.period, fxNeutral: view.fxNeutral, force: force)
    }
}

extension AIChatModel {
    func load(route: DestinationURL.Link, force: Bool = false) async {
        guard case .aiChat(let conversation, let mode) = route.destination else { preconditionFailure("not AI chat") }
        await load(conversation: conversation, mode: mode, force: force)
    }
}

extension AIChatScreens {
    func load(route: DestinationURL.Link, force: Bool = false) async { await load(route.destination, force: force) }
    func refresh(route: DestinationURL.Link) async { await refresh(route.destination) }
}

extension ResearchScreens {
    func didAppear(route: DestinationURL.Link) async { await didAppear(route.destination) }
    func didDisappear(route: DestinationURL.Link) { didDisappear(screen: route.destination.screen) }
}

extension ResearchCompareModel {
    func load(route: DestinationURL.Link, force: Bool = false) async {
        guard case .researchCompare(let compare) = route.destination else { preconditionFailure("not Compare") }
        await load(compare, force: force)
    }
    func load(route compare: Destination.Compare, force: Bool = false) async { await load(compare, force: force) }
}

extension ResearchMarketLookupModel {
    func load(route: DestinationURL.Link, force: Bool = false) async {
        guard case .researchMarketLookup(let lookup) = route.destination else { preconditionFailure("not Lookup") }
        await load(lookup, force: force)
    }
    func load(route lookup: Destination.MarketLookup, force: Bool = false) async { await load(lookup, force: force) }
}

extension ResearchChartBuilderModel {
    func load(route: DestinationURL.Link, force: Bool = false) async {
        guard case .researchChartBuilder(let shared) = route.destination else { preconditionFailure("not Charts") }
        await load(sharedChart: shared, force: force)
    }
}

extension StatisticsModel {
    func appear(settings: NativeAppSettings, route: DestinationURL.Link, force: Bool = false) async {
        await appear(settings: settings, link: route, force: force)
    }
}

extension NetWorthModel {
    func refreshPrices(route _: DestinationURL.Link) async { await refreshPrices() }
}

extension AnalysisScreens {
    func didAppear(route: DestinationURL.Link) async { await didAppear(route.destination) }
}

extension TransactionFilters {
    /// The ledger filters a link decodes to.
    init(route: DestinationURL.Link) {
        guard case .transactions(let state) = route.destination else { preconditionFailure("not the ledger") }
        self = state.filters
    }
}

extension NetWorthPeriod {
    init(route: DestinationURL.Link) {
        guard case .netWorth(let period) = route.destination else { preconditionFailure("not Net worth") }
        self = period
    }
}

extension TaxYearSelection {
    /// The year a tax link requests, before the screen checks it.
    static func requestedYear(_ route: DestinationURL.Link) -> Int? {
        if case .tax(let year) = route.destination { return year }
        if case .portfolioTax(let year) = route.destination { return year }
        preconditionFailure("not a tax link")
    }

    static func selectedYear(
        route: DestinationURL.Link, liveYear: Int, snapshotYears: Set<Int>, fallbackYear: Int? = nil
    ) -> Int {
        selectedYear(
            requested: requestedYear(route), liveYear: liveYear, snapshotYears: snapshotYears,
            fallbackYear: fallbackYear)
    }
}

extension RebalanceDrafts {
    static func parse(_ route: DestinationURL.Link) -> RebalanceDraft {
        guard case .rebalance(let draft) = route.destination else { preconditionFailure("not Rebalance") }
        return draft
    }
}

extension TaxYearSelection {
    /// The link the tax screens write back once a requested year is selected.
    static func canonicalRoute(route: DestinationURL.Link, liveYear: Int, snapshotYears: Set<Int>) -> DestinationURL.Link {
        DestinationURL.Link(
            route.destination.withTaxYear(selectedYear(route: route, liveYear: liveYear, snapshotYears: snapshotYears)))
    }
}

extension TaxScreens {
    /// Loads the year a tax link requests and returns the link the screen writes back.
    func loadRoute(route: DestinationURL.Link, currency: CurrencyCode) async -> DestinationURL.Link? {
        guard let year = await loadYear(requested: TaxYearSelection.requestedYear(route), currency: currency) else {
            return nil
        }
        return DestinationURL.Link(route.destination.withTaxYear(year))
    }
}
