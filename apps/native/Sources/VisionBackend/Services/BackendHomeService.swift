import Foundation
public import VisionNativeCore

/// The native home service of ADR-275: the Home screen's `HomeService` served from the
/// in-process aggregation, forecast, figures, planned, transactions, accounts, categories
/// and settings areas — Swift values in and out, `DomainError` failures, no envelope, no
/// path, no status. The areas' route parsers still read a request value the service builds
/// from typed inputs (`NativeRequest`), until each gets its typed core.
public struct BackendHomeService: Sendable, HomeService {
    let database: BackendDatabase
    let caches: BackendResponseCaches

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, caches: dependencies.caches)
    }

    init(database: BackendDatabase, caches: BackendResponseCaches) {
        self.database = database
        self.caches = caches
    }

    // MARK: - HomeService

    public func homeMonthly(currency: CurrencyCode, exclusions: InsightExclusions) async throws
        -> InsightMonthlySummary
    {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetMonthlySummary(),
                query: Self.currencyItems(currency) + exclusions.queryItems)
            return try AggregationsArea.monthlySummary(session, request: request).data
                .decode(AggregationEnvelope<InsightMonthlySummary>.self).data
        }
    }

    public func homePace(currency: CurrencyCode) async throws -> HomeSpendingPace {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetAverageVsCurrent(), query: Self.currencyItems(currency))
            return try AggregationsArea.averageVsCurrent(session, request: request).data
                .decode(AggregationEnvelope<HomeSpendingPace>.self).data
        }
    }

    public func homeBalances(currency: CurrencyCode) async throws -> HomeBankBalances {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetBankBalances(), query: Self.currencyItems(currency))
            return try AggregationsArea.bankBalances(session, request: request, caches: caches).data
                .decode(AggregationEnvelope<HomeBankBalances>.self).data
        }
    }

    public func homeNetWorth(currency: CurrencyCode) async throws -> HomeNetWorth {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetNetWorth(), query: Self.currencyItems(currency))
            return try InfoFiguresArea.netWorth(session, request: request).data.decode(HomeNetWorth.self)
        }
    }

    public func homeForecast(
        currency: CurrencyCode, exclusions: InsightExclusions, options: InsightForecastOptions
    ) async throws -> InsightForecast {
        try await call { session in
            let query = Self.currencyItems(currency) + exclusions.queryItems + options.queryItems
            if options.mode == .month {
                let request = try NativeRequest.make(OpenAPIOperations.GetCashflowForecastMethods(), query: query)
                return try ForecastRoutesArea.methods(session, request: request, caches: caches).data
                    .decode(AggregationEnvelope<InsightForecast>.self).data
            }
            let request = try NativeRequest.make(OpenAPIOperations.GetCashflowForecastRolling(), query: query)
            return try ForecastRoutesArea.rolling(session, request: request).data
                .decode(AggregationEnvelope<InsightForecast>.self).data
        }
    }

    public func homeForecastAccuracy() async throws -> InsightForecastAccuracy {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetCashflowForecastAccuracy(),
                query: [URLQueryItem(name: "limit_months", value: "24")])
            return try ForecastRoutesArea.accuracy(session, request: request).data
                .decode(AggregationEnvelope<InsightForecastAccuracy>.self).data
        }
    }

    public func homeTransactionCount() async throws -> Int {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetTransactionCount())
            guard let count = try InfoArea.transactionCount(session, request: request).data
                .decode(JSONValue.self)["total_transactions"]?.intValue
            else { throw DomainError.internal("the transaction count lost its shape") }
            return count
        }
    }

    public func homeNeedsCategory() async throws -> Int {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetTransactions(limit: 1, active: true, uncategorised: true))
            return try TransactionsArea.list(session, try TransactionsArea.listQuery(request)).data
                .decode(OpenAPI.TransactionList.self).total
        }
    }

    public func homeTransactions(offset: Int, limit: Int) async throws -> HomeTransactionPage {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetTransactions(limit: limit, offset: offset))
            let page = try TransactionsArea.list(session, try TransactionsArea.listQuery(request)).data
                .decode(OpenAPI.TransactionList.self)
            return HomeTransactionPage(items: page.items, total: page.total)
        }
    }

    public func homeAccounts() async throws -> [OpenAPI.Account] {
        try await call { session in
            let page = try AccountsArea.list(session, active: QueryInput.activeOrAll("all"), page: nil)
            return try Self.items(of: page).decode([OpenAPI.Account].self)
        }
    }

    public func homePlanned(start: String, end: String, limit: Int) async throws -> [OpenAPI
        .PlannedTransaction]
    {
        try await call { session in
            let operation = OpenAPIOperations.GetPlannedTransactions(limit: limit, active: true)
            let request = try NativeRequest.make(
                operation,
                query: operation.queryItems + [
                    URLQueryItem(name: "start_date", value: start),
                    URLQueryItem(name: "end_date", value: end),
                ])
            let query = try PlannedArea.listQuery(request)
            let clamped = JavaScriptInteger.clamped(request.query("limit"), min: 1, max: 5000, fallback: 50)
            let offset = JavaScriptInteger.clamped(request.query("offset"), min: 0, fallback: 0)
            let page = try PlannedArea.getAll(session, query, limit: clamped.intValue, offset: offset.intValue)
            return try JSONValue.array(page.0.map(\.json)).decode(OpenAPI.PlannedTransactionList.self).items
        }
    }

    public func homePlannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetPlannedTotals(currency: currency))
            return try PlannedArea.totals(session, currency: try PlannedArea.totalsCurrency(request)).data
                .decode(OpenAPI.PlannedTotals.self)
        }
    }

    public func homeAccountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals? {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetAccountTotals(currency: currency))
            return try AccountsArea.accountTotals(session, request: request).data
                .decode(OpenAPI.AccountTotals.self)
        }
    }

    public func homeMatchCount() async throws -> Int {
        try await matchSuggestions().count
    }

    public func homeMatches() async throws -> HomeMatches {
        HomeMatches(suggestions: try await matchSuggestions())
    }

    public func homeExclusions(scope: String) async throws -> InsightExclusions {
        let value = try await setting(key: .dashboardSettings).value
        let exclusionScope = InsightExclusions.normalizedScope(value)
        if exclusionScope == "everywhere" || exclusionScope == scope {  // lint:allow string-literal-compare the settings document's scope key, as the web reads it
            for key in ["excludedCategoryIds", "excludedRecipientIds"] {
                if let values = value[key]?.arrayValue,
                    values.allSatisfy({ item in
                        switch item {
                        case .int, .double: return true
                        default: return false  // lint:allow switch-default the settings document's untyped ids, only numbers count
                        }
                    }),
                    values.contains(where: { $0.intValue == nil })
                {
                    throw DomainError.validation("\(key): expected integer ids")
                }
            }
        }
        let needsHidden =
            (exclusionScope == "everywhere" || exclusionScope == scope)  // lint:allow string-literal-compare the settings document's scope key, as the web reads it
            && (value["excludeHiddenCategories"]?.boolValue ?? true)
        var hidden: [CategoryID] = []
        if needsHidden {
            let operation = OpenAPIOperations.GetCategories(limit: 1000)
            let (tree, legacy) = try await call { session in
                let tree = try CategoriesArea.tree(session).data
                    .decode(OpenAPIOperations.GetCategoryTree.Response.self).data
                let request = try NativeRequest.make(
                    operation,
                    query: operation.queryItems + [URLQueryItem(name: "active", value: "false")])
                let legacy = try CategoriesArea.list(
                    session, try CategoriesArea.listFilters(request)
                ).data.decode(OpenAPIOperations.GetCategories.Response.self)
                return (tree, legacy)
            }
            hidden =
                (tree?.items ?? []).filter { !$0.isActive }.map(\.id)
                + legacy.items.filter { !$0.isActive }.map(\.id)
        }
        return InsightExclusions.resolve(settings: value, scope: scope, hiddenIds: hidden)
    }

    public func homeWidgetSetting() async throws -> OpenAPI.Setting {
        try Self.validWidgets(await setting(key: .widgetVisibility))
    }

    public func saveHomeWidgets(_ value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try Self.validWidgets(try await saveSetting(key: .widgetVisibility, value: value, expected: expected))
    }

    // MARK: - The seam's helpers

    private static func currencyItems(_ code: CurrencyCode) -> [URLQueryItem] {
        [URLQueryItem(name: "currency", value: code.rawValue)]
    }

    private static func validWidgets(_ record: OpenAPI.Setting) throws -> OpenAPI.Setting {
        guard InsightWidgetVisibility.isValidSetting(record.value) else {
            throw DomainError.internal("the widget visibility setting lost its shape")
        }
        return record
    }

    private static func items(of page: HandlerResult) throws -> JSONValue {
        guard let items = page.data.objectValue?["items"] else {
            throw DomainError.internal("the accounts page lost its shape")
        }
        return items
    }

    private func matchSuggestions() async throws -> [PlannedMatchSuggestion] {
        try await call { session in
            try PlannedArea.matchSuggestions(session).data
                .decode(OpenAPIOperations.GetPlannedMatchSuggestions.Response.self).items
        }
    }

    /// The settings reads of the planned service, on the same settings area.
    private func setting(key: SettingKey) async throws -> OpenAPI.Setting {
        try await call { session in
            guard try SettingsArea.get(session, key: key.rawValue).objectValue != nil else {
                throw DomainError.internal("the setting record lost its shape")
            }
            return try SettingsArea.get(session, key: key.rawValue).envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    private func saveSetting(key: SettingKey, value: JSONValue, expected: JSONValue) async throws
        -> OpenAPI.Setting
    {
        try await call { session in
            try SettingsArea.checkWriteKey(key.rawValue)
            guard let valueJSON = JSValue.parse(try APIBody.encode(value)),
                let expectedJSON = JSValue.parse(try APIBody.encode(expected)),
                let baseline = SettingsArea.Expectation(expectedJSON)
            else { throw DomainError.validation("Missing or invalid expected setting baseline") }
            let validated = try SettingsArea.validate(key: key.rawValue, value: valueJSON)
            guard try SettingsArea.replace(session, key: key.rawValue, value: validated, expected: baseline).objectValue
                != nil
            else { throw DomainError.internal("the saved setting record lost its shape") }
            return try SettingsArea.replace(session, key: key.rawValue, value: validated, expected: baseline)
                .envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }
}
