public import Foundation

/// Financial aggregates decode directly into Decimal, before any chart converts them to
/// coordinates. The TypeScript aggregation service remains the source of every total.
public struct InsightMonth: Decodable, Equatable, Sendable, Identifiable {
    public let month: Int
    public let year: Int
    public let period_start: String
    public let period_end: String
    public let total_spending: Decimal
    public let total_income: Decimal
    public let net_amount: Decimal
    public let transaction_count: Int

    public init(
        month: Int, year: Int, period_start: String, period_end: String, total_spending: Decimal,
        total_income: Decimal, net_amount: Decimal, transaction_count: Int
    ) {
        self.month = month
        self.year = year
        self.period_start = period_start
        self.period_end = period_end
        self.total_spending = total_spending
        self.total_income = total_income
        self.net_amount = net_amount
        self.transaction_count = transaction_count
    }
    public var id: String { FixedText.month(year, month) }
}

public struct InsightMonthlySummary: Decodable, Equatable, Sendable {
    public let months: [InsightMonth]
    /// Transactions left out of the figures for want of a stored rate (ADR-216).
    public let unconverted_count: Int?

    public init(months: [InsightMonth], unconverted_count: Int? = nil) {
        self.months = months
        self.unconverted_count = unconverted_count
    }
    public var unconvertedCount: Int { unconverted_count ?? 0 }
    public var orderedMonths: [InsightMonth] { months.sorted { $0.id < $1.id } }
    public var latest: InsightMonth? { orderedMonths.last { $0.transaction_count > 0 } }
    /// The months a monthly average or count stands on, oldest first (`ObservedMonths`).
    public func observedMonths(currentPeriod: String) -> [InsightMonth] {
        ObservedMonths.of(
            orderedMonths, currentPeriod: currentPeriod, period: \.id, hasRecords: { $0.transaction_count > 0 })
    }
}

/// The one rule for "a typical month" in Statistics and the report, the span Home's pace card
/// divides by: from the first month with a record through the last complete one. The summary lists
/// every month of the asked range, so months before the ledger began and months still to come
/// would water an average down (A10-11). The running month counts only when it is all there is.
public enum ObservedMonths: Sendable {
    /// `months` oldest first, each with its `YYYY-MM` period.
    public static func of<Month>(
        _ months: [Month], currentPeriod: String, period: (Month) -> String, hasRecords: (Month) -> Bool
    ) -> [Month] {
        let recorded = months.drop { !hasRecords($0) }.filter { period($0) <= currentPeriod }
        let complete = recorded.filter { period($0) != currentPeriod }
        return complete.isEmpty ? recorded : complete
    }
}

public struct InsightDailyAmount: Decodable, Equatable, Sendable {
    public let date: String
    public let spending: Decimal
    public let income: Decimal

    public init(date: String, spending: Decimal, income: Decimal) {
        self.date = date
        self.spending = spending
        self.income = income
    }
}

public struct HomeSpendingPace: Decodable, Equatable, Sendable {
    public struct History: Decodable, Equatable, Sendable {
        public let avg_monthly_spending: Decimal
        public let months_counted: Int

        public init(avg_monthly_spending: Decimal, months_counted: Int) {
            self.avg_monthly_spending = avg_monthly_spending
            self.months_counted = months_counted
        }
    }
    public struct Current: Decodable, Equatable, Sendable {
        public let daily_data: [InsightDailyAmount]
        public let total_spending: Decimal
        public let days_elapsed: Int
        public let days_in_month: Int

        public init(
            daily_data: [InsightDailyAmount], total_spending: Decimal, days_elapsed: Int, days_in_month: Int
        ) {
            self.daily_data = daily_data
            self.total_spending = total_spending
            self.days_elapsed = days_elapsed
            self.days_in_month = days_in_month
        }
    }
    public struct Comparison: Decodable, Equatable, Sendable {
        public let projected_monthly_total: Decimal
        public let avg_monthly_spending: Decimal

        public init(projected_monthly_total: Decimal, avg_monthly_spending: Decimal) {
            self.projected_monthly_total = projected_monthly_total
            self.avg_monthly_spending = avg_monthly_spending
        }
    }
    public let past_6_months: History
    public let current_month: Current
    public let comparison: Comparison
    /// Transactions left out of the figures for want of a stored rate (ADR-216).
    public let unconverted_count: Int?

