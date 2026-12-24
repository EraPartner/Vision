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
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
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
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        startDate: String?, endDate: String?
    ) throws -> Tallied<StatisticsRecipientInsights> {
        let excl = ExclusionClauses.build(
            excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)
        let dateWhere = dateRangeClause(startDate, endDate)

        let topRows = try session.rows(
            """
            SELECT
              COALESCE(pr.name, r.name)   AS recipient_name,
              COALESCE(pr.id, r.id)       AS recipient_id,
              t.date,
              t.currency,
              dec_sum(dec_abs(t.amount))  AS total_abs_amount,
              count(*)                    AS tx_count,
              min(t.date)                 AS first_seen,
              max(t.date)                 AS last_seen
            FROM transactions t
            JOIN recipients r ON t.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            WHERE dec_sign(t.amount) < 0
              AND t.is_active = true
              AND t.is_transfer = false
              \(excl.whereClause)
              \(dateWhere)
            GROUP BY COALESCE(pr.id, r.id), COALESCE(pr.name, r.name), t.date, t.currency
            """)
        var tally = UnconvertedTally()
        let topConverted = try convert(
            session, rows: try topRows.map(merchantRow), target: target, tally: &tally)

        struct RecipientAgg {
            var recipientId: Int  // lint:allow raw-id a pivot row's grouping key, not a stored entity id
            var name: String
            var totalSpend = 0.0
            var transactionCount = 0.0
            var firstSeen: String?
            var lastSeen: String?
        }
        var recipientAgg: [Int: RecipientAgg] = [:]
        var recipientOrder: [Int] = []
        for row in topConverted {
            guard let eur = row.amountEur else { continue }
            let rid = Int(row.entityId)
            if recipientAgg[rid] == nil {
                recipientOrder.append(rid)
                recipientAgg[rid] = RecipientAgg(
                    recipientId: rid, name: row.label,
                    firstSeen: row.firstSeen, lastSeen: row.lastSeen)
            }
            var seen = recipientAgg[rid]!  // lint:allow force-unwrap seeded in the nil check above
            seen.totalSpend = try PrecisionDecimal(seen.totalSpend).plus(PrecisionDecimal(eur)).toNumber
            seen.transactionCount += Double(row.count)
            if let firstSeen = row.firstSeen, firstSeen < (seen.firstSeen ?? "") || seen.firstSeen == nil {
                seen.firstSeen = firstSeen
            }
            if let lastSeen = row.lastSeen, lastSeen > (seen.lastSeen ?? "") || seen.lastSeen == nil {
                seen.lastSeen = lastSeen
            }
            recipientAgg[rid] = seen
        }

        var topMerchants: [StatisticsRecipientInsights.Merchant] = []
        for rid in recipientOrder {
            guard let recipient = recipientAgg[rid] else { continue }
            guard let firstSeen = recipient.firstSeen, let lastSeen = recipient.lastSeen else {
                throw ScreenValue.refused(recipient.name)
            }
            let totalSpend = try roundMoney(recipient.totalSpend)
            topMerchants.append(
                .init(
                    recipientId: RecipientID(recipient.recipientId), name: recipient.name,
                    totalSpend: try ScreenValue.decimal(totalSpend),
                    transactionCount: try ScreenValue.integer(recipient.transactionCount),
                    avgAmount: try ScreenValue.decimal(roundMoney(totalSpend / recipient.transactionCount)),
                    firstSeen: firstSeen, lastSeen: lastSeen))
        }
        topMerchants = PortfolioSummaryResponse.stableSorted(topMerchants) { $0.totalSpend > $1.totalSpend }

        // The month-over-month card: like-for-like windows, capped at the same day-of-month.
        // Both windows are days of the rows grouped above (consolidated-95 #53).
        let todayYmd = session.today()
        let monthStart = try CalendarDays.firstOfMonth(todayYmd, monthOffset: 0)
        let previousStart = try CalendarDays.firstOfMonth(todayYmd, monthOffset: -1)
        let previousEnd = try CalendarDays.adding(
            CalendarDays.difference(from: monthStart, to: todayYmd), to: previousStart)
        let momConverted = topConverted.filter { row in
            row.date >= previousStart && (row.date >= monthStart || row.date <= previousEnd)
        }
        for row in momConverted where row.amountEur == nil { tally.note(row.currency, 1) }

        let currentPeriod = String(monthStart.prefix(7))
        let prevPeriod = String(previousStart.prefix(7))

        struct MomAgg {
            var name: String
            var current = 0.0
            var previous = 0.0
        }
        var momAgg: [Int: MomAgg] = [:]
        var momOrder: [Int] = []
        for row in momConverted {
            guard let eur = row.amountEur else { continue }
            let rid = row.entityId
            if momAgg[rid] == nil {
                momOrder.append(rid)
                momAgg[rid] = MomAgg(name: row.label)
            }
            var agg = momAgg[rid]!  // lint:allow force-unwrap seeded in the nil check above
            let period = row.date.prefix(7)
            if period == currentPeriod {
                agg.current = try PrecisionDecimal(agg.current).plus(PrecisionDecimal(eur)).toNumber
            } else if period == prevPeriod {
                agg.previous = try PrecisionDecimal(agg.previous).plus(PrecisionDecimal(eur)).toNumber
            }
            momAgg[rid] = agg
        }

        var monthOverMonth: [StatisticsRecipientInsights.Change] = []
        for rid in momOrder {
            guard let agg = momAgg[rid], agg.previous > 0, agg.current > 0 else { continue }
            let current = try roundMoney(agg.current)
            let previous = try roundMoney(agg.previous)
            monthOverMonth.append(
                .init(
                    recipientId: RecipientID(rid), name: agg.name, currentSpend: try ScreenValue.decimal(current),
                    previousSpend: try ScreenValue.decimal(previous),
                    changePercent: try ScreenValue.decimal(
                        (((current - previous) / previous) * 100 * 10).rounded() / 10)))
        }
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

    /// One grouped merchant row of the insights queries.
    private static func merchantRow(_ row: SQLRow) throws -> ConvertibleRow {
        var convertible = ConvertibleRow(
            amount: (try? PrecisionDecimal.from(try row.text("total_abs_amount")).toNumber) ?? 0,
            currency: AccountsArea.storedCurrencyCode(try row.text("currency")),
            date: String(try row.text("date").prefix(10)),
            count: Int(Double((try? row.int64("tx_count")) ?? 0)),
            entityId: Int((try? row.int64("recipient_id")) ?? 0),  // lint:allow raw-id a pivot row's grouping key, not a stored entity id
            label: try row.text("recipient_name"))
        convertible.firstSeen = try row.optionalText("first_seen").map { String($0.prefix(10)) }
        convertible.lastSeen = try row.optionalText("last_seen").map { String($0.prefix(10)) }
        return convertible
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
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<StatisticsRecipientYears> {
        let build = { () throws -> Enveloped<StatisticsRecipientYears> in

            let excl = ExclusionClauses.build(
                excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)
            let rows = try session.rows(
                """
                SELECT
                  date_part('year', t.date) AS year,
                  COALESCE(pr.id, r.id) AS recipient_id,
                  COALESCE(pr.name, r.name) AS name,
                  t.date, t.currency,
                  dec_sum(dec_abs(t.amount)) AS abs_amount,
                  count(*) AS cnt
                FROM transactions t
                LEFT JOIN recipients r ON t.recipient_id = r.id
                LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
                WHERE t.is_active = true
                  AND dec_sign(t.amount) < 0
                  AND t.is_transfer = false
                  \(excl.whereClause)
                  \(dateRangeClause(startDate, endDate))
                GROUP BY date_part('year', t.date), COALESCE(pr.id, r.id), COALESCE(pr.name, r.name), t.date, t.currency
                """)
            var tally = UnconvertedTally()
            let converted = try convert(
                session, rows: try rows.map { row in
                    ConvertibleRow(
                        amount: (try? PrecisionDecimal.from(try row.text("abs_amount")).toNumber) ?? 0,
                        currency: AccountsArea.storedCurrencyCode(try row.text("currency")),
                        date: String(try row.text("date").prefix(10)),
                        count: Int(Double((try? row.int64("cnt")) ?? 0)),
                        entityId: Int((try? row.int64("recipient_id")) ?? 0),  // lint:allow raw-id a pivot row's grouping key, not a stored entity id
                        label: try row.text("name"),
                        year: Int((try? row.optionalDouble("year")) ?? 0))
                }, target: target, tally: &tally)

            struct YearRecipient {
                var recipientId: Int  // lint:allow raw-id a pivot row's grouping key, not a stored entity id
                var name: String
                var totalSpend = 0.0
                var transactionCount = 0.0
            }
            var byYear: [Int: [Int: YearRecipient]] = [:]
            var order: [Int: [Int]] = [:]
            for row in converted {
                guard let eur = row.amountEur else { continue }
                let year = row.year
                let rid = row.entityId
                if byYear[year]?[rid] == nil { order[year, default: []].append(rid) }
                var recipient = byYear[year]?[rid] ?? YearRecipient(recipientId: rid, name: row.label)
                recipient.totalSpend = try PrecisionDecimal(recipient.totalSpend).plus(PrecisionDecimal(abs(eur))).toNumber
                recipient.transactionCount += Double(row.count)
                byYear[year, default: [:]][rid] = recipient
            }

            var recipientsByYear: [String: [StatisticsRecipientYears.Merchant]] = [:]
            for (year, ids) in order {
                let list = try ids.compactMap { byYear[year]?[$0] }.map { recipient in
                    StatisticsRecipientYears.Merchant(
                        recipientId: RecipientID(recipient.recipientId), name: recipient.name,
                        totalSpend: try ScreenValue.decimal(roundMoney(recipient.totalSpend)),
                        transactionCount: try ScreenValue.integer(recipient.transactionCount))
                }
                recipientsByYear[String(year)] = Array(
                    PortfolioSummaryResponse.stableSorted(list) { $0.totalSpend > $1.totalSpend }.prefix(20))
            }
            let years = Tallied(value: StatisticsRecipientYears(recipientsByYear: recipientsByYear), tally: tally)
            return try envelope(session, years.value, data: years.json)
        }
        guard let caches else { return try build() }
        return try caches.recipientYears.resolve(
            key: "rby|\(target)|r:\(statsKeyPart(excludedRecipientIds))|c:\(statsKeyPart(excludedCategoryIds))"
            + "|s:\(startDate ?? "")|e:\(endDate ?? "")", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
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
    /// rounded to cents and sorted ascending by total.
    static func periodPivot(_ converted: [ConvertibleRow]) throws -> [String: [PivotEntity]] {
        var periods: [String: [Int: PivotEntity]] = [:]
        var order: [String: [Int]] = [:]
        for row in converted {
            guard let eur = row.amountEur else { continue }
            if periods[row.period]?[row.entityId] == nil {
                order[row.period, default: []].append(row.entityId)
            }
            var entity = periods[row.period]?[row.entityId]
                ?? PivotEntity(id: row.entityId, label: row.label)
            entity.total += abs(eur)
            entity.transactionCount += Double(row.count)
            periods[row.period, default: [:]][row.entityId] = entity
        }
        return try order.reduce(into: [:]) { pivot, ordered in
            let (period, ids) = ordered
            let list = try ids.compactMap { periods[period]?[$0] }.map { entity in
                var rounded = entity
                rounded.total = try roundMoney(entity.total)
                return rounded
            }
            pivot[period] = PortfolioSummaryResponse.stableSorted(list) { $0.total < $1.total }
        }
    }

    /// One entity of a period: its total in the target currency and its number of rows.
    struct PivotEntity {
        let id: Int
        let label: String
        var total = 0.0
        var transactionCount = 0.0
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
                    ("transactionCount", .number(entity.transactionCount)),
                ]))
            })
        }
        return WireObject([
            (key, .object(periods)), ("conversion", WireValue(try JSONValue.wire(conversion))),
        ])
    }

    private static func recipientPivotAnswer(
        _ session: BackendSession, _ rows: [ConvertibleRow]
    ) throws -> Enveloped<CustomRecipientPivot> {
        let pivot = try periodPivot(rows)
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
        _ session: BackendSession, _ rows: [ConvertibleRow]
    ) throws -> Enveloped<CustomTagPivot> {
        let pivot = try periodPivot(rows)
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
        _ session: BackendSession, target: String, excludedRecipientIds: [Int], recipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        bucketName: String, startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<CustomRecipientPivot> {
        let build = { () throws -> Enveloped<CustomRecipientPivot> in

            let excl = ExclusionClauses.build(excludedCategoryIds: [], excludedRecipientIds: excludedRecipientIds)
            let periodExpr = bucketName == "yearly" ? "to_char(t.date, 'YYYY')" : "to_char(t.date, 'YYYY-MM')"  // lint:allow string-literal-compare the bucket query's two fixed spellings

            var recipientInclude = ""
            if !recipientIds.isEmpty {
                let ids = recipientIds.map(String.init).joined(separator: ", ")  // lint:allow raw-id the route-validated inclusion list, not a stored entity id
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
                    return try recipientPivotAnswer(session, [])
                }
                let members = memberIds.map(String.init).joined(separator: ", ")
                recipientInclude = "AND t.recipient_id IN (SELECT value FROM json_each('[\(members)]'))"
            }

            let rows = try session.rows(
                """
                SELECT
                  COALESCE(pr.id, r.id)       AS recipient_id,
                  COALESCE(pr.name, r.name)   AS recipient_name,
                  \(periodExpr)               AS period,
                  t.date, t.currency,
                  dec_sum(dec_abs(t.amount))  AS abs_amount,
                  count(*)                    AS cnt
                FROM transactions t
                JOIN recipients r ON t.recipient_id = r.id
                LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
                WHERE t.is_active = true
                  AND dec_sign(t.amount) < 0
                  AND t.is_transfer = false
                  \(excl.whereClause)
                  \(recipientInclude)
                  \(dateRangeClause(startDate, endDate))
                GROUP BY COALESCE(pr.id, r.id), COALESCE(pr.name, r.name), \(periodExpr), t.date, t.currency
                """)
            var discardedTally = UnconvertedTally()
            let converted = try convert(
                session, rows: try rows.map { row in
                    ConvertibleRow(
                        amount: (try? PrecisionDecimal.from(try row.text("abs_amount")).toNumber) ?? 0,
                        currency: AccountsArea.storedCurrencyCode(try row.text("currency")),
                        date: String(try row.text("date").prefix(10)),
                        count: Int(Double((try? row.int64("cnt")) ?? 0)),
                        entityId: Int((try? row.int64("recipient_id")) ?? 0),  // lint:allow raw-id a pivot row's grouping key, not a stored entity id
                        label: try row.text("recipient_name"),
                        period: try row.text("period"))
                }, target: target, tally: &discardedTally)
            return try recipientPivotAnswer(session, converted)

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
        _ session: BackendSession, target: String, startDate: String?, endDate: String?,  // lint:allow raw-currency the normalized target currency of the route
        bucketName: String, tagIds: [Int], all: Bool, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<CustomTagPivot> {
        let build = { () throws -> Enveloped<CustomTagPivot> in

            if !all && tagIds.isEmpty {
                return try tagPivotAnswer(session, [])
            }

            let periodExpr = bucketName == "yearly" ? "to_char(t.date, 'YYYY')" : "to_char(t.date, 'YYYY-MM')"  // lint:allow string-literal-compare the bucket query's two fixed spellings
            var filters = ""
            if !all {
                let ids = tagIds.map(String.init).joined(separator: ", ")
                filters += " AND tt.tag_id IN (SELECT value FROM json_each('[\(ids)]'))"
            }
            filters += dateRangeClause(startDate, endDate)

            let rows = try session.rows(
                """
                SELECT
                  tt.tag_id      AS tag_id,
                  tg.slug        AS tag_slug,
                  \(periodExpr)  AS period,
                  t.date, t.currency,
                  dec_sum(dec_abs(t.amount)) AS abs_amount,
                  count(*)           AS cnt
                FROM transactions t
                JOIN transaction_tags tt ON tt.transaction_id = t.id
                JOIN tags tg ON tg.id = tt.tag_id
                WHERE t.is_active = true
                  AND dec_sign(t.amount) < 0
                  AND t.is_transfer = false
                  \(filters)
                GROUP BY tt.tag_id, tg.slug, \(periodExpr), t.date, t.currency
                """)
            var discardedTally = UnconvertedTally()
            let converted = try convert(
                session, rows: try rows.map { row in
                    ConvertibleRow(
                        amount: (try? PrecisionDecimal.from(try row.text("abs_amount")).toNumber) ?? 0,
                        currency: AccountsArea.storedCurrencyCode(try row.text("currency")),
                        date: String(try row.text("date").prefix(10)),
                        count: Int(Double((try? row.int64("cnt")) ?? 0)),
                        entityId: Int((try? row.int64("tag_id")) ?? 0),  // lint:allow raw-id a pivot row's grouping key, not a stored entity id
                        label: try row.text("tag_slug"),
                        period: try row.text("period"))
                }, target: target, tally: &discardedTally)

            return try tagPivotAnswer(session, converted)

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
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil
    ) throws -> Enveloped<StatisticsCategoryPivot> {
        let data = try categoryPivotData(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate, caches: caches)
        return try envelope(session, data.value, data: data.json)
    }

    /// The route's data alone, for the tax dashboard's in-process call.
    static func categoryPivotData(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> Tallied<StatisticsCategoryPivot> {
        var issues: [String] = []
        let target = targetCurrency(request)
        let excludedCategoryIds = idList(request, "excluded_category_ids", &issues)
        let excludedRecipientIds = idList(request, "excluded_recipient_ids", &issues)
        let (startDate, endDate) = dateRange(request, &issues)
        try queryIssues(issues)
        return try categoryPivotData(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate, caches: caches)
    }

    /// The category pivot's data over typed options (ADR-276): the native service and the tax
    /// dashboard pass the values directly; the parity envelope keeps the query parse above.
    static func categoryPivotData(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil
    ) throws -> Tallied<StatisticsCategoryPivot> {
        let build = { () throws -> Tallied<StatisticsCategoryPivot> in

            let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
            let excl = ExclusionClauses.build(
                excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)

            let pivotRows = try session.rows(
                """
                SELECT
                  COALESCE(t.category_id, r.default_category_id, pr.default_category_id) AS category_id,
                  CASE WHEN c.legacy_compatible
                       THEN COALESCE(c.general, '') || ': ' || COALESCE(c.detail, '')
                       ELSE c.path_name END AS category_name,
                  path.ids AS category_path_ids,
                  path.names AS category_path_segments,
                  to_char(t.date, 'YYYY-MM') AS period,
                  t.date, t.currency,
                  dec_sum(t.amount) FILTER (WHERE dec_sign(t.amount) >= 0) AS income,
                  dec_sum(t.amount) FILTER (WHERE dec_sign(t.amount) < 0) AS expense,
                  dec_sum(t.amount) FILTER (WHERE dec_sign(t.amount) >= 0 AND acct.owner = 'partner') AS income_partner,
                  dec_sum(t.amount) FILTER (WHERE dec_sign(t.amount) >= 0 AND acct.owner = 'joint') AS income_joint,
                  count(*) AS cnt
                FROM transactions t
                LEFT JOIN accounts acct ON acct.id = t.account_id
                LEFT JOIN recipients r ON t.recipient_id = r.id
                LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
                LEFT JOIN categories c ON COALESCE(t.category_id, r.default_category_id, pr.default_category_id) = c.id
                LEFT JOIN category_paths path ON path.id = c.id
                WHERE t.is_active = true
                  \(includeTransfers ? "" : "AND t.is_transfer = false")
                  AND COALESCE(t.category_id, r.default_category_id, pr.default_category_id) IS NOT NULL
                  \(excl.whereClause)
                  \(dateRangeClause(startDate, endDate))
                GROUP BY COALESCE(t.category_id, r.default_category_id, pr.default_category_id),
                         c.id, path.ids, path.names, to_char(t.date, 'YYYY-MM'), t.date, t.currency
                ORDER BY period
                """)

            struct Cell {
                var categoryId: Int?  // lint:allow raw-id a pivot cell's grouping key, not a stored entity id
                var categoryName: String
                var pathIds: [Int]
                var pathSegments: [String]
                var total = 0.0
                var income = 0.0
                var expense = 0.0
                var transactionCount = 0.0
                var incomeByOwner: [String: Double]?
            }
            // Two conversion legs per group (income + expense, plus the owner legs when non-zero),
            // so each converts at its own date's rate; cnt counts once, on the income leg.
            var legs: [ConvertibleRow] = []
            var legMeta: [(period: String, categoryId: Int?, name: String, pathIds: [Int], segments: [String], count: Int, leg: String)] = []  // lint:allow raw-id a pivot cell's grouping key, not a stored entity id
            for row in pivotRows {
                let period = try row.text("period")
                let rawCategoryId = (try? row.optionalInt64("category_id")).flatMap { Int($0) }
                let name = try row.text("category_name")
                let pathIdsText: String? = (try? row.optionalText("category_path_ids")) ?? nil
                let pathIds = pathIdsText.flatMap { text -> [Int]? in
                    guard case .array(let values)? = WireValue.parse(text) else { return nil }
                    return values.compactMap { value -> Int? in
                        guard case .number(let number) = value else { return nil }
                        return Int(exactly: number)
                    }
                } ?? []
                let segmentsText: String? = (try? row.optionalText("category_path_segments")) ?? nil
                let segments = segmentsText.flatMap { text -> [String]? in
                    guard case .array(let values)? = WireValue.parse(text) else { return nil }
                    return values.compactMap { $0.stringValue }
                } ?? []
                let count = Int(Double((try? row.int64("cnt")) ?? 0))
                let currency = AccountsArea.storedCurrencyCode(try row.text("currency"))
                let date = String(try row.text("date").prefix(10))
                func amount(_ column: String) -> Double {
                    (try? PrecisionDecimal.from(try? row.optionalText(column)).toNumber) ?? 0
                }
                func leg(_ column: String, _ legName: String, legCount: Int = 0) {
                    legs.append(ConvertibleRow(
                        amount: amount(column), currency: currency, date: date, count: legCount,
                        entityId: 0, label: "", period: period))
                    legMeta.append((period, rawCategoryId, name, pathIds, segments, count, legName))
                }
                leg("income", "income", legCount: count)
                leg("expense", "expense")
                let incomePartner = amount("income_partner")
                if incomePartner != 0 { leg("income_partner", "income_partner") }
                let incomeJoint = amount("income_joint")
                if incomeJoint != 0 { leg("income_joint", "income_joint") }
            }
            var tally = UnconvertedTally()
            // The income leg alone carries the group's count, so a (category, date, currency)
            // group without a stored rate is counted exactly once.
            let converted = try convert(session, rows: legs, target: target, tally: &tally)

            var periodCatMap: [String: [String: Cell]] = [:]
            var periodOrder: [String] = []
            var cellOrder: [String: [String]] = [:]
            for (index, row) in converted.enumerated() {
                guard let eur = row.amountEur else { continue }
                let meta = legMeta[index]
                let catKey = meta.categoryId.map(String.init) ?? "null"
                if periodCatMap[meta.period]?[catKey] == nil {
                    if periodCatMap[meta.period] == nil { periodOrder.append(meta.period) }
                    cellOrder[meta.period, default: []].append(catKey)
                    periodCatMap[meta.period, default: [:]][catKey] = Cell(
                        categoryId: meta.categoryId,
                        categoryName: meta.name.isEmpty ? "Uncategorised" : meta.name,
                        pathIds: meta.pathIds, pathSegments: meta.segments)
                }
                var cell = periodCatMap[meta.period]?[catKey] ?? periodCatMap[meta.period]![catKey]!  // lint:allow force-unwrap seeded in the nil check above
                if meta.leg == "income_partner" || meta.leg == "income_joint" {  // lint:allow string-literal-compare the conversion legs' fixed names
                    let owner = meta.leg == "income_partner" ? "partner" : "joint"  // lint:allow string-literal-compare the conversion legs' fixed names
                    var byOwner = cell.incomeByOwner ?? [:]
                    byOwner[owner, default: 0] += eur
                    cell.incomeByOwner = byOwner
                } else {
                    cell.total += eur
                    if meta.leg == "income" {  // lint:allow string-literal-compare the conversion leg's fixed name
                        cell.income += eur
                        cell.transactionCount += Double(meta.count)
                    } else {
                        cell.expense += eur
                    }
                }
                periodCatMap[meta.period]?[catKey] = cell
            }

            var pivot: [String: [StatisticsCategoryPivot.Item]] = [:]
            for period in periodOrder {
                let list = try (cellOrder[period] ?? []).compactMap { periodCatMap[period]?[$0] }.map { cell in
                    StatisticsCategoryPivot.Item(
                        categoryId: cell.categoryId.map { CategoryID($0) }, categoryName: cell.categoryName,
                        categoryPathIds: cell.pathIds.map { CategoryID($0) }, categoryPathSegments: cell.pathSegments,
                        total: try ScreenValue.decimal(roundMoney(cell.total)),
                        income: try ScreenValue.decimal(roundMoney(cell.income)),
                        expense: try ScreenValue.decimal(roundMoney(cell.expense)),
                        transactionCount: try ScreenValue.integer(cell.transactionCount),
                        incomeByOwner: try cell.incomeByOwner?.mapValues { try ScreenValue.decimal(roundMoney($0)) })
                }
                pivot[period] = PortfolioSummaryResponse.stableSorted(list) { $0.total < $1.total }
            }
            return Tallied(
                value: StatisticsCategoryPivot(categoryPivot: pivot), tally: tally, omitting: ["incomeByOwner"])

        }
        guard let caches else { return try build() }
        return try caches.categoryPivotData.resolve(
            key: "cat|\(target)|c:\(statsKeyPart(excludedCategoryIds))|r:\(statsKeyPart(excludedRecipientIds))"
            + "|s:\(startDate ?? "")|e:\(endDate ?? "")", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }
}
