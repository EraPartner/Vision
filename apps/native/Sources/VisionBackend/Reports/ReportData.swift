import Foundation
import VisionNativeCore

/// The data fetchers of `services/reports` (`dataFetcher.ts`, `dataFetcherPortfolio.ts`,
/// `dataFetcherTax.ts`): the JSON each report type's section renderers read. The sources the
/// other routes already serve are read through their ported functions; the queries only the
/// reports run are ported here.
enum ReportData {
    // MARK: - Shared

    /// `periodToDateRange(period)`: the report's calendar bounds in the app zone.
    static func dateRange(_ period: WireValue?, today: String) -> (startDate: String, endDate: String) {
        let year = Int(today.prefix(4)) ?? 1970
        switch period["kind"]?.stringValue {
        case "ytd":  // lint:allow string-literal-compare the request period kinds
            return ("\(year)-01-01", today)
        case "rolling":  // lint:allow string-literal-compare the request period kinds
            return (BelgianTaxArea.firstOfMonthYmd(today, -(Int(period["months"].n) - 1)), today)
        case "custom":  // lint:allow string-literal-compare the request period kinds
            return (period["from"].s, period["to"].s)
        case "year":  // lint:allow string-literal-compare the request period kinds
            let periodYear = NumberText.text(period["year"].n)
            return ("\(periodYear)-01-01", "\(periodYear)-12-31")
        default:
            return ("\(year - 1)-01-01", today)
        }
    }

    /// The envelope value as the renderers read it.
    static func toWireValue(_ value: JSONValue) -> WireValue {
        switch value {
        case .null: return .null
        case .bool(let flag): return .bool(flag)
        // lint:allow double-money a JSON number the renderers read, not Money
        case .int(let number): return .number(Double(number))
        case .double(let number): return .number(number)
        case .string(let text): return .string(text)
        case .array(let items): return .array(items.map(toWireValue))
        case .object(let object):
            var out = WireObject()
            for (key, item) in object { out[key] = toWireValue(item) }
            return .object(out)
        }
    }

    /// The `data` of an aggregation route's `{ data, meta }` envelope.
    static func envelopeData(_ result: some BackendAnswer) throws -> WireValue {
        guard case .object(let object) = try result.data, let data = object["data"] else { return .null }
        return toWireValue(data)
    }

    /// A NUMERIC column's text (`dbNumeric`), whatever storage class SQLite kept it in.
    static func numericText(_ row: SQLRow, _ column: String) throws -> String? {
        switch try row.value(column) {
        case .null: return nil
        case .text(let text): return text
        case .integer(let number): return String(number)
        case .real(let number): return SQLArguments.wireText(number)
        default: return nil
        }
    }

    /// `Number(text)`.
    // lint:allow double-money `Number` of the driver's text, as the fetchers read it
    static func number(_ text: String?) -> Double { text.map(NumberText.fromString) ?? .nan }

    /// `toNumber(addAll(values))`.
    // lint:allow double-money the fetchers' JSON numbers, summed through the decimal type
    static func addMoney(_ values: Double...) -> Double {
        PortfolioSummaryResponse.addAll(values).toNumber
    }

    /// `(code || "EUR").toUpperCase().trim()`.
    static func currencyKey(_ code: String?) -> String {
        let text = TextWhitespace.trim((code ?? "").uppercased())
        return text.isEmpty ? "EUR" : text
    }

    /// `loadCurrentRates()`: the latest stored rate to EUR per currency, EUR at 1.
    // lint:allow double-money the rate table `convertWithRates` reads, as numbers
    static func currentRates(_ session: BackendSession) throws -> [String: Double] {
        var rates: [String: Double] = [:]
        for (code, rate) in try AccountsArea.latestRatesToEur(session) { rates[code] = rate.toNumber }
        return rates
    }

    /// `convertRowsToEur(rows, target)` without per-date rates: the amount itself in the
    /// target currency, else through the latest rates; nil when either side has none.
    // lint:allow double-money `convertRowsToEur`'s JavaScript doubles
    static func convertAtCurrentRates(_ amount: Double, _ currency: String?, target: String, rates: [String: Double])
        -> Double?
    {
        let from = currencyKey(currency)
        let to = currencyKey(target)
        if from == to { return amount }
        func rate(_ code: String) -> Double? { code == "EUR" ? 1 : rates[code] }  // lint:allow string-literal-compare the fixed base currency of the rate table
        guard let fromRate = rate(from), fromRate != 0, let toRate = rate(to), toRate != 0 else { return nil }
        return (amount * fromRate) / toRate
    }

    // MARK: - Financial (`fetchFinancialData`)

    /// The data sources each financial section renders from (`FINANCIAL_SECTION_SOURCES`).
    static let financialSources: [String: [String]] = [
        "executiveSummary": ["monthly", "filteredMonthly"],
        "cashflowTrend": ["monthly"],
        "categoryBreakdown": ["categories"],
        "topRecipients": ["recipients"],
        "bankBalances": ["banks"],
        "rollingAverages": ["averages"],
        "plannedOutlook": ["planned"],
    ]