    public init(
        past_6_months: History, current_month: Current, comparison: Comparison, unconverted_count: Int? = nil
    ) {
        self.past_6_months = past_6_months
        self.current_month = current_month
        self.comparison = comparison
        self.unconverted_count = unconverted_count
    }
    public var unconvertedCount: Int { unconverted_count ?? 0 }
    public var income: Decimal { current_month.daily_data.reduce(0) { $0 + $1.income } }

    /// Fill days without activity with zero, preserving the web hero's spending staircase.
    public var cumulativeSpending: [InsightChartPoint] {
        let daily = Dictionary(grouping: current_month.daily_data) { Int($0.date.suffix(2)) ?? 0 }
        var total: Decimal = 0
        return (0...max(1, current_month.days_elapsed)).map { day in
            total += daily[day, default: []].reduce(0) { $0 + $1.spending }
            return InsightChartPoint(key: String(day), value: total)
        }
    }
}

public struct InsightChartPoint: Equatable, Sendable, Identifiable {
    public let key: String
    public let value: Decimal
    public var id: String { key }
    public init(key: String, value: Decimal) {
        self.key = key
        self.value = value
    }
}

public struct HomeBankBalances: Decodable, Equatable, Sendable {
    public struct Account: Decodable, Equatable, Sendable, Identifiable {
        public let account_id: AccountID
        public let bank_account: String
        public let display_name: String?
        public let balance: Decimal
        public let drift: Decimal?
        public let anchor_date: String?
        public let post_anchor_count: Int?
        public let transaction_count: Int
        public let last_transaction: String

        public init(
            account_id: AccountID, bank_account: String, display_name: String? = nil, balance: Decimal,
            drift: Decimal? = nil, anchor_date: String? = nil, post_anchor_count: Int? = nil,
            transaction_count: Int, last_transaction: String
        ) {
            self.account_id = account_id
            self.bank_account = bank_account
            self.display_name = display_name
            self.balance = balance
            self.drift = drift
            self.anchor_date = anchor_date
            self.post_anchor_count = post_anchor_count
            self.transaction_count = transaction_count
            self.last_transaction = last_transaction
        }
        public var id: AccountID { account_id }
        public var name: String { display_name.flatMap { $0.isEmpty ? nil : $0 } ?? bank_account }
    }
    public struct Point: Decodable, Equatable, Sendable {
        public let date: String
        public let balance: Decimal

        public init(date: String, balance: Decimal) {
            self.date = date
            self.balance = balance
        }
    }
    public let accounts: [Account]
    public let total_net_position: Decimal
    public let history: [String: [Point]]
    public let total_history: [Point]
    /// Currency partitions left out for want of a stored rate (ADR-216).
    public let unconverted_count: Int?

    public init(
        accounts: [Account], total_net_position: Decimal, history: [String: [Point]], total_history: [Point],
        unconverted_count: Int? = nil
    ) {
        self.accounts = accounts
        self.total_net_position = total_net_position
        self.history = history
        self.total_history = total_history
        self.unconverted_count = unconverted_count
    }
    public var unconvertedCount: Int { unconverted_count ?? 0 }
}

public struct HomeNetWorth: Decodable, Equatable, Sendable {
    public struct Current: Decodable, Equatable, Sendable {
        public let liquid: Decimal
        public let liabilities: Decimal
        public let investments: Decimal
        public let netWorth: Decimal

        public init(liquid: Decimal, liabilities: Decimal, investments: Decimal, netWorth: Decimal) {
            self.liquid = liquid
            self.liabilities = liabilities
            self.investments = investments
            self.netWorth = netWorth
        }
    }
    public let current: Current
    public let monthlyChange: Decimal
    public let monthlyChangePercent: Decimal
    public let snapshots: [Snapshot]
    /// Currencies of balances left out because no stored rate converts them (ADR-216).
    public let unconvertedCurrencies: [CurrencyCode]?

    public init(
        current: Current, monthlyChange: Decimal, monthlyChangePercent: Decimal, snapshots: [Snapshot],
        unconvertedCurrencies: [CurrencyCode]? = nil
    ) {
        self.current = current
        self.monthlyChange = monthlyChange
        self.monthlyChangePercent = monthlyChangePercent
        self.snapshots = snapshots
        self.unconvertedCurrencies = unconvertedCurrencies
    }
    public struct Snapshot: Decodable, Equatable, Sendable {
        public let date: String
        public let netWorth: Decimal

        public init(date: String, netWorth: Decimal) {
            self.date = date
            self.netWorth = netWorth
        }
    }
    public var assets: Decimal { current.liquid + current.investments }
    public var debt: Decimal { abs(current.liabilities) }
    public var hasData: Bool { assets != 0 || debt != 0 || !snapshots.isEmpty }
}

