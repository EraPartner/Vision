public import Foundation

public enum StatisticsWindow: String, Sendable, CaseIterable {
    case rolling24 = "24m"
    case all

    /// `?window=`: All time is the default (ADR-266); only `24m` picks the rolling window, so
    /// older `?window=all` links still open All time.
    public init(routeValue: String?) {
        self = routeValue == Self.rolling24.rawValue ? .rolling24 : .all
    }

    /// The `?window=` value for this window; `nil` (no parameter) for the default.
    public var routeValue: String? { self == .rolling24 ? rawValue : nil }

    public func queryItems(now: Date, calendar zone: Calendar, includeAllTime: Bool = false) -> [URLQueryItem] {
        if self == .all { return includeAllTime ? [URLQueryItem(name: "all_time", value: "true")] : [] }
        let (startDate, endDate) = dateBounds(now: now, calendar: zone)
        return [
            URLQueryItem(name: "start_date", value: startDate),
            URLQueryItem(name: "end_date", value: endDate),
        ]
    }

    /// The same window's typed bounds (ADR-275): the Gregorian `YYYY-MM-DD` period the
    /// aggregation cores take directly, `nil` bounds for All time.
    public func dateBounds(now: Date, calendar zone: Calendar) -> (startDate: String?, endDate: String?) {
        if self == .all { return (nil, nil) }
        // The API takes Gregorian days whatever calendar the Mac uses (Astra report 1, finding 43).
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone.timeZone
        let startOfMonth = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        let start = calendar.date(byAdding: .month, value: -23, to: startOfMonth) ?? startOfMonth
        // The last month is the whole current month, as in All time: a transaction known ahead for
        // later this month is in both windows.
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: startOfMonth) ?? now
        let end = calendar.date(byAdding: .day, value: -1, to: nextMonth) ?? now
        return (Self.day(start, calendar: calendar), Self.day(end, calendar: calendar))
    }
    public static func day(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// `formatPeriodLabel` and `formatPeriodShort` (features/statistics/statisticsUtils.ts): a
/// `YYYY-MM` period as `MMM yyyy` or `MMM yy` in the app language; anything else unchanged.
public enum StatisticsPeriodFormat: Sendable {
    public static func label(_ period: String, locale: Locale) -> String {
        format(period, pattern: "MMM yyyy", locale: locale)
    }
    public static func short(_ period: String, locale: Locale) -> String {
        format(period, pattern: "MMM yy", locale: locale)
    }
    private static func format(_ period: String, pattern: String, locale: Locale) -> String {
        let parts = period.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count == 4, parts[1].count == 2, let year = Int(parts[0]),
            let month = Int(parts[1]), (1...12).contains(month)
        else { return period }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: 1)) else { return period }
        let formatter = SharedFormatters.shared("statistics.period|\(pattern)|\(locale.identifier)") {
            () -> DateFormatter in
            let made = DateFormatter()
            made.calendar = calendar
            made.timeZone = calendar.timeZone
            made.locale = locale
            made.dateFormat = pattern
            return made
        }
        return formatter.string(from: date)
    }
}

public enum StatisticsTab: String, CaseIterable, Sendable {
    case overview, categories, recipients, yearly, flow, custom
    public var labelKey: String { self == .custom ? "customChart.tab" : "statsPage.tab.\(rawValue)" }
}

public enum StatisticsMetric: String, CaseIterable, Sendable {
    case absolute, income, expense, net
    public var transactionType: String? {
        switch self {
        case .income: return "income"
        case .expense: return "expense"
        case .absolute, .net: return nil
        }
    }
}