    static func financial(
        _ session: BackendSession, currency: String, period: WireValue?, sections: [String],  // lint:allow raw-currency the report's validated ISO code
        excludedCategoryIds: [Int], excludedRecipientIds: [Int]
    ) throws -> WireValue {
        let (startDate, endDate) = dateRange(period, today: session.today())
        let hasExclusions = !excludedCategoryIds.isEmpty || !excludedRecipientIds.isEmpty
        let needed = Set(sections.flatMap { financialSources[$0] ?? [] })
        func want(_ source: String) -> Bool { needed.contains(source) }
        func request(_ operationId: String) -> InProcessRequest {  // lint:allow raw-id an OpenAPI operationId, not an entity identifier
            InProcessRequest(
                operationId: operationId, method: .get, pathParameters: [:],
                queryItems: [URLQueryItem(name: "currency", value: currency)], headers: [:], body: nil)
        }

        // Month-over-Month compares this month so far with the same days of last month: a period
        // without all of those days would compare unequal windows.
        let today = session.today()
        let hasBothMonths = try startDate <= CalendarDays.firstOfMonth(today, monthOffset: -1) && endDate >= today
        func recipients(categoryIds: [Int], recipientIds: [Int]) throws -> WireValue {
            var insights = try AggregationsArea.recipientInsightsData(
                session, target: currency, excludedCategoryIds: categoryIds, excludedRecipientIds: recipientIds,
                startDate: startDate, endDate: endDate).json
            if !hasBothMonths { insights["monthOverMonth"] = .array([]) }
            return .object(insights)
        }

        var data = WireObject()
        data["monthly"] =
            want("monthly")
            ? .object(
                try AggregationsArea.monthlySummaryData(
                    session, target: currency, excludedCategoryIds: [], excludedRecipientIds: [],
                    startDate: startDate, endDate: endDate, allTime: false
                ).json) : .null
        data["filteredMonthly"] =
            hasExclusions && want("filteredMonthly")
            ? .object(
                try AggregationsArea.monthlySummaryData(
                    session, target: currency, excludedCategoryIds: excludedCategoryIds,
                    excludedRecipientIds: excludedRecipientIds, startDate: startDate, endDate: endDate,
                    allTime: false
                ).json) : .null
        data["categories"] =
            want("categories")
            ? .object(
                try categoryBreakdown(
                    session, target: currency, startDate: startDate, endDate: endDate, excludedCategoryIds: [],
                    excludedRecipientIds: [])) : .null
        data["recipients"] =
            want("recipients") ? try recipients(categoryIds: [], recipientIds: []) : .null
        data["filteredCategories"] =
            hasExclusions && want("categories")
            ? .object(
                try categoryBreakdown(
                    session, target: currency, startDate: startDate, endDate: endDate,
                    excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)) : .null
        data["filteredRecipients"] =
            hasExclusions && want("recipients")
            ? try recipients(categoryIds: excludedCategoryIds, recipientIds: excludedRecipientIds) : .null
        data["banks"] =
            want("banks")
            ? try envelopeData(AggregationsArea.bankBalances(
                    session, request: request("getBankBalances"), includeHistory: false)) : .null
        data["averages"] =
            want("averages")
            ? try envelopeData(AggregationsArea.averageVsCurrent(session, request: request("getAverageVsCurrent")))
            : .null
        data["planned"] = want("planned") ? .object(try plannedNextMonth(session, target: currency)) : .null
        data["exclusions"] = .object(
            WireObject([
                ("categoryIds", .array(excludedCategoryIds.map { .number(Double($0)) })),
                ("recipientIds", .array(excludedRecipientIds.map { .number(Double($0)) })),
            ]))
        return .object(data)
    }

    /// `computeCategoryBreakdown` (`getCategoryBreakdown`'s live path): what each category spent, in the
    /// target currency, each amount converted at the rate of its own day, so the categories add up
    /// to the summary beside them (A10-10). The
    /// report always passes its period's bounds, so the materialized-view fast path and the
    /// ancestor rollup, which only unfiltered or rollup calls take, are not ported.
    static func categoryBreakdown(
        _ session: BackendSession, target: String, startDate: String?, endDate: String?,  // lint:allow raw-currency the report's validated ISO code
        excludedCategoryIds: [Int], excludedRecipientIds: [Int]
    ) throws -> WireObject {
        let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
        let exclusion = AggregationsArea.ExclusionClauses.build(
            excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)
        var dateClauses = ""
        var arguments: [SQLValue] = []
        if let startDate {
            dateClauses += " AND t.date >= ts_date(?)"
            arguments.append(.text(startDate))
        }
        if let endDate {
            dateClauses += " AND t.date <= ts_date(?)"
            arguments.append(.text(endDate))
        }
        let rows = try session.rows(
            """
            SELECT COALESCE(c.id, -1) AS category_id,
                   COALESCE(c.path_name, 'UNCATEGORISED') AS name,
                   dec_sum(t.amount) AS amount,
                   count(*) AS cnt,
                   t.date, t.currency
            FROM transactions t
            LEFT JOIN recipients r ON t.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            LEFT JOIN categories c ON COALESCE(t.category_id, r.default_category_id, pr.default_category_id) = c.id
            WHERE \(LedgerScan.active)
              AND dec_lt(t.amount, 0)
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              \(exclusion.whereClause) \(dateClauses)
            GROUP BY COALESCE(c.id, -1),
                     COALESCE(c.path_name, 'UNCATEGORISED'),
                     t.date, t.currency
            """, arguments)

        let converter = try AggregationsArea.RateConverter(
            session, target: target, currencies: try rows.map { try $0.optionalText("currency") ?? "" })
        var tally = AggregationsArea.UnconvertedTally()
        struct Total {
            var id: Int?  // lint:allow raw-id a category id read back into JSON
            var name: String
            var count = 0
            var total = PrecisionDecimal.zero
        }
        // `Object.values` of the id-keyed map: integer keys ascending, then the "null" key.
        var totals: [Int: Total] = [:]  // lint:allow raw-id category ids
        var uncategorised: Total?
        for row in rows {
            let currency = try row.optionalText("currency")
            let count = Int(try row.int64("cnt"))
            let amount = (try? PrecisionDecimal.from(try numericText(row, "amount")))?.toNumber ?? .nan
            guard let eur = converter.convert(amount, from: currency ?? "", on: String(try row.text("date").prefix(10)))
            else {
                tally.note(currency, count)
                continue
            }
            let categoryId = try row.integerId("category_id")
            let name = try row.text("name")
            if categoryId == -1 {
                var entry = uncategorised ?? Total(id: nil, name: name)
                entry.count += count
                entry.total = entry.total.plus(PortfolioSummaryResponse.decimal(eur))
                uncategorised = entry
            } else {
                var entry = totals[categoryId] ?? Total(id: categoryId, name: name)
                entry.count += count
                entry.total = entry.total.plus(PortfolioSummaryResponse.decimal(eur))
                totals[categoryId] = entry
            }
        }
        var ordered = totals.keys.sorted().compactMap { totals[$0] }
        if let uncategorised { ordered.append(uncategorised) }
        let sorted = ReportFormat.sorted(ordered) { a, b in Double(b.count - a.count) }
        var data = WireObject()
        data["categories"] = .array(
            sorted.map { entry in
                .object(
                    WireObject([
                        ("id", entry.id.map { .number(Double($0)) } ?? .null),
                        ("name", .string(entry.name)),
                        ("count", .number(Double(entry.count))),
                        ("total", .number(DecimalMoney.roundMoney(entry.total))),
                    ]))
            })
        tally.fields(&data)
        return data
    }

