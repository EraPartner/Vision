public import Foundation

/// Specializes the OpenAPI operation's untyped aggregation data without changing its
/// endpoint or the API client's envelope, authorization, retry, or error behavior.
public struct InsightRequest<Operation: APIOperation, Value: Decodable & Sendable>: APIOperation {
    public typealias Response = Value
    public static var operationId: String { Operation.operationId }  // lint:allow raw-id OpenAPI operation name, not an entity id
    public static var method: HTTPMethod { Operation.method }
    public static var pathTemplate: String { Operation.pathTemplate }
    public let operation: Operation
    public let queryItems: [URLQueryItem]
    public let bodyOverride: Data?
    public var path: String { operation.path }
    public var contentType: String { operation.contentType }
    public func encodedBody() throws -> Data? {
        if let bodyOverride { return bodyOverride }
        return try operation.encodedBody()
    }
    public init(_ operation: Operation, query: [URLQueryItem], bodyOverride: Data? = nil) {
        self.operation = operation
        self.queryItems = query
        self.bodyOverride = bodyOverride
    }
}

/// `/api/aggregations/*` answer `{ data, meta }` inside the transport envelope (the calc
/// layer's buildEnvelope; packages/types/src/contracts/aggregations.ts), so the payload is
/// one level deeper than for other endpoints.
public struct AggregationEnvelope<Value: Decodable & Sendable>: Decodable, Sendable {
    public let data: Value

    public init(data: Value) { self.data = data }
}

extension AggregationEnvelope: Equatable where Value: Equatable {}

extension APIClient {
    /// Sends an aggregation operation and returns the payload inside its `{ data, meta }`.
    func sendAggregation<Operation: APIOperation, Value: Decodable & Sendable>(
        _ operation: Operation, query: [URLQueryItem]
    ) async throws -> Value {
        try await send(InsightRequest<Operation, AggregationEnvelope<Value>>(operation, query: query)).data
    }
}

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