public struct InsightExclusions: Equatable, Sendable {
    public var categoryIds: [CategoryID]
    public var recipientIds: [RecipientID]
    /// Whether the configured exclusion scope covers the surface that resolved this value
    /// (`useExcludedIds().exclusionsApply`). The Statistics toggles show whenever it is true,
    /// even with nothing excluded; the ids alone only say what to filter.
    public var applies: Bool
    /// The categories below the excluded ones and the payees merged with them. The database
    /// leaves these out by itself; `includes` needs them listed.
    private var coveredCategoryIds: Set<CategoryID> = []
    private var coveredRecipientIds: Set<RecipientID> = []
    public init(categoryIds: [CategoryID] = [], recipientIds: [RecipientID] = [], applies: Bool = true) {
        self.categoryIds = Array(Set(categoryIds)).sorted()
        self.recipientIds = Array(Set(recipientIds)).sorted()
        self.applies = applies
    }
    /// The same exclusions, with every id they reach for `includes`.
    public func covering(categoryIds: [CategoryID], recipientIds: [RecipientID]) -> InsightExclusions {
        var covering = self
        covering.coveredCategoryIds = Set(categoryIds)
        covering.coveredRecipientIds = Set(recipientIds)
        return covering
    }
    public var isEmpty: Bool { categoryIds.isEmpty && recipientIds.isEmpty }
    public var queryItems: [URLQueryItem] {
        categoryIds.map { URLQueryItem(name: "excluded_category_ids", value: String($0.rawValue)) }
            + recipientIds.map { URLQueryItem(name: "excluded_recipient_ids", value: String($0.rawValue)) }
    }
    public func includes(_ row: OpenAPI.Transaction) -> Bool {
        !(row.categoryId.map { categoryIds.contains($0) || coveredCategoryIds.contains($0) } ?? false)
            && !(row.recipientId.map { recipientIds.contains($0) || coveredRecipientIds.contains($0) } ?? false)
    }
    public static func resolve(settings: JSONValue?, scope: String, hiddenIds: [CategoryID])
        -> InsightExclusions
    {
        let configuredScope = normalizedScope(settings)
        guard configuredScope == everywhere || configuredScope == scope else {
            return InsightExclusions(applies: false)
        }
        let ids: (String) -> [Int] = { key in
            guard let values = settings?[key]?.arrayValue,
                values.allSatisfy({ value in
                    switch value {
                    case .int, .double: return true
                    case .null, .bool, .string, .array, .object: return false
                    }
                })
            else { return [] }
            return values.compactMap(\.intValue)
        }
        let includeHidden = settings?["excludeHiddenCategories"]?.boolValue ?? true
        return InsightExclusions(
            categoryIds: ids("excludedCategoryIds").map { CategoryID(rawValue: $0) } + (includeHidden ? hiddenIds : []),
            recipientIds: ids("excludedRecipientIds").map { RecipientID(rawValue: $0) })
    }
    /// The scope that leaves the rows out of every screen.
    private static let everywhere = "everywhere"
    public static func normalizedScope(_ settings: JSONValue?) -> String {
        let raw = settings?["exclusionScope"]?.stringValue ?? everywhere
        return [everywhere, "dashboard", "statistics"].contains(raw) ? raw : everywhere
    }
}

public struct InsightWidget: Equatable, Sendable, Identifiable {
    public let id: String
    public let labelKey: String
    public let descriptionKey: String?
    public let defaultVisible: Bool
    public init(
        _ id: String, _ key: String, defaultVisible: Bool = true, descriptionKey: String? = nil
    ) {
        self.id = id
        self.labelKey = key
        self.defaultVisible = defaultVisible
        self.descriptionKey = descriptionKey
    }
    public static let home: [InsightWidget] = [
        InsightWidget("hero", "dashboard.hero"), InsightWidget("attention", "dashboard.attention"),
        InsightWidget("netWorth", "dashboard.netWorth"),
        InsightWidget("upcoming", "dashboard.upcoming"),
        InsightWidget("accounts", "dashboard.accounts"),
        InsightWidget("statCards", "dashboard.statCards", defaultVisible: false),
        InsightWidget("bankBalances", "dashboard.bankBalances", defaultVisible: false),
        InsightWidget("monthlyTrends", "dashboard.monthlyTrends"),
        InsightWidget("categoryPie", "dashboard.categoryDistribution"),
        InsightWidget("cashflowComparison", "dashboard.cashFlowComparison"),
        InsightWidget("recentTransactions", "dashboard.recentTransactions"),
    ]
}