    /// `getPlannedExpensesNextMonth(target)`: next month's planned occurrences in the app zone,
    /// recurring rows expanded into the month, each converted at the latest rates.
    static func plannedNextMonth(_ session: BackendSession, target: String) throws -> WireObject {  // lint:allow raw-currency the report's validated ISO code
        let todayYmd = session.today()
        let startYmd = BelgianTaxArea.firstOfMonthYmd(todayYmd, 1)
        let endYmd = BelgianTaxArea.firstOfMonthYmd(todayYmd, 2)
        let lastDayYmd = try CalendarDays.adding(-1, to: endYmd)
        let rows = try session.rows(
            """
            SELECT pt.*, COALESCE(pr.name, r.name) AS recipient_name,
                   (SELECT COUNT(*) FROM planned_transaction_executions AS pte
                     WHERE pte.planned_transaction_id = pt.id) AS execution_count,
                   \(PlannedArea.LoanTable.column),
                   CASE
                     WHEN c.id IS NOT NULL THEN c.path_name
                     WHEN rc.id IS NOT NULL THEN rc.path_name
                     WHEN pc.id IS NOT NULL THEN pc.path_name
                     ELSE NULL
                   END AS category_name
            FROM planned_transactions pt
            LEFT JOIN recipients r ON pt.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            LEFT JOIN categories c ON pt.category_id = c.id
            LEFT JOIN categories rc ON r.default_category_id = rc.id
            LEFT JOIN categories pc ON pr.default_category_id = pc.id
            WHERE pt.is_active = true
              AND pt.is_executed = false
              AND (
                (pt.is_recurring = true)
                OR (pt.planned_date >= ? AND pt.planned_date < ?)
              )
            ORDER BY pt.planned_date ASC
            """, [.text(startYmd), .text(endYmd)])

        let rates = try currentRates(session)
        var tally = AggregationsArea.UnconvertedTally()
        struct Day {
            var income = PrecisionDecimal.zero
            var expenses = PrecisionDecimal.zero
            var transactions: [WireValue] = []
        }
        var days: [String: Day] = [:]
        var dayOrder: [String] = []
        var occurrenceCount = 0
        for row in rows {
            let currency = try row.optionalText("currency")
            let plannedDate = String(try row.text("planned_date").prefix(10))
            let isRecurring = try row.optionalBool("is_recurring") ?? false
            let pattern = try row.optionalText("recurrence_pattern")
            let occurrences: [PlannedArea.Occurrence]
            if isRecurring, let pattern, !pattern.isEmpty {
                // The upcoming totals' walk: the plan's end date, its occurrence budget less the
                // executions, and the overdue fast-forward (Astra report 9 #9, report 11 #16).
                occurrences = try PlannedArea.occurrencesBetween(
                    PlannedArea.Commitment(row), startYmd, lastDayYmd)
            } else {
                occurrences = plannedDate >= startYmd && plannedDate < endYmd
                    ? [PlannedArea.Occurrence(date: plannedDate, amount: try numericText(row, "amount") ?? "")] : []
            }
            // A plan with no date in the month needs no rate: no false missing-rate warning
            // (Astra report 9 #30).
            if occurrences.isEmpty { continue }
            // One date converts when the others do: the rate depends on the currency alone.
            var converted: [(ymd: String, eur: Double)] = []
            for occurrence in occurrences {
                let amount = (try? PrecisionDecimal.from(occurrence.amount))?.toNumber ?? .nan
                guard let eur = convertAtCurrentRates(amount, currency, target: target, rates: rates) else { break }
                converted.append((occurrence.date, eur))
            }
            if converted.isEmpty {
                tally.note(currency)
                continue
            }
            for (ymd, eur) in converted {
                let transaction = WireValue.object(
                    WireObject([
                        ("id", .number(Double(try row.integerId("id")))),
                        ("recipient_name", (try row.optionalText("recipient_name")).map(WireValue.string) ?? .null),
                        ("amount", .number(DecimalMoney.roundMoney(PortfolioSummaryResponse.decimal(eur)))),
                        ("category_name", (try row.optionalText("category_name")).map(WireValue.string) ?? .null),
                        ("is_recurring", .bool(isRecurring)),
                        ("recurrence_pattern", pattern.map(WireValue.string) ?? .null),
                    ]))
                if days[ymd] == nil {
                    days[ymd] = Day()
                    dayOrder.append(ymd)
                }
                if var day = days[ymd] {
                    if eur >= 0 {
                        day.income = day.income.plus(PortfolioSummaryResponse.decimal(eur))
                    } else {
                        day.expenses = day.expenses.plus(PortfolioSummaryResponse.decimal(eur))
                    }
                    day.transactions.append(transaction)
                    days[ymd] = day
                }
                occurrenceCount += 1
            }
        }
        // `new Date(a.date) - new Date(b.date)`: every key is a real `YYYY-MM-DD` day.
        let orderedDays = ReportFormat.sorted(dayOrder) { a, b in a < b ? -1 : a > b ? 1 : 0 }
        let totalIncome = DecimalMoney.addAll(orderedDays.compactMap { days[$0]?.income })
        let totalExpenses = DecimalMoney.addAll(orderedDays.compactMap { days[$0]?.expenses })
        var data = WireObject()
        data["month"] = .number(Double(Int(startYmd.dropFirst(5).prefix(2)) ?? 0))
        data["year"] = .number(Double(Int(startYmd.prefix(4)) ?? 0))
        data["period_start"] = .string(startYmd)
        data["period_end"] = .string(lastDayYmd)
        data["daily_data"] = .array(
            orderedDays.compactMap { ymd in
                guard let day = days[ymd] else { return nil }
                return .object(
                    WireObject([
                        ("date", .string(ymd)),
                        ("total_income", .number(day.income.toNumber)),
                        ("total_expenses", .number(day.expenses.toNumber)),
                        ("transactions", .array(day.transactions)),
                    ]))
            })
        data["summary"] = .object(
            WireObject([
                ("total_income", .number(DecimalMoney.roundMoney(totalIncome))),
                ("total_expenses", .number(DecimalMoney.roundMoney(totalExpenses))),
                ("net_amount", .number(DecimalMoney.roundMoney(totalIncome.plus(totalExpenses)))),
                ("transaction_count", .number(Double(occurrenceCount))),
            ]))
        tally.fields(&data)
        return data
    }

    // MARK: - Portfolio (`fetchPortfolioData`)