extension APIClient: HomeService {
    public func homeMonthly(currency: CurrencyCode, exclusions: InsightExclusions) async throws
        -> InsightMonthlySummary
    {
        try await sendAggregation(
            OpenAPIOperations.GetMonthlySummary(),
            query: currencyItems(currency) + exclusions.queryItems)
    }
    public func homePace(currency: CurrencyCode) async throws -> HomeSpendingPace {
        try await sendAggregation(
            OpenAPIOperations.GetAverageVsCurrent(), query: currencyItems(currency))
    }
    public func homeBalances(currency: CurrencyCode) async throws -> HomeBankBalances {
        try await sendAggregation(
            OpenAPIOperations.GetBankBalances(), query: currencyItems(currency))
    }
    public func homeNetWorth(currency: CurrencyCode) async throws -> HomeNetWorth {
        try await send(
            InsightRequest<OpenAPIOperations.GetNetWorth, HomeNetWorth>(
                OpenAPIOperations.GetNetWorth(), query: currencyItems(currency)))
    }
    public func homeForecast(
        currency: CurrencyCode, exclusions: InsightExclusions, options: InsightForecastOptions
    ) async throws -> InsightForecast {
        let query = currencyItems(currency) + exclusions.queryItems + options.queryItems
        if options.mode == .month {
            return try await sendAggregation(
                OpenAPIOperations.GetCashflowForecastMethods(), query: query)
        }
        return try await sendAggregation(
            OpenAPIOperations.GetCashflowForecastRolling(), query: query)
    }
    public func homeTransactionCount() async throws -> Int {
        let result = try await send(OpenAPIOperations.GetTransactionCount())
        guard let count = result["total_transactions"]?.intValue else {
            throw APIError.contract(
                APIContractError(
                    endpoint: "/api/info/transaction-count", issues: ["total_transactions: required integer"])
            )
        }
        return count
    }
    public func homeForecastAccuracy() async throws -> InsightForecastAccuracy {
        try await sendAggregation(
            OpenAPIOperations.GetCashflowForecastAccuracy(),
            query: [URLQueryItem(name: "limit_months", value: "24")])
    }
    public func homeNeedsCategory() async throws -> Int {
        try await send(OpenAPIOperations.GetTransactions(limit: 1, active: true, uncategorised: true))
            .total
    }
    public func homeTransactions(offset: Int, limit: Int) async throws -> HomeTransactionPage {
        let page = try await send(OpenAPIOperations.GetTransactions(limit: limit, offset: offset))
        return HomeTransactionPage(items: page.items, total: page.total)
    }
    public func homeAccounts() async throws -> [OpenAPI.Account] {
        try await send(OpenAPIOperations.GetAccounts(active: "all")).items
    }
    public func homePlanned(start: String, end: String, limit: Int) async throws -> [OpenAPI
        .PlannedTransaction]
    {
        let operation = OpenAPIOperations.GetPlannedTransactions(limit: limit, active: true)
        return try await send(
            InsightRequest<
                OpenAPIOperations.GetPlannedTransactions, OpenAPIOperations.GetPlannedTransactions.Response
            >(
                operation,
                query: operation.queryItems + [
                    URLQueryItem(name: "start_date", value: start),
                    URLQueryItem(name: "end_date", value: end),
                ])
        ).items
    }
    public func homePlannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? {
        try await send(OpenAPIOperations.GetPlannedTotals(currency: currency))
    }
    public func homeAccountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals? {
        try await send(OpenAPIOperations.GetAccountTotals(currency: currency))
    }
    public func homeMatchCount() async throws -> Int { try await matchSuggestions().count }
    public func homeMatches() async throws -> HomeMatches {
        HomeMatches(suggestions: try await matchSuggestions())
    }
    public func homeExclusions(scope: String) async throws -> InsightExclusions {
        let value = try await setting(key: .dashboardSettings).value
        let exclusionScope = InsightExclusions.normalizedScope(value)
        if exclusionScope == "everywhere" || exclusionScope == scope {
            for key in ["excludedCategoryIds", "excludedRecipientIds"] {
                if let values = value[key]?.arrayValue,
                    values.allSatisfy({ item in
                        switch item {
                        case .int, .double: return true
                        default: return false
                        }
                    }),
                    values.contains(where: { $0.intValue == nil })
                {
                    throw APIError.invalidRequest("\(key): expected integer ids")
                }
            }
        }
        let needsHidden =
            (exclusionScope == "everywhere" || exclusionScope == scope)
            && (value["excludeHiddenCategories"]?.boolValue ?? true)
        var hidden: [CategoryID] = []
        if needsHidden {
            async let tree = send(
                InsightRequest<OpenAPIOperations.GetCategoryTree, InsightCategoryTree>(
                    OpenAPIOperations.GetCategoryTree(), query: []))
            let operation = OpenAPIOperations.GetCategories(limit: 1000)
            async let legacy = send(
                InsightRequest<OpenAPIOperations.GetCategories, OpenAPIOperations.GetCategories.Response>(
                    operation, query: operation.queryItems + [URLQueryItem(name: "active", value: "false")]))
            hidden =
                try await tree.items.filter { !$0.isActive }.map(\.id)
                + legacy.items.filter { !$0.isActive }.map(\.id)
        }
        return InsightExclusions.resolve(settings: value, scope: scope, hiddenIds: hidden)
    }
    public func homeWidgetSetting() async throws -> OpenAPI.Setting {
        try Self.validWidgets(try await setting(key: .widgetVisibility))
    }
    public func saveHomeWidgets(_ value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try Self.validWidgets(try await saveSetting(key: .widgetVisibility, value: value, expected: expected))
    }
    private static func validWidgets(_ record: OpenAPI.Setting) throws -> OpenAPI.Setting {
        guard InsightWidgetVisibility.isValidSetting(record.value) else {
            throw APIError.contract(
                APIContractError(
                    endpoint: "/api/settings/widget_visibility", issues: ["value: invalid widget visibility setting"]))
        }
        return record
    }
    private func currencyItems(_ code: CurrencyCode) -> [URLQueryItem] {
        [URLQueryItem(name: "currency", value: code.rawValue)]
    }
}

/// Required exclusion metadata: a malformed tree must never become an empty hidden-category list.
private struct InsightCategoryTree: Decodable, Sendable {
    let items: [OpenAPI.CategoryNode]
    let total: Int
}