public struct StatisticsCategoryPivot: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public let categoryId: CategoryID?
        public let categoryName: String
        public let categoryPathIds: [CategoryID]?
        public let categoryPathSegments: [String]?
        public let total: Decimal
        public let income: Decimal?
        public let expense: Decimal?
        public let transactionCount: Int
        public let incomeByOwner: [String: Decimal]?

        public init(
            categoryId: CategoryID? = nil, categoryName: String, categoryPathIds: [CategoryID]? = nil,
            categoryPathSegments: [String]? = nil, total: Decimal, income: Decimal? = nil,
            expense: Decimal? = nil, transactionCount: Int, incomeByOwner: [String: Decimal]? = nil
        ) {
            self.categoryId = categoryId
            self.categoryName = categoryName
            self.categoryPathIds = categoryPathIds
            self.categoryPathSegments = categoryPathSegments
            self.total = total
            self.income = income
            self.expense = expense
            self.transactionCount = transactionCount
            self.incomeByOwner = incomeByOwner
        }
        public func amount(for metric: StatisticsMetric) -> Decimal {
            switch metric {
            case .absolute: return abs(total)
            case .net: return total
            case .income: return income ?? max(total, 0)
            case .expense: return expense.map { abs($0) } ?? max(-total, 0)
            }
        }
    }
    public let categoryPivot: [String: [Item]]

    public init(categoryPivot: [String: [Item]]) {
        self.categoryPivot = categoryPivot
    }
}

public struct StatisticsRecipientInsights: Codable, Equatable, Sendable {
    public struct Merchant: Codable, Equatable, Sendable, Identifiable {
        public let recipientId: RecipientID
        public let name: String
        public let totalSpend: Decimal
        public let transactionCount: Int
        public let avgAmount: Decimal
        public let firstSeen: String
        public let lastSeen: String

        public init(
            recipientId: RecipientID, name: String, totalSpend: Decimal, transactionCount: Int,
            avgAmount: Decimal, firstSeen: String, lastSeen: String
        ) {
            self.recipientId = recipientId
            self.name = name
            self.totalSpend = totalSpend
            self.transactionCount = transactionCount
            self.avgAmount = avgAmount
            self.firstSeen = firstSeen
            self.lastSeen = lastSeen
        }
        public var id: RecipientID { recipientId }
        public static let tableKeys = Column.allCases.map(\.rawValue)
        public enum Column: String, CaseIterable, Sendable {
            case name, totalSpend, transactionCount, avgAmount, firstSeen, lastSeen
        }

        public func rawValue(_ key: String) -> TableRawValue {
            switch Column(rawValue: key) {
            case .name: return .text(name)
            case .totalSpend: return .number(totalSpend)
            case .transactionCount: return .number(Decimal(transactionCount))
            case .avgAmount: return .number(avgAmount)
            case .firstSeen: return .text(firstSeen)
            case .lastSeen: return .text(lastSeen)
            case nil: return .none
            }
        }
    }
    public struct Change: Codable, Equatable, Sendable, Identifiable {
        public let recipientId: RecipientID
        public let name: String
        public let currentSpend: Decimal
        public let previousSpend: Decimal
        public let changePercent: Decimal

        public init(
            recipientId: RecipientID, name: String, currentSpend: Decimal, previousSpend: Decimal,
            changePercent: Decimal
        ) {
            self.recipientId = recipientId
            self.name = name
            self.currentSpend = currentSpend
            self.previousSpend = previousSpend
            self.changePercent = changePercent
        }
        public var id: RecipientID { recipientId }
    }
    public let topMerchants: [Merchant]
    public let monthOverMonth: [Change]

    public init(topMerchants: [Merchant], monthOverMonth: [Change]) {
        self.topMerchants = topMerchants
        self.monthOverMonth = monthOverMonth
    }
}

public struct StatisticsRecipientYears: Codable, Equatable, Sendable {
    public struct Merchant: Codable, Equatable, Sendable, Identifiable {
        public let recipientId: RecipientID
        public let name: String
        public let totalSpend: Decimal
        public let transactionCount: Int

        public init(recipientId: RecipientID, name: String, totalSpend: Decimal, transactionCount: Int) {
            self.recipientId = recipientId
            self.name = name
            self.totalSpend = totalSpend
            self.transactionCount = transactionCount
        }
        public var id: RecipientID { recipientId }
    }
    public let recipientsByYear: [String: [Merchant]]

