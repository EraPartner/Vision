import Foundation
import VisionNativeCore

/// `computeMonthlySummary` and `computeAverageVsCurrent` (`services/calculations/aggregation/`)
/// over their repositories: the dashboard's 6-month history (`infoRepositoryMonthly.ts`) and
/// the rolling statistics card (`infoRepositoryAverageVsCurrent.ts`). Both anchor every window
/// edge on the one app-timezone `today` reading (ADR-009), bound into the SQL, and convert each
/// (date, currency) group at that date's stored rate, never a constant.
extension AggregationsArea {
    // MARK: - GET /api/aggregations/monthly-summary

    /// One month while the summary accumulates (`MonthTotals`).
    struct MonthTotals {
        var month: Int
        var year: Int
        var periodStart: String?
        var periodEnd: String?
        var totalSpending = 0.0
        var totalIncome = 0.0
        var netAmount = 0.0
        var transactionCount = 0.0
    }

    /// `formatYearMonthKey`.
    static func yearMonthKey(_ year: Int, _ month: Int) -> String {
        let padded = month < 10 ? "0\(month)" : String(month)
        return "\(year)-\(padded)"
    }

    /// `roundMonthTotals`: income and spending round to cents, the net derives from the rounded
    /// parts, so `net_amount = total_income + total_spending` holds exactly in the response.
    static func roundMonthTotals(_ month: MonthTotals) throws -> MonthTotals {
        var rounded = month
        let spending = try roundMoney(month.totalSpending)
        let income = try roundMoney(month.totalIncome)
        rounded.totalSpending = spending
        rounded.totalIncome = income
        rounded.netAmount = try DecimalMoney.roundMoney(PrecisionDecimal(income).plus(PrecisionDecimal(spending)))
        return rounded
    }

    /// The monthly summary: its rounded months, what no stored rate converts, and where the
    /// route says the figures come from.
    struct MonthlySummary {
        let months: [MonthTotals]
        let tally: UnconvertedTally
        let source: String

        /// The summary as the screens hold it.
        var screenValue: InsightMonthlySummary {
            get throws {
                InsightMonthlySummary(
                    months: try months.map { month in
                        guard let start = month.periodStart, let end = month.periodEnd else {
                            throw ScreenValue.refused(yearMonthKey(month.year, month.month))
                        }
                        return InsightMonth(
                            month: month.month, year: month.year, period_start: start, period_end: end,
                            total_spending: try ScreenValue.decimal(month.totalSpending),
                            total_income: try ScreenValue.decimal(month.totalIncome),
                            net_amount: try ScreenValue.decimal(month.netAmount),
                            transaction_count: try ScreenValue.integer(month.transactionCount))
                    },
                    unconverted_count: tally.count)
            }
        }

        var json: WireObject {
            get throws {
                var data = WireObject()
                data["months"] = .array(months.map(monthJson))
                data["summary"] = .object(try monthlySummaryTotals(months))
                tally.fields(&data)
                return data
            }
        }
    }

    /// `buildMonthlySummary`: the whole window's totals over the rounded months.
    static func monthlySummaryTotals(_ months: [MonthTotals]) throws -> WireObject {
        var spending = PrecisionDecimal.zero
        var income = PrecisionDecimal.zero
        var net = PrecisionDecimal.zero
        for month in months {
            spending = try spending.plus(PrecisionDecimal(month.totalSpending))
            income = try income.plus(PrecisionDecimal(month.totalIncome))
            net = try net.plus(PrecisionDecimal(month.netAmount))
        }
        var summary = WireObject()
        summary["total_spending"] = ForecastJSON.number(spending.toNumber)
        summary["total_income"] = ForecastJSON.number(income.toNumber)
        summary["net_amount"] = ForecastJSON.number(net.toNumber)
        summary["transaction_count"] = .number(months.reduce(0) { $0 + $1.transactionCount })
        summary["period_start"] = months.first?.periodStart.map(WireValue.string) ?? .null
        summary["period_end"] = months.last?.periodEnd.map(WireValue.string) ?? .null
        return summary
    }

