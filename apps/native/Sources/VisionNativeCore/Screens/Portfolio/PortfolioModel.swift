public import Foundation
import Observation

public enum PortfolioPeriod: String, CaseIterable, Sendable {
    case oneMonth = "1m"
    case threeMonths = "3m"
    case sixMonths = "6m"
    case oneYear = "1y"
    case threeYears = "3y"
    case all
}
public enum PortfolioHoldingsSort: String, CaseIterable, Sendable { case value, returnRate }
/// Captures the price mutation's acknowledgement before subsequent financial reads.
public struct PortfolioPriceRefreshReceipt: Equatable, Sendable {
    public let result: PortfolioPriceRefresh?
    public let error: String?
    public let offline: Bool

    public init(result: PortfolioPriceRefresh?, error: String?, offline: Bool) {
        self.result = result
        self.error = error
        self.offline = offline
    }
}
/// The broker the holdings table is narrowed to: every holding, the holdings not assigned to a
/// broker, or one broker account.
public enum PortfolioBrokerFilter: Hashable, Sendable {
    case all
    case unassigned
    case account(AccountID)

    /// The account whose server totals the filter selects; `nil` for the unassigned holdings (and
    /// for `.all`, which `isAll` tells apart).
    var selectedAccount: AccountID? {
        if case .account(let id) = self { return id }
        return nil
    }
    public var isAll: Bool { self == .all }
}
public struct PortfolioBrokerOption: Equatable, Sendable, Identifiable {
    public let id: PortfolioBrokerFilter
    public let name: String
}
public struct PortfolioBrokerSubtotal: Equatable, Sendable {
    public let currentValue: Decimal
    public let totalInvested: Decimal
    public let gainLoss: Decimal
    public let oversold: Bool
    public let providedReturnPercent: Decimal?
    public var returnPercent: Decimal {
        providedReturnPercent ?? (totalInvested == 0 ? 0 : gainLoss / abs(totalInvested) * 100)
    }
    public init(
        currentValue: Decimal, totalInvested: Decimal, gainLoss: Decimal, oversold: Bool,
        providedReturnPercent: Decimal? = nil
    ) {
        self.currentValue = currentValue
        self.totalInvested = totalInvested
        self.gainLoss = gainLoss
        self.oversold = oversold
        self.providedReturnPercent = providedReturnPercent
    }
}

