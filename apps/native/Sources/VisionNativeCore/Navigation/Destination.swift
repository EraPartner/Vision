import Foundation

/// Every place the app can show, with the screen's own state as typed values (ADR-278). It holds
/// no URL text: `DestinationURL` is the only place that knows paths and query names.
public enum Destination: Equatable, Sendable {
    /// `/`: the cash-flow forecast's mode and window.
    case home(Forecast)
    case transactions(Transactions)
    case owes
    case accounts
    /// One account's ledger; `since` is a `YYYY-MM-DD` start the hub's links can set.
    case accountDetail(AccountID, since: String?)
    /// `focus` narrows the list to one direction and due window, as a Home total opens it.
    case plannedPayments(showAll: Bool, focus: PlannedFocus? = nil)
    case categories(Categories)
    case recipients(Recipients)
    case statistics(tab: StatisticsTab, window: StatisticsWindow)
    /// `year` is the requested year, before the screen checks it against the profile.
    case tax(year: Int?)
    case importExport
    case importReview(ImportBatchNumericID)
    case portfolio(period: PortfolioPeriod, fxNeutral: Bool)
    /// A holdings page reads the portfolio's period and FX-neutral switch, as the overview does.
    case portfolioHoldings(PortfolioHoldingsPage, period: PortfolioPeriod, fxNeutral: Bool)
    case rebalance(RebalanceDraft)
    case netWorth(period: NetWorthPeriod)
    case portfolioTax(year: Int?)
    case portfolioImport
    case portfolioImportReview(PortfolioImportBatchID)
    case analysis(savedAnalysis: SavedAnalysisID?)
    case analysisMonitors
    case researchHome
    case researchMarkets
    case researchMarketLookup(MarketLookup)
    case researchWatchlist
    case researchCompare(Compare)
    case researchForecast
    /// `sharedChart` is a share link's encoded layout, consumed once by the builder.
    case researchChartBuilder(sharedChart: String?)
    case researchDossiers
    case aiChat(conversation: AiConversationID?, mode: AIChatMode)
    case adminOverview
    case databaseMaintenance
    case tableEditor(table: String)
    case providerHealth
    case endpointLiveness
    case exchangeRates

    // MARK: - Per-screen state

    public struct Forecast: Equatable, Sendable {
        public static let rollingWindows = [30, 60, 90, 180]
        public var mode: InsightForecastOptions.Mode
        /// One of `rollingWindows`.
        public var rollingDays: Int

        public init(mode: InsightForecastOptions.Mode = .month, rollingDays: Int = 90) {
            self.mode = mode
            self.rollingDays = Self.rollingWindows.contains(rollingDays) ? rollingDays : 90
        }
    }

    /// The Planned list narrowed to the payments behind one summary figure (#75): money in or
    /// out, due from `from` through `through`. It lists payments, not occurrences: a recurring
    /// payment shows once, and one whose stored date is before `from` stays listed because it
    /// may recur inside the window. Paid one-off payments and one-offs due before `from` are
    /// left out, as the planned totals leave them out.
    public struct PlannedFocus: Equatable, Sendable {
        public enum Direction: String, Sendable, CaseIterable {
            case incoming, outgoing
        }
        public var direction: Direction?
        public var from: CalendarDay?
        public var through: CalendarDay?

        /// `nil` when no part is set, so an empty focus never reaches the URL.
        public init?(direction: Direction?, from: CalendarDay? = nil, through: CalendarDay?) {
            guard direction != nil || from != nil || through != nil else { return nil }
            self.direction = direction
            self.from = from
            self.through = through
        }

        /// Whether a payment belongs to the focus. `amount` is signed: money out is negative.
        func includes(amount: Decimal, dueDate: String, isRecurring: Bool, isExecuted: Bool) -> Bool {
            switch direction {
            case .incoming?: if amount <= 0 { return false }
            case .outgoing?: if amount >= 0 { return false }
            case nil: break
            }
            if !isRecurring && isExecuted { return false }
            guard from != nil || through != nil else { return true }
            guard let due = CalendarDay(String(dueDate.prefix(10))) else { return false }
            if let through, due > through { return false }
            if let from, due < from, !isRecurring { return false }
            return true
        }
    }

    public struct Transactions: Equatable, Sendable {
        public var filters: TransactionFilters
        /// The typed search the list mirrors.
        public var search: String
        public var sort: LocalTableSort?
        /// A row to select and open in the inspector once; the screen clears it after reading.
        public var selection: TransactionID?
        /// Opens the Add transaction sheet once; the screen clears it after reading.
        public var opensNewTransaction: Bool

        public init(
            filters: TransactionFilters = TransactionFilters(), search: String = "", sort: LocalTableSort? = nil,
            selection: TransactionID? = nil, opensNewTransaction: Bool = false
        ) {
            self.filters = filters
            self.search = search
            self.sort = sort
            self.selection = selection
            self.opensNewTransaction = opensNewTransaction
        }

        /// The banner's clear: only the sort stays.
        public var clearingFilters: Self { Self(sort: sort) }
    }