    /// `mvAvailable("mv_monthly_summary")` (ADR-263: the views are ordinary tables, empty until
    /// the warmup fills them). The Bun 60 s probe cache only reuses what the same data gives
    /// again, so Swift probes on every request.
    static func mvAvailable(_ session: BackendSession, table: String) -> Bool {
        ((try? session.rows("SELECT 1 FROM \(table) LIMIT 1"))?.isEmpty) == false
    }

    /// `getMonthlyFinancialSummary` and its route: the materialized-view fast path (a whole
    /// month's total at the 1st-of-month rate only matches the live per-day conversion when no
    /// conversion happens, so a heterogeneous view falls through to the live path) while no write
    /// followed the last refill of the view, else the
    /// live month series with canonical exclusions and per-date conversion.
    static func monthlySummary(_ session: BackendSession, request: InProcessRequest) throws
        -> Enveloped<InsightMonthlySummary>
    {
        var issues: [String] = []
        let target = targetCurrency(request)
        let excludedCategoryIds = idList(request, "excluded_category_ids", &issues)
        let excludedRecipientIds = idList(request, "excluded_recipient_ids", &issues)
        let (startDate, endDate) = dateRange(request, &issues)
        let allTime = boolean(request, "all_time", default: false)
        try queryIssues(issues)
        return try monthlySummary(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate, allTime: allTime)
    }

    /// The monthly summary over typed options (ADR-276): the native service passes the values
    /// directly; the parity envelope keeps the query parse above.
    static func monthlySummary(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        startDate: String?, endDate: String?, allTime: Bool
    ) throws -> Enveloped<InsightMonthlySummary> {
        let summary = try monthlySummaryData(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate, allTime: allTime)
        return try envelope(session, summary.screenValue, source: summary.source, data: summary.json)
    }

    /// The route's data alone, for the tax dashboard's in-process call with the options the
    /// tax route already validated.
    static func monthlySummaryData(_ session: BackendSession, request: InProcessRequest) throws -> MonthlySummary {
        var issues: [String] = []
        let target = targetCurrency(request)
        let excludedCategoryIds = idList(request, "excluded_category_ids", &issues)
        let excludedRecipientIds = idList(request, "excluded_recipient_ids", &issues)
        let (startDate, endDate) = dateRange(request, &issues)
        let allTime = boolean(request, "all_time", default: false)
        try queryIssues(issues)
        return try monthlySummaryData(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate, allTime: allTime)
    }

