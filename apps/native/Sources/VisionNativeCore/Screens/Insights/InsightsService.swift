import Foundation

/// `/api/aggregations/*` answer `{ data, meta }` inside the transport envelope (the calc
/// layer's buildEnvelope; packages/types/src/contracts/aggregations.ts), so the payload is
/// one level deeper than for other endpoints.
public struct AggregationEnvelope<Value: Decodable & Sendable>: Decodable, Sendable {
    public let data: Value

    public init(data: Value) { self.data = data }
}

extension AggregationEnvelope: Equatable where Value: Equatable {}

public protocol HomeService: Sendable {
    func homeMonthly(currency: CurrencyCode, exclusions: InsightExclusions) async throws
        -> InsightMonthlySummary
    func homePace(currency: CurrencyCode) async throws -> HomeSpendingPace
    func homeBalances(currency: CurrencyCode) async throws -> HomeBankBalances
    func homeNetWorth(currency: CurrencyCode) async throws -> HomeNetWorth
    func homeForecast(
        currency: CurrencyCode, exclusions: InsightExclusions, options: InsightForecastOptions
    ) async throws -> InsightForecast
    func homeForecastAccuracy() async throws -> InsightForecastAccuracy
    func homeTransactionCount() async throws -> Int
    func homeNeedsCategory() async throws -> Int
    func homeTransactions(offset: Int, limit: Int) async throws -> HomeTransactionPage
    func homeAccounts() async throws -> [OpenAPI.Account]
    func homePlanned(start: String, end: String, limit: Int) async throws -> [OpenAPI
        .PlannedTransaction]
    /// `usePlannedTotals(currency)`: rest-of-month incoming and outgoing, converted on the
    /// server (ADR-216). `nil` when a service has no totals.
    func homePlannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals?
    func homeCalculation(currency: CurrencyCode) async throws -> PlannedCalculation?
    /// `useAccountTotals(currency)`: per-account converted balances (the Accounts list order).
    /// `nil` when a service has no totals.
    func homeAccountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals?
    func homeMatchCount() async throws -> Int
    /// `usePlannedMatchSuggestions` as Needs attention reads it: the count and the payee subtitle.
    func homeMatches() async throws -> HomeMatches
    func homeExclusions(scope: String) async throws -> InsightExclusions
    func homeWidgetSetting() async throws -> OpenAPI.Setting
    func saveHomeWidgets(_ value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting
}

extension HomeService {
    public func homeCalculation(currency: CurrencyCode) async throws -> PlannedCalculation? {
        try await homePlannedTotals(currency: currency).map { PlannedCalculation(totals: $0) }
    }
    public func homeMatches() async throws -> HomeMatches {
        HomeMatches(count: try await homeMatchCount(), payees: [])
    }
    public func homePlannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? { nil }
    public func homeAccountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals? { nil }
}

/// The "looks paid" suggestions Home summarises: how many, and the payees of the first three
/// (NeedsAttentionList: `suggestions.slice(0, 3).map(planned.recipient_name).filter(Boolean)`).
public struct HomeMatches: Equatable, Sendable {
    public let count: Int
    public let payees: [String]
    public init(count: Int, payees: [String]) {
        self.count = count
        self.payees = payees
    }
    public init(suggestions: [PlannedMatchSuggestion]) {
        self.init(
            count: suggestions.count,
            payees: suggestions.prefix(3).compactMap { $0.planned?.recipientName }.filter { !$0.isEmpty })
    }
}

public struct HomeTransactionPage: Equatable, Sendable {
    public let items: [OpenAPI.Transaction]
    public let total: Int
    public init(items: [OpenAPI.Transaction], total: Int) {
        self.items = items
        self.total = total
    }
}
