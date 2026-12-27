public import Foundation

public struct PortfolioPriceProvider: Codable, Equatable, Sendable, Identifiable {
    public var id: OpenAPI.PriceProvider { key }
    public let key: OpenAPI.PriceProvider
    public let name: String
    public let description: String
    public init(key: OpenAPI.PriceProvider, name: String, description: String) {
        self.key = key
        self.name = name
        self.description = description
    }
    public static let fallback: [Self] = [
        .init(key: .manual, name: "Manual", description: ""), .init(key: .binance, name: "Binance", description: ""),
        .init(key: .yahoo, name: "Yahoo Finance", description: ""),
        .init(key: .custom, name: "Custom JSON", description: ""),
        .init(key: .kinesis, name: "Kinesis", description: ""),
    ]
}

public protocol PortfolioEditingService: PortfolioClassificationService {
    /// Adds a holding and, when there is one, its first purchase in one step: a purchase that is
    /// refused leaves no empty holding.
    func portfolioCreateInvestment(
        _ payload: PortfolioEditingPayload, firstPurchase: PortfolioEditingPayload?
    ) async throws -> PortfolioInvestment
    func portfolioUpdateInvestment(id: InvestmentID, payload: PortfolioEditingPayload) async throws
        -> PortfolioInvestment
    func portfolioDeleteInvestment(id: InvestmentID) async throws
    func portfolioCreateTransaction(investmentId: InvestmentID, payload: PortfolioEditingPayload) async throws
        -> PortfolioTransaction
    func portfolioUpdateTransaction(id: PortfolioTransactionID, payload: PortfolioEditingPayload) async throws
        -> PortfolioTransaction
    func portfolioDeleteTransaction(id: PortfolioTransactionID) async throws
    func portfolioPriceProviders() async throws -> [PortfolioPriceProvider]
    func portfolioEditingTransactions(investmentIds: [InvestmentID]) async throws -> [PortfolioTransaction]
    func portfolioEditingAccounts() async throws -> [OpenAPI.Account]
    func portfolioRetagLots(_ payload: PortfolioEditingPayload) async throws -> OpenAPI.PortfolioBrokerRetagReceipt
    /// Returns how many holdings kept a classification set by hand (ADR-267).
    func portfolioImportExposure(_ data: Data) async throws -> Int
}