    /// `computeMonthlySummary(options)` with options already parsed: the route's, or the
    /// report fetcher's, which passes its period's bounds unvalidated. `accountIds` is the AI
    /// tools' scope (`getMonthlyFinancialSummary`'s `accountIds`): empty means every account;
    /// a scope skips the MV, which has no account grain.
    static func monthlySummaryData(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        startDate: String?, endDate: String?, allTime: Bool, accountIds: [Int] = []  // lint:allow raw-id the AI tool scope's account ids
    ) throws -> MonthlySummary {
        let todayYmd = session.today()
        let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
        let hasExplicitRange = startDate != nil || endDate != nil

        var tally = UnconvertedTally()
        // `computeMonthlySummary` labels by the request alone: no filters is "mv" even when the
        // repository fell back to the live query (transfers included, a mixed-currency view).
        let source = hasExplicitRange || allTime || !excludedCategoryIds.isEmpty || !excludedRecipientIds.isEmpty
            ? "live" : "mv"

        // ── The MV fast path ────────────────────────────────────────────────────────
        let mvUsable = !includeTransfers && !allTime && !hasExplicitRange
            && excludedCategoryIds.isEmpty && excludedRecipientIds.isEmpty && accountIds.isEmpty
            && session.connection.derivedTablesAreCurrent
            && mvAvailable(session, table: "mv_monthly_summary")
        if mvUsable {
            let hetero = ((try? session.rows(
                "SELECT 1 FROM mv_monthly_summary WHERE UPPER(currency) <> ? LIMIT 1",
                [.text(target)])) ?? []).isEmpty == false
            if !hetero {
                let months = try monthlySummaryMv(
                    session, todayYmd: todayYmd, target: target, tally: &tally)
                    .map { try roundMonthTotals($0) }
                return MonthlySummary(months: months, tally: tally, source: "mv")
            }
        }

        // ── The live path ────────────────────────────────────────────────────────────
        let excl = ExclusionClauses.build(
            excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)

        // Placeholders bind in SQL order: the range start, the range end, then the filters.
        var rangeStartSql = "add_months(date_trunc('month', ?), -5)"
        var rangeEndSql = "date_trunc('month', ?)"
        var rangeStartArg: SQLValue = .text(todayYmd)
        var rangeEndArg: SQLValue = .text(todayYmd)
        var filterArgs: [SQLValue] = []
        var transactionFilters = ""
        if !allTime, let startDate {
            rangeStartSql = "date_trunc('month', ts_date(?))"
            rangeStartArg = .text(startDate)
            transactionFilters += " AND t.date >= ts_date(?)"
            filterArgs.append(.text(startDate))
        }
        if !allTime, let endDate {
            rangeEndSql = "date_trunc('month', ts_date(?))"
            rangeEndArg = .text(endDate)
            transactionFilters += " AND t.date <= ts_date(?)"
            filterArgs.append(.text(endDate))
        }
        if !accountIds.isEmpty {
            transactionFilters += " AND t.account_id IN (SELECT value FROM json_each(?))"
            filterArgs.append(.text(WireValue.array(accountIds.map { WireValue.int($0) }).jsonText))
        }
        let args: [SQLValue] = [rangeStartArg, rangeEndArg] + filterArgs
        if allTime {
            rangeStartSql = """
            COALESCE((SELECT date_trunc('month', min(date)) FROM transactions WHERE is_active = 1), date_trunc('month', ?))
            """
        }

        let liveSql = """
        WITH RECURSIVE bounds AS (
          SELECT \(rangeStartSql) AS first_month, \(rangeEndSql) AS last_month
        ),
        months(month_start) AS (
          SELECT first_month FROM bounds WHERE first_month <= last_month
          UNION ALL
          SELECT add_months(m.month_start, 1)
          FROM months m, bounds b
          WHERE add_months(m.month_start, 1) <= b.last_month
        ),
        filtered_transactions AS (
          SELECT
            t.amount,
            t.currency,
            t.date,
            COALESCE(t.category_id, r.default_category_id, pr.default_category_id) AS effective_category_id
          FROM transactions t
          LEFT JOIN recipients r ON t.recipient_id = r.id
          LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
          WHERE t.is_active = 1
          -- Only the listed months are read below (consolidated-95 #45).
          AND t.date >= (SELECT first_month FROM bounds)
          AND t.date < (SELECT add_months(last_month, 1) FROM bounds)
          \(includeTransfers ? "" : "AND t.is_transfer = 0")
          \(excl.whereClause)
          \(transactionFilters)
        ),
        daily AS (
          SELECT
            date,
            date_trunc('month', date) AS month_start,
            currency,
            count(*) AS cnt,
            COALESCE(dec_sum(amount) FILTER (WHERE dec_sign(amount) >= 0), '0') AS income_amount,
            COALESCE(dec_sum(amount) FILTER (WHERE dec_sign(amount) < 0), '0') AS spending_amount
          FROM filtered_transactions
          GROUP BY date, currency
        )
        SELECT
          date_part('month', m.month_start) AS month,
          date_part('year', m.month_start) AS year,
          m.month_start AS period_start,
          month_end(m.month_start) AS period_end,
          d.date AS day, d.currency, d.cnt AS cnt, d.income_amount, d.spending_amount
        FROM months m
        LEFT JOIN daily d ON d.month_start = m.month_start
        ORDER BY m.month_start, d.date
        """
        let liveRows = try session.rows(liveSql, args)

        let dailyRows = liveRows.filter { (try? $0.optionalText("day")) != nil }
        var incomeRows: [ConvertibleRow] = []
        var spendingRows: [ConvertibleRow] = []
        for row in dailyRows {
            let income = (try? PrecisionDecimal.from(try row.text("income_amount")).toNumber) ?? 0
            let spending = (try? PrecisionDecimal.from(try row.text("spending_amount")).toNumber) ?? 0
            let count = Double((try? row.int64("cnt")) ?? 0)
            incomeRows.append(ConvertibleRow(
                amount: income, currency: try row.text("currency"), date: try row.text("day"), count: Int(count)))
            spendingRows.append(ConvertibleRow(
                amount: spending, currency: try row.text("currency"), date: try row.text("day"), count: Int(count)))
        }
        var legTally = UnconvertedTally()
        let incomeConverted = try convert(session, rows: incomeRows, target: target, tally: &legTally)
        let spendingConverted = try convert(session, rows: spendingRows, target: target, tally: &legTally)

        var monthMap: [String: MonthTotals] = [:]
        var monthOrder: [String] = []
        func seed(_ row: SQLRow) throws {
            let month = Int((try row.optionalDouble("month")) ?? 0)
            let year = Int((try row.optionalDouble("year")) ?? 0)
            let key = yearMonthKey(year, month)
            guard monthMap[key] == nil else { return }
            monthOrder.append(key)
            monthMap[key] = MonthTotals(
                month: month, year: year,
                periodStart: try row.optionalText("period_start"),
                periodEnd: try row.optionalText("period_end"))
        }
        for row in liveRows { try seed(row) }

        for (index, row) in dailyRows.enumerated() {
            let month = Int((try row.optionalDouble("month")) ?? 0)
            let year = Int((try row.optionalDouble("year")) ?? 0)
            let key = yearMonthKey(year, month)
            guard let existing = monthMap[key],
                let income = incomeConverted[index].amountEur,
                let spending = spendingConverted[index].amountEur
            else {
                tally.note(try row.text("currency"), Int(Double((try? row.int64("cnt")) ?? 0)))
                continue
            }
            var totals = existing
            totals.totalIncome = try PrecisionDecimal(totals.totalIncome).plus(PrecisionDecimal(income)).toNumber
            totals.totalSpending = try PrecisionDecimal(totals.totalSpending).plus(PrecisionDecimal(spending)).toNumber
            totals.netAmount = try PrecisionDecimal(totals.totalIncome).plus(PrecisionDecimal(totals.totalSpending)).toNumber
            totals.transactionCount += Double((try? row.int64("cnt")) ?? 0)
            monthMap[key] = totals
        }

        let sorted = try monthOrder
            .compactMap { monthMap[$0] }
            .sorted { $0.year != $1.year ? $0.year < $1.year : $0.month < $1.month }
            .map { try roundMonthTotals($0) }

        return MonthlySummary(months: sorted, tally: tally, source: source)
    }

