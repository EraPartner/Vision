import Foundation
public import VisionNativeCore

/// The native home service of ADR-275: the Home screen's `HomeService` served from the
/// in-process aggregation, forecast, figures, planned, transactions, accounts, categories
/// and settings areas — Swift values in and out, `DomainError` failures, no envelope, no
/// path, no status. The areas' route parsers still read a request value the service builds
/// from typed inputs (`InProcessRequest.make`, ADR-276), until each gets its typed core.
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

    /// The aggregations' query-item parsing cores remain on the parity envelope (ADR-276);
    /// the seam builds the request value directly — no envelope, no dispatch, no path.
    static func read(
        // lint:allow raw-id an OpenAPI operationId, not an entity identifier
        operationId: String, query: [URLQueryItem] = []
    ) -> InProcessRequest {
        InProcessRequest(
            operationId: operationId, method: .get, pathParameters: [:], queryItems: query, headers: [:], body: nil)
    }

    public func homeMonthly(currency: CurrencyCode, exclusions: InsightExclusions) async throws
        -> InsightMonthlySummary
    {
        try await call { session in
            let request = Self.read(
                operationId: "getMonthlySummary",
                query: Self.currencyItems(currency) + exclusions.queryItems)
            return try AggregationsArea.monthlySummary(session, request: request).data
                .decode(AggregationEnvelope<InsightMonthlySummary>.self).data
        }
    }

    public func homePace(currency: CurrencyCode) async throws -> HomeSpendingPace {
        try await call { session in
            let request = Self.read(operationId: "getAverageVsCurrent", query: Self.currencyItems(currency))
            return try AggregationsArea.averageVsCurrent(session, request: request).data
                .decode(AggregationEnvelope<HomeSpendingPace>.self).data
        }
    }

    public func homeBalances(currency: CurrencyCode) async throws -> HomeBankBalances {
        try await call { session in
            let request = Self.read(operationId: "getBankBalances", query: Self.currencyItems(currency))
            return try AggregationsArea.bankBalances(session, request: request, caches: caches).data
                .decode(AggregationEnvelope<HomeBankBalances>.self).data
        }
    }

    public func homeNetWorth(currency: CurrencyCode) async throws -> HomeNetWorth {
        try await call { session in
            let request = Self.read(operationId: "getNetWorth", query: Self.currencyItems(currency))
            return try InfoFiguresArea.netWorth(session, request: request).data.decode(HomeNetWorth.self)
        }
    }

    public func homeForecast(
        currency: CurrencyCode, exclusions: InsightExclusions, options: InsightForecastOptions
    ) async throws -> InsightForecast {
        try await call { session in
            let query = Self.currencyItems(currency) + exclusions.queryItems + options.queryItems
            if options.mode == .month {
                let request = Self.read(operationId: "getCashflowForecastMethods", query: query)
                return try ForecastRoutesArea.methods(session, request: request, caches: caches).data
                    .decode(AggregationEnvelope<InsightForecast>.self).data
            }
            let request = Self.read(operationId: "getCashflowForecastRolling", query: query)
            return try ForecastRoutesArea.rolling(session, request: request).data
                .decode(AggregationEnvelope<InsightForecast>.self).data
        }
    }

    public func homeForecastAccuracy() async throws -> InsightForecastAccuracy {
        try await call { session in
            let request = Self.read(
                operationId: "getCashflowForecastAccuracy",
                query: [URLQueryItem(name: "limit_months", value: "24")])
            return try ForecastRoutesArea.accuracy(session, request: request).data
                .decode(AggregationEnvelope<InsightForecastAccuracy>.self).data
        }
    }

    public func homeTransactionCount() async throws -> Int {
        try await call { session in
            let request = Self.read(operationId: "getTransactionCount")
            guard let count = try InfoArea.transactionCount(session, request: request).data
                .decode(JSONValue.self)["total_transactions"]?.intValue
            else { throw DomainError.internal("the transaction count lost its shape") }
            return count
        }
    }

    public func homeNeedsCategory() async throws -> Int {
        try await call { session in
            var query = TransactionsArea.ListQuery()
            query.filters.active = true
            query.uncategorised = true
            query.limit = JavaScriptInteger(value: 1)
            return try TransactionsArea.list(session, query).data.decode(OpenAPI.TransactionList.self).total
        }
    }

    public func homeTransactions(offset: Int, limit: Int) async throws -> HomeTransactionPage {
        try await call { session in
            var query = TransactionsArea.ListQuery()
            query.limit = JavaScriptInteger(value: Double(limit))
            query.offset = JavaScriptInteger(value: Double(offset))
            let page = try TransactionsArea.list(session, query).data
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
            var issues: [String] = []
            var filters = PlannedArea.Filters()
            filters.startDate = TransactionsArea.ymd(start, "start_date", &issues)
            filters.endDate = TransactionsArea.ymd(end, "end_date", &issues)
            filters.active = true
            if let issue = issues.first { throw BackendHTTPError.validation(issue) }
            let clamped = min(max(limit, 1), 5000)
            let page = try PlannedArea.getAll(session, filters, limit: clamped, offset: 0)
            return try JSONValue.array(page.0.map(\.json)).decode(OpenAPI.PlannedTransactionList.self).items
        }
    }

    public func homePlannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? {
        try await call { session in
            return try PlannedArea.totals(session, currency: currency.rawValue).data
                .decode(OpenAPI.PlannedTotals.self)
        }
    }

    public func homeAccountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals? {
        try await call { session in
            return try AccountsArea.accountTotals(session, target: currency.rawValue).data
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
            let (tree, legacy) = try await call { session in
                let tree = try CategoriesArea.tree(session).data
                    .decode(OpenAPIOperations.GetCategoryTree.Response.self).data
                let request = Self.read(
                    operationId: "getCategories",
                    query: [
                        URLQueryItem(name: "limit", value: "1000"),
                        URLQueryItem(name: "active", value: "false"),
                    ])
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