    public struct Categories: Equatable, Sendable {
        /// `true` includes inactive categories.
        public var showAll: Bool
        /// The open branches, in the order they were opened, without repeats.
        public var expanded: [CategoryID]

        public init(showAll: Bool = false, expanded: [CategoryID] = []) {
            self.showAll = showAll
            self.expanded = expanded
        }
    }

    public struct Recipients: Equatable, Sendable {
        public var showAll: Bool
        public var uncategorized: Bool
        /// The server search as typed; the screen gates it to three characters.
        public var search: String
        /// A sort on one of `RecipientsScreen.sortKeys`.
        public var sort: LocalTableSort?

        public init(showAll: Bool = false, uncategorized: Bool = false, search: String = "", sort: LocalTableSort? = nil) {
            self.showAll = showAll
            self.uncategorized = uncategorized
            self.search = search
            self.sort = sort
        }
    }

    public struct MarketLookup: Equatable, Sendable {
        public static let defaultRange = "1mo"
        /// Trimmed and upper-cased; `nil` when empty.
        public var symbol: String?
        /// The holding a lookup was opened from, as written; typed by the screen when read.
        public var investmentText: String?  // lint:allow raw-id unparsed link value, typed by the screen
        /// One of `ResearchRangeOption.lookup`.
        public var range: String
        public var tab: ResearchLookupTab

        public init(
            symbol: String? = nil, investmentText: String? = nil, range: String = Self.defaultRange,
            tab: ResearchLookupTab = .fundamentals
        ) {
            let trimmed = symbol?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            self.symbol = trimmed?.isEmpty == false ? trimmed : nil
            self.investmentText = investmentText
            self.range = ResearchRangeOption.lookup.contains { $0.range == range } ? range : Self.defaultRange
            self.tab = tab
        }
    }

    public struct Compare: Equatable, Sendable {
        public static let maximumSymbols = 6
        public static let ranges = ["1mo", "3mo", "6mo", "1y", "5y"]
        public static let defaultRange = "1y"
        /// Normalized, without repeats, at most `maximumSymbols`.
        public var symbols: [String]
        public var range: String
        public var tab: ResearchCompareTab
        /// One of `ResearchCompareMetric.keys`.
        public var sort: String?

        public init(
            symbols: [String] = [], range: String = Self.defaultRange, tab: ResearchCompareTab = .performance,
            sort: String? = nil
        ) {
            var unique: [String] = []
            for raw in symbols {
                guard unique.count < Self.maximumSymbols, let symbol = ResearchCompareSymbols.normalize(raw),
                    !unique.contains(symbol)
                else { continue }
                unique.append(symbol)
            }
            self.symbols = unique
            self.range = Self.ranges.contains(range) ? range : Self.defaultRange
            self.tab = tab
            self.sort = sort.flatMap { ResearchCompareMetric.keys.contains($0) ? $0 : nil }
        }
    }

    // MARK: - Structure

    /// A destination pushed onto its section's navigation stack.
    public enum Drilldown: Hashable, Sendable {
        case accountDetail(AccountID, since: String?)
        case importReview(ImportBatchNumericID)
        case portfolioImportReview(PortfolioImportBatchID)
        case tableEditor(table: String)

        public var destination: Destination {
            switch self {
            case .accountDetail(let id, let since): return .accountDetail(id, since: since)
            case .importReview(let batchId): return .importReview(batchId)
            case .portfolioImportReview(let batchId): return .portfolioImportReview(batchId)
            case .tableEditor(let table): return .tableEditor(table: table)
            }
        }
    }

    /// The drill-down this destination is, or `nil` for a section root.
    public var drilldown: Drilldown? {
        switch self {
        case .accountDetail(let id, let since): return .accountDetail(id, since: since)
        case .importReview(let batchId): return .importReview(batchId)
        case .portfolioImportReview(let batchId): return .portfolioImportReview(batchId)
        case .tableEditor(let table): return .tableEditor(table: table)
        case .home, .transactions, .owes, .accounts, .plannedPayments, .categories, .recipients, .statistics, .tax,
            .importExport, .portfolio, .portfolioHoldings, .rebalance, .netWorth, .portfolioTax, .portfolioImport,
            .analysis, .analysisMonitors, .researchHome, .researchMarkets, .researchMarketLookup, .researchWatchlist,
            .researchCompare, .researchForecast, .researchChartBuilder, .researchDossiers, .aiChat, .adminOverview,
            .databaseMaintenance, .providerHealth, .endpointLiveness, .exchangeRates:
            return nil
        }
    }

    /// The section root a drill-down is pushed onto; a root is its own.
    public var sectionRoot: Destination {
        switch self {
        case .accountDetail: return .accounts
        case .importReview: return .importExport
        case .portfolioImportReview: return .portfolioImport
        case .tableEditor: return .databaseMaintenance
        case .home, .transactions, .owes, .accounts, .plannedPayments, .categories, .recipients, .statistics, .tax,
            .importExport, .portfolio, .portfolioHoldings, .rebalance, .netWorth, .portfolioTax, .portfolioImport,
            .analysis, .analysisMonitors, .researchHome, .researchMarkets, .researchMarketLookup, .researchWatchlist,
            .researchCompare, .researchForecast, .researchChartBuilder, .researchDossiers, .aiChat, .adminOverview,
            .databaseMaintenance, .providerHealth, .endpointLiveness, .exchangeRates:
            return self
        }
    }