    /// The MV path's grouped read and fold. The zero-fill keeps the same 6-month key set as the
    /// live path, and each month's transaction count halves (every row counted both legs).
    private static func monthlySummaryMv(
        _ session: BackendSession, todayYmd: String, target: String, tally: inout UnconvertedTally
    ) throws -> [MonthTotals] {
        let mvRows = try session.rows(
            """
            SELECT month_start, month, year, currency,
                   sum(transaction_count) AS transaction_count,
                   dec_sum(total_income) AS total_income,
                   dec_sum(total_spending) AS total_spending,
                   dec_sum(net_amount) AS net_amount
            FROM mv_monthly_summary
            WHERE month_start >= add_months(date_trunc('month', ?), -5)
              AND month_start <= date_trunc('month', ?)
            GROUP BY month_start, month, year, currency
            ORDER BY month_start
            """,
            [.text(todayYmd), .text(todayYmd)])

        struct MergedRow {
            var currency: String
            var amount: Double
            var key: String
            var income: Bool
            var month: Int
            var year: Int
            var monthStart: String
            var count: Int
        }
        var merged: [MergedRow] = []
        for row in mvRows {
            let month = Int((try row.optionalDouble("month")) ?? 0)
            let year = Int((try row.optionalDouble("year")) ?? 0)
            let monthStart = String(try row.text("month_start").prefix(10))
            let currency = try row.text("currency")
            let count = Int(Double((try? row.int64("transaction_count")) ?? 0))
            merged.append(MergedRow(
                currency: currency, amount: (try? PrecisionDecimal.from(try row.text("total_income")).toNumber) ?? 0,
                key: yearMonthKey(year, month), income: true,
                month: month, year: year, monthStart: monthStart, count: count))
            merged.append(MergedRow(
                currency: currency, amount: (try? PrecisionDecimal.from(try row.text("total_spending")).toNumber) ?? 0,
                key: yearMonthKey(year, month), income: false,
                month: month, year: year, monthStart: monthStart, count: count))
        }

        let converter = try RateConverter(session, target: target, currencies: merged.map { $0.currency })
        var monthMap: [String: MonthTotals] = [:]
        var order: [String] = []
        for row in merged {
            guard let amountEur = converter.convert(row.amount, from: row.currency, on: row.monthStart) else {
                if row.income { tally.note(row.currency, row.count) }
                continue
            }
            if monthMap[row.key] == nil {
                order.append(row.key)
                monthMap[row.key] = MonthTotals(
                    month: row.month, year: row.year, periodStart: row.monthStart, periodEnd: nil)
            }
            var totals = monthMap[row.key]!  // lint:allow force-unwrap seeded in the nil check above
            if row.income {
                totals.totalIncome = try PrecisionDecimal(totals.totalIncome).plus(PrecisionDecimal(amountEur)).toNumber
            } else {
                totals.totalSpending = try PrecisionDecimal(totals.totalSpending).plus(PrecisionDecimal(amountEur)).toNumber
            }
            totals.netAmount = try PrecisionDecimal(totals.totalIncome).plus(PrecisionDecimal(totals.totalSpending)).toNumber
            totals.transactionCount += Double(row.count)
            monthMap[row.key] = totals
        }

        for offset in stride(from: 5, through: 0, by: -1) {
            let monthStart = try CalendarDays.firstOfMonth(todayYmd, monthOffset: -offset)
            let year = Int(monthStart.prefix(4)) ?? 0
            let month = Int(monthStart.dropFirst(5).prefix(2)) ?? 1
            let key = yearMonthKey(year, month)
            if monthMap[key] == nil {
                order.append(key)
                monthMap[key] = MonthTotals(month: month, year: year, periodStart: monthStart, periodEnd: nil)
            }
        }
        for key in order {
            if var totals = monthMap[key] {
                totals.transactionCount = (totals.transactionCount / 2).rounded()
                monthMap[key] = totals
            }
        }

        var months: [MonthTotals] = []
        for key in order {
            guard var totals = monthMap[key] else { continue }
            // `formatDateToYmd(new Date(year, month, 0))`: the month's last day.
            let first = String(format: "%04d-%02d-01", totals.year, totals.month)
            let days = try CalendarDays.difference(
                from: first, to: try CalendarDays.firstOfMonth(first, monthOffset: 1))
            totals.periodEnd = try CalendarDays.adding(days - 1, to: first)
            months.append(totals)
        }
        return months.sorted { $0.year != $1.year ? $0.year < $1.year : $0.month < $1.month }
    }