@MainActor @Observable
public final class PortfolioModel {
    public private(set) var summary: PortfolioSummaryData? {
        didSet { rebuildActive() }
    }
    public private(set) var archiveSummary: PortfolioSummaryData?
    public private(set) var investments: [PortfolioInvestment] = []
    public private(set) var accounts: [OpenAPI.Account] = []
    public private(set) var performance: PortfolioPerformanceData?
    public private(set) var sparkline: PortfolioPerformanceData?
    public private(set) var brokerPerformance: PortfolioBrokerPerformance?
    public private(set) var exposure: PortfolioExposureData?
    public private(set) var quotes: [PortfolioQuote] = []
    public private(set) var news: [PortfolioNewsArticle] = []
    public private(set) var errors: [String: String] = [:]
    public private(set) var isFetching = false
    public private(set) var isRefreshingPrices = false
    public private(set) var priceNoticeRevision = 0
    @ObservationIgnored public var didPriceRefresh: (@MainActor (PortfolioPriceRefreshReceipt) -> Void)?
    public var usesExternalPriceNotices: Bool { didPriceRefresh != nil }
    @ObservationIgnored public var pricesDidChange: (@MainActor () -> Void)?
    public private(set) var priceRefreshResult: PortfolioPriceRefresh?
    public private(set) var priceError: String?
    public private(set) var isQuotesLoading = false
    public private(set) var isNewsLoading = false
    /// How often the news was read, so a picture that failed is asked for again.
    public private(set) var newsReads = 0
    public private(set) var isExposureLoading = false
    public private(set) var currency = PortfolioCurrency.eur
    public var period: PortfolioPeriod = .all
    public var showFxNeutral = false
    public var brokerFilter = PortfolioBrokerFilter.all {
        didSet { if brokerFilter != oldValue { rebuildRows() } }
    }
    public var sort: PortfolioHoldingsSort = .value {
        didSet { if sort != oldValue { rebuildRows() } }
    }
    public var tableQuery = LocalTableQuery() {
        didSet { if tableQuery != oldValue { rebuildVisible() } }
    }
    /// The active holdings, the broker-scoped rows in sort order, the table-query result and the
    /// per-holding metrics. They are stored and rebuilt when `summary`, `brokerFilter`, `sort` or
    /// `tableQuery` change, because the overview reads them several times per body pass.
    public private(set) var active: [PortfolioHolding] = []
    public private(set) var filteredHoldings: [PortfolioHolding] = []
    @ObservationIgnored private var rowMetrics: [InvestmentID: PortfolioBrokerSubtotal] = [:]
    @ObservationIgnored private var sortedRows: [PortfolioHolding] = []
    public var isOnline = true
    public let widgets: PortfolioWidgetsModel
    public private(set) var selectedInvestmentId: InvestmentID?
    public private(set) var transactions: [PortfolioTransaction] = []
    public private(set) var historyInvestmentId: InvestmentID?
    public private(set) var historyLoading = false
    public private(set) var historyComplete = false
    public private(set) var historyVersion = 0
    public private(set) var historyError: String?
    public var error: String? { errors["investments"] ?? errors["summary"] }
    public var isLoading: Bool { summary == nil && error == nil }
    /// The footer line that replaces the broker subtotals, which also disables the broker
    /// filter: `portfolio.brokerFilter.loading` while the summary for `currency` is not yet
    /// read, `portfolio.brokerFilter.unavailable` when it failed (web `portfolioSummaryQuery`).
    public var brokerFilterStatusKey: String? {
        if errors["summary"] != nil { return "portfolio.brokerFilter.unavailable" }
        if summary?.currency != currency { return "portfolio.brokerFilter.loading" }
        return nil
    }
    public var priceFreshness: PortfolioPriceFreshness { .aggregate(active) }
    public var stalePriceCount: Int {
        let now = now()
        return active.filter { PortfolioPriceFreshness.isStale($0, now: now) }.count
    }
    /// Archived holdings come from the all-holdings summary (`active=false`), the same engine as
    /// the active ones: dated FX and the configured cost-basis method (`useAllHoldingsSummaryQuery`).
    public var archived: [PortfolioHolding] { archiveSummary?.summaries.filter { !$0.isActive } ?? [] }
    /// `findHoldingTotals`: the server totals of an asset page's classes.
    public func holdingTotals(assetClasses: [OpenAPI.AssetClass]) -> PortfolioHoldingTotals {
        summary?.holdingTotals(assetClasses: assetClasses) ?? .empty
    }
    public var selectedInvestment: PortfolioHolding? { (active + archived).first { $0.id == selectedInvestmentId } }
    public var firstInvestmentDate: String? { summary?.firstInvestmentDate }
    public func investment(id: InvestmentID) -> PortfolioInvestment? {
        guard error == nil else { return nil }
        return investments.first { $0.id == id }
    }
    public var quoteSymbols: [String] {
        Array(
            Set(
                investments.filter { $0.isActive && $0.priceProvider == .yahoo && $0.showInTicker != false }.compactMap
                {
                    let identity = $0.priceProviderId.flatMap { $0.isEmpty ? nil : $0 } ?? $0.symbol ?? ""
                    let symbol = identity.trimmingCharacters(in: .whitespacesAndNewlines)
                        .uppercased()
                    return symbol.isEmpty ? nil : symbol
                })
        ).sorted()
    }
    public var newsSymbols: [String] { Array(active.compactMap(\.symbol).filter { !$0.isEmpty }.prefix(10)) }
    @ObservationIgnored private let service: any PortfolioService