    public init(recipientsByYear: [String: [Merchant]]) {
        self.recipientsByYear = recipientsByYear
    }
}

public struct StatisticsFlow: Codable, Equatable, Sendable {
    public struct Node: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let label: String
        public let value: Decimal

        public init(id: String, label: String, value: Decimal) {
            self.id = id
            self.label = label
            self.value = value
        }
    }
    public struct Link: Codable, Equatable, Sendable, Identifiable {
        public let source: String
        public let target: String
        public let value: Decimal

        public init(source: String, target: String, value: Decimal) {
            self.source = source
            self.target = target
            self.value = value
        }
        public var id: String { source + "→" + target }
    }
    public let nodes: [Node]
    public let links: [Link]
    public let year: Int
    /// Transactions left out of the flow for want of a stored rate (ADR-216).
    public let unconverted_count: Int?

    public init(nodes: [Node], links: [Link], year: Int, unconverted_count: Int? = nil) {
        self.nodes = nodes
        self.links = links
        self.year = year
        self.unconverted_count = unconverted_count
    }
    public var unconvertedCount: Int { unconverted_count ?? 0 }
}

public struct StatisticsYear: Equatable, Sendable, Identifiable {
    public let year: Int
    public let income: Decimal
    public let spending: Decimal
    public let count: Int
    /// The first month (1...12) with any record in this year, or nil when the year has none.
    public let firstMonth: Int?
    public var net: Decimal { income - spending }
    public var id: Int { year }
    public init(year: Int, income: Decimal, spending: Decimal, count: Int, firstMonth: Int? = nil) {
        self.year = year
        self.income = income
        self.spending = spending
        self.count = count
        self.firstMonth = firstMonth
    }
}

/// One category or ancestor row of the pivot, including amounts directly assigned to an
/// ancestor. Ordered path segments take precedence over the legacy GENERAL:DETAIL label.
public struct StatisticsCategory: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let categoryIds: [CategoryID]
    public let path: [String]
    public let pathIds: [CategoryID]
    public let values: [String: Decimal]
    public let incomeByOwner: [String: [String: Decimal]]
    public var total: Decimal { values.values.reduce(0, +) }
}

public struct StatisticsCategoryGroup: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let categoryIds: [CategoryID]
    public let values: [String: Decimal]
    public let children: [StatisticsCategory]
    public var total: Decimal { values.values.reduce(0, +) }
    public var isExpandable: Bool { children.contains { $0.path.count > 1 } }
}

