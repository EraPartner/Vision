import Foundation

public protocol NetWorthService: Sendable {
    func netWorth(currency: CurrencyCode, limit: Int?, offset: Int?) async throws -> OpenAPI.NetWorthResponse
    /// `useNetWorthByAccount(currency)`: the per-account breakdown, converted on the server.
    func netWorthByAccount(currency: CurrencyCode) async throws -> OpenAPI.NetWorthByAccountResponse
    func netWorthPrices() async throws -> [NetWorthInvestmentPrice]
    func refreshNetWorthPrices() async throws -> PortfolioPriceRefresh
}