    /// One month of the response, both paths' shared shape.
    static func monthJson(_ month: MonthTotals) -> WireValue {
        .object(WireObject([
            ("month", .number(Double(month.month))),
            ("year", .number(Double(month.year))),
            ("period_start", month.periodStart.map(WireValue.string) ?? .null),
            ("period_end", month.periodEnd.map(WireValue.string) ?? .null),
            ("total_spending", ForecastJSON.number(month.totalSpending)),
            ("total_income", ForecastJSON.number(month.totalIncome)),
            ("net_amount", ForecastJSON.number(month.netAmount)),
            ("transaction_count", .number(month.transactionCount)),
        ]))
    }

    // MARK: - GET /api/aggregations/average-vs-current

    /// `getAverageVsCurrentSpending`: the 6-month rolling average against the current month's
    /// daily spending, over SQL-grouped (date, currency, sign) rows. The divisor is the
    /// observed calendar span (`countObservedMonths`), never the count of months that carry a
    /// row, and both averages divide the same numerator.
    static func averageVsCurrent(_ session: BackendSession, request: InProcessRequest) throws -> Enveloped<HomeSpendingPace> {
        try averageVsCurrent(session, target: targetCurrency(request))
    }

    /// The pace over a typed target currency (ADR-276): the native service passes the code
    /// directly; the parity envelope keeps the query parse above.
    static func averageVsCurrent(_ session: BackendSession, target: String) throws -> Enveloped<HomeSpendingPace> {  // lint:allow raw-currency the normalized target currency of the route
        let todayYmd = session.today()
        let nowYear = Int(todayYmd.prefix(4)) ?? 1970
        let nowMonth = Int(todayYmd.dropFirst(5).prefix(2)) ?? 1
        let nowDay = Int(todayYmd.dropFirst(8).prefix(2)) ?? 1
        let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
        let transferFilter = includeTransfers ? "" : "AND t.is_transfer = false"

        let windowMonths = 6
        let groupedSql = { (range: String) in
            """
            SELECT t.date, t.currency, (dec_sign(t.amount) < 0) AS is_spending,
                   dec_sum(t.amount) AS amount, count(*) AS cnt
            FROM transactions t
            WHERE t.is_active = true
              \(transferFilter)
              \(range)
            GROUP BY t.date, t.currency, (dec_sign(t.amount) < 0)
            """
        }
        let past6Sql = groupedSql("""
              AND t.date >= add_months(date_trunc('month', ?), -\(windowMonths))
              AND t.date < date_trunc('month', ?)
            """)
        let currentSql = groupedSql("""
              AND t.date >= date_trunc('month', ?)
              AND t.date <= ?
            """)
        let ledgerStartSql = """
            SELECT min(t.date) AS first_date
            FROM transactions t
            WHERE t.is_active = true
              AND t.date >= add_months(date_trunc('month', ?), -\(windowMonths))
            """

        func readRows(_ sql: String, _ args: [SQLValue]) throws -> [ConvertibleRow] {
            try session.rows(sql, args).map { row in
                ConvertibleRow(
                    amount: (try? PrecisionDecimal.from(try row.text("amount")).toNumber) ?? 0,
                    currency: AccountsArea.storedCurrencyCode(try row.text("currency")),
                    date: String(try row.text("date").prefix(10)),
                    count: Int(Double((try? row.int64("cnt")) ?? 0)))
            }
        }
        let anchor: [SQLValue] = [.text(todayYmd), .text(todayYmd)]
        var tally = UnconvertedTally()
        let past6Converted = try convert(
            session, rows: readRows(past6Sql, anchor), target: target, tally: &tally)
        let currentConverted = try convert(
            session, rows: readRows(currentSql, [.text(todayYmd), .text(todayYmd)]), target: target, tally: &tally)
        let ledgerStart = ((try? session.rows(ledgerStartSql, [.text(todayYmd)]))?.first)
            .flatMap { (try? $0.optionalText("first_date")) ?? nil }

        // Income rows contribute nothing at all — not even a month key.
        var monthlySpending: [String: Double] = [:]
        var monthOrder: [String] = []
        for row in past6Converted {
            guard let eur = row.amountEur, eur < 0 else { continue }
            let monthKey = String(row.date.prefix(7))
            if monthlySpending[monthKey] == nil { monthOrder.append(monthKey) }
            monthlySpending[monthKey] = try PrecisionDecimal(monthlySpending[monthKey] ?? 0)
                .plus(PrecisionDecimal(abs(eur))).toNumber
        }
        var totalMonthlySpending = PrecisionDecimal.zero
        for key in monthOrder { totalMonthlySpending = try totalMonthlySpending.plus(PrecisionDecimal(monthlySpending[key] ?? 0)) }

        // `countObservedMonths`: the inclusive span from the ledger's first in-window
        // transaction through the last complete month, clamped to the window and to at least 1.
        let lastCompleteMonthIdx = nowYear * 12 + (nowMonth - 1) - 1
        var monthsCount = 1
        if let ledgerStart, ledgerStart.count >= 7 {
            let startIdx = (Int(ledgerStart.prefix(4)) ?? 0) * 12 + ((Int(ledgerStart.dropFirst(5).prefix(2)) ?? 1) - 1)
            monthsCount = Swift.min(windowMonths, Swift.max(1, lastCompleteMonthIdx - startIdx + 1))
        }
        let avgMonthlySpending = totalMonthlySpending.toNumber / Double(monthsCount)

        let observedStartDay = try CalendarDays.firstOfMonth(todayYmd, monthOffset: -monthsCount)
        let currentMonthStart = try CalendarDays.firstOfMonth(todayYmd, monthOffset: 0)
        let calendarDaysObserved = Swift.max(
            1, try CalendarDays.difference(from: observedStartDay, to: currentMonthStart))
        let avgDailySpending = totalMonthlySpending.toNumber / Double(calendarDaysObserved)

        var dailyMap: [String: (spending: Double, income: Double)] = [:]
        var dayOrder: [String] = []
        for row in currentConverted {
            guard let eur = row.amountEur else { continue }
            if dailyMap[row.date] == nil { dayOrder.append(row.date) }
            var day = dailyMap[row.date] ?? (0, 0)
            if eur < 0 {
                day.spending = try PrecisionDecimal(day.spending).plus(PrecisionDecimal(abs(eur))).toNumber
            } else {
                day.income = try PrecisionDecimal(day.income).plus(PrecisionDecimal(eur)).toNumber
            }
            dailyMap[row.date] = day
        }
        var dailyData: [InsightDailyAmount] = []
        var totalCurrentSpending = PrecisionDecimal.zero
        for date in dayOrder.sorted(by: { $0.utf16.lexicographicallyPrecedes($1.utf16) }) {
            let day = dailyMap[date] ?? (0, 0)
            let spending = try roundMoney(day.spending)
            let income = try roundMoney(day.income)
            totalCurrentSpending = try totalCurrentSpending.plus(PrecisionDecimal(spending))
            dailyData.append(
                .init(
                    date: date, spending: try ScreenValue.decimal(spending), income: try ScreenValue.decimal(income)))
        }

        let daysInMonth = try CalendarDays.difference(
            from: currentMonthStart, to: try CalendarDays.firstOfMonth(todayYmd, monthOffset: 1))
        let projectedTotal = (totalCurrentSpending.toNumber / Double(nowDay)) * Double(daysInMonth)

        let averageMonth = try ScreenValue.decimal(roundMoney(avgMonthlySpending))
        let pace = HomeSpendingPace(
            past_6_months: .init(avg_monthly_spending: averageMonth, months_counted: monthsCount),
            current_month: .init(
                daily_data: dailyData, total_spending: try ScreenValue.decimal(DecimalMoney.roundMoney(totalCurrentSpending)),
                days_elapsed: nowDay, days_in_month: daysInMonth),
            comparison: .init(
                projected_monthly_total: try ScreenValue.decimal(roundMoney(projectedTotal)),
                avg_monthly_spending: averageMonth),
            unconverted_count: tally.count)
        // What only the wire form shows.
        let average = try roundMoney(avgDailySpending)
        let variance = try roundMoney(projectedTotal - avgMonthlySpending)
        let ratio = avgDailySpending > 0
            ? try roundMoney((totalCurrentSpending.toNumber / Double(nowDay)) / avgDailySpending) : nil
        let unconverted = tally
        return try envelope(
            session, pace,
            data: pace.wire(averageDay: average, variance: variance, pace: ratio, unconverted: unconverted))
    }
}