/// Keeps unrelated pages and future widget ids when saving a single page's choices.
public struct InsightWidgetVisibility: Equatable, Sendable {
    public var pages: [String: JSONValue]
    public init(_ raw: JSONValue?) { pages = raw?.objectValue ?? [:] }
    public func isVisible(_ widget: InsightWidget, page: String) -> Bool {
        pages[page]?[widget.id]?.boolValue ?? widget.defaultVisible
    }
    public mutating func set(_ id: String, visible: Bool, page: String) {
        var values = pages[page]?.objectValue ?? [:]
        values[id] = .bool(visible)
        pages[page] = .object(values)
    }
    public mutating func reset(page: String) { pages.removeValue(forKey: page) }
    public var json: JSONValue { .object(pages) }
    /// Saves `value`, which already holds `change`. All pages share this one setting, so another
    /// page may have written it since `expected` was read: then the change goes onto the stored
    /// value and is saved once more.
    @MainActor static func save(
        _ value: InsightWidgetVisibility, change: (inout InsightWidgetVisibility) -> Void, expected: JSONValue,
        read: () async throws -> OpenAPI.Setting,
        write: (_ value: JSONValue, _ expected: JSONValue) async throws -> OpenAPI.Setting
    ) async throws -> OpenAPI.Setting {
        do {
            return try await write(value.json, expected)
        } catch {
            guard case .conflict? = error as? DomainError else { throw error }
            let current = try await read()
            guard isValidSetting(current.value), current.expected.json != expected else { throw error }
            var merged = InsightWidgetVisibility(current.value)
            change(&merged)
            return try await write(merged.json, current.expected.json)
        }
    }
    /// useWidgetVisibility's read check: absent, or pages of boolean flags. Anything else is
    /// unknown saved data that must neither load nor be overwritten.
    public static func isValidSetting(_ raw: JSONValue) -> Bool {
        if raw == .null { return true }
        guard let pages = raw.objectValue else { return false }
        return pages.values.allSatisfy { page in
            page.objectValue.map { $0.values.allSatisfy { $0.boolValue != nil } } ?? false
        }
    }
}

/// Routes share the web URL contract; a drill keeps complete calendar-month boundaries.
public enum InsightsRoutes: Sendable {
    public static let home = "/"
    public static let statistics = "/statistics"

    /// Spending pace covers only elapsed days. A cached response can still describe
    /// the previous month just after midnight.
    public static func paceDrill(
        _ pace: HomeSpendingPace, today: CalendarDay, type: TransactionTypeFilter, label: String
    ) -> Destination? {
        let current = pace.current_month
        let date = current.daily_data.compactMap { CalendarDay($0.date) }.max() ?? today
        guard let start = CalendarDay(year: date.year, month: date.month, day: 1),
            let end = CalendarDay(year: date.year, month: date.month, day: current.days_elapsed)
        else { return nil }
        var filters = TransactionFilters()
        filters.transactionType = type
        filters.startDate = start
        filters.endDate = end
        filters.filterLabel = label
        return .transactions(.init(filters: filters))
    }

    /// `month` alone gives that month; with `through`, the span from `month` to `through`. A list
    /// without months can take plain `dates`.
    public static func drill(
        month: InsightMonth? = nil, through last: InsightMonth? = nil, type: String? = nil,
        categoryIds: [CategoryID] = [], uncategorised: Bool = false, recipientId: RecipientID? = nil,
        label: String? = nil, dates: (startDate: String?, endDate: String?) = (nil, nil)
    ) -> Destination {
        var filters = TransactionFilters()
        filters.startDate = dates.startDate.flatMap { CalendarDay($0) }
        filters.endDate = dates.endDate.flatMap { CalendarDay($0) }
        if let month {
            filters.startDate = CalendarDay(String(month.period_start.prefix(10)))
            filters.endDate = CalendarDay(String((last ?? month).period_end.prefix(10)))
        }
        filters.transactionType = type.flatMap(TransactionTypeFilter.init(rawValue:))
        if categoryIds.count == 1 {
            filters.categoryId = categoryIds[0]
        } else if !categoryIds.isEmpty {
            filters.categoryIds = categoryIds
        }
        filters.uncategorised = uncategorised
        filters.recipientId = recipientId
        filters.filterLabel = label.flatMap { $0.isEmpty ? nil : $0 }
        return .transactions(.init(filters: filters))
    }
}
