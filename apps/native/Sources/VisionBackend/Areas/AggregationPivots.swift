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
    static func recipientInsights(_ session: BackendSession, request: InProcessRequest) throws -> HandlerResult {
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
    ) throws -> HandlerResult {
        let data = try recipientInsightsData(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate)
        return try envelope(session, data: .object(data), source: "live")
    }

    /// `computeRecipientInsights(options)` with options already parsed: the route's, or the
    /// report fetcher's. The bounds are `YYYY-MM-DD` digits either way (the report's period
    /// schema pins that shape), so they are safe to inline.
    static func recipientInsightsData(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        startDate: String?, endDate: String?
    ) throws -> WireObject {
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

        var topMerchants: [(totalSpend: Double, json: WireValue)] = []
        for rid in recipientOrder {
            guard var recipient = recipientAgg[rid] else { continue }
            recipient.totalSpend = try roundMoney(recipient.totalSpend)
            topMerchants.append((recipient.totalSpend, .object(WireObject([
                ("recipientId", .number(Double(recipient.recipientId))),
                ("name", .string(recipient.name)),
                ("totalSpend", ForecastJSON.number(recipient.totalSpend)),
                ("transactionCount", .number(recipient.transactionCount)),
                ("firstSeen", recipient.firstSeen.map(WireValue.string) ?? .null),
                ("lastSeen", recipient.lastSeen.map(WireValue.string) ?? .null),
                ("avgAmount", ForecastJSON.number(try roundMoney(recipient.totalSpend / recipient.transactionCount))),
            ]))))
        }
        topMerchants.sort { $0.totalSpend > $1.totalSpend }

        // The month-over-month card: like-for-like windows, capped at the same day-of-month.
        let todayYmd = session.today()
        let momRows = try session.rows(
            """
            SELECT
              COALESCE(pr.id, r.id)       AS recipient_id,
              COALESCE(pr.name, r.name)   AS recipient_name,
              to_char(t.date, 'YYYY-MM')  AS period,
              t.date,
              t.currency,
              dec_sum(dec_abs(t.amount))  AS abs_amount
            FROM transactions t
            JOIN recipients r ON t.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            WHERE dec_sign(t.amount) < 0
              AND t.is_active = true
              AND t.is_transfer = false
              AND t.date >= add_months(date_trunc('month', ?), -1)
              AND (
                t.date >= date_trunc('month', ?)
                OR t.date <= add_days(add_months(date_trunc('month', ?), -1),
                                      date_diff_days(?, date_trunc('month', ?)))
              )
              \(excl.whereClause)
              \(dateWhere)
            GROUP BY COALESCE(pr.id, r.id), COALESCE(pr.name, r.name), to_char(t.date, 'YYYY-MM'), t.date, t.currency
            """,
            [.text(todayYmd), .text(todayYmd), .text(todayYmd), .text(todayYmd), .text(todayYmd)])
        let momConverted = try convert(
            session, rows: try momRows.map { row in
                ConvertibleRow(
                    amount: (try? PrecisionDecimal.from(try row.text("abs_amount")).toNumber) ?? 0,
                    currency: AccountsArea.storedCurrencyCode(try row.text("currency")),
                    date: String(try row.text("date").prefix(10)),
                    count: 1,
                    entityId: Int((try? row.int64("recipient_id")) ?? 0),  // lint:allow raw-id a pivot row's grouping key, not a stored entity id
                    label: try row.text("recipient_name"),
                    period: try row.text("period"))
            }, target: target, tally: &tally)

        let periodRow = try session.row(
            """
            SELECT to_char(?, 'YYYY-MM') AS current_period,
                   to_char(add_months(?, -1), 'YYYY-MM') AS prev_period
            """,
            [.text(todayYmd), .text(todayYmd)])
        guard let periodRow else {
            throw SQLRowDecodingError(column: "current_period", problem: "the period query returned no row")
        }
        let currentPeriod = try periodRow.text("current_period")
        let prevPeriod = try periodRow.text("prev_period")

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
            if row.period == currentPeriod {
                agg.current = try PrecisionDecimal(agg.current).plus(PrecisionDecimal(eur)).toNumber
            } else if row.period == prevPeriod {
                agg.previous = try PrecisionDecimal(agg.previous).plus(PrecisionDecimal(eur)).toNumber
            }
            momAgg[rid] = agg
        }

        var monthOverMonth: [(currentSpend: Double, json: WireValue)] = []
        for rid in momOrder {
            guard let agg = momAgg[rid], agg.previous > 0, agg.current > 0 else { continue }
            let current = try roundMoney(agg.current)
            let previous = try roundMoney(agg.previous)
            monthOverMonth.append((current, .object(WireObject([
                ("recipientId", .number(Double(rid))),
                ("name", .string(agg.name)),
                ("currentSpend", ForecastJSON.number(current)),
                ("previousSpend", ForecastJSON.number(previous)),
                ("changePercent", .number((((current - previous) / previous) * 100 * 10).rounded() / 10)),
            ]))))
        }
        monthOverMonth.sort { $0.currentSpend > $1.currentSpend }

        var data = WireObject()
        data["topMerchants"] = .array(topMerchants.map { $0.json })
        data["monthOverMonth"] = .array(monthOverMonth.prefix(10).map { $0.json })
        tally.fields(&data)
        return data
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
    ) throws -> HandlerResult {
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
    ) throws -> HandlerResult {
        let build = { () throws -> HandlerResult in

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

            var recipientsByYear = WireObject()
            for year in order.keys.sorted() {
                var list: [(total: Double, json: WireValue)] = []
                for rid in order[year] ?? [] {
                    guard var recipient = byYear[year]?[rid] else { continue }
                    recipient.totalSpend = try roundMoney(recipient.totalSpend)
                    list.append((recipient.totalSpend, .object(WireObject([
                        ("recipientId", .number(Double(recipient.recipientId))),
                        ("name", .string(recipient.name)),
                        ("totalSpend", ForecastJSON.number(recipient.totalSpend)),
                        ("transactionCount", .number(recipient.transactionCount)),
                    ]))))
                }
                list.sort { $0.total > $1.total }
                recipientsByYear[String(year)] = .array(list.prefix(20).map { $0.json })
            }

            var data = WireObject()
            data["recipientsByYear"] = .object(recipientsByYear)
            tally.fields(&data)
            return try envelope(session, data: .object(data), source: "live")

        }
        guard let caches else { return try build() }
        return try caches.statistics.resolve(
            key: "rby|\(target)|r:\(statsKeyPart(excludedRecipientIds))|c:\(statsKeyPart(excludedCategoryIds))"
            + "|s:\(startDate ?? "")|e:\(endDate ?? "")", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

    // MARK: - The period pivots

    /// One converted pivot row's conversion contract (`PeriodPivotConversion`): whether any
    /// row fell back to the latest stored rate, which currencies that touched, and the rows
    /// left out for want of a stored rate.
    static func periodPivotConversion(_ rows: [ConvertibleRow]) -> WireObject {
        var fellBack: Set<String> = []
        var tally = UnconvertedTally()
        for row in rows {
            if row.usedFallbackRate, row.amountEur != nil {
                let code = TextWhitespace.trim(row.currency.uppercased())
                if !code.isEmpty { fellBack.insert(code) }
            }
            if row.amountEur == nil { tally.note(row.currency, row.count) }
        }
        var conversion = WireObject()
        conversion["usedHistoricalFallback"] = .bool(!fellBack.isEmpty)
        conversion["affectedCurrencies"] = .array(fellBack.sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }.map(WireValue.string))
        conversion["unconvertedCount"] = .int(tally.count)
        conversion["unconvertedCurrencies"] = .array(tally.currencies.sorted { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }.map(WireValue.string))
        return conversion
    }

    /// `buildPeriodPivot`: per period, per entity totals of the absolute converted amounts,
    /// rounded to cents and sorted ascending by total.
    static func periodPivot(
        _ converted: [ConvertibleRow], idKey: String, labelKey: String
    ) throws -> WireObject {
        struct Entity {
            var id: Int
            var label: String
            var total = 0.0
            var transactionCount = 0.0
        }
        var periods: [String: [Int: Entity]] = [:]
        var order: [String: [Int]] = [:]
        for row in converted {
            guard let eur = row.amountEur else { continue }
            if periods[row.period]?[row.entityId] == nil {
                order[row.period, default: []].append(row.entityId)
            }
            var entity = periods[row.period]?[row.entityId]
                ?? Entity(id: row.entityId, label: row.label)
            entity.total += abs(eur)
            entity.transactionCount += Double(row.count)
            periods[row.period, default: [:]][row.entityId] = entity
        }
        var pivot = WireObject()
        for period in periods.keys.sorted(by: { Array($0.utf16).lexicographicallyPrecedes(Array($1.utf16)) }) {
            var list: [(total: Double, json: WireValue)] = []
            for id in order[period] ?? [] {
                guard var entity = periods[period]?[id] else { continue }
                let total = try roundMoney(entity.total)
                entity.total = total
                var json = WireObject()
                json[idKey] = .number(Double(entity.id))
                json[labelKey] = .string(entity.label)
                json["total"] = ForecastJSON.number(total)
                json["transactionCount"] = .number(entity.transactionCount)
                list.append((total, .object(json)))
            }
            list.sort { $0.total < $1.total }
            pivot[period] = .array(list.map { $0.json })
        }
        return pivot
    }

    /// `getRecipientPivot` (`recipientPivotQuery`): per-recipient spending per period, with the
    /// optional alias-resolved inclusion narrowing (ADR-041 amendment).
    static func recipientPivot(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> HandlerResult {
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
    ) throws -> HandlerResult {
        let build = { () throws -> HandlerResult in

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
                    var empty = WireObject()
                    empty["recipientPivot"] = .object(WireObject())
                    empty["conversion"] = .object(periodPivotConversion([]))
                    return try envelope(session, data: .object(empty), source: "live")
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
            let all = converted

            var data = WireObject()
            data["recipientPivot"] = .object(try periodPivot(all, idKey: "recipientId", labelKey: "name"))
            data["conversion"] = .object(periodPivotConversion(all))
            return try envelope(session, data: .object(data), source: "live")

        }
        guard let caches else { return try build() }
        return try caches.statistics.resolve(
            key: "rpv|\(target)|b:\(bucketName)|s:\(startDate ?? "")|e:\(endDate ?? "")"
            + "|ri:\(statsKeyPart(recipientIds))|xr:\(statsKeyPart(excludedRecipientIds))", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

    /// `getTagPivot` (`tagPivotQuery`): per-tag spending per period; without a selection or the
    /// `all` flag there is nothing to chart, so the route short-circuits.
    static func tagPivot(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> HandlerResult {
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
    ) throws -> HandlerResult {
        let build = { () throws -> HandlerResult in

            if !all && tagIds.isEmpty {
                var empty = WireObject()
                empty["tagPivot"] = .object(WireObject())
                empty["conversion"] = .object(periodPivotConversion([]))
                return try envelope(session, data: .object(empty), source: "live")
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

            var data = WireObject()
            data["tagPivot"] = .object(try periodPivot(converted, idKey: "tagId", labelKey: "slug"))
            data["conversion"] = .object(periodPivotConversion(converted))
            return try envelope(session, data: .object(data), source: "live")

        }
        guard let caches else { return try build() }
        return try caches.statistics.resolve(
            key: "tag|\(target)|b:\(bucketName)|s:\(startDate ?? "")|e:\(endDate ?? "")"
            + "|ti:\(statsKeyPart(tagIds))|all:\(all ? 1 : 0)", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

    // MARK: - GET /api/aggregations/category-pivot

    /// `getCategoryPivot`: per-category, per-month income/expense cells with the canonical
    /// 3-level effective category, the ADR-201 owner legs, and both conversion legs per group.
    static func categoryPivot(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> HandlerResult {
        try envelope(
            session, data: .object(categoryPivotData(session, request: request, caches: caches)), source: "live")
    }

    /// The category pivot over typed options (ADR-276): the native service passes the values
    /// directly; the parity envelope keeps the query parse above.
    static func categoryPivot(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        startDate: String?, endDate: String?, caches: BackendResponseCaches? = nil
    ) throws -> HandlerResult {
        try envelope(
            session,
            data: .object(try categoryPivotData(
                session, target: target, excludedCategoryIds: excludedCategoryIds,
                excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate, caches: caches)),
            source: "live")
    }

    /// The route's data alone, for the tax dashboard's in-process call.
    static func categoryPivotData(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> WireObject {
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
    ) throws -> WireObject {
        let build = { () throws -> WireObject in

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

            var categoryPivotJson = WireObject()
            for period in periodOrder {
                var list: [(total: Double, json: WireValue)] = []
                for catKey in cellOrder[period] ?? [] {
                    guard let cell = periodCatMap[period]?[catKey] else { continue }
                    let total = try roundMoney(cell.total)
                    var json = WireObject()
                    json["categoryId"] = cell.categoryId.map { WireValue.number(Double($0)) } ?? .null
                    json["categoryName"] = .string(cell.categoryName)
                    json["categoryPathIds"] = .array(cell.pathIds.map { .number(Double($0)) })
                    json["categoryPathSegments"] = .array(cell.pathSegments.map(WireValue.string))
                    json["total"] = ForecastJSON.number(total)
                    json["income"] = ForecastJSON.number(try roundMoney(cell.income))
                    json["expense"] = ForecastJSON.number(try roundMoney(cell.expense))
                    json["transactionCount"] = .number(cell.transactionCount)
                    if let byOwner = cell.incomeByOwner {
                        var owners = WireObject()
                        for owner in byOwner.keys.sorted() {
                            owners[owner] = ForecastJSON.number(try roundMoney(byOwner[owner] ?? 0))
                        }
                        json["incomeByOwner"] = .object(owners)
                    }
                    list.append((total, .object(json)))
                }
                list.sort { $0.total < $1.total }
                categoryPivotJson[period] = .array(list.map { $0.json })
            }

            var data = WireObject()
            data["categoryPivot"] = .object(categoryPivotJson)
            tally.fields(&data)
            return data

        }
        guard let caches else { return try build() }
        return try caches.categoryPivotData.resolve(
            key: "cat|\(target)|c:\(statsKeyPart(excludedCategoryIds))|r:\(statsKeyPart(excludedRecipientIds))"
            + "|s:\(startDate ?? "")|e:\(endDate ?? "")", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

}