public struct StatisticsSnapshot: Equatable, Sendable {
    public let monthly: InsightMonthlySummary
    public let pivot: StatisticsCategoryPivot
    public let recipients: StatisticsRecipientInsights
    public let recipientYears: StatisticsRecipientYears
    public init(
        monthly: InsightMonthlySummary, pivot: StatisticsCategoryPivot,
        recipients: StatisticsRecipientInsights, recipientYears: StatisticsRecipientYears
    ) {
        self.monthly = monthly
        self.pivot = pivot
        self.recipients = recipients
        self.recipientYears = recipientYears
    }
    /// The same page with other category figures: a saved chart has its own dates.
    func with(pivot: StatisticsCategoryPivot) -> StatisticsSnapshot {
        StatisticsSnapshot(monthly: monthly, pivot: pivot, recipients: recipients, recipientYears: recipientYears)
    }
    public var periods: [String] { monthly.orderedMonths.map(\.id) }
    public var years: [StatisticsYear] { years(throughMonth: nil) }
    /// The last month with records in the latest year that has any, the cut-off for a
    /// year-to-date comparison; nil when there are no records.
    public var yearToDateMonth: Int? {
        let recorded = monthly.months.filter { $0.transaction_count > 0 }
        guard let year = recorded.map(\.year).max() else { return nil }
        return recorded.filter { $0.year == year }.map(\.month).max()
    }
    /// Yearly totals; with `throughMonth`, each year counts only January through that month, so
    /// a year in progress compares with the same period of earlier years (#249).
    public func years(throughMonth: Int?) -> [StatisticsYear] {
        let months = throughMonth.map { last in monthly.months.filter { $0.month <= last } } ?? monthly.months
        return Dictionary(grouping: months, by: \.year).map { year, months in
            StatisticsYear(
                year: year, income: months.reduce(0) { $0 + $1.total_income },
                spending: months.reduce(0) { $0 + abs($1.total_spending) },
                count: months.reduce(0) { $0 + $1.transaction_count },
                firstMonth: months.filter { $0.transaction_count > 0 }.map(\.month).min())
        }.sorted { $0.year < $1.year }
    }
    /// Keep a drill inside the months loaded by the current window, including a partial first year.
    /// Never fall back to an unbounded transaction list if the period is missing or malformed.
    public func yearlyDrill(year: Int, throughMonth: Int?) -> Destination? {
        let periods = monthly.months.filter { $0.year == year && $0.month <= (throughMonth ?? 12) }
        guard let first = periods.min(by: { $0.month < $1.month }),
            let last = periods.max(by: { $0.month < $1.month }),
            let start = CalendarDay(String(first.period_start.prefix(10))),
            let end = CalendarDay(String(last.period_end.prefix(10))),
            start.year == year, start.month == first.month, end.year == year, end.month == last.month,
            start <= end
        else { return nil }
        var filters = TransactionFilters()
        filters.startDate = start
        filters.endDate = end
        return .transactions(.init(filters: filters))
    }

    public var totalIncome: Decimal { monthly.months.reduce(0) { $0 + $1.total_income } }
    public var totalSpending: Decimal { monthly.months.reduce(0) { $0 + abs($1.total_spending) } }
    /// The average income and spending of the observed months (`observedMonths`).
    public func typicalMonth(currentPeriod: String) -> (income: Decimal, spending: Decimal) {
        let months = monthly.observedMonths(currentPeriod: currentPeriod)
        let count = Decimal(max(1, months.count))
        return (
            months.reduce(0) { $0 + $1.total_income } / count, months.reduce(0) { $0 + abs($1.total_spending) } / count
        )
    }

    public func categories(metric: StatisticsMetric, periods: Set<String>? = nil) -> [StatisticsCategory] {
        let entries = pivot.categoryPivot.filter { periods?.contains($0.key) ?? true }
        var rows: [String: StatisticsCategory] = [:]
        for (period, items) in entries {
            for item in items {
                let id = item.categoryId.map { String($0.rawValue) } ?? "null"
                let old = rows[id]
                var values = old?.values ?? [:]
                values[period, default: 0] += item.amount(for: metric)
                var ownerAmounts = old?.incomeByOwner ?? [:]
                if let owner = item.incomeByOwner { ownerAmounts[period] = owner }
                let path =
                    item.categoryPathSegments.flatMap { $0.isEmpty ? nil : $0 }
                    ?? item.categoryName.split(separator: ":", maxSplits: 1).map {
                        String($0).trimmingCharacters(in: .whitespaces)
                    }
                rows[id] = StatisticsCategory(
                    id: id, name: item.categoryName, categoryIds: item.categoryId.map { [$0] } ?? [],
                    path: path, pathIds: item.categoryPathIds ?? [], values: values, incomeByOwner: ownerAmounts)
            }
        }
        return rows.values.sorted { $0.total == $1.total ? $0.id < $1.id : $0.total > $1.total }
    }

