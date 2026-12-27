import Foundation
import VisionNativeCore

/// The statistics reads over `transactions` grouped in SQL and converted per (date, currency):
/// `computeRecipientInsights` and `computeRecipientByYear` (`infoRepositoryRecipients.ts`),
/// `computeCategoryPivot` (`infoRepositoryStatistics.ts`), `computeRecipientPivot` and
/// `computeTagPivot` (the period pivots, `buildPeriodPivot`). Internal transfers (ADR-083) are
/// always excluded on these merchant/category lenses, and `amount < 0` is pinned so ABS
/// distributes over each same-sign SUM.
extension AggregationsArea {
    // MARK: - GET /api/aggregations/recipient-insights

    /// `getRecipientInsights`: top merchants by total spend plus the month-over-month card,
    /// both converted per (recipient, date, currency) group at that date's stored rate.
    static func recipientInsights(_ session: BackendSession, request: InProcessRequest) throws -> Enveloped<StatisticsRecipientInsights> {
        var issues: [String] = []
        let target = targetCurrency(request)
        let excludedCategoryIds = idList(request, "excluded_category_ids", &issues)
        let excludedRecipientIds = idList(request, "excluded_recipient_ids", &issues)
        let (startDate, endDate) = dateRange(request, &issues)
        try queryIssues(issues)
        return try recipientInsights(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate)
    }