    static func portfolio(_ session: BackendSession, currency: String, period: WireValue?, sections: [String]) throws  // lint:allow raw-currency the report's validated ISO code
        -> WireValue
    {
        let (startDate, endDate) = dateRange(period, today: session.today())
        func needs(_ ids: String...) -> Bool { sections.isEmpty || ids.contains { sections.contains($0) } }

        // The allocation sections read the latest snapshot when there is one, so they load the
        // snapshots too: adding Performance Trend no longer changes Asset Allocation (Astra
        // report 9 #21).
        var snapshots: [WireObject]?
        if needs("portfolioExecutiveSummary", "performanceTrend", "portfolioAllocation", "assetClassDetail") {
            snapshots = try portfolioSnapshots(session, startDate: startDate, endDate: endDate, currency: currency)
        }
        var breakdown: [WireObject]?
        if needs("portfolioExecutiveSummary", "portfolioAllocation", "topHoldings", "assetClassDetail") {
            let live = try PortfolioSummaryResponse.build(session, target: currency, figuresOnly: true)
            // Every holding, the ones without a value marked, so the sections can name them.
            breakdown = try zip(live.summaries, InfoFiguresArea.breakdown(live.summaries)).compactMap { summary, row in
                guard var object = toWireValue(try JSONValue.wire(row)).objectValue else { return nil }
                if summary.valuationUnavailable { object["valuationUnavailable"] = .bool(true) }
                return normalizedBreakdown(object)
            }
        }
        var dividends: WireObject?
        if needs("portfolioExecutiveSummary", "dividendIncome") {
            dividends = try self.dividends(session, target: currency, startDate: startDate, endDate: endDate)
        }

        var data = WireObject()
        data["snapshots"] = snapshots.map { .array($0.map(WireValue.object)) } ?? .null
        data["breakdown"] = breakdown.map { .array($0.map(WireValue.object)) } ?? .null
        data["dividends"] = dividends.map(WireValue.object) ?? .null
        data["performanceTrend"] = performanceTrend(snapshots)
        // A currency the history is never kept in, so the section can name the ones that work.
        if let snapshots, snapshots.isEmpty {
            let kept = try SnapshotBuilder.historyCurrencies(session)
            if !kept.contains(currency) { data["historyCurrencies"] = .array(kept.map(WireValue.string)) }
        }
        // Today's snapshot values a share without a quote at its last trade, and the page and the
        // note above the figures leave it out: a current report then adds up its holdings.
        let fromHoldings =
            endDate >= session.today()
            && (breakdown ?? []).contains { WireValue.object($0)["valuationUnavailable"].isTruthy }
        data["totalsFromHoldings"] = .bool(fromHoldings)
        data["executiveSummary"] = executiveSummary(breakdown, fromHoldings ? nil : snapshots, dividends)
        data["period"] = period ?? .null
        data["currency"] = .string(currency)
        return .object(data)
    }

    /// `getSnapshots(start, end, currency)`: the stored daily snapshots, the decimals as their
    /// text (`dbNumeric`), the day as its calendar day.
    static func portfolioSnapshots(_ session: BackendSession, startDate: String, endDate: String, currency: String)  // lint:allow raw-currency the report's validated ISO code
        throws -> [WireObject]
    {
        let rows = try session.rows(
            """
            SELECT * FROM portfolio_performance_snapshots
             WHERE currency = ? AND snapshot_date >= ? AND snapshot_date <= ?
             ORDER BY snapshot_date ASC
            """, [.text(currency), .text(startDate), .text(endDate)])
        let columns = [
            "invested", "value", "stocks_etfs_value", "crypto_value", "metals_value", "cash_value", "gain_loss",
            "return_pct", "inflation_adjusted_value", "stocks_etfs_invested", "crypto_invested", "metals_invested",
        ]
        return try rows.map { row in
            var snapshot = WireObject()
            snapshot["snapshot_date"] = .string(String(try row.text("snapshot_date").prefix(10)))
            for column in columns {
                snapshot[column] = (try numericText(row, column)).map(WireValue.string) ?? .null
            }
            snapshot["currency"] = .string(try row.text("currency"))
            if row.columns.indexes["value_fx_neutral"] != nil, let fxNeutral = try numericText(row, "value_fx_neutral") {
                snapshot["value_fx_neutral"] = .string(fxNeutral)
            }
            return snapshot
        }
    }

    /// `normalizeBreakdownRow`.
    static func normalizedBreakdown(_ row: WireObject) -> WireObject {
        var out = row
        func orDefault(_ key: String, _ fallback: WireValue) {
            if row[key] == nil || row[key] == .some(.null) { out[key] = fallback }
        }
        orDefault("assetClass", .string("other"))
        orDefault("currentValue", .number(0))
        orDefault("totalInvested", .number(0))
        orDefault("gainLoss", .number(0))
        orDefault("gainLossPercent", .number(0))
        return out
    }

    /// `buildPerformanceTrendData`: the last snapshot of each calendar month.
    static func performanceTrend(_ snapshots: [WireObject]?) -> WireValue {
        guard let snapshots, !snapshots.isEmpty else { return .null }
        var byMonth: [String: WireObject] = [:]
        for snapshot in snapshots {
            byMonth[String(WireValue.object(snapshot)["snapshot_date"].s.prefix(7))] = snapshot
        }
        let points: [WireValue] = byMonth.keys.sorted().compactMap { key in
            guard let snapshot = byMonth[key] else { return nil }
            let row = WireValue.object(snapshot)
            let value = row["value"].n
            let invested = row["invested"].n
            return .object(
                WireObject([
                    ("year", .number(Double(Int(key.prefix(4)) ?? 0))),
                    ("month", .number(Double(Int(key.dropFirst(5)) ?? 0))),
                    ("value", .number(value)),
                    ("invested", .number(invested)),
                    ("inflationAdjustedValue", .number(row["inflation_adjusted_value"].n)),
                    ("gainLoss", .number(value - invested)),
                    ("returnPct", .number(row["return_pct"].n)),
                ]))
        }
        return .object(WireObject([("points", .array(points)), ("tablePoints", .array(Array(points.suffix(12))))]))
    }

