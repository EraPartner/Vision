import Foundation
public import VisionNativeCore

/// The native home service of ADR-275: the Home screen's `HomeService` served from the
/// in-process aggregation, forecast, figures, planned, transactions, accounts, categories
/// and settings areas — Swift values in and out, `DomainError` failures, no envelope, no
/// path, no status. The aggregation reads take their typed options directly (ADR-276); the
/// query-item parses stay on the parity envelope.
public struct BackendHomeService: Sendable, HomeService {
    let scope: ServiceScope
    let caches: BackendResponseCaches

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, caches: dependencies.caches)
    }

    init(database: BackendDatabase, caches: BackendResponseCaches) {
        scope = ServiceScope(database)
        self.caches = caches
    }

    // MARK: - HomeService

    public func homeMonthly(currency: CurrencyCode, exclusions: InsightExclusions) async throws
        -> InsightMonthlySummary
    {
        try await read { session in
            let (data, _) = try AggregationsArea.monthlySummaryData(
                session, target: currency.rawValue,
                excludedCategoryIds: exclusions.categoryIds.map(\.rawValue),
                excludedRecipientIds: exclusions.recipientIds.map(\.rawValue),
                startDate: nil, endDate: nil, allTime: false)
            return try WireValue.object(data).envelopeValue.decode(InsightMonthlySummary.self)
        }
    }

    public func homePace(currency: CurrencyCode) async throws -> HomeSpendingPace {
        try await read { session in
            try AggregationsArea.averageVsCurrent(session, target: currency.rawValue).data
                .decode(AggregationEnvelope<HomeSpendingPace>.self).data
        }
    }

    public func homeBalances(currency: CurrencyCode) async throws -> HomeBankBalances {
        try await read { session in
            try AggregationsArea.bankBalances(session, target: currency.rawValue, caches: caches).data
                .decode(AggregationEnvelope<HomeBankBalances>.self).data
        }
    }

    public func homeNetWorth(currency: CurrencyCode) async throws -> HomeNetWorth {
        try await read { session in
            try InfoFiguresArea.netWorth(session, target: currency.rawValue, page: nil, caches: caches).data
                .decode(HomeNetWorth.self)
        }
    }

    public func homeForecast(
        currency: CurrencyCode, exclusions: InsightExclusions, options: InsightForecastOptions
    ) async throws -> InsightForecast {
        try await read { session in
            let includeBacktest = options.mode == .month || options.diagnostics
            if options.mode == .month {
                let month = Self.monthOptions(currency: currency, exclusions: exclusions, options: options)
                return try ForecastRoutesArea.methods(session, options: month, caches: caches).data
                    .decode(AggregationEnvelope<InsightForecast>.self).data
            }
            let rolling = CashflowForecast.RollingOptions(
                excludedCategoryIds: exclusions.categoryIds.map(\.rawValue),
                excludedRecipientIds: exclusions.recipientIds.map(\.rawValue),
                targetCurrency: currency.rawValue,
                includePlanned: options.includePlanned,
                historyMonths: 36,
                daysBack: options.rollingDays,
                daysForward: options.rollingDays,
                mcPaths: 500,
                mcPercentiles: [25, 75],
                includeBacktest: includeBacktest)
            return try ForecastRoutesArea.rolling(session, options: rolling, caches: caches).data
                .decode(AggregationEnvelope<InsightForecast>.self).data
        }
    }

    /// The month forecast Home asks for. The warmup prepares the same one.
    static func monthOptions(
        currency: CurrencyCode, exclusions: InsightExclusions, options: InsightForecastOptions
    ) -> CashflowForecast.MonthOptions {
        CashflowForecast.MonthOptions(
            excludedCategoryIds: exclusions.categoryIds.map(\.rawValue),
            excludedRecipientIds: exclusions.recipientIds.map(\.rawValue),
            targetCurrency: currency.rawValue,
            includePlanned: options.includePlanned,
            historyMonths: 36,
            mcPaths: 500,
            mcPercentiles: [25, 75],
            includeBacktest: true)
    }

    public func homeForecastAccuracy() async throws -> InsightForecastAccuracy {
        try await read { session in
            try ForecastRoutesArea.accuracy(session, limitMonths: 24, userId: "anonymous").data  // lint:allow string-literal-compare the in-process caller's fixed actor label
                .decode(AggregationEnvelope<InsightForecastAccuracy>.self).data
        }
    }

    public func homeTransactionCount() async throws -> Int {
        try await call { session in
            guard let count = try InfoArea.transactionCount(session, account: nil).data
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
            return try TransactionsArea.uncategorisedCount(session, query)
        }
    }

    public func homeTransactions(offset: Int, limit: Int) async throws -> HomeTransactionPage {
        try await call { session in
            var query = TransactionsArea.ListQuery()
            query.limit = IntegralDouble(value: Double(limit))
            query.offset = IntegralDouble(value: Double(offset))
            let page = try TransactionsArea.list(session, query).data
                .decode(OpenAPI.TransactionList.self)
            return HomeTransactionPage(items: page.items, total: page.total)
        }
    }

    public func homeAccounts() async throws -> [OpenAPI.Account] {
        try await call { session in
            let page = try AccountsArea.list(session, active: QueryInput.activeOrAll("all"), page: nil, caches: caches)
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
            return try JSONValue.array(page.0.map(\.json)).decode([OpenAPI.PlannedTransaction].self)
        }
    }

    public func homeCalculation(currency: CurrencyCode) async throws -> PlannedCalculation? {
        try await call { session in
            var lines: PlannedArea.Contributions? = .init()
            let result = try PlannedArea.totals(session, currency: currency.rawValue, contributions: &lines)
            return PlannedCalculation(
                totals: try result.data.decode(OpenAPI.PlannedTotals.self), restOfMonth: lines?.restOfMonth,
                records: lines?.records ?? [])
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
            return try AccountsArea.accountTotals(session, target: currency.rawValue, caches: caches).data
                .decode(OpenAPI.AccountTotals.self)
        }
    }

    public func homeMatchCount() async throws -> Int {
        try await perform {
            try await matchSuggestions().count
        }
    }

    public func homeMatches() async throws -> HomeMatches {
        try await perform {
            HomeMatches(suggestions: try await matchSuggestions())
        }
    }

    public func homeExclusions(scope: String) async throws -> InsightExclusions {
        try await perform {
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
                let (tree, legacy) = try await run { session in
                    // The area answers the envelope's `data` (`{ items, total }`), not the envelope,
                    // which needs `ok` (Astra report 9 #15).
                    let tree = try CategoriesArea.tree(session).data
                        .decode(OpenAPI.CategoryTreeEnvelope.Data.self)
                    let filters = CategoriesArea.ListFilters(
                        general: nil, detail: nil, search: nil, active: false,
                        page: PageParams(limit: IntegralDouble(value: 1000), offset: IntegralDouble(value: 0)))
                    let legacy = try CategoriesArea.list(session, filters)
                        .data.decode(OpenAPIOperations.GetCategories.Response.self)
                    return (tree, legacy)
                }
                hidden =
                    tree.items.filter { !$0.isActive }.map(\.id)
                    + legacy.items.filter { !$0.isActive }.map(\.id)
            }
            let exclusions = InsightExclusions.resolve(settings: value, scope: scope, hiddenIds: hidden)
            return try await run { try AggregationsArea.covering(exclusions, $0) }
        }
    }

    public func homeWidgetSetting() async throws -> OpenAPI.Setting {
        try await perform {
            try Self.validWidgets(await setting(key: .widgetVisibility))
        }
    }

    public func saveHomeWidgets(_ value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await perform {
            try Self.validWidgets(try await saveSetting(key: .widgetVisibility, value: value, expected: expected))
        }
    }

    // MARK: - The seam's helpers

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
        try await run { session in
            try PlannedArea.matchSuggestions(session).data
                .decode(OpenAPIOperations.GetPlannedMatchSuggestions.Response.self).items
        }
    }

    /// The settings reads of the planned service, on the same settings area.
    private func setting(key: SettingKey) async throws -> OpenAPI.Setting {
        try await run { session in
            guard try SettingsArea.get(session, key: key.rawValue).objectValue != nil else {
                throw DomainError.internal("the setting record lost its shape")
            }
            return try SettingsArea.get(session, key: key.rawValue).envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    private func saveSetting(key: SettingKey, value: JSONValue, expected: JSONValue) async throws
        -> OpenAPI.Setting
    {
        try await run { session in
            try SettingsArea.checkWriteKey(key.rawValue)
            let valueJSON = WireValue(value)
            let expectedJSON = WireValue(expected)
            guard let baseline = SettingsArea.Expectation(expectedJSON)
            else { throw DomainError.validation("Missing or invalid expected setting baseline") }
            let validated = try SettingsArea.validate(key: key.rawValue, value: valueJSON)
            // One write: a second `replace` with the same baseline would conflict with the first
            // and report a failure for a save that landed (Astra report 9 #6).
            let saved = try SettingsArea.replace(session, key: key.rawValue, value: validated, expected: baseline)
            guard saved.objectValue != nil
            else { throw DomainError.internal("the saved setting record lost its shape") }
            return try saved.envelopeValue.decode(OpenAPI.Setting.self)
        }
    }
}