extension HomeSpendingPace {
    fileprivate func wire(
        averageDay: Double, variance: Double, pace: Double?, unconverted: AggregationsArea.UnconvertedTally
    ) -> WireObject {
        var data = WireObject()
        data["past_6_months"] = .object(WireObject([
            ("avg_daily_spending", ForecastJSON.number(averageDay)),
            ("avg_monthly_spending", .decimal(past_6_months.avg_monthly_spending)),
            ("months_counted", .int(past_6_months.months_counted)),
        ]))
        data["current_month"] = .object(WireObject([
            ("daily_data", .array(current_month.daily_data.map { day in
                .object(WireObject([
                    ("date", .string(day.date)), ("spending", .decimal(day.spending)), ("income", .decimal(day.income)),
                ]))
            })),
            ("total_spending", .decimal(current_month.total_spending)),
            ("days_elapsed", .int(current_month.days_elapsed)),
            ("days_in_month", .int(current_month.days_in_month)),
        ]))
        data["comparison"] = .object(WireObject([
            ("projected_monthly_total", .decimal(comparison.projected_monthly_total)),
            ("avg_monthly_spending", .decimal(comparison.avg_monthly_spending)),
            ("variance", ForecastJSON.number(variance)),
            ("pace", pace.map(ForecastJSON.number) ?? .null),
        ]))
        unconverted.fields(&data)
        return data
    }
}