    /// `buildPortfolioExecutiveSummaryData`.
    static func executiveSummary(_ breakdown: [WireObject]?, _ snapshots: [WireObject]?, _ dividends: WireObject?) -> WireValue {
        let holdings = (breakdown ?? []).map(WireValue.object)
        if holdings.isEmpty && (snapshots ?? []).isEmpty { return .null }
        let latest = snapshots?.last.map(WireValue.object)
        // A holding without a price or an exchange rate has no value to add or to rank.
        let valued = holdings.filter { !$0["valuationUnavailable"].isTruthy }
        func sum(_ key: String) -> Double { PortfolioSummaryResponse.addAll(valued.map { $0[key].n }).toNumber }
        let totalValue = latest.map { $0["value"].n } ?? sum("currentValue")
        let totalInvested = latest.map { $0["invested"].n } ?? sum("totalInvested")
        let totalGainLoss =
            latest != nil
            ? PortfolioSummaryResponse.decimal(totalValue).minus(PortfolioSummaryResponse.decimal(totalInvested)).toNumber
            : sum("gainLoss")
        let returnPct =
            latest.map { $0["return_pct"].n } ?? (totalInvested > 0 ? (totalGainLoss / totalInvested) * 100 : 0)
        let dividendMonths = WireValue.object(dividends ?? WireObject())["byMonth"].items
        let topHoldings = ReportFormat.sorted(valued) { left, right in
            Double(PortfolioSummaryResponse.decimal(right["currentValue"].n)
                .compared(to: PortfolioSummaryResponse.decimal(left["currentValue"].n)))
        }.prefix(5)
        return .object(
            WireObject([
                ("totalValue", .number(totalValue)),
                ("totalInvested", .number(totalInvested)),
                ("totalGainLoss", .number(totalGainLoss)),
                ("returnPct", .number(returnPct)),
                ("inflationAdjustedValue", latest.map { .number($0["inflation_adjusted_value"].n) } ?? .null),
                ("valuationDate", latest.map { .string($0["snapshot_date"].s) } ?? .null),
                ("totalDividends", .number(PortfolioSummaryResponse.addAll(dividendMonths.map { $0["amount"].n }).toNumber)),
                ("totalInKindIncome", dividends?["totalInKindIncome"] ?? .number(0)),
                ("inKindIncomeCount", dividends?["inKindIncomeCount"] ?? .number(0)),
                ("holdingsCount", .number(Double(holdings.count))),
                ("topHoldings", .array(Array(topHoldings))),
            ]))
    }

    /// The euro rate recorded on a portfolio transaction (`fx_rate_to_eur`), when it is a
    /// positive finite number.
    static func stampedRate(_ row: SQLRow) throws -> Double? {
        guard let text = try row.optionalText("fx_rate_to_eur") else { return nil }
        let rate = NumberText.fromString(text)
        return rate.isFinite && rate > 0 ? rate : nil
    }