    public func categoryGroups(metric: StatisticsMetric, periods: Set<String>? = nil) -> [StatisticsCategoryGroup] {
        // A category whose net evens out over the periods still moves each of them (A10-13).
        let rows = categories(metric: metric, periods: periods).filter { row in
            metric == .net ? row.values.values.contains { $0 != 0 } : row.total > 0
        }
        return Dictionary(grouping: rows) { row in
            row.pathIds.first.map { "id:\($0.rawValue)" } ?? "name:\(row.path.first ?? row.name)"
        }.map { key, children in
            var values: [String: Decimal] = [:]
            for child in children { for (period, value) in child.values { values[period, default: 0] += value } }
            var nested: [String: StatisticsCategory] = [:]
            // Every branch's leaves, sorted once when the group is complete.
            var nestedIds: [String: Set<CategoryID>] = [:]
            for child in children where child.path.count > 1 {
                for depth in 2...child.path.count {
                    let path = Array(child.path.prefix(depth))
                    let ids = Array(child.pathIds.prefix(depth))
                    let id = ids.count == depth ? "id:\(ids.last!)" : "path:\(path.joined(separator: "/"))"
                    let old = nested[id]
                    var amounts = old?.values ?? [:]
                    for (period, value) in child.values { amounts[period, default: 0] += value }
                    var owners = old?.incomeByOwner ?? [:]
                    for (period, ownerAmounts) in child.incomeByOwner {
                        for (owner, amount) in ownerAmounts {
                            owners[period, default: [:]][owner, default: 0] += amount
                        }
                    }
                    nestedIds[id, default: []].formUnion(child.categoryIds)
                    nested[id] = StatisticsCategory(
                        id: id, name: path.dropFirst().joined(separator: " / "), categoryIds: [],
                        path: path, pathIds: ids, values: amounts, incomeByOwner: owners)
                }
            }
            let branches = nested.values.map { branch in
                StatisticsCategory(
                    id: branch.id, name: branch.name, categoryIds: (nestedIds[branch.id] ?? []).sorted(),
                    path: branch.path, pathIds: branch.pathIds, values: branch.values,
                    incomeByOwner: branch.incomeByOwner)
            }
            return StatisticsCategoryGroup(
                id: key, name: children.first?.path.first ?? "",
                categoryIds: Array(Set(children.flatMap(\.categoryIds))).sorted(), values: values,
                children: branches.sorted { $0.path.lexicographicallyPrecedes($1.path) })
        }.sorted { left, right in
            // CategoryPivotTable: the largest group first (by magnitude for net), so INCOME leads.
            let leftTotal = metric == .net ? abs(left.total) : left.total
            let rightTotal = metric == .net ? abs(right.total) : right.total
            if leftTotal != rightTotal { return leftTotal > rightTotal }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
    }
    public func extremes(currentPeriod: String) -> (best: InsightMonth, worst: InsightMonth, positive: Int, count: Int)?
    {
        let observed = monthly.observedMonths(currentPeriod: currentPeriod)
        let pool = observed.isEmpty ? monthly.orderedMonths : observed
        let net: (InsightMonth) -> Decimal = { $0.total_income - abs($0.total_spending) }
        guard let first = pool.first else { return nil }
        var best = first
        var worst = first
        for month in pool {
            if net(month) > net(best) { best = month }
            if net(month) < net(worst) { worst = month }
        }
        return (best, worst, pool.filter { net($0) > 0 }.count, pool.count)
    }
}

extension InsightWidget {
    public static let statistics: [InsightWidget] = [
        InsightWidget("summaryCards", "statsPage.widget.monthlyRhythm"),
        InsightWidget("monthly", "statsPage.widget.monthly"), InsightWidget("netTrend", "statsPage.widget.netTrend"),
        InsightWidget("categoryPie", "statsPage.widget.categoryPie"),
        InsightWidget("categoryTrend", "statsPage.widget.categoryTrend"),
        InsightWidget("pivotTable", "statsPage.widget.pivotTable"),
        InsightWidget("topRecipients", "statsPage.widget.topRecipients"),
        InsightWidget("yearlyComparison", "statsPage.widget.yearlyComparison"),
        InsightWidget("yearlySummary", "statsPage.widget.yearlySummary"),
    ]
}
