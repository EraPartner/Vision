public import Foundation

public protocol RebalanceService: Sendable {
    func rebalance(_ request: RebalanceRequest) async throws -> RebalanceResult
    func rebalanceCash(currency: CurrencyCode, reserveFloor: Decimal) async throws -> RebalanceCashProjection
    func rebalancePlans() async throws -> OpenAPI.Setting
    func saveRebalancePlans(_ plans: [RebalancePlan], expected: JSONValue) async throws -> OpenAPI.Setting
    /// The stored value of one unit of each currency in EUR (EUR itself is 1).
    func ratesToEur() async throws -> [CurrencyCode: Decimal]
}