    /// `fetchDividends`: dividends in the period by month and by investment, each converted at
    /// its recorded rate, else its day's rate, else the latest; dividends recognised in units
    /// total separately. Every
    /// qualifying row is totalled: the 100,000-row cap cut totals short with no marker (Astra
    /// report 9 #22).
    static func dividends(_ session: BackendSession, target: String, startDate: String, endDate: String) throws  // lint:allow raw-currency the report's validated ISO code
        -> WireObject
    {
        let rows = try session.rows(
            """
            SELECT
              pt.investment_id,
              i.name AS investment_name,
              i.symbol,
              i.asset_class,
              date_part('year', pt.date) AS year,
              date_part('month', pt.date) AS month,
              COALESCE(pt.amount, '0') AS amount,
              COALESCE(pt.currency, i.currency, 'EUR') AS currency, pt.income_recognition_role,
              to_char(pt.date,'YYYY-MM-DD') AS rate_date, pt.fx_rate_to_eur
            FROM portfolio_transactions pt
            JOIN investments i ON i.id = pt.investment_id
            WHERE pt.type = 'dividend'
              AND pt.date BETWEEN ? AND ?
            ORDER BY year, month
            """, [.text(startDate), .text(endDate)])
        let rates = try currentRates(session)
        var currencies: [String] = []
        for code in try rows.map({ try $0.text("currency") }) + [target] where !currencies.contains(code) {
            currencies.append(code)
        }
        currencies.removeAll { $0 == "EUR" }  // lint:allow string-literal-compare the fixed base currency of the rate table
        var index: [String: [(day: String, rate: Double)]] = [:]
        if !rows.isEmpty && !currencies.isEmpty {
            index = try PricesArea.historicalRateIndex(session, currencies: currencies)
        }
        // Each dividend converts at the rate recorded on it, else its payment day's stored rate,
        // else the latest: an exchange-rate update no longer restates past income, and the
        // portfolio and tax reports agree (Astra report 9 #19, #20).
        func dateRates(_ row: SQLRow) throws -> [String: Double] {
            let day = try row.text("rate_date")
            var dateRates: [String: Double] = ["EUR": 1]
            for code in currencies {
                if let rate = PricesArea.findRate(index, code, day) ?? rates[code] { dateRates[code] = rate }
            }
            let currency = try row.text("currency")
            if currency != "EUR", let stamped = try Self.stampedRate(row) { dateRates[currency] = stamped }  // lint:allow string-literal-compare the fixed base currency of the rate table
            return dateRates
        }

        var byMonth: [String: (year: Double, month: Double, amount: Double)] = [:]
        struct Investment {
            var id: Int  // lint:allow raw-id an investment id read back into JSON
            var name: String
            var symbol: String?
            var assetClass: String
            var total: Double
        }
        var investments: [Int: Investment] = [:]  // lint:allow raw-id investment ids
        var investmentOrder: [Int] = []  // lint:allow raw-id investment ids
        var totalInKindIncome = PrecisionDecimal.zero
        var inKindCount = 0
        var tally = AggregationsArea.UnconvertedTally()
        for row in rows {
            let currency = try row.text("currency")
            let amount = number(try numericText(row, "amount"))
            let rowRates = try dateRates(row)
            if try row.optionalText("income_recognition_role") == "included_in_units" {  // lint:allow string-literal-compare the stored income recognition role
                inKindCount += 1
                if let converted = CrossWorkspaceArea.convertWithRates(amount, currency, target, rowRates) {
                    totalInKindIncome = totalInKindIncome.plus(PortfolioSummaryResponse.decimal(converted))
                } else {
                    tally.note(currency)
                }
                continue
            }
            let converted =
                currency != target ? CrossWorkspaceArea.convertWithRates(amount, currency, target, rowRates) : amount
            guard let converted else {
                tally.note(currency)
                continue
            }
            let year = try row.double("year")
            let month = try row.double("month")
            let key = "\(NumberText.text(year))-\(month < 10 ? "0" : "")\(NumberText.text(month))"
            byMonth[key] = (year, month, (byMonth[key]?.amount ?? 0) + converted)
            let investmentId = try row.integerId("investment_id")
            if investments[investmentId] == nil {
                investmentOrder.append(investmentId)
                investments[investmentId] = Investment(
                    id: investmentId, name: try row.text("investment_name"), symbol: try row.optionalText("symbol"),
                    assetClass: try row.text("asset_class"), total: 0)
            }
            if var investment = investments[investmentId] {
                investment.total = addMoney(investment.total, converted)
                investments[investmentId] = investment
            }
        }
        let byInvestment = ReportFormat.sorted(investmentOrder.compactMap { investments[$0] }) { a, b in
            Double(PortfolioSummaryResponse.decimal(b.total).compared(to: PortfolioSummaryResponse.decimal(a.total)))
        }
        var data = WireObject()
        data["byMonth"] = .array(
            byMonth.keys.sorted().compactMap { key in
                guard let entry = byMonth[key] else { return nil }
                return .object(
                    WireObject([
                        ("year", .number(entry.year)), ("month", .number(entry.month)), ("amount", .number(entry.amount)),
                    ]))
            })
        data["byInvestment"] = .array(
            byInvestment.map { investment in
                .object(
                    WireObject([
                        ("investmentId", .number(Double(investment.id))),
                        ("name", .string(investment.name)),
                        ("symbol", investment.symbol.map(WireValue.string) ?? .null),
                        ("assetClass", .string(investment.assetClass)),
                        ("total", .number(investment.total)),
                    ]))
            })
        data["totalInKindIncome"] = .number(totalInKindIncome.toNumber)
        data["inKindIncomeCount"] = .number(Double(inKindCount))
        data["unconvertedCount"] = .number(Double(tally.count))
        data["unconvertedCurrencies"] = .array(
            tally.currencies.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }.map(WireValue.string))
        return data
    }

    // MARK: - Tax (`fetchTaxData`)

    /// `periodToTaxContext(period)`: the tax year whose tables apply, the bounds, and a note
    /// when the period spans years.
    static func taxContext(_ period: WireValue?, today: String) -> (taxYear: Double, startDate: String, endDate: String, note: String?) {
        let currentYear = Double(Int(today.prefix(4)) ?? 1970)
        let current = NumberText.text(currentYear)
        switch period["kind"]?.stringValue {
        case "ytd":  // lint:allow string-literal-compare the request period kinds
            return (currentYear, "\(current)-01-01", today, nil)
        case "year":  // lint:allow string-literal-compare the request period kinds
            let year = NumberText.text(period["year"].n)
            return (period["year"].n, "\(year)-01-01", "\(year)-12-31", nil)
        case "rolling":  // lint:allow string-literal-compare the request period kinds
            let months = period["months"].n
            let startDate = BelgianTaxArea.firstOfMonthYmd(today, -(Int(months) - 1))
            let startYear = Double(Int(startDate.prefix(4)) ?? 1970)
            let note =
                startYear != currentYear
                ? "Rolling \(NumberText.text(months))-month window spans \(NumberText.text(startYear))–\(current); brackets use \(current) rates."
                : nil
            return (currentYear, startDate, today, note)
        case "custom":  // lint:allow string-literal-compare the request period kinds
            let from = period["from"].s
            let to = period["to"].s
            let fromYear = NumberText.fromString(String(from.prefix(4)))
            let toYear = NumberText.fromString(String(to.prefix(4)))
            let note =
                fromYear != toYear
                ? "Custom date range spans \(NumberText.text(fromYear))–\(NumberText.text(toYear)); brackets use \(NumberText.text(fromYear)) rates."
                : nil
            return (fromYear, from, to, note)
        default:
            return (currentYear, "\(current)-01-01", "\(current)-12-31", nil)
        }
    }

    /// `getTaxTable(year)` of `services/reports/belgianTaxTables.ts`: the year's reference
    /// rates, or the latest year's marked as approximated.
    static func taxTable(_ year: Double) -> WireValue {
        func tob(_ rate: Double, _ cap: Double) -> WireValue {
            .object(WireObject([("rate", .number(rate)), ("cap", .number(cap))]))
        }
        let tobDefault = WireValue.object(
            WireObject([
                ("bonds", tob(0.0012, 1300)), ("sharesAndOther", tob(0.0035, 1600)),
                ("accumulatingFunds", tob(0.0132, 4000)), ("distributingFunds", tob(0.0012, 1300)),
            ]))
        func table(_ year: Double, cgtRate: Double, single: Double, married: Double) -> WireObject {
            WireObject([
                ("year", .number(year)), ("dividendExemption", .number(833)), ("dividendWHTRate", .number(0.30)),
                ("capitalGainsTaxRate", .number(cgtRate)), ("capitalGainsTaxExemptionSingle", .number(single)),
                ("capitalGainsTaxExemptionMarried", .number(married)), ("reyndersTaxRate", .number(0.30)),
                ("reyndersBondThreshold", .number(0.10)), ("tob", tobDefault),
            ])
        }
        switch year {
        case 2024, 2025: return .object(table(year, cgtRate: 0, single: 0, married: 0))
        case 2026: return .object(table(2026, cgtRate: 0.10, single: 10_000, married: 20_000))
        default:
            var latest = table(2026, cgtRate: 0.10, single: 10_000, married: 20_000)
            latest["approximated"] = .bool(true)
            latest["approximatedFrom"] = .number(2026)
            return .object(latest)
        }
    }

    static func tax(_ session: BackendSession, currency: String, period: WireValue?, body: WireObject) throws -> WireValue {  // lint:allow raw-currency the report's validated ISO code
        let context = taxContext(period, today: session.today())
        let txns = try taxTransactions(session, target: currency, startDate: context.startDate, endDate: context.endDate)
        let taxProfile = body["taxProfile"]
        let annualTaxApplies = period["kind"]?.stringValue == "year" && taxProfile["taxYear"]?.wireNumber == context.taxYear  // lint:allow string-literal-compare the period kind of the request
        var data = WireObject()
        data["taxYear"] = .number(context.taxYear)
        data["startDate"] = .string(context.startDate)
        data["endDate"] = .string(context.endDate)
        data["currency"] = .string(currency)
        data["period"] = period ?? .null
        data["periodNote"] = context.note.map(WireValue.string) ?? .null
        data["taxTables"] = taxTable(context.taxYear)
        for key in ["taxProfile", "precomputedPIT", "household", "precomputedHousehold"] {
            if annualTaxApplies, let value = body[key] { data[key] = value }
        }
        for (key, value) in txns.entries { data[key] = value }
        return .object(data)
    }

    /// The part of a sale's recorded taxes that is exchange tax, by the Portfolio tax page's rule
    /// (ADR-240): what the broker withheld above the statutory exchange tax is capital gains tax
    /// once that applies, and another tax before. The amounts are in the report's currency, in
    /// which one euro is `euro`.
    private static func sellSplit(
        assetClass: String, classification: WireValue?, year: Double, amount: Double, taxes: Double, euro: Double
    ) throws -> (exchangeTax: Double, gainsTax: Double, other: Double) {
        let table = BelgianTaxTable.table(for: year)
        let gainsTaxActive = table.capitalGainsTaxRate > 0
        var investment = WireObject([("assetClass", .string(assetClass))])
        investment["etfStructure"] = classification["etfStructure"]
        let sale = WireObject([("type", .string("sell")), ("amount", .number(amount)), ("taxes", .number(taxes))])
        let exchangeTax = try PortfolioTaxDashboard.recordedSellExchangeTax(
            investment, sale, table, { value, _ in value }, gainsTaxActive: gainsTaxActive, euro: euro)
        let rest = addMoney(taxes, -exchangeTax)
        return gainsTaxActive ? (exchangeTax, rest, 0) : (exchangeTax, 0, rest)
    }

    /// `fetchTaxTransactions`: the period's taxes and fees by kind, month, asset class and
    /// investment, each row converted at its day's rate (else the latest).
    static func taxTransactions(_ session: BackendSession, target: String, startDate: String, endDate: String) throws  // lint:allow raw-currency the report's validated ISO code
        -> WireObject
    {
        let rows = try session.rows(
            """
            SELECT
              pt.id,
              pt.investment_id,
              i.name AS investment_name,
              i.symbol,
              i.asset_class,
              pt.type,
              pt.dividend_amount_convention, pt.income_recognition_role,
              COALESCE(pt.amount, '0')  AS amount,
              COALESCE(pt.taxes,  '0')  AS taxes,
              COALESCE(pt.fees,   '0')  AS fees,
              COALESCE(pt.currency, i.currency, 'EUR') AS currency,
              to_char(pt.date, 'YYYY-MM-DD') AS rate_date, pt.fx_rate_to_eur,
              date_part('year', pt.date) AS year,
              date_part('month', pt.date) AS month
            FROM portfolio_transactions pt
            JOIN investments i ON i.id = pt.investment_id
            WHERE pt.date BETWEEN ? AND ?
              AND (dec_gt(pt.taxes, 0) OR dec_gt(pt.fees, 0) OR pt.type IN ('dividend', 'tax', 'fee'))
            ORDER BY pt.date
            """, [.text(startDate), .text(endDate)])

        let currentRates = try currentRates(session)
        let toCur = currencyKey(target)
        var relevant: [String] = []
        for code in try rows.map({ currencyKey(try $0.text("currency")) }) + [toCur]
        where code != "EUR" && !relevant.contains(code) {  // lint:allow string-literal-compare the fixed base currency of the rate table
            relevant.append(code)
        }
        var index: [String: [(day: String, rate: Double)]] = [:]
        if !relevant.isEmpty { index = try PricesArea.historicalRateIndex(session, currencies: relevant) }
        func rateToEur(_ code: String, _ day: String) -> Double? {
            if code == "EUR" { return 1 }  // lint:allow string-literal-compare the fixed base currency of the rate table
            return PricesArea.findRate(index, code, day) ?? currentRates[code]
        }

        var tobTotal = 0.0, dividendWHTTotal = 0.0, sellTaxTotal = 0.0, otherTaxTotal = 0.0, feesTotal = 0.0
        var dividendsReceived = 0.0, totalInKindIncome = 0.0, grossDividendBase = 0.0, netDividendResult = 0.0
        var inKindIncomeCount = 0, unknownConventionCount = 0
        struct Month { var year: Double; var month: Double; var tob = 0.0, wht = 0.0, sell = 0.0, other = 0.0, fees = 0.0 }
        struct AssetClass { var assetClass: String; var taxes = 0.0, fees = 0.0 }
        struct Investment {
            var id: Int  // lint:allow raw-id an investment id read back into JSON
            var name: String
            var symbol: String?
            var assetClass: String
            var tob = 0.0, wht = 0.0, sell = 0.0, other = 0.0, fees = 0.0, total = 0.0
        }
        var months: [String: Month] = [:]
        var monthOrder: [String] = []
        var assetClasses: [String: AssetClass] = [:]
        var assetClassOrder: [String] = []
        var investments: [Int: Investment] = [:]  // lint:allow raw-id investment ids
        var investmentOrder: [Int] = []  // lint:allow raw-id investment ids
        var tally = AggregationsArea.UnconvertedTally()
        let classifications = try BelgianTaxArea.settingsWithBaselines(session)
            .settings["portfolio_tax_classifications_v1"]

        for row in rows {
            let cur = currencyKey(try row.text("currency"))
            let day = try row.text("rate_date")
            var rowRates: [String: Double] = ["EUR": 1]
            // The rate recorded on the transaction comes first, as in the Belgian tax summary
            // (Astra report 9 #19).
            if cur != "EUR", let stamped = try Self.stampedRate(row) {  // lint:allow string-literal-compare the fixed base currency of the rate table
                rowRates[cur] = stamped
            } else if let fromRate = rateToEur(cur, day) {
                rowRates[cur] = fromRate
            }
            if let toRate = rateToEur(toCur, day) { rowRates[toCur] = toRate }
            func convert(_ column: String) throws -> Double? {
                let value = number(try numericText(row, column))
                return cur != toCur ? CrossWorkspaceArea.convertWithRates(value, cur, toCur, rowRates) : value
            }
            guard let taxes = try convert("taxes"), let feeColumn = try convert("fees"), let amount = try convert("amount")
            else {
                tally.note(cur)
                continue
            }
            var fees = feeColumn
            var tobAmount = 0.0, whtAmount = 0.0, otherAmount = 0.0
            var sellAmount = 0.0
            switch try row.text("type") {
            case "buy":  // lint:allow string-literal-compare the stored portfolio transaction types
                tobAmount = taxes
            case "sell":  // lint:allow string-literal-compare the stored portfolio transaction types
                let investment = NumberText.text(Double(try row.integerId("investment_id")))
                (tobAmount, sellAmount, otherAmount) = try sellSplit(
                    assetClass: try row.text("asset_class"), classification: classifications[investment],
                    year: try row.double("year"), amount: amount, taxes: taxes,
                    euro: CrossWorkspaceArea.convertWithRates(1, "EUR", toCur, rowRates) ?? 1)
            case "dividend":  // lint:allow string-literal-compare the stored portfolio transaction types
                if try row.optionalText("income_recognition_role") == "included_in_units" {  // lint:allow string-literal-compare the stored income recognition role
                    totalInKindIncome = addMoney(totalInKindIncome, amount)
                    inKindIncomeCount += 1
                    otherAmount = taxes
                    break
                }
                whtAmount = taxes
                dividendsReceived = addMoney(dividendsReceived, amount)
                switch try row.optionalText("dividend_amount_convention") {
                case "gross":  // lint:allow string-literal-compare the stored dividend amount conventions
                    grossDividendBase = addMoney(grossDividendBase, amount)
                    netDividendResult = addMoney(netDividendResult, amount, -taxes)
                case "net":  // lint:allow string-literal-compare the stored dividend amount conventions
                    grossDividendBase = addMoney(grossDividendBase, amount, taxes)
                    netDividendResult = addMoney(netDividendResult, amount)
                default:
                    unknownConventionCount += 1
                }
            case "tax":  // lint:allow string-literal-compare the stored portfolio transaction types
                otherAmount = amount
            case "fee":  // lint:allow string-literal-compare the stored portfolio transaction types
                // A standalone broker fee is a fee by its amount, as the portfolio figures count
                // it (Astra report 9 #8).
                otherAmount = taxes
                fees = addMoney(fees, amount)
            default:
                otherAmount = taxes
            }
            tobTotal = addMoney(tobTotal, tobAmount)
            dividendWHTTotal = addMoney(dividendWHTTotal, whtAmount)
            sellTaxTotal = addMoney(sellTaxTotal, sellAmount)
            otherTaxTotal = addMoney(otherTaxTotal, otherAmount)
            feesTotal = addMoney(feesTotal, fees)

            let year = try row.double("year")
            let month = try row.double("month")
            let monthKey = "\(NumberText.text(year))-\(month < 10 ? "0" : "")\(NumberText.text(month))"
            if months[monthKey] == nil {
                monthOrder.append(monthKey)
                months[monthKey] = Month(year: year, month: month)
            }
            if var entry = months[monthKey] {
                entry.tob = addMoney(entry.tob, tobAmount)
                entry.wht = addMoney(entry.wht, whtAmount)
                entry.sell = addMoney(entry.sell, sellAmount)
                entry.other = addMoney(entry.other, otherAmount)
                entry.fees = addMoney(entry.fees, fees)
                months[monthKey] = entry
            }

            let assetClass = try row.text("asset_class")
            if assetClasses[assetClass] == nil {
                assetClassOrder.append(assetClass)
                assetClasses[assetClass] = AssetClass(assetClass: assetClass)
            }
            if var entry = assetClasses[assetClass] {
                entry.taxes = addMoney(entry.taxes, tobAmount, whtAmount, sellAmount, otherAmount)
                entry.fees = addMoney(entry.fees, fees)
                assetClasses[assetClass] = entry
            }

            let investmentId = try row.integerId("investment_id")
            if investments[investmentId] == nil {
                investmentOrder.append(investmentId)
                investments[investmentId] = Investment(
                    id: investmentId, name: try row.text("investment_name"), symbol: try row.optionalText("symbol"),
                    assetClass: assetClass)
            }
            if var investment = investments[investmentId] {
                investment.tob = addMoney(investment.tob, tobAmount)
                investment.wht = addMoney(investment.wht, whtAmount)
                investment.sell = addMoney(investment.sell, sellAmount)
                investment.other = addMoney(investment.other, otherAmount)
                investment.fees = addMoney(investment.fees, fees)
                investment.total = addMoney(investment.total, tobAmount, whtAmount, sellAmount, otherAmount, fees)
                investments[investmentId] = investment
            }
        }

        let sortedMonths = ReportFormat.sorted(monthOrder.compactMap { months[$0] }) { a, b in
            a.year != b.year ? a.year - b.year : a.month - b.month
        }
        let sortedClasses = ReportFormat.sorted(assetClassOrder.compactMap { assetClasses[$0] }) { a, b in
            Double(
                PortfolioSummaryResponse.addAll([b.taxes, b.fees]).compared(
                    to: PortfolioSummaryResponse.addAll([a.taxes, a.fees])))
        }
        let sortedInvestments = ReportFormat.sorted(investmentOrder.compactMap { investments[$0] }) { a, b in
            Double(PortfolioSummaryResponse.decimal(b.total).compared(to: PortfolioSummaryResponse.decimal(a.total)))
        }
        var data = WireObject()
        data["tobTotal"] = .number(tobTotal)
        data["dividendWHTTotal"] = .number(dividendWHTTotal)
        data["sellTaxTotal"] = .number(sellTaxTotal)
        data["otherTaxTotal"] = .number(otherTaxTotal)
        data["feesTotal"] = .number(feesTotal)
        data["dividendsReceived"] = .number(dividendsReceived)
        data["totalInKindIncome"] = .number(totalInKindIncome)
        data["inKindIncomeCount"] = .number(Double(inKindIncomeCount))
        data["grossDividendBase"] = unknownConventionCount > 0 ? .null : .number(grossDividendBase)
        data["netDividendResult"] = unknownConventionCount > 0 ? .null : .number(netDividendResult)
        data["unknownDividendConventionCount"] = .number(Double(unknownConventionCount))
        data["byMonth"] = .array(
            sortedMonths.map { m in
                .object(
                    WireObject([
                        ("year", .number(m.year)), ("month", .number(m.month)), ("tob", .number(m.tob)),
                        ("wht", .number(m.wht)), ("sell", .number(m.sell)), ("other", .number(m.other)),
                        ("fees", .number(m.fees)),
                    ]))
            })
        data["byAssetClass"] = .array(
            sortedClasses.map { c in
                .object(
                    WireObject([("assetClass", .string(c.assetClass)), ("taxes", .number(c.taxes)), ("fees", .number(c.fees))]))
            })
        data["byInvestment"] = .array(
            sortedInvestments.map { i in
                .object(
                    WireObject([
                        ("investmentId", .number(Double(i.id))), ("name", .string(i.name)),
                        ("symbol", i.symbol.map(WireValue.string) ?? .null), ("assetClass", .string(i.assetClass)),
                        ("tob", .number(i.tob)), ("wht", .number(i.wht)), ("sell", .number(i.sell)),
                        ("other", .number(i.other)), ("fees", .number(i.fees)), ("total", .number(i.total)),
                    ]))
            })
        data["unconvertedCount"] = .number(Double(tally.count))
        data["unconvertedCurrencies"] = .array(
            tally.currencies.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }.map(WireValue.string))
        return data
    }

    /// `investmentRepository.getLatestPriceUpdatedAt()`: the newest provider price update of an
    /// active investment, as an ISO instant; nil when there is none or the read fails.
    static func pricesAsOf(_ session: BackendSession) -> String? {
        guard
            let row = (try? session.rows(
                """
                SELECT max(price_updated_at) AS latest FROM investments
                 WHERE is_active = true AND price_provider IS NOT NULL AND price_provider <> 'manual'
                """))?.first,
            let text = (try? row.optionalText("latest")) ?? nil
        else { return nil }
        return SQLRow.isoMilliseconds(fromCanonical: text) ?? text
    }
}