    /// The insights over typed options (ADR-276): the native service passes the values
    /// directly; the parity envelope keeps the query parse above.
    static func recipientInsights(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],
        startDate: String?, endDate: String?
    ) throws -> Enveloped<StatisticsRecipientInsights> {
        let data = try recipientInsightsData(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate)
        return try envelope(session, data.value, data: data.json)
    }

    /// `computeRecipientInsights(options)` with options already parsed: the route's, or the
    /// report fetcher's. The bounds are `YYYY-MM-DD` digits either way (the report's period
    /// schema pins that shape), so they are safe to inline.
    static func recipientInsightsData(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],
        startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil
    ) throws -> Tallied<StatisticsRecipientInsights> {
        let filter = recipientFilter(
            excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds,
            startDate: startDate, endDate: endDate)
        if let caches {
            return try recipientStatistics(session, target: target, filter: filter, caches: caches).insights
        }
        return try recipientInsights(session, of: convertedRecipientSpending(session, target: target, filter: filter))
    }

    /// The payees' daily spending in the target currency, and what had no rate.
    private typealias RecipientSpending = (rows: [ConvertibleRow], tally: UnconvertedTally)

    /// The two payee answers of the Statistics screen, which asks for both at once.
    struct RecipientStatistics: Sendable {
        let insights: Tallied<StatisticsRecipientInsights>
        let years: Tallied<StatisticsRecipientYears>
        let computedAt: String
    }

    /// Both answers from one read of the ledger, kept until the next write.
    private static func recipientStatistics(
        _ session: BackendSession, target: String, filter: String, caches: BackendResponseCaches
    ) throws -> RecipientStatistics {
        // The month-over-month card depends on the day.
        try caches.recipientStatistics.resolve(
            key: "\(target)|\(session.today())|\(filter)", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp()
        ) {
            let spending = try convertedRecipientSpending(session, target: target, filter: filter)
            return RecipientStatistics(
                insights: try recipientInsights(session, of: spending), years: try recipientYears(of: spending),
                computedAt: try computedAt(session))
        }
    }

    private static func recipientFilter(
        excludedCategoryIds: [Int], excludedRecipientIds: [Int], startDate: String?, endDate: String?
    ) -> String {
        let excl = ExclusionClauses.build(
            excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)
        return "\(excl.whereClause) \(dateRangeClause(startDate, endDate))"
    }

    private static func convertedRecipientSpending(
        _ session: BackendSession, target: String, filter: String
    ) throws -> RecipientSpending {
        let rows = try dailyRecipientSpending(session, filter: filter)
        var tally = UnconvertedTally()
        let converted = try convert(session, rows: rows, target: target, tally: &tally)
        return (converted, tally)
    }

    private static func recipientInsights(
        _ session: BackendSession, of spending: RecipientSpending
    ) throws -> Tallied<StatisticsRecipientInsights> {
        var tally = spending.tally

        // The month-over-month card: like-for-like windows, capped at the same day-of-month.
        // Both windows are days of the rows grouped above (consolidated-95 #53).
        let todayYmd = session.today()
        let monthStart = try CalendarDays.firstOfMonth(todayYmd, monthOffset: 0)
        let previousStart = try CalendarDays.firstOfMonth(todayYmd, monthOffset: -1)
        let previousEnd = try CalendarDays.adding(
            CalendarDays.difference(from: monthStart, to: todayYmd), to: previousStart)
        let currentPeriod = monthStart.prefix(7)
        let prevPeriod = previousStart.prefix(7)

        var topMerchants: [StatisticsRecipientInsights.Merchant] = []
        var monthOverMonth: [StatisticsRecipientInsights.Change] = []
        for run in periodRuns(spending.rows, periodLength: 0) {
            var spend = 0.0
            var current = 0.0
            var previous = 0.0
            var count = 0
            var days: (first: String, last: String)?
            for row in run.rows {
                let inWindow = row.date >= previousStart && (row.date >= monthStart || row.date <= previousEnd)
                guard let eur = row.amountEur else {
                    if inWindow { tally.note(row.currency, 1) }
                    continue
                }
                spend = try PrecisionDecimal(spend).plus(PrecisionDecimal(eur)).toNumber
                count += row.count
                days = (days?.first ?? row.date, row.date)
                guard inWindow else { continue }
                if row.date.hasPrefix(currentPeriod) {
                    current = try PrecisionDecimal(current).plus(PrecisionDecimal(eur)).toNumber
                } else if row.date.hasPrefix(prevPeriod) {
                    previous = try PrecisionDecimal(previous).plus(PrecisionDecimal(eur)).toNumber
                }
            }
            guard let days, let name = run.rows.first?.label else { continue }
            let recipientId = RecipientID(run.entityId)
            let totalSpend = try roundMoney(spend)
            topMerchants.append(
                .init(
                    recipientId: recipientId, name: name, totalSpend: try ScreenValue.decimal(totalSpend),
                    transactionCount: count,
                    avgAmount: try ScreenValue.decimal(roundMoney(totalSpend / Double(count))),
                    firstSeen: days.first, lastSeen: days.last))
            guard previous > 0, current > 0 else { continue }
            let currentSpend = try roundMoney(current)
            let previousSpend = try roundMoney(previous)
            monthOverMonth.append(
                .init(
                    recipientId: recipientId, name: name, currentSpend: try ScreenValue.decimal(currentSpend),
                    previousSpend: try ScreenValue.decimal(previousSpend),
                    changePercent: try ScreenValue.decimal(
                        (((currentSpend - previousSpend) / previousSpend) * 100 * 10).rounded() / 10)))
        }
        topMerchants = PortfolioSummaryResponse.stableSorted(topMerchants) { $0.totalSpend > $1.totalSpend }
        monthOverMonth = PortfolioSummaryResponse.stableSorted(monthOverMonth) { $0.currentSpend > $1.currentSpend }

        return Tallied(
            value: StatisticsRecipientInsights(
                topMerchants: topMerchants, monthOverMonth: Array(monthOverMonth.prefix(10))),
            tally: tally)
    }

    /// `AND t.date >= ts_date(?) AND t.date <= ts_date(?)` for whichever bounds are set.
    static func dateRangeClause(_ startDate: String?, _ endDate: String?) -> String {
        var clause = ""
        if let startDate { clause += " AND t.date >= ts_date('\(startDate)')" }
        if let endDate { clause += " AND t.date <= ts_date('\(endDate)')" }
        return clause
    }

    // MARK: - GET /api/aggregations/recipient-by-year

    /// `getRecipientByYear`: the top 20 recipients per calendar year, converted per
    /// (recipient, year, date, currency) group at each date's stored rate.
    static func recipientByYear(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<StatisticsRecipientYears> {
        var issues: [String] = []
        let target = targetCurrency(request)
        let excludedCategoryIds = idList(request, "excluded_category_ids", &issues)
        let excludedRecipientIds = idList(request, "excluded_recipient_ids", &issues)
        let (startDate, endDate) = dateRange(request, &issues)
        try queryIssues(issues)
        return try recipientByYear(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate, caches: caches)
    }

    /// The per-year recipients over typed options (ADR-276): the native service passes the
    /// values directly; the parity envelope keeps the query parse above.
    static func recipientByYear(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],
        startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<StatisticsRecipientYears> {
        let filter = recipientFilter(
            excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds,
            startDate: startDate, endDate: endDate)
        if let caches {
            let statistics = try recipientStatistics(session, target: target, filter: filter, caches: caches)
            return try envelope(
                session, statistics.years.value, computedAt: statistics.computedAt, data: statistics.years.json)
        }
        let years = try recipientYears(of: convertedRecipientSpending(session, target: target, filter: filter))
        return try envelope(session, years.value, data: years.json)
    }

    private static func recipientYears(of spending: RecipientSpending) throws -> Tallied<StatisticsRecipientYears> {
        var byYear: [Substring: [StatisticsRecipientYears.Merchant]] = [:]
        for run in periodRuns(spending.rows, periodLength: 4) {
            var spend = 0.0
            var count = 0
            for row in run.rows {
                guard let eur = row.amountEur else { continue }
                spend = try PrecisionDecimal(spend).plus(PrecisionDecimal(abs(eur))).toNumber
                count += row.count
            }
            guard count > 0, let name = run.rows.first?.label else { continue }
            byYear[run.period, default: []].append(
                .init(
                    recipientId: RecipientID(run.entityId), name: name,
                    totalSpend: try ScreenValue.decimal(roundMoney(spend)), transactionCount: count))
        }
        var recipientsByYear: [String: [StatisticsRecipientYears.Merchant]] = [:]
        for (year, recipients) in byYear {
            recipientsByYear[String(year)] = Array(
                PortfolioSummaryResponse.stableSorted(recipients) { $0.totalSpend > $1.totalSpend }.prefix(20))
        }
        return Tallied(value: StatisticsRecipientYears(recipientsByYear: recipientsByYear), tally: spending.tally)
    }

    // MARK: - The period pivots

    /// One converted pivot row's conversion contract (`PeriodPivotConversion`): whether any
    /// row fell back to the latest stored rate, which currencies that touched, and the rows
    /// left out for want of a stored rate.
    static func periodPivotConversion(_ rows: [ConvertibleRow]) throws -> CustomRecipientPivot.Conversion {
        var fellBack: Set<String> = []
        var tally = UnconvertedTally()
        for row in rows {
            if row.usedFallbackRate, row.amountEur != nil {
                let code = TextWhitespace.trim(row.currency.uppercased())
                if !code.isEmpty { fellBack.insert(code) }
            }
            if row.amountEur == nil { tally.note(row.currency, row.count) }
        }
        func codes(_ codes: Set<String>) throws -> [CurrencyCode] {
            try codes.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }.map { try ScreenValue.currency($0) }
        }
        return CustomRecipientPivot.Conversion(
            usedHistoricalFallback: !fellBack.isEmpty, affectedCurrencies: try codes(fellBack),
            unconvertedCount: tally.count, unconvertedCurrencies: try codes(tally.currencies))
    }

    /// `buildPeriodPivot`: per period, per entity totals of the absolute converted amounts,
    /// rounded to cents and sorted ascending by total. The rows come by entity and day.
    static func periodPivot(_ converted: [ConvertibleRow], bucketName: String) throws -> [String: [PivotEntity]] {
        var periods: [Substring: [PivotEntity]] = [:]
        let yearly = bucketName == "yearly"  // lint:allow string-literal-compare the bucket query's two fixed spellings
        for run in periodRuns(converted, periodLength: yearly ? 4 : 7) {
            var sum = 0.0
            var count = 0
            for row in run.rows {
                guard let eur = row.amountEur else { continue }
                sum += abs(eur)
                count += row.count
            }
            guard count > 0, let label = run.rows.first?.label else { continue }
            periods[run.period, default: []].append(
                PivotEntity(id: run.entityId, label: label, total: try roundMoney(sum), transactionCount: count))
        }
        return periods.reduce(into: [:]) { pivot, period in
            pivot[String(period.key)] = PortfolioSummaryResponse.stableSorted(period.value) { $0.total < $1.total }
        }
    }

    /// One entity of a period: its total in the target currency and its number of rows.
    struct PivotEntity {
        let id: Int
        let label: String
        let total: Double
        let transactionCount: Int
    }

    /// The wire form of a period pivot, whose rows also count their transactions.
    private static func pivotJSON(
        _ pivot: [String: [PivotEntity]], conversion: CustomRecipientPivot.Conversion, key: String, idKey: String,
        labelKey: String
    ) throws -> WireObject {
        var periods = WireObject()
        for (period, entities) in pivot {
            periods[period] = .array(entities.map { entity in
                .object(WireObject([
                    (idKey, .int(entity.id)), (labelKey, .string(entity.label)),
                    ("total", ForecastJSON.number(entity.total)),
                    ("transactionCount", .int(entity.transactionCount)),
                ]))
            })
        }
        return WireObject([
            (key, .object(periods)), ("conversion", WireValue(try JSONValue.wire(conversion))),
        ])
    }

    private static func recipientPivotAnswer(
        _ session: BackendSession, _ rows: [ConvertibleRow], bucketName: String
    ) throws -> Enveloped<CustomRecipientPivot> {
        let pivot = try periodPivot(rows, bucketName: bucketName)
        let conversion = try periodPivotConversion(rows)
        return try envelope(
            session,
            CustomRecipientPivot(
                recipientPivot: try pivot.mapValues { entities in
                    try entities.map {
                        .init(recipientId: RecipientID($0.id), name: $0.label, total: try ScreenValue.decimal($0.total))
                    }
                }, conversion: conversion),
            data: pivotJSON(
                pivot, conversion: conversion, key: "recipientPivot", idKey: "recipientId", labelKey: "name"))
    }

    private static func tagPivotAnswer(
        _ session: BackendSession, _ rows: [ConvertibleRow], bucketName: String
    ) throws -> Enveloped<CustomTagPivot> {
        let pivot = try periodPivot(rows, bucketName: bucketName)
        let conversion = try periodPivotConversion(rows)
        return try envelope(
            session,
            CustomTagPivot(
                tagPivot: try pivot.mapValues { entities in
                    try entities.map {
                        .init(tagId: TagID($0.id), slug: $0.label, total: try ScreenValue.decimal($0.total))
                    }
                }, conversion: conversion),
            data: pivotJSON(pivot, conversion: conversion, key: "tagPivot", idKey: "tagId", labelKey: "slug"))
    }

    /// `getRecipientPivot` (`recipientPivotQuery`): per-recipient spending per period, with the
    /// optional alias-resolved inclusion narrowing (ADR-041 amendment).
    static func recipientPivot(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<CustomRecipientPivot> {
        var issues: [String] = []
        let target = targetCurrency(request)
        let excludedRecipientIds = idList(request, "excluded_recipient_ids", &issues)
        let recipientIds = idList(request, "recipient_ids", &issues)
        let bucketName = bucket(request, "bucket")
        let (startDate, endDate) = dateRange(request, &issues)
        try queryIssues(issues)
        return try recipientPivot(
            session, target: target, excludedRecipientIds: excludedRecipientIds, recipientIds: recipientIds,
            bucketName: bucketName, startDate: startDate, endDate: endDate, caches: caches)
    }

    /// The recipient pivot over typed options (ADR-276): the native service passes the
    /// values directly; the parity envelope keeps the query parse above.
    static func recipientPivot(
        _ session: BackendSession, target: String, excludedRecipientIds: [Int], recipientIds: [Int],
        bucketName: String, startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<CustomRecipientPivot> {
        let build = { () throws -> Enveloped<CustomRecipientPivot> in

            let excl = ExclusionClauses.build(excludedCategoryIds: [], excludedRecipientIds: excludedRecipientIds)

            var recipientInclude = ""
            if !recipientIds.isEmpty {
                let ids = recipientIds.map(String.init).joined(separator: ", ")
                let memberRows = try session.rows(
                    """
                    WITH selected_roots AS (
                       SELECT DISTINCT COALESCE(primary_recipient_id, id) AS id
                       FROM recipients
                       WHERE id IN (SELECT value FROM json_each('[\(ids)]'))
                     )
                     SELECT id FROM selected_roots
                     UNION
                     SELECT r.id
                     FROM recipients r
                     JOIN selected_roots sr ON r.primary_recipient_id = sr.id
                    """)
                let memberIds = Array(Set(memberRows.compactMap { (try? $0.optionalInt64("id")).flatMap { Int($0) } }))
                if memberIds.isEmpty {
                    return try recipientPivotAnswer(session, [], bucketName: bucketName)
                }
                let members = memberIds.map(String.init).joined(separator: ", ")
                recipientInclude = "AND t.recipient_id IN (SELECT value FROM json_each('[\(members)]'))"
            }

            let rows = try dailyRecipientSpending(
                session, filter: "\(excl.whereClause) \(recipientInclude) \(dateRangeClause(startDate, endDate))")
            var discardedTally = UnconvertedTally()
            let converted = try convert(session, rows: rows, target: target, tally: &discardedTally)
            return try recipientPivotAnswer(session, converted, bucketName: bucketName)

        }
        guard let caches else { return try build() }
        return try caches.recipientPivots.resolve(
            key: "rpv|\(target)|b:\(bucketName)|s:\(startDate ?? "")|e:\(endDate ?? "")"
            + "|ri:\(statsKeyPart(recipientIds))|xr:\(statsKeyPart(excludedRecipientIds))", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

    /// `getTagPivot` (`tagPivotQuery`): per-tag spending per period; without a selection or the
    /// `all` flag there is nothing to chart, so the route short-circuits.
    static func tagPivot(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<CustomTagPivot> {
        var issues: [String] = []
        let target = targetCurrency(request)
        let (startDate, endDate) = dateRange(request, &issues)
        let bucketName = bucket(request, "bucket")
        let tagIds = idList(request, "tag_ids", &issues)
        let all = boolean(request, "all", default: false)
        if !queryValues(request, "all_tags").isEmpty {
            issues.append("Use \"all\"; the \"all_tags\" query parameter is no longer supported")
        }
        try queryIssues(issues)
        return try tagPivot(
            session, target: target, startDate: startDate, endDate: endDate, bucketName: bucketName,
            tagIds: tagIds, all: all, caches: caches)
    }

    /// The tag pivot over typed options (ADR-276): the native service passes the values
    /// directly; the parity envelope keeps the query parse above.
    static func tagPivot(
        _ session: BackendSession, target: String, startDate: String?, endDate: String?,
        bucketName: String, tagIds: [Int], all: Bool, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<CustomTagPivot> {
        let build = { () throws -> Enveloped<CustomTagPivot> in

            if !all && tagIds.isEmpty {
                return try tagPivotAnswer(session, [], bucketName: bucketName)
            }

            var filters = ""
            if !all {
                let ids = tagIds.map(String.init).joined(separator: ", ")
                filters += " AND tt.tag_id IN (SELECT value FROM json_each('[\(ids)]'))"
            }
            filters += dateRangeClause(startDate, endDate)

            let rows = try dailySpending(
                session, id: "tt.tag_id", labels: "SELECT id, slug FROM tags",
                from: "transactions t JOIN transaction_tags tt ON tt.transaction_id = t.id", filter: filters)
            var discardedTally = UnconvertedTally()
            let converted = try convert(session, rows: rows, target: target, tally: &discardedTally)

            return try tagPivotAnswer(session, converted, bucketName: bucketName)

        }
        guard let caches else { return try build() }
        return try caches.tagPivots.resolve(
            key: "tag|\(target)|b:\(bucketName)|s:\(startDate ?? "")|e:\(endDate ?? "")"
            + "|ti:\(statsKeyPart(tagIds))|all:\(all ? 1 : 0)", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

    // MARK: - GET /api/aggregations/category-pivot

    /// `getCategoryPivot`: per-category, per-month income/expense cells with the canonical
    /// 3-level effective category, the ADR-201 owner legs, and both conversion legs per group.
    static func categoryPivot(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<StatisticsCategoryPivot> {
        let data = try categoryPivotData(session, request: request, caches: caches)
        return try envelope(session, data.value, data: data.json)
    }

    /// The category pivot over typed options (ADR-276): the native service passes the values
    /// directly; the parity envelope keeps the query parse above.
    static func categoryPivot(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],
        startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<StatisticsCategoryPivot> {
        let data = try categoryPivotData(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate, caches: caches)
        return try envelope(session, data.value, data: data.json)
    }

    /// The route's data alone, for the tax dashboard's in-process call.
    static func categoryPivotData(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil,
        withUncategorised: Bool = true
    ) throws -> Tallied<StatisticsCategoryPivot> {
        var issues: [String] = []
        let target = targetCurrency(request)
        let excludedCategoryIds = idList(request, "excluded_category_ids", &issues)
        let excludedRecipientIds = idList(request, "excluded_recipient_ids", &issues)
        let (startDate, endDate) = dateRange(request, &issues)
        try queryIssues(issues)
        return try categoryPivotData(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate, caches: caches,
            withUncategorised: withUncategorised)
    }

    /// The category pivot's data over typed options (ADR-276): the native service and the tax
    /// dashboard pass the values directly; the parity envelope keeps the query parse above.
    /// Rows without a category form a cell without an id, so a month adds up to its total
    /// (A10-12); the tax dashboard, which only reads chosen categories, leaves them out.
    static func categoryPivotData(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],
        startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil, withUncategorised: Bool = true
    ) throws -> Tallied<StatisticsCategoryPivot> {
        let build = { () throws -> Tallied<StatisticsCategoryPivot> in

            let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
            let excl = ExclusionClauses.build(
                excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)

            let categories = try pivotCategories(session)
            let effectiveCategory = "\(TransactionsArea.effectiveCategoryId)"
            let groups = try dailyCategoryGroups(
                session,
                filter: """
                    \(includeTransfers ? "" : "AND t.is_transfer = 0")
                    \(withUncategorised ? "" : "AND \(effectiveCategory) IS NOT NULL")
                    \(excl.whereClause) \(dateRangeClause(startDate, endDate))
                    """)
            var tally = UnconvertedTally()
            let converter = try RateConverter(session, target: target, currencies: groups.map { $0.currency })

            var periods: [Substring: [StatisticsCategoryPivot.Item]] = [:]
            var next = groups.startIndex
            while next < groups.endIndex {
                let categoryId = groups[next].categoryId
                let period = groups[next].date.prefix(7)
                var cell = PivotCell()
                // The groups come by category and day, so a category's month is one run.
                while next < groups.endIndex, groups[next].categoryId == categoryId, groups[next].date.hasPrefix(period) {
                    if !cell.add(groups[next], converter) { tally.note(groups[next].currency, groups[next].count) }
                    next += 1
                }
                guard cell.transactionCount > 0, let category = categoryId.map({ categories[$0] }) ?? .uncategorised else { continue }
                periods[period, default: []].append(try cell.screenValue(categoryId, category))
            }
            let pivot = periods.reduce(into: [String: [StatisticsCategoryPivot.Item]]()) { pivot, period in
                pivot[String(period.key)] = PortfolioSummaryResponse.stableSorted(period.value) { $0.total < $1.total }
            }
            return Tallied(
                value: StatisticsCategoryPivot(categoryPivot: pivot), tally: tally, omitting: ["incomeByOwner"])

        }
        guard let caches else { return try build() }
        return try caches.categoryPivotData.resolve(
            key: "cat|\(target)|c:\(statsKeyPart(excludedCategoryIds))|r:\(statsKeyPart(excludedRecipientIds))"
            + "|s:\(startDate ?? "")|e:\(endDate ?? "")|u:\(withUncategorised)", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

    // MARK: - The category pivot's parts

    /// How a category appears in the pivot, ready to be repeated in every month.
    private struct PivotCategory {
        let name: String
        let pathIds: [CategoryID]
        let pathSegments: [String]

        /// The cell of the rows without a category.
        static let uncategorised = PivotCategory(name: "Uncategorised", pathIds: [], pathSegments: [])
    }

    private static func pivotCategories(_ session: BackendSession) throws -> [Int: PivotCategory] {
        var categories: [Int: PivotCategory] = [:]
        try session.scan(
            """
            SELECT c.id,
              CASE WHEN c.legacy_compatible
                   THEN COALESCE(c.general, '') || ': ' || COALESCE(c.detail, '')
                   ELSE c.path_name END,
              path.ids, path.names
            FROM categories c LEFT JOIN category_paths path ON path.id = c.id
            """, []
        ) { values in
            guard case .integer(let id) = values[0], case .text(let name) = values[1] else { return true }
            func list(_ value: SQLValue) -> [WireValue] {
                guard case .text(let text) = value, case .array(let items)? = WireValue.parse(text) else { return [] }
                return items
            }
            categories[Int(id)] = PivotCategory(
                name: name.isEmpty ? "Uncategorised" : name,
                pathIds: try list(values[2]).map { CategoryID(try ScreenValue.integer($0.wireNumber)) },
                pathSegments: list(values[3]).compactMap(\.stringValue))
            return true
        }
        return categories
    }

    /// One effective category's income and spending of one day in one currency.
    private struct CategoryDay {
        let categoryId: Int?  // lint:allow raw-id a pivot cell's grouping key, not a stored entity id
        let date: String
        let currency: String
        var count = 0
        var income = ExactDecimal(coefficient: .zero, scale: 0)
        var expense = ExactDecimal(coefficient: .zero, scale: 0)
        /// The income on partner and joint accounts (ADR-201).
        var incomePartner = ExactDecimal(coefficient: .zero, scale: 0)
        var incomeJoint = ExactDecimal(coefficient: .zero, scale: 0)

        mutating func add(_ amount: ExactDecimal, owner: SQLValue) throws {
            count += 1
            guard amount.coefficient.signum >= 0 else {
                expense = try ExactDecimal.add(expense, amount)
                return
            }
            income = try ExactDecimal.add(income, amount)
            if owner == .text("partner") {
                incomePartner = try ExactDecimal.add(incomePartner, amount)
            } else if owner == .text("joint") {
                incomeJoint = try ExactDecimal.add(incomeJoint, amount)
            }
        }
    }

    /// The active transactions added up by effective category (nil without one), day and currency,
    /// in that order.
    private static func dailyCategoryGroups(_ session: BackendSession, filter: String) throws -> [CategoryDay] {
        var groups: [CategoryDay] = []
        try session.scan(
            """
            SELECT \(TransactionsArea.effectiveCategoryId) AS category_id,
              t.date, t.currency, t.amount, acct.owner
            FROM transactions t
            LEFT JOIN accounts acct ON acct.id = t.account_id
            LEFT JOIN recipients r ON t.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            WHERE \(LedgerScan.active)
              \(filter)
            ORDER BY 1, 2, 3
            """, []
        ) { values in
            guard case .text(let day) = values[1], case .text(let currency) = values[2],
                let amount = try SQLArguments.decimal(values[3])
            else { return true }
            var category: Int?
            if case .integer(let id) = values[0] { category = Int(id) }
            if groups.last.map({ $0.categoryId != category || $0.date != day || $0.currency != currency }) ?? true {
                groups.append(CategoryDay(categoryId: category, date: day, currency: currency))
            }
            try groups[groups.count - 1].add(amount, owner: values[4])
            return true
        }
        return groups
    }

    /// One category's converted month.
    private struct PivotCell {
        var total = 0.0
        var income = 0.0
        var expense = 0.0
        var transactionCount = 0
        var incomePartner: Double?
        var incomeJoint: Double?

        /// Converts the day's sums at the day's rate; false, and nothing added, without a stored
        /// rate.
        mutating func add(_ day: CategoryDay, _ converter: RateConverter) -> Bool {
            func converted(_ amount: ExactDecimal) -> Double? {
                converter.convert(NumberText.fromDecimal(amount), from: day.currency, on: day.date)
            }
            guard let income = converted(day.income), let expense = converted(day.expense) else { return false }
            total += income
            self.income += income
            total += expense
            self.expense += expense
            transactionCount += day.count
            if !day.incomePartner.coefficient.isZero, let partner = converted(day.incomePartner) {
                incomePartner = (incomePartner ?? 0) + partner
            }
            if !day.incomeJoint.coefficient.isZero, let joint = converted(day.incomeJoint) {
                incomeJoint = (incomeJoint ?? 0) + joint
            }
            return true
        }

        func screenValue(_ categoryId: Int?, _ category: PivotCategory) throws -> StatisticsCategoryPivot.Item {  // lint:allow raw-id a pivot cell's grouping key, not a stored entity id
            func money(_ amount: Double) throws -> Decimal { try ScreenValue.decimal(AggregationsArea.roundMoney(amount)) }
            var owners: [String: Decimal] = [:]
            if let incomeJoint { owners["joint"] = try money(incomeJoint) }
            if let incomePartner { owners["partner"] = try money(incomePartner) }
            return .init(
                categoryId: categoryId.map { CategoryID($0) }, categoryName: category.name, categoryPathIds: category.pathIds,
                categoryPathSegments: category.pathSegments, total: try money(total), income: try money(income),
                expense: try money(expense), transactionCount: transactionCount,
                incomeByOwner: owners.isEmpty ? nil : owners)
        }
    }
}
