public import Foundation

/// Per-acquisition quantities after custody replay, distinct from recorded transaction amounts.
public struct PortfolioOpenLot: Equatable, Sendable {
    public let accountId: AccountID?
    public let acquiredDate: String
    public let units: Decimal

    public init(accountId: AccountID?, acquiredDate: String, units: Decimal) {
        self.accountId = accountId
        self.acquiredDate = acquiredDate
        self.units = units
    }
}

public protocol PortfolioService: PortfolioWidgetService {
    func portfolioOpenLots(id: InvestmentID) async throws -> [PortfolioOpenLot]?
    func portfolioSummary(currency: CurrencyCode, includeArchived: Bool) async throws -> PortfolioSummaryData
    func portfolioInvestments(limit: Int, offset: Int) async throws -> PortfolioPage<PortfolioInvestment>
    func portfolioTransactions(id: InvestmentID, limit: Int, offset: Int) async throws
        -> PortfolioPage<PortfolioTransaction>
    func portfolioAccounts() async throws -> [OpenAPI.Account]
    func portfolioPerformance(currency: CurrencyCode, period: PortfolioPeriod) async throws -> PortfolioPerformanceData
    func portfolioBrokerPerformance(currency: CurrencyCode) async throws -> PortfolioBrokerPerformance
    func portfolioExposure(currency: CurrencyCode) async throws -> PortfolioExposureData
    func portfolioQuotes(symbols: [String]) async throws -> [PortfolioQuote]
    func portfolioNews(symbols: [String]) async throws -> [PortfolioNewsArticle]
    func portfolioRefreshPrices() async throws -> PortfolioPriceRefresh
    func portfolioWidgetSetting() async throws -> OpenAPI.Setting
    func savePortfolioWidgets(value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting
}

extension PortfolioService {
    /// The HTTP summary has no open-lot ledger. Only custody-aware backends can supply it.
    public func portfolioOpenLots(id: InvestmentID) async throws -> [PortfolioOpenLot]? { nil }
}
