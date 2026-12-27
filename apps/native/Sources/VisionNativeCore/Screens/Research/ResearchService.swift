public import Foundation

public protocol ResearchService: Sendable {
    func researchSearch(query: String) async throws -> ResearchSnapshot<ResearchSearchData>
    func marketSearch(query: String) async throws -> ResearchSearchData
    func marketQuotes(symbols: [String], detail: String) async throws -> [ResearchQuote]
    func marketChart(symbol: String, range: String, interval: String) async throws -> ResearchChartData
    func marketNews(symbols: [String], count: Int) async throws -> [ResearchNewsArticle]
    func researchChart(symbol: String, range: String, assetClass: String?, provider: String?) async throws
        -> ResearchSnapshot<ResearchChartData>
    func researchScorecard(symbol: String, assetClass: String?) async throws -> ResearchSnapshot<ResearchScorecardData?>
    func researchAnalyst(symbol: String) async throws -> ResearchSnapshot<ResearchAnalystData?>
    func researchNews(symbol: String) async throws -> ResearchSnapshot<ResearchNewsData>
    func researchWatchlist() async throws -> ResearchWatchlistPage
    func researchCreateWatchlist(_ input: TaxValue) async throws -> ResearchWatchlistItem
    func researchUpdateWatchlist(id: WatchlistItemID, input: TaxValue) async throws -> ResearchWatchlistItem
    func researchDeleteWatchlist(id: WatchlistItemID) async throws
    func researchInvestments() async throws -> [PortfolioInvestment]
    func researchPortfolioSummary(currency: CurrencyCode) async throws -> PortfolioSummaryData
    func researchPriceHistory(id: InvestmentID, fromMs: Decimal, dbOnly: Bool) async throws -> ResearchPriceHistoryData
    func researchMappings(instrumentKey: String, keyType: String) async throws -> ResearchSnapshot<ResearchMappingsData>
    func researchResolveMappings(_ input: TaxValue) async throws -> ResearchSnapshot<ResearchMappingResolveData>
    func researchSaveMappings(_ input: TaxValue) async throws -> ResearchSnapshot<ResearchMappingsData>
    func researchDeleteMapping(id: InstrumentProviderMappingID) async throws
    func researchAuditMappings(_ input: TaxValue) async throws -> ResearchSnapshot<ResearchMappingAuditData>
    func researchCreateInvestment(_ input: TaxValue) async throws -> PortfolioInvestment
    func researchCreateTransaction(investmentId: InvestmentID, input: TaxValue) async throws -> PortfolioTransaction
    func researchPresentation(_ input: TaxValue) async throws -> TaxValue
    /// The stored euro rates, for comparing a quote with a target in another currency.
    func researchRatesToEur() async throws -> [CurrencyCode: Decimal]
}