    /// A Research shortcut must not reset the portfolio screen's period, filters or load state.
    public func shortcutHoldings() async throws -> [PortfolioHolding] {
        if let summary { return summary.summaries }
        return try await service.portfolioSummary(currency: currency, includeArchived: false).summaries
    }
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var loadedAt: [String: Date] = [:]
    @ObservationIgnored private var performanceCache: [String: PortfolioPerformanceData] = [:]
    @ObservationIgnored private var historyCache: [InvestmentID: (Date, [PortfolioTransaction])] = [:]
    @ObservationIgnored private var context: String?
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var quoteContext: String?
    @ObservationIgnored private var newsContext: String?
    @ObservationIgnored private var quoteRevision = UUID()
    @ObservationIgnored private var newsRevision = UUID()
    @ObservationIgnored private var quoteCache: [String: [PortfolioQuote]] = [:]
    @ObservationIgnored private var newsCache: [String: [PortfolioNewsArticle]] = [:]
    @ObservationIgnored private var historyRevision = UUID()
    @ObservationIgnored private var historyTask: Task<Bool, Never>?

    public init(service: any PortfolioService, now: @escaping @Sendable () -> Date = { Date() }) {
        self.service = service
        self.now = now
        widgets = PortfolioWidgetsModel(service: service)
        widgets.didSave = { [weak self] in
            Task { [weak self] in
                guard let self else { return }
                async let quotes: Void = refreshQuotes()
                async let news: Void = loadNews()
                async let exposure: Void = loadExposure()
                _ = await (quotes, news, exposure)
            }
        }
    }
    public var brokerOptions: [PortfolioBrokerOption] {
        let ids = Set((summary?.accountTotals ?? []).compactMap(\.accountId))
        var result = ids.map { id in
            PortfolioBrokerOption(
                id: .account(id),
                name: accounts.first { $0.id == id }.map { $0.displayName ?? $0.name } ?? "#\(id)")
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if (summary?.accountTotals ?? []).contains(where: { $0.accountId == nil }) {
            result.append(PortfolioBrokerOption(id: .unassigned, name: ""))
        }
        return result
    }
    public func metrics(for holding: PortfolioHolding) -> PortfolioBrokerSubtotal {
        rowMetrics[holding.id] ?? computeMetrics(for: holding)
    }
    private func computeMetrics(for holding: PortfolioHolding) -> PortfolioBrokerSubtotal {
        if brokerFilter.isAll {
            return .init(
                currentValue: holding.currentValue, totalInvested: holding.totalInvested, gainLoss: holding.gainLoss,
                oversold: holding.oversold, providedReturnPercent: holding.gainLossPercent)
        }
        // The server's per-account total of this holding (ADR-216); the screen only picks the row.
        let account = brokerFilter.selectedAccount
        guard let row = holding.accountTotals.first(where: { $0.accountId == account }) else {
            return .init(currentValue: 0, totalInvested: 0, gainLoss: 0, oversold: false)
        }
        return .init(
            currentValue: row.currentValue, totalInvested: row.totalInvested, gainLoss: row.gainLoss,
            oversold: row.oversold)
    }
    /// The holdings and P/L subtotals of the footer: the summary totals, or the selected broker
    /// account's server total, never a sum of the visible rows.
    public var brokerSubtotal: PortfolioBrokerSubtotal {
        guard !brokerFilter.isAll else {
            let totals = summary?.totals
            return .init(
                currentValue: totals?.totalPortfolioValue ?? 0, totalInvested: totals?.totalInvested ?? 0,
                gainLoss: totals?.totalGainLoss ?? 0, oversold: false)
        }
        let account = brokerFilter.selectedAccount
        guard let row = summary?.accountTotals.first(where: { $0.accountId == account })
        else { return .init(currentValue: 0, totalInvested: 0, gainLoss: 0, oversold: false) }
        return .init(
            currentValue: row.currentValue, totalInvested: row.totalInvested, gainLoss: row.gainLoss,
            oversold: row.oversold)
    }
    /// The active holdings of these asset classes (`nil`: every class) in the selected broker.
    public func holdings(assetClasses: Set<OpenAPI.AssetClass>?) -> [PortfolioHolding] {
        guard let assetClasses else { return filteredHoldings }
        return applyQuery(sortedRows.filter { assetClasses.contains($0.assetClass) })
    }
    private func rebuildActive() {
        active = summary?.summaries.filter(\.isActive) ?? []
        rebuildRows()
    }
    /// Filters the active holdings to the broker and sorts them by the selected measure.
    private func rebuildRows() {
        var metrics: [InvestmentID: PortfolioBrokerSubtotal] = [:]
        metrics.reserveCapacity(active.count)
        for holding in active { metrics[holding.id] = computeMetrics(for: holding) }
        rowMetrics = metrics
        var rows = active.filter { holding in
            if brokerFilter.isAll { return true }
            let account = brokerFilter.selectedAccount
            return holding.accountTotals.contains { $0.accountId == account }
        }
        let byValue = sort == .value
        rows.sort { a, b in
            let first = metrics[a.id] ?? computeMetrics(for: a)
            let second = metrics[b.id] ?? computeMetrics(for: b)
            let left = byValue ? first.currentValue : first.returnPercent
            let right = byValue ? second.currentValue : second.returnPercent
            return left == right ? a.id < b.id : left > right
        }
        sortedRows = rows
        rebuildVisible()
    }
    private func rebuildVisible() {
        filteredHoldings = applyQuery(sortedRows)
    }
    private func applyQuery(_ rows: [PortfolioHolding]) -> [PortfolioHolding] {
        tableQuery.apply(
            rows,
            keys: [
                "name", "symbol", "assetClass", "currency", "totalUnits", "currentPrice", "currentValue", "gainLoss",
                "gainLossPercent",
            ]
        ) { $0.rawValue($1) }
    }
    public func invalidate() {
        revision = UUID()
        task?.cancel()
        task = nil
        loadedAt = [:]
        performanceCache = [:]
        historyRevision = UUID()
        historyTask?.cancel()
        historyTask = nil
        historyCache = [:]
        historyVersion += 1
        quoteRevision = UUID()
        newsRevision = UUID()
        quoteContext = nil
        newsContext = nil
        quoteCache = [:]
        newsCache = [:]
        historyComplete = false
        historyLoading = false
        widgets.invalidate()
        isFetching = false
        isQuotesLoading = false
        isNewsLoading = false
        isExposureLoading = false
    }
    /// The period and FX-neutral switch the destination carries.
    public func load(currency: CurrencyCode, period: PortfolioPeriod, fxNeutral: Bool, force: Bool = false) async {
        showFxNeutral = fxNeutral
        await load(currency: currency, period: period, force: force)
    }
    public func load(currency: CurrencyCode, force: Bool = false) async {
        await load(currency: currency, period: period, force: force)
    }
    public func load(currency: CurrencyCode, period: PortfolioPeriod, force: Bool = false) async {
        let key = currency.rawValue + "|" + period.rawValue
        if currency != self.currency {
            invalidate()
            summary = nil
            archiveSummary = nil
            performance = nil
            sparkline = nil
            brokerPerformance = nil
            exposure = nil
            errors = [:]
        }
        if key != context {
            revision = UUID()
            task?.cancel()
            task = nil
            performance = performanceCache[key]
            context = key
        }
        self.currency = currency
        self.period = period
        if let task {
            await task.value
            return
        }
        let token = UUID()
        revision = token
        isFetching = true
        let request = Task { [weak self] in
            guard let self else { return }
            await self.fetch(token: token, force: force)
        }
        task = request
        await request.value
        guard token == revision else { return }
        task = nil
        isFetching = false
    }
    private func needs(_ key: String, ttl: TimeInterval, force: Bool) -> Bool {
        force || loadedAt[key].map { now().timeIntervalSince($0) >= ttl } ?? true
    }
    private func fetch(token: UUID, force: Bool) async {
        let service = service
        let currency = currency
        let period = period
        let performanceKey = currency.rawValue + "|" + period.rawValue
        let sparkKey = currency.rawValue + "|1m"
        let loadSummary = needs("summary", ttl: 30, force: force)
        async let summaryResult =
            loadSummary
            ? await Self.result { try await service.portfolioSummary(currency: currency, includeArchived: false) } : nil
        let loadArchive = needs("archive", ttl: 120, force: force)
        async let archiveResult =
            loadArchive
            ? await Self.result { try await service.portfolioSummary(currency: currency, includeArchived: true) } : nil
        let loadInvestments = needs("investments", ttl: 120, force: force)
        async let investmentsResult =
            loadInvestments ? await Self.result { try await Self.allInvestments(service: service) } : nil
        let loadAccounts = needs("accounts", ttl: 120, force: force)
        async let accountsResult = loadAccounts ? await Self.result { try await service.portfolioAccounts() } : nil
        let loadPerformance = needs(performanceKey, ttl: 300, force: force)
        async let performanceResult =
            loadPerformance
            ? await Self.result { try await service.portfolioPerformance(currency: currency, period: period) } : nil
        let loadSpark = period != .oneMonth && needs(sparkKey, ttl: 300, force: force)
        async let sparkResult =
            loadSpark
            ? await Self.result { try await service.portfolioPerformance(currency: currency, period: .oneMonth) } : nil
        let loadBroker = needs("brokers", ttl: 300, force: force)
        async let brokerResult =
            loadBroker ? await Self.result { try await service.portfolioBrokerPerformance(currency: currency) } : nil
        async let widgetLoad: Void = widgets.load()
        let answers = await (
            summaryResult, archiveResult, investmentsResult, accountsResult, performanceResult, sparkResult,
            brokerResult, widgetLoad
        )
        guard token == revision, !Task.isCancelled else { return }
        assign(answers.0, key: "summary") { value in
            try validate(value.currency, expected: currency)
            guard
                value.summaries.allSatisfy({
                    $0.isActive && $0.currency == currency && $0.assetGain != nil && $0.fxGain != nil
                        && $0.nativeCurrentValue != nil && $0.usedFallbackRate != nil
                })
            else { throw invalid("Invalid active portfolio summary") }
            summary = value
            // A broker without holdings is no choice any more; the whole list is.
            if !brokerFilter.isAll, !brokerOptions.contains(where: { $0.id == brokerFilter }) { brokerFilter = .all }
        }
        assign(answers.1, key: "archive") { value in
            try validate(value.currency, expected: currency)
            guard value.summaries.allSatisfy({ $0.currency == currency })
            else { throw invalid("Wrong archived summary currency") }
            archiveSummary = value
        }
        assign(answers.2, key: "investments") { investments = $0 }
        assign(answers.3, key: "accounts") { accounts = $0 }
        assign(answers.4, key: performanceKey) { value in
            try validate(value.currency, expected: currency)
            performance = value
            performanceCache[performanceKey] = value
            if period == .oneMonth {
                sparkline = value
                performanceCache[sparkKey] = value
            }
        }
        assign(answers.5, key: sparkKey) { value in
            try validate(value.currency, expected: currency)
            sparkline = value
            performanceCache[sparkKey] = value
        }
        if sparkline == nil { sparkline = performanceCache[sparkKey] }
        assign(answers.6, key: "brokers") { value in
            try validate(value.currency, expected: currency)
            guard value.rows.allSatisfy({ $0.currency == currency }) else { throw invalid("Wrong broker row currency") }
            brokerPerformance = value
        }
        async let quotes: Void = refreshQuotes(force: force)
        async let news: Void = loadNews(force: force)
        async let exposure: Void = loadExposure(force: force)
        _ = await (quotes, news, exposure)
    }
    private nonisolated static func result<T: Sendable>(_ body: @Sendable () async throws -> T) async -> Result<
        T, APIError
    > {
        do { return .success(try await body()) } catch let error as APIError { return .failure(error) } catch {
            return .failure(APIError.wrapping(error))
        }
    }
    private func assign<T>(_ value: Result<T, APIError>?, key: String, body: (T) throws -> Void) {
        guard let value else { return }
        do {
            try body(value.get())
            loadedAt[key] = now()
            errors.removeValue(forKey: key)
        } catch { errors[key] = error.localizedDescription }
    }
    private func validate(_ currency: CurrencyCode, expected: CurrencyCode) throws {
        if currency != expected { throw invalid("Wrong portfolio reporting currency") }
    }
    private func invalid(_ message: String) -> APIError {
        .contract(.init(endpoint: "/api/info/portfolio-summary", issues: [message]))
    }
    public func refreshQuotes(force: Bool = false) async {
        guard isOnline, widgets.isVisible("ticker") else { return }
        let symbols = quoteSymbols
        let key = "quotes|" + symbols.joined(separator: ",")
        if quoteContext != key {
            quoteRevision = UUID()
            quoteContext = key
            isQuotesLoading = false
            quotes = quoteCache[key] ?? []
            errors = errors.filter { !$0.key.hasPrefix("quotes|") }
        }
        guard !isQuotesLoading, needs(key, ttl: 60, force: force) else { return }
        let token = quoteRevision
        let version = historyVersion
        isQuotesLoading = true
        defer { if token == quoteRevision { isQuotesLoading = false } }
        let answer = await Self.result { try await self.service.portfolioQuotes(symbols: symbols) }
        guard token == quoteRevision, version == historyVersion, symbols == quoteSymbols, !Task.isCancelled else {
            return
        }
        assign(answer, key: key) {
            quotes = $0
            quoteCache[key] = $0
        }
    }
    public func loadNews(force: Bool = false) async {
        guard isOnline, widgets.isVisible("news"), !newsSymbols.isEmpty else { return }
        let symbols = newsSymbols
        let key = "news|" + symbols.joined(separator: ",")
        if newsContext != key {
            newsRevision = UUID()
            newsContext = key
            isNewsLoading = false
            news = newsCache[key] ?? []
            errors = errors.filter { !$0.key.hasPrefix("news|") }
        }
        guard !isNewsLoading, needs(key, ttl: 300, force: force) else { return }
        let token = newsRevision
        let version = historyVersion
        isNewsLoading = true
        defer { if token == newsRevision { isNewsLoading = false } }
        let answer = await Self.result { try await self.service.portfolioNews(symbols: symbols) }
        guard token == newsRevision, version == historyVersion, symbols == newsSymbols, !Task.isCancelled else {
            return
        }
        assign(answer, key: key) {
            news = $0
            newsReads += 1
            newsCache[key] = $0
        }
    }
    public func loadExposure(force: Bool = false) async {
        guard widgets.isVisible("exposure"), !isExposureLoading, needs("exposure", ttl: 30, force: force) else {
            return
        }
        let version = historyVersion
        let currency = currency
        isExposureLoading = true
        defer { if version == historyVersion { isExposureLoading = false } }
        let answer = await Self.result { try await self.service.portfolioExposure(currency: currency) }
        guard version == historyVersion, currency == self.currency, !Task.isCancelled else { return }
        assign(answer, key: "exposure") {
            try validate($0.currency, expected: currency)
            exposure = $0
        }
    }
    public func refreshPrices() async {
        guard !isRefreshingPrices, isOnline else { return }
        isRefreshingPrices = true
        priceError = nil
        priceRefreshResult = nil
        defer {
            isRefreshingPrices = false
            priceNoticeRevision += 1
            pricesDidChange?()
        }
        do { priceRefreshResult = try await service.portfolioRefreshPrices() } catch {
            priceError = error.localizedDescription
        }
        didPriceRefresh?(
            PortfolioPriceRefreshReceipt(result: priceRefreshResult, error: priceError, offline: !isOnline))
        await refreshAfterWrite()
    }
    public func refreshAfterWrite() async {
        let selected = selectedInvestmentId
        invalidate()
        await load(currency: currency, period: period, force: true)
        if let selected { _ = await loadHistory(investmentId: selected) }
    }
    public func openDetail(id: InvestmentID) async {
        selectedInvestmentId = id
        _ = await loadHistory(investmentId: id)
    }
    public func closeDetail() { selectedInvestmentId = nil }
    public func openLots(for holding: PortfolioHolding) async throws -> [PortfolioOpenLot]? {
        let version = historyVersion
        guard !holding.oversold, let lots = try await service.portfolioOpenLots(id: holding.id),
            !Task.isCancelled, version == historyVersion,
            VisionFormat.displayValue(lots.reduce(Decimal.zero) { $0 + $1.units }, fractionDigits: 8)
                == VisionFormat.displayValue(holding.totalUnits, fractionDigits: 8)
        else { return nil }
        return lots
    }

    public func independentHistory(investmentId: InvestmentID) async throws -> [PortfolioTransaction] {
        if let (date, rows) = historyCache[investmentId], now().timeIntervalSince(date) < 120 { return rows }
        let version = historyVersion
        let rows = try await Self.completeHistory(service: service, investmentId: investmentId)
        guard version == historyVersion, !Task.isCancelled else { throw CancellationError() }
        historyCache[investmentId] = (now(), rows)
        return rows
    }
    @discardableResult public func loadHistory(investmentId: InvestmentID) async -> Bool {
        if historyInvestmentId == investmentId, let historyTask { return await historyTask.value }
        historyTask?.cancel()
        historyTask = nil
        let token = UUID()
        historyRevision = token
        historyInvestmentId = investmentId
        historyComplete = false
        historyError = nil
        if let (date, rows) = historyCache[investmentId], now().timeIntervalSince(date) < 120 {
            transactions = rows
            historyComplete = true
            historyLoading = false
            return true
        }
        transactions = []
        historyLoading = true
        let task = Task { [weak self] () -> Bool in
            guard let self else { return false }
            do {
                let rows = try await Self.completeHistory(service: service, investmentId: investmentId)
                guard token == historyRevision, !Task.isCancelled else { return false }
                transactions = rows
                historyCache[investmentId] = (now(), rows)
                historyComplete = true
                return true
            } catch {
                guard token == historyRevision, !Task.isCancelled else { return false }
                historyError = error.localizedDescription
                return false
            }
        }
        historyTask = task
        let complete = await task.value
        if token == historyRevision {
            historyTask = nil
            historyLoading = false
        }
        return complete
    }
    public nonisolated static func completeHistory(service: any PortfolioService, investmentId: InvestmentID)
        async throws -> [PortfolioTransaction]
    {
        var items: [PortfolioTransaction] = []
        var total: Int?
        var seen: Set<PortfolioTransactionID> = []
        repeat {
            try Task.checkCancellation()
            let page = try await service.portfolioTransactions(id: investmentId, limit: 1000, offset: items.count)
            guard page.total >= 0, total == nil || total == page.total,
                page.offset == nil || page.offset == items.count,
                !page.items.isEmpty || items.count == page.total,
                page.items.allSatisfy({ $0.investmentId == investmentId && seen.insert($0.id).inserted }),
                items.count + page.items.count <= page.total
            else {
                throw APIError.contract(
                    .init(
                        endpoint: "/api/investments/\(investmentId)/transactions",
                        issues: ["Incomplete or changing transaction history"]))
            }
            total = page.total
            items += page.items
        } while items.count < (total ?? 0)
        return items
    }
    private nonisolated static func allInvestments(service: any PortfolioService) async throws -> [PortfolioInvestment]
    {
        var items: [PortfolioInvestment] = []
        var total: Int?
        var seen: Set<InvestmentID> = []
        repeat {
            try Task.checkCancellation()
            let page = try await service.portfolioInvestments(limit: 500, offset: items.count)
            guard page.total >= 0, total == nil || total == page.total,
                page.offset == nil || page.offset == items.count,
                !page.items.isEmpty || items.count == page.total,
                page.items.allSatisfy({ seen.insert($0.id).inserted }), items.count + page.items.count <= page.total
            else {
                throw APIError.contract(
                    .init(endpoint: "/api/investments", issues: ["Incomplete or changing investment list"]))
            }
            total = page.total
            items += page.items
        } while items.count < (total ?? 0)
        return items
    }
}