    /// Behind admin mode (`RequireAdmin`).
    public var requiresAdmin: Bool {
        switch self {
        case .adminOverview, .databaseMaintenance, .tableEditor, .providerHealth, .endpointLiveness, .exchangeRates:
            return true
        case .home, .transactions, .owes, .accounts, .accountDetail, .plannedPayments, .categories, .recipients,
            .statistics, .tax, .importExport, .importReview, .portfolio, .portfolioHoldings, .rebalance, .netWorth,
            .portfolioTax, .portfolioImport, .portfolioImportReview, .analysis, .analysisMonitors, .researchHome,
            .researchMarkets, .researchMarketLookup, .researchWatchlist, .researchCompare, .researchForecast,
            .researchChartBuilder, .researchDossiers, .aiChat:
            return false
        }
    }

    /// The screen that draws this destination, without its state.
    public var screen: NativeScreen {
        switch self {
        case .home: return .home
        case .transactions: return .transactions
        case .owes: return .owes
        case .accounts: return .accounts
        case .accountDetail(let id, _): return .accountDetail(id: id)
        case .plannedPayments: return .plannedPayments
        case .categories: return .categories
        case .recipients: return .recipients
        case .statistics: return .statistics
        case .tax: return .tax
        case .importExport: return .importExport
        case .importReview(let batchId): return .importReview(batchId: batchId)
        case .portfolio: return .portfolio
        case .portfolioHoldings(let page, _, _): return .portfolioHoldings(page)
        case .rebalance: return .rebalance
        case .netWorth: return .netWorth
        case .portfolioTax: return .portfolioTax
        case .portfolioImport: return .portfolioImport
        case .portfolioImportReview(let batchId): return .portfolioImportReview(batchId: batchId)
        case .analysis: return .analysis
        case .analysisMonitors: return .analysisMonitors
        case .researchHome: return .researchHome
        case .researchMarkets: return .researchMarkets
        case .researchMarketLookup: return .researchMarketLookup
        case .researchWatchlist: return .researchWatchlist
        case .researchCompare: return .researchCompare
        case .researchForecast: return .researchForecast
        case .researchChartBuilder: return .researchChartBuilder
        case .researchDossiers: return .researchDossiers
        case .aiChat: return .aiChat
        case .adminOverview: return .adminOverview
        case .databaseMaintenance: return .databaseMaintenance
        case .tableEditor(let table): return .tableEditor(table: table)
        case .providerHealth: return .providerHealth
        case .endpointLiveness: return .endpointLiveness
        case .exchangeRates: return .exchangeRates
        }
    }

    /// The screens that can print a report (`?export=pdf` in older links).
    public var hasReport: Bool {
        switch self {
        case .statistics, .tax, .portfolio, .portfolioHoldings, .netWorth: return true
        case .home, .transactions, .owes, .accounts, .accountDetail, .plannedPayments, .categories, .recipients,
            .importExport, .importReview, .rebalance, .portfolioTax, .portfolioImport,
            .portfolioImportReview, .analysis, .analysisMonitors, .researchHome, .researchMarkets,
            .researchMarketLookup, .researchWatchlist, .researchCompare, .researchForecast, .researchChartBuilder,
            .researchDossiers, .aiChat, .adminOverview, .databaseMaintenance, .tableEditor, .providerHealth,
            .endpointLiveness, .exchangeRates:
            return false
        }
    }

    /// Whether two destinations show the same screen, whatever its state.
    public func isSameScreen(as other: Destination) -> Bool {
        DestinationURL.path(of: self) == DestinationURL.path(of: other)
    }
}

extension Destination {
    /// The period and FX-neutral switch the portfolio overview and its holdings pages share;
    /// `nil` elsewhere.
    public var portfolioView: (period: PortfolioPeriod, fxNeutral: Bool)? {
        if case .portfolio(let period, let fxNeutral) = self { return (period, fxNeutral) }
        if case .portfolioHoldings(_, let period, let fxNeutral) = self { return (period, fxNeutral) }
        return nil
    }

    /// The same portfolio page with another period or FX-neutral switch; any other
    /// destination is returned unchanged.
    public func withPortfolioView(period: PortfolioPeriod? = nil, fxNeutral: Bool? = nil) -> Destination {
        guard let current = portfolioView else { return self }
        let nextPeriod = period ?? current.period
        let nextFxNeutral = fxNeutral ?? current.fxNeutral
        if case .portfolioHoldings(let page, _, _) = self {
            return .portfolioHoldings(page, period: nextPeriod, fxNeutral: nextFxNeutral)
        }
        return .portfolio(period: nextPeriod, fxNeutral: nextFxNeutral)
    }
}

extension Destination {
    /// The same tax page for another year; any other destination is returned unchanged.
    public func withTaxYear(_ year: Int) -> Destination {
        if case .tax = self { return .tax(year: year) }
        if case .portfolioTax = self { return .portfolioTax(year: year) }
        return self
    }
}
