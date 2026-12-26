import Foundation
import VisionNativeCore

/// The three P20 forecast routes over the full `computeCashflowForecast` /
/// `computeCashflowForecastRolling` (`services/calculations/forecast/index.ts`), parametrized
/// past the digest's fixed defaults: the currency, the canonical exclusions, the planned
/// overlay, `history_months`, the MC knobs, the optional walk-forward backtest and the
/// optional category breakdown. The in-process payload memo does not port (ADR-270: the same
/// inputs re-simulate; the corpus freezes the clock, so a memo would never hit anyway). The
/// MC caches (`cashflow_forecast_mc`, `cashflow_forecast_mc_rolling`) do port: Bun's nightly
/// `refreshCashflowForecastMc` job warms the same tables the routes read.
extension CashflowForecast {
    // MARK: - Options

    /// `CashflowForecastOptions` of `computeCashflowForecast`.
    struct MonthOptions: Sendable {
        var excludedCategoryIds: [Int] = []
        var excludedRecipientIds: [Int] = []
        var targetCurrency = "EUR"
        var includePlanned = false
        var historyMonths = 36
        var mcPaths = 1000
        var mcPercentiles: [Double] = [10, 50, 90]
        var includeBacktest = true
        var includeBreakdown = false
        var userId = "anonymous"
        /// `_forceCache`: the nightly job's read-bypass write.
        var forceCache = false

        /// The stored accuracy has no currency or filter, and it weighs the ensemble of every
        /// forecast, so only the whole ledger in euros writes it: the nightly job, the insights
        /// digest and an unfiltered request. Swift only.
        var recordsAccuracy: Bool {
            targetCurrency.uppercased() == "EUR" && excludedCategoryIds.isEmpty && excludedRecipientIds.isEmpty  // lint:allow string-literal-compare the stored rows' currency
                && historyMonths == CashflowForecast.historyMonths
        }
    }

    /// The rolling endpoint's options (its own MC defaults, backtest off).
    struct RollingOptions: Sendable {
        var excludedCategoryIds: [Int] = []
        var excludedRecipientIds: [Int] = []
        var targetCurrency = "EUR"
        var includePlanned = false
        var historyMonths = 36
        var daysBack = 90
        var daysForward = 90
        var mcPaths = 500
        var mcPercentiles: [Double] = [25, 75]
        var includeBacktest = false
        var userId = "anonymous"
    }

    static let defaultRollingMcPaths = 500
    static let defaultRollingMcPercentiles: [Double] = [25, 75]

    static func isDefaultMcParams(_ paths: Int, _ percentiles: [Double]) -> Bool {
        paths == mcPaths && percentiles == mcPercentiles
    }

    static func isDefaultRollingMcParams(_ paths: Int, _ percentiles: [Double]) -> Bool {
        paths == defaultRollingMcPaths && percentiles == defaultRollingMcPercentiles
    }

    /// `filterHash`: historyMonths and the transfer setting are part of the key, so a cached
    /// forecast never serves a different window or a different transfer view.
    static func filterHash(_ options: MonthOptions, effectiveDate: String, includeTransfers: Bool) -> String {
        let cats = options.excludedCategoryIds.sorted().map(String.init).joined(separator: ",")
        let recs = options.excludedRecipientIds.sorted().map(String.init).joined(separator: ",")
        return "cumulative-bands-v2|\(options.targetCurrency)|\(cats)|\(recs)|\(options.includePlanned ? 1 : 0)"
            + "|h\(options.historyMonths)|d\(effectiveDate)|t\(includeTransfers ? 1 : 0)"
    }

    // MARK: - The inputs, parametrized

    /// One grouped (date, currency) row of the input queries.
    private struct DayRow {
        var amount: Double
        var currency: String
        var date: String
        var count: Int
        var amountEur: Double?
    }

    /// The grouped queries of `getCashflowForecastData`, with the exclusion joins and clauses
    /// and the caller's target currency.
    private static func readDayRows(_ session: BackendSession, _ sql: String, _ args: [SQLValue]) throws -> [DayRow] {
        try session.rows(sql, args).map { row in
            DayRow(
                amount: (try? PrecisionDecimal.from(try row.text("amount")).toNumber) ?? 0,
                currency: AccountsArea.storedCurrencyCode(try row.optionalText("currency")),
                date: String(try row.text("date").prefix(10)),
                count: Int(Double((try? row.int64("cnt")) ?? 0)))
        }
    }

    /// The planned overlay: every date of a plan inside the window, so a weekly bill counts each
    /// week, a loan each installment, and an ended plan nothing.
    private static func plannedDayRows(
        _ session: BackendSession, from: String, to: String, exclusions: AggregationsArea.ExclusionClauses
    ) throws -> [DayRow] {
        try PlannedArea.dueTotals(session, from: from, to: to, exclusions: exclusions).map { total in
            DayRow(amount: total.amount.toNumber, currency: total.currency, date: total.date, count: total.count)
        }
    }

    /// The rows of `sql` that a running plan stands for, when the plans are part of the forecast:
    /// they leave the training data, not the figures of the past.
    private static func coveredDayRows(
        _ session: BackendSession, includePlanned: Bool, from: String, through: String,
        sql: (_ only: String) -> String
    ) throws -> [DayRow] {
        guard includePlanned else { return [] }
        let covered = try PlannedHistory.transactions(session, from: from, through: through)
        guard !covered.isEmpty else { return [] }
        let ids = "[" + covered.map { String($0.rawValue) }.sorted().joined(separator: ",") + "]"
        return try readDayRows(
            session, sql("AND t.id IN (SELECT value FROM json_each(?))"), [.text(from), .text(through), .text(ids)])
    }

    private static func convertDayRows(
        _ rows: [DayRow], with converter: AggregationsArea.RateConverter, tally: inout AggregationsArea.UnconvertedTally
    ) -> [DayRow] {
        rows.map { row in
            var next = row
            next.amountEur = converter.convert(row.amount, from: row.currency, on: row.date)
            if next.amountEur == nil { tally.note(row.currency, row.count) }
            return next
        }
    }

    /// `aggregateByDate`: per-day Decimal sums of the converted amounts, date ascending, with
    /// an optional day cutoff.
    private static func aggregateByDate(_ rows: [DayRow], cutoff: ((String) -> Bool)? = nil) -> [DailyNet] {
        var byDate: [String: PrecisionDecimal] = [:]
        var order: [String] = []
        for row in rows {
            guard let amount = row.amountEur, cutoff?(row.date) ?? true else { continue }
            if byDate[row.date] == nil { order.append(row.date) }
            let sum = byDate[row.date] ?? PrecisionDecimal.zero
            byDate[row.date] = (try? sum.plus(PrecisionDecimal(amount))) ?? sum
        }
        return order.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
            .compactMap { date in byDate[date].map { DailyNet(date: date, net: $0.toNumber) } }
    }

    private static func forecastInputs(
        history: [DailyNet], current: [DailyNet], planned: [DailyNet], covered: [DailyNet], today: String,
        tally: AggregationsArea.UnconvertedTally
    ) -> ForecastInputs {
        var inputs = ForecastInputs()
        inputs.history = history
        inputs.currentActual = current.filter { $0.date <= today }
        inputs.scheduledActual = current.filter { $0.date > today }
        inputs.plannedCurrent = planned
        inputs.coveredByPlans = covered
        inputs.unconvertedCount = tally.count
        inputs.unconvertedCurrencies = tally.currencies
        return inputs
    }

    /// The accuracy rows as a memo key.
    private static func accuracyText(_ accuracy: [ForecastEnsemble.Accuracy]) -> String {
        accuracy.map { "\($0.method):\($0.rmse ?? 0):\($0.sampleDays ?? 0)" }.joined(separator: ",")
    }

    /// `getCashflowForecastData(historyMonths, exclusions, targetCurrency)`.
    private static func loadMonthInputs(
        _ session: BackendSession, options: MonthOptions, includeTransfers: Bool, today: String
    ) throws -> (inputs: ForecastInputs, tally: AggregationsArea.UnconvertedTally) {
        let (all, _, _, _, _) = currentMonthDates(today)
        let monthAnchor = all.first ?? today
        let excl = AggregationsArea.ExclusionClauses.build(
            excludedCategoryIds: options.excludedCategoryIds,
            excludedRecipientIds: options.excludedRecipientIds)
        let plannedExcl = AggregationsArea.ExclusionClauses.build(
            excludedCategoryIds: options.excludedCategoryIds,
            excludedRecipientIds: options.excludedRecipientIds, table: .planned)
        let anchor: SQLValue = .text(monthAnchor)

        let historySql = """
            SELECT dec_sum(t.amount) AS amount, count(*) AS cnt, t.currency, t.date
            FROM transactions t
            \(excl.joins)
            WHERE t.is_active = true
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              AND t.date >= add_months(date_trunc('month', ?), -\(options.historyMonths))
              AND t.date < date_trunc('month', ?)
              \(excl.whereClause)
            GROUP BY t.date, t.currency
            """
        let currentSql = """
            SELECT dec_sum(t.amount) AS amount, count(*) AS cnt, t.currency, t.date
            FROM transactions t
            \(excl.joins)
            WHERE t.is_active = true
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              AND t.date >= date_trunc('month', ?)
              AND t.date <= month_end(?)
              \(excl.whereClause)
            GROUP BY t.date, t.currency
            """
        // `sqlPlannedHist`: the history window's unexecuted plans feed nothing but the
        // unconverted disclosure, which counts them as Bun does (Astra audit-102 #47).
        let plannedHistorySql = """
            SELECT dec_sum(pt.amount) AS amount, count(*) AS cnt, pt.currency, pt.planned_date AS date
            FROM planned_transactions pt
            \(plannedExcl.joins)
            WHERE pt.is_active = true
              AND pt.is_executed = false
              AND pt.planned_date >= add_months(date_trunc('month', ?), -\(options.historyMonths))
              AND pt.planned_date < date_trunc('month', ?)
              \(plannedExcl.whereClause)
            GROUP BY pt.planned_date, pt.currency
            """

        let historyRows = try readDayRows(session, historySql, [anchor, anchor])
        let currentRows = try readDayRows(session, currentSql, [anchor, anchor])
        let plannedRows = try plannedDayRows(
            session, from: monthAnchor, to: all.last ?? today, exclusions: plannedExcl)
        let plannedHistoryRows = try readDayRows(session, plannedHistorySql, [anchor, anchor])
        let coveredRows = try coveredDayRows(
            session, includePlanned: options.includePlanned, from: try Recurrence.addMonthsClamped(monthAnchor, -options.historyMonths), through: today
        ) { only in
            """
            SELECT dec_sum(t.amount) AS amount, count(*) AS cnt, t.currency, t.date
            FROM transactions t
            \(excl.joins)
            WHERE t.is_active = true
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              AND t.date >= ? AND t.date <= ? \(only)
              \(excl.whereClause)
            GROUP BY t.date, t.currency
            """
        }
        // One set of rates for every read of the request (consolidated-95 #32).
        let converter = try AggregationsArea.RateConverter(
            session, target: options.targetCurrency,
            currencies: Set([historyRows, currentRows, plannedRows, plannedHistoryRows].joined().map(\.currency)).sorted())
        var tally = AggregationsArea.UnconvertedTally()
        let history = aggregateByDate(convertDayRows(historyRows, with: converter, tally: &tally))
        let current = aggregateByDate(convertDayRows(currentRows, with: converter, tally: &tally))
        let planned = aggregateByDate(convertDayRows(plannedRows, with: converter, tally: &tally))
        // Read a second time on purpose, so its missing rates are already in the tally.
        var ignored = AggregationsArea.UnconvertedTally()
        let covered = aggregateByDate(convertDayRows(coveredRows, with: converter, tally: &ignored))
        _ = convertDayRows(plannedHistoryRows, with: converter, tally: &tally)
        let inputs = forecastInputs(history: history, current: current, planned: planned, covered: covered, today: today, tally: tally)
        return (inputs, tally)
    }

    /// `getCashflowForecastDataRolling`: history ends at `today - daysBack` (exclusive), the
    /// window covers `[today - daysBack, today + daysForward]`, and the planned overlay holds
    /// only future days.
    private static func loadRollingInputs(
        _ session: BackendSession, options: RollingOptions, includeTransfers: Bool, todayIso: String
    ) throws -> (inputs: ForecastInputs, tally: AggregationsArea.UnconvertedTally) {
        let excl = AggregationsArea.ExclusionClauses.build(
            excludedCategoryIds: options.excludedCategoryIds,
            excludedRecipientIds: options.excludedRecipientIds)
        let plannedExcl = AggregationsArea.ExclusionClauses.build(
            excludedCategoryIds: options.excludedCategoryIds,
            excludedRecipientIds: options.excludedRecipientIds, table: .planned)
        let anchor: SQLValue = .text(todayIso)

        let historySql = """
            SELECT dec_sum(t.amount) AS amount, count(*) AS cnt, t.currency, t.date
            FROM transactions t
            \(excl.joins)
            WHERE t.is_active = true
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              AND t.date >= add_months(add_days(?, -\(options.daysBack)), -\(options.historyMonths))
              AND t.date < add_days(?, -\(options.daysBack))
              \(excl.whereClause)
            GROUP BY t.date, t.currency
            """
        let currentSql = """
            SELECT dec_sum(t.amount) AS amount, count(*) AS cnt, t.currency, t.date
            FROM transactions t
            \(excl.joins)
            WHERE t.is_active = true
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              AND t.date >= add_days(?, -\(options.daysBack))
              AND t.date <= add_days(?, \(options.daysForward))
              \(excl.whereClause)
            GROUP BY t.date, t.currency
            """

        let historyRows = try readDayRows(session, historySql, [anchor, anchor])
        let currentRows = try readDayRows(session, currentSql, [anchor, anchor])
        let plannedRows = try plannedDayRows(
            session, from: CalendarDays.adding(1, to: todayIso),
            to: CalendarDays.adding(options.daysForward, to: todayIso), exclusions: plannedExcl)
        let coveredRows = try coveredDayRows(
            session, includePlanned: options.includePlanned, from: try Recurrence.addMonthsClamped(
                CalendarDays.adding(-options.daysBack, to: todayIso), -options.historyMonths), through: todayIso
        ) { only in
            """
            SELECT dec_sum(t.amount) AS amount, count(*) AS cnt, t.currency, t.date
            FROM transactions t
            \(excl.joins)
            WHERE t.is_active = true
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              AND t.date >= ? AND t.date <= ? \(only)
              \(excl.whereClause)
            GROUP BY t.date, t.currency
            """
        }
        // One set of rates for every read of the request (consolidated-95 #32).
        let converter = try AggregationsArea.RateConverter(
            session, target: options.targetCurrency,
            currencies: Set([historyRows, currentRows, plannedRows].joined().map(\.currency)).sorted())
        var tally = AggregationsArea.UnconvertedTally()
        let history = aggregateByDate(convertDayRows(historyRows, with: converter, tally: &tally))
        let current = aggregateByDate(convertDayRows(currentRows, with: converter, tally: &tally))
        let planned = aggregateByDate(convertDayRows(plannedRows, with: converter, tally: &tally))
        // Read a second time on purpose, so its missing rates are already in the tally.
        var ignored = AggregationsArea.UnconvertedTally()
        let covered = aggregateByDate(convertDayRows(coveredRows, with: converter, tally: &ignored))
        let inputs = forecastInputs(history: history, current: current, planned: planned, covered: covered, today: todayIso, tally: tally)
        return (inputs, tally)
    }

    // MARK: - The engine, parametrized

    /// `runForecastEngine` with the caller's options: the planned overlay folds into each
    /// method's cumulative series, and the MC methods run with the caller's paths, bands and seed.
    private static func runEngine(
        history: [DailyNet], currentActual: [DailyNet], scheduledActual: [DailyNet],
        plannedCurrent: [DailyNet], all: [String], future: [String], todayIndex: Int,
        coveredByPlans: [DailyNet], includePlanned: Bool, mcPaths: Int, mcPercentiles: [Double], seed: Double,
        accuracy: [ForecastEnsemble.Accuracy]
    ) throws -> EngineOutput {
        let todayIso = todayIndex > 0 ? all[todayIndex - 1] : ""
        // The payments a plan stands for come back through the overlay, so they leave the training
        // data here; the past days keep them.
        var trainHistory = try ForecastCalendar.densify(
            history + currentActual.filter { $0.date <= todayIso }, through: todayIso.isEmpty ? nil : todayIso)
        if !coveredByPlans.isEmpty {
            let covered = Dictionary(coveredByPlans.map { ($0.date, $0.net) }, uniquingKeysWith: +)
            trainHistory = trainHistory.map { day in
                guard let net = covered[day.date] else { return day }
                // Rounded, so that a day with only that bill is a day with nothing.
                return DailyNet(date: day.date, net: ((day.net - net) * 1e6).rounded() / 1e6)
            }
        }

        var actualByDate: [String: Double] = [:]
        for row in currentActual { actualByDate[row.date, default: 0] += row.net }
        var actualDaily: [(date: String, net: Double?, cumulative: Double?)] = []
        var cumulative = 0.0
        for (index, date) in all.enumerated() {
            if index + 1 > todayIndex {
                actualDaily.append((date, nil, nil))
                continue
            }
            let net = actualByDate[date] ?? 0
            cumulative += net
            actualDaily.append((date, net, cumulative))
        }

        var plannedMap: [String: Double] = [:]
        for row in plannedCurrent { plannedMap[row.date, default: 0] += row.net }
        var scheduledMap: [String: Double] = [:]
        for row in scheduledActual { scheduledMap[row.date, default: 0] += row.net }

        var outputs: [(id: String, label: String, series: [ForecastPoint],
            bands: [(key: String, points: [ForecastPoint])]?, cumulativeBands: [(key: String, points: [ForecastPoint])]?, error: String?)] = []
        for method in pointMethods {
            do {
                let series = try method.forecast(trainHistory, future)
                outputs.append((method.id, method.label,
                    series.map { ForecastPoint(date: $0.date, value: $0.value.isFinite ? $0.value : 0) },
                    nil, nil, nil))
            } catch {
                outputs.append((method.id, method.label, future.map { ForecastPoint(date: $0, value: 0) },
                    nil, nil, "forecast_failed"))
            }
        }

        let weights = ForecastEnsemble.weights(accuracy: accuracy, methodIDs: pointMethods.map(\.id))
        let eligible = outputs.filter { $0.error == nil }
        let ensembleSeries = ForecastEnsemble.forecast(
            dates: future,
            outputs: eligible.map { ForecastEnsemble.MethodOutput(id: $0.id, series: $0.series, failed: false) },
            weights: weights)
        outputs.append(("ensemble_imse", "Ensemble", ensembleSeries, nil, nil, nil))
        let ensembleWeights = ForecastEnsemble.effectiveWeights(weights, eligible: eligible.map(\.id))

        // The Monte Carlo lines: the median of each method's summed paths, per method.
        var pathMedians: [String: [ForecastPoint]] = [:]
        for method in mcMethodForecasts(seed, paths: mcPaths, percentiles: mcPercentiles) {
            do {
                let summary = try method.forecast(trainHistory, future)
                outputs.append((method.id, method.label, summary.series, summary.bands, summary.cumulativeBands, nil))
                pathMedians[method.id] = summary.cumulativeSeries
            } catch {
                outputs.append((method.id, method.label, future.map { ForecastPoint(date: $0, value: 0) },
                    nil, nil, "forecast_failed"))
            }
        }

        var actualCumByDate: [String: Double] = [:]
        for entry in actualDaily {
            if let value = entry.cumulative { actualCumByDate[entry.date] = value }
        }
        let lastActualCum = todayIndex > 0 ? (actualCumByDate[all[todayIndex - 1]] ?? 0) : 0

        func cumulativeFor(_ dailySeries: [ForecastPoint]) -> [ForecastPoint] {
            var byDay: [String: Double] = [:]
            for point in dailySeries { byDay[point.date] = point.value }
            var out: [ForecastPoint] = []
            var running = lastActualCum
            for (index, date) in all.enumerated() {
                if index + 1 <= todayIndex {
                    out.append(ForecastPoint(date: date, value: actualCumByDate[date] ?? 0))
                    continue
                }
                running += (byDay[date] ?? 0)
                    + (scheduledMap[date] ?? 0)
                    + (includePlanned ? (plannedMap[date] ?? 0) : 0)
                out.append(ForecastPoint(date: date, value: running))
            }
            return out
        }

        /// `cumulativeBandsWithOverlays`: the actual anchor plus the deterministic overlays on
        /// each cumulative path quantile.
        func overlayBands(_ bands: [(key: String, points: [ForecastPoint])]) -> [(key: String, points: [ForecastPoint])] {
            bands.map { band in
                var overlay = 0.0
                return (band.key, band.points.map { point in
                    overlay += scheduledMap[point.date] ?? 0
                    if includePlanned { overlay += plannedMap[point.date] ?? 0 }
                    return ForecastPoint(date: point.date, value: lastActualCum + point.value + overlay)
                })
            }
        }

        /// A Monte Carlo line is the middle of its own bands: summing the daily medians would lose
        /// every rare large day (a salary, the rent) and leave the bands.
        func cumulativeLine(of method: String, _ daily: [ForecastPoint]) -> [ForecastPoint] {
            guard let medians = pathMedians[method], let line = overlayBands([(method, medians)]).first else {
                return cumulativeFor(daily)
            }
            return cumulativeFor(daily).prefix(todayIndex) + line.points
        }

        let methods = outputs.map { output in
            MethodResult(
                id: output.id, label: output.label, daily: output.series,
                cumulative: cumulativeLine(of: output.id, output.series),
                bands: output.bands,
                cumulativeBands: output.cumulativeBands.map(overlayBands),
                error: output.error)
        }

        let planned = plannedMap
            .map { DailyNet(date: $0.key, net: $0.value) }
            .sorted { $0.date.utf16.lexicographicallyPrecedes($1.date.utf16) }
        let scheduled = scheduledMap
            .map { DailyNet(date: $0.key, net: $0.value) }
            .sorted { $0.date.utf16.lexicographicallyPrecedes($1.date.utf16) }

        return EngineOutput(
            actualDaily: actualDaily, methods: methods, planned: planned, scheduled: scheduled,
            ensembleWeights: ensembleWeights)
    }

    // MARK: - The month forecast, parametrized

    /// The actual array as `actualDaily` JSON.
    private static func actualJson(_ actualDaily: [(date: String, net: Double?, cumulative: Double?)]) -> WireValue {
        .array(actualDaily.map { entry in
            .object(WireObject([
                ("date", .string(entry.date)),
                ("net", entry.net.map { ForecastJSON.number($0) } ?? .null),
                ("cumulative", entry.cumulative.map { ForecastJSON.number($0) } ?? .null),
            ]))
        })
    }

    /// `computeCashflowForecast`'s payload plus its envelope source: a cache read answers
    /// "cache", a computation "live".
    static func computeMonth(
        _ session: BackendSession, options: MonthOptions, caches: BackendResponseCaches? = nil,
        simulations: ForecastSimulations = .inPlace
    ) throws -> (payload: WireObject, source: String, computedAt: String?) {
        let today = session.today()
        let (all, future, todayDay, daysInMonth, yyyymm) = currentMonthDates(today)
        let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
        let hash = filterHash(options, effectiveDate: all[todayDay - 1], includeTransfers: includeTransfers)
        // Read first: a stored forecast answers only for the same inputs. The reads are cheap,
        // the simulation is what the store saves.
        let (inputs, tally) = try loadMonthInputs(
            session, options: options, includeTransfers: includeTransfers, today: today)

        if !options.forceCache, isDefaultMcParams(options.mcPaths, options.mcPercentiles),
            // A cache that cannot be read is a miss, never the request's failure (Astra
            // audit-102 #46).
            let hit = try? cachedPayload(
                session, userId: options.userId, month: yyyymm, hash: hash, stamp: inputs.stamp),
            !options.includeBacktest || hit.payload["diagnostics"]?["ensemble_weights"] != nil
        {
            let cached = hit.payload
            if options.includeBreakdown {
                // Reconstruct the effective window from the cached payload's actual array.
                let cachedActualCount = (cached["actual"]?.arrayValue ?? []).filter { entry in
                    guard let net = entry.objectValue?["cumulative"] else { return false }
                    return net != .null
                }.count
                let cachedTodayDay = cachedActualCount > 0 ? todayDay : 0
                let cachedFuture = cachedTodayDay == 0 ? all : future
                var payload = cached
                payload["category_breakdown"] = .array(try categoryBreakdown(
                    session, options: options, all: all, future: cachedFuture, todayDay: cachedTodayDay,
                    referenceDaily: referenceDaily(of: cached, future: cachedFuture)))
                return (payload, "cache", hit.computedAt)
            }
            return (cached, "cache", hit.computedAt)
        }

        let seed = Double(ForecastRandom.hash("\(yyyymm)|\(hash)"))

        // When no current-month data is imported, forecast the full month.
        let effectiveTodayDay = inputs.currentActual.isEmpty ? 0 : todayDay
        let effectiveFuture = effectiveTodayDay == 0 ? all : future

        let accuracy = try latestAccuracy(session, userId: options.userId)
        // The payload memo (`payloadMemo` of forecast/index.ts, ADR-273): the key covers every
        // loaded input, so a write that changes the forecast misses it. The memo skips only the
        // simulation; the database cache write below still runs on a hit, as it does in Bun.
        let seriesKey = inputs.key
        let accuracyKey = accuracyText(accuracy)
        let unconvertedKey = "\(inputs.unconvertedCount)|" + inputs.unconvertedCurrencies.sorted().joined(separator: ",")
        let parametersKey = "\(options.userId)|\(hash)|\(yyyymm)|\(todayDay)"
        let monteCarloKey = "\(options.mcPaths)|" + options.mcPercentiles.map { "\($0)" }.joined(separator: ",")
        let memoKey = "\(parametersKey)|\(monteCarloKey)|\(options.includeBacktest)"
            + "|\(seriesKey)|\(unconvertedKey)|\(accuracyKey)"
        let work = MonthWork(
            options: options, inputs: inputs, tally: tally, accuracy: accuracy, seed: seed, today: today,
            all: all, future: effectiveFuture, todayDay: todayDay, effectiveTodayDay: effectiveTodayDay,
            daysInMonth: daysInMonth, month: yyyymm)
        let simulate = { () throws -> WireObject in
            let simulated = try simulations.result(memoKey) { try simulateMonth(work) }
            if options.recordsAccuracy, !simulated.backtest.isEmpty {
                try session.transaction {
                    for result in simulated.backtest {
                        try recordAccuracy(
                            session, userId: options.userId, methodId: result.id, asOfMonth: yyyymm, result: result)
                    }
                }
            }
            return simulated.payload
        }
        var payload: WireObject
        if let caches {
            payload = try caches.forecastPayload.resolve(
                key: memoKey, ttlMs: nil, nowMs: session.currentInstant().ms, stamp: nil, simulate)
        } else {
            payload = try simulate()
        }

        if isDefaultMcParams(options.mcPaths, options.mcPercentiles) {
            DiagnosticLog.shared.attempt("forecast cache write") {
                try writeCache(
                    session, userId: options.userId, month: yyyymm, hash: hash, stamp: inputs.stamp,
                    mcPaths: options.mcPaths, payload: payload)
            }
        }

        if options.includeBreakdown {
            payload["category_breakdown"] = .array(try categoryBreakdown(
                session, options: options, all: all, future: effectiveFuture, todayDay: effectiveTodayDay,
                referenceDaily: referenceDaily(of: payload, future: effectiveFuture)))
        }
        return (payload, "live", nil)
    }

    /// What the month's simulation reads: the loaded rows and the axis they are laid out on.
    private struct MonthWork: Sendable {
        let options: MonthOptions
        let inputs: ForecastInputs
        let tally: AggregationsArea.UnconvertedTally
        let accuracy: [ForecastEnsemble.Accuracy]
        let seed: Double
        let today: String
        let all: [String]
        let future: [String]
        let todayDay: Int
        /// Zero when the month has no imported row yet, so that the whole month is forecast.
        let effectiveTodayDay: Int
        let daysInMonth: Int
        let month: String
    }

    /// The month's payload without its breakdown, and the backtest whose accuracy is stored.
    private static func simulateMonth(
        _ work: MonthWork
    ) throws -> (payload: WireObject, backtest: [ForecastBacktest.MethodResult]) {
        let (options, inputs) = (work.options, work.inputs)
        let engine = try runEngine(
            history: inputs.history, currentActual: inputs.currentActual,
            scheduledActual: inputs.scheduledActual, plannedCurrent: inputs.plannedCurrent,
            all: work.all, future: work.future, todayIndex: work.effectiveTodayDay,
            coveredByPlans: inputs.coveredByPlans, includePlanned: options.includePlanned, mcPaths: options.mcPaths,
            mcPercentiles: options.mcPercentiles, seed: work.seed, accuracy: work.accuracy)

        var backtest: [ForecastBacktest.MethodResult] = []
        var diagnostics: WireObject? = nil
        if options.includeBacktest {
            let trainHistory = try ForecastCalendar.densify(
                inputs.history + inputs.currentActual.filter { $0.date <= work.today }, through: work.today)
            backtest = try ForecastBacktest.walkForward(
                history: trainHistory, methods: allMethods(seed: work.seed), asOfMonth: work.month)
            var built = WireObject()
            built["history_months"] = .number(Double(options.historyMonths))
            built["ensemble_weights"] = weightsJson(engine.ensembleWeights)
            built["backtest"] = .array(backtest.map(backtestJson))
            diagnostics = built
        }

        var built = WireObject()
        built["month"] = .string(work.month)
        built["currency"] = .string(options.targetCurrency)
        built["days_in_month"] = .number(Double(work.daysInMonth))
        built["current_day"] = .number(Double(work.todayDay))
        built["actual"] = actualJson(engine.actualDaily)
        built["scheduled_actual"] = .array(engine.scheduled.map(dailyNetJson))
        built["planned"] = .array(engine.planned.map(dailyNetJson))
        built["methods"] = .array(engine.methods.map(methodJson))
        built["diagnostics"] = diagnostics.map { .object($0) } ?? .null
        built["history_months"] = .number(Double(options.historyMonths))
        built["include_planned"] = .bool(options.includePlanned)
        work.tally.fields(&built)
        return (built, backtest)
    }

    /// One rolling backtest method as the diagnostics' `backtest` entry.
    static func rollingBacktestJson(_ result: ForecastBacktest.RollingMethodResult) -> WireValue {
        let mape: WireValue = result.mape.map { ForecastJSON.number($0) } ?? .null
        let perMonth: [WireValue] = result.perWindow.map(rollingWindowJson)
        let fields: [(String, WireValue)] = [
            ("method_id", .string(result.id)),
            ("label", .string(result.label)),
            ("mae", ForecastJSON.number(result.mae)),
            ("rmse", ForecastJSON.number(result.rmse)),
            ("mape", mape),
            ("months", .number(Double(result.windows))),
            ("per_month", .array(perMonth)),
        ]
        return .object(WireObject(fields))
    }

    /// One window of a rolling backtest method (`per_month`).
    static func rollingWindowJson(_ window: ForecastBacktest.WindowResult) -> WireValue {
        let mape: WireValue = window.mape.map { ForecastJSON.number($0) } ?? .null
        let fields: [(String, WireValue)] = [
            ("month", .string(window.windowEnd)),
            ("mae", ForecastJSON.number(window.mae)),
            ("rmse", ForecastJSON.number(window.rmse)),
            ("mape", mape),
            ("sample_days", .number(Double(window.sampleDays))),
        ]
        return .object(WireObject(fields))
    }

    /// The simple-average method's daily series of a payload, the breakdown's reconciliation
    /// reference (`augmentPayloadWithBreakdown`).
    private static func referenceDaily(of payload: WireObject, future: [String]) -> [ForecastPoint] {
        for method in payload["methods"]?.arrayValue ?? [] {
            guard let object = method.objectValue, object["id"]?.stringValue == "simple_avg" else { continue }  // lint:allow string-literal-compare the breakdown's fixed reference method id
            return (object["daily"]?.arrayValue ?? []).compactMap { point in
                guard let values = point.objectValue,
                    let date = values["date"]?.stringValue,
                    case .number(let value)? = values["value"]
                else { return nil }
                return ForecastPoint(date: date, value: value)
            }
        }
        return future.map { ForecastPoint(date: $0, value: 0) }
    }

    // MARK: - The rolling forecast

    /// `computeCashflowForecastRolling`: past `daysBack` days of actuals plus `daysForward`
    /// days of projection on one continuous date axis.
    static func computeRolling(
        _ session: BackendSession, options: RollingOptions, caches: BackendResponseCaches? = nil,
        simulations: ForecastSimulations = .inPlace
    ) throws -> (payload: WireObject, source: String, computedAt: String?) {
        let todayIso = session.today()
        let all = try (-options.daysBack...options.daysForward).map { try CalendarDays.adding($0, to: todayIso) }
        let todayIndex = options.daysBack + 1
        let future = Array(all.dropFirst(todayIndex))
        let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
        let hash = filterHash(
            MonthOptions(
                excludedCategoryIds: options.excludedCategoryIds,
                excludedRecipientIds: options.excludedRecipientIds,
                targetCurrency: options.targetCurrency,
                includePlanned: options.includePlanned,
                historyMonths: options.historyMonths),
            effectiveDate: todayIso, includeTransfers: includeTransfers)

        // Read first, as the month forecast does. The accuracy rows set the ensemble's weights
        // and are written by the month forecast, so they count as an input here.
        let (inputs, tally) = try loadRollingInputs(
            session, options: options, includeTransfers: includeTransfers, todayIso: todayIso)
        let accuracy = try latestAccuracy(session, userId: options.userId)
        let stamp = "\(inputs.stamp)|\(accuracyText(accuracy))"

        if isDefaultRollingMcParams(options.mcPaths, options.mcPercentiles), !options.includeBacktest,
            let hit = try? cachedRollingPayload(
                session, userId: options.userId, todayIso: todayIso, daysBack: options.daysBack,
                daysForward: options.daysForward, hash: hash, stamp: stamp)
        {
            return (hit.payload, "cache", hit.computedAt)
        }

        let seed = Double(ForecastRandom.hash(
            "\(options.userId)|\(todayIso)|\(options.daysBack)|\(options.daysForward)|\(hash)"))

        let simulate = { @Sendable in
            try runEngine(
                history: inputs.history, currentActual: inputs.currentActual,
                scheduledActual: inputs.scheduledActual, plannedCurrent: inputs.plannedCurrent,
                all: all, future: future, todayIndex: todayIndex,
                coveredByPlans: inputs.coveredByPlans, includePlanned: options.includePlanned,
                mcPaths: options.mcPaths,
                mcPercentiles: options.mcPercentiles, seed: seed, accuracy: accuracy)
        }
        // The key covers every argument; the seed comes from the user, the day, the window and
        // the filter hash.
        let engineKey = [
            inputs.key, accuracyText(accuracy), options.userId, hash, todayIso,
            "\(options.daysBack)|\(options.daysForward)|\(options.includePlanned)|\(options.mcPaths)|\(options.mcPercentiles)",
        ].joined(separator: "|")
        let simulateEngine = { try simulations.result("engine|\(engineKey)", simulate) }
        let engine =
            try caches?.rollingForecastEngine.resolve(
                key: engineKey, ttlMs: nil, nowMs: session.currentInstant().ms, stamp: nil, simulateEngine)
            ?? simulateEngine()

        var diagnostics: WireObject? = nil
        if options.includeBacktest {
            let backtest = try simulations.result("backtest|\(engineKey)") {
                let trainHistory = try ForecastCalendar.densify(
                    inputs.history + inputs.currentActual.filter { $0.date <= todayIso }, through: todayIso)
                return try ForecastBacktest.walkForwardRolling(
                    history: trainHistory, methods: allMethods(seed: seed), todayIso: todayIso,
                    daysForward: options.daysForward)  // `walkForwardBacktestRolling` ignores daysBack
            }
            var built = WireObject()
            built["history_months"] = .number(Double(options.historyMonths))
            built["ensemble_weights"] = weightsJson(engine.ensembleWeights)
            built["backtest"] = .array(backtest.map(rollingBacktestJson))
            diagnostics = built
        }

        var payload = WireObject()
        payload["window_start"] = .string(all.first ?? todayIso)
        payload["window_end"] = .string(all.last ?? todayIso)
        payload["today"] = .string(todayIso)
        payload["currency"] = .string(options.targetCurrency)
        payload["days_back"] = .number(Double(options.daysBack))
        payload["days_forward"] = .number(Double(options.daysForward))
        payload["actual"] = actualJson(engine.actualDaily)
        payload["scheduled_actual"] = .array(engine.scheduled.map(dailyNetJson))
        payload["methods"] = .array(engine.methods.map(methodJson))
        payload["planned"] = .array(engine.planned.map(dailyNetJson))
        payload["diagnostics"] = diagnostics.map { .object($0) } ?? .null
        payload["history_months"] = .number(Double(options.historyMonths))
        payload["include_planned"] = .bool(options.includePlanned)
        tally.fields(&payload)

        if isDefaultRollingMcParams(options.mcPaths, options.mcPercentiles), !options.includeBacktest {
            DiagnosticLog.shared.attempt("rolling forecast cache write") {
                try writeRollingCache(
                    session, userId: options.userId, todayIso: todayIso, daysBack: options.daysBack,
                    daysForward: options.daysForward, hash: hash, stamp: stamp, mcPaths: options.mcPaths,
                    payload: payload)
            }
        }
        return (payload, "live", nil)
    }

    // MARK: - The category breakdown

    /// One per-(date, category) row of `getCashflowForecastDataByCategory`.
    private struct CategoryDayRow {
        var date: String
        var categoryId: Int?  // lint:allow raw-id a breakdown row's grouping key, not a stored entity id
        var general: String
        var detail: String
        var pathName: String
        var amount: Double
        var currency: String
        var net: Double
    }

    /// `buildCategoryBreakdown` over `getCashflowForecastDataByCategory`: per-category
    /// simple-average forecasts reconciled additively onto the aggregate reference, so the
    /// categories sum to `simple_avg` on every future date.
    static func categoryBreakdown(
        _ session: BackendSession, options: MonthOptions, all: [String], future: [String],
        todayDay: Int, referenceDaily: [ForecastPoint]
    ) throws -> [WireValue] {
        let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
        let excl = AggregationsArea.ExclusionClauses.build(
            excludedCategoryIds: options.excludedCategoryIds,
            excludedRecipientIds: options.excludedRecipientIds)
        let anchor: SQLValue = .text(all.first ?? session.today())

        let monthStart = all.first ?? session.today()
        let covered = options.includePlanned
            ? try PlannedHistory.transactions(
                session, from: Recurrence.addMonthsClamped(monthStart, -options.historyMonths), through: session.today())
            : []
        let coveredIds = "[" + covered.map { String($0.rawValue) }.sorted().joined(separator: ",") + "]"

        func categoryRows(_ rangeSql: String, _ args: [SQLValue]) throws -> [CategoryDayRow] {
            try session.rows(
                """
                SELECT
                  dec_sum(t.amount) AS amount,
                  t.currency,
                  t.date,
                  \(TransactionsArea.effectiveCategoryId) AS category_id,
                  COALESCE(cat.general, 'Uncategorized') AS general,
                  COALESCE(cat.detail, 'Uncategorized') AS detail,
                  COALESCE(cat.path_name, 'Uncategorized') AS path_name
                FROM transactions t
                  LEFT JOIN recipients r ON t.recipient_id = r.id
                  LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
                  LEFT JOIN categories cat
                    ON cat.id = \(TransactionsArea.effectiveCategoryId)
                WHERE t.is_active = true
                  \(includeTransfers ? "" : "AND t.is_transfer = false")
                  \(rangeSql)
                  \(excl.whereClause)
                GROUP BY t.date, t.currency,
                         \(TransactionsArea.effectiveCategoryId),
                         cat.general, cat.detail, cat.path_name
                """, args).map { row in
                CategoryDayRow(
                    date: String(try row.text("date").prefix(10)),
                    categoryId: (try? row.optionalInt64("category_id")).flatMap { Int($0) },
                    general: (try? row.optionalText("general")) ?? "Uncategorized",
                    detail: (try? row.optionalText("detail")) ?? "Uncategorized",
                    pathName: (try? row.optionalText("path_name")) ?? "Uncategorized",
                    amount: (try? PrecisionDecimal.from(try row.text("amount")).toNumber) ?? 0,
                    currency: AccountsArea.storedCurrencyCode(try row.optionalText("currency")),
                    net: 0)
            }
        }

        func convert(_ rows: [CategoryDayRow], with converter: AggregationsArea.RateConverter) -> [CategoryDayRow] {
            var out: [CategoryDayRow] = []
            for row in rows {
                guard let eur = converter.convert(row.amount, from: row.currency, on: row.date) else { continue }
                var next = row
                next.net = eur
                out.append(next)
            }
            return out
        }

        let storedHistory = try categoryRows(
            "AND t.date >= add_months(date_trunc('month', ?), -\(options.historyMonths))\n  AND t.date < date_trunc('month', ?)"
                + "\n  AND t.id NOT IN (SELECT value FROM json_each(?))",
            [anchor, anchor, .text(coveredIds)])
        let storedCurrent = try categoryRows(
            "AND t.date >= date_trunc('month', ?)\n  AND t.date <= month_end(?)", [anchor, anchor])
        let converter = try AggregationsArea.RateConverter(
            session, target: options.targetCurrency,
            currencies: Set([storedHistory, storedCurrent].joined().map(\.currency)).sorted())
        let historyRows = convert(storedHistory, with: converter)
        let currentRows = convert(storedCurrent, with: converter)
        let today = session.today()

        func aggregate(_ rows: [CategoryDayRow], cutoff: ((String) -> Bool)? = nil) -> [CategoryDayRow] {
            var map: [String: CategoryDayRow] = [:]
            var order: [String] = []
            for row in rows {
                guard cutoff?(row.date) ?? true else { continue }
                let key = "\(row.date)|\(row.categoryId.map(String.init) ?? "null")"
                if map[key] == nil { order.append(key) }
                // A new key starts from zero: `row` already carries its own net.
                var entry: CategoryDayRow
                if let existing = map[key] {
                    entry = existing
                } else {
                    entry = row
                    entry.net = 0
                }
                entry.net = (try? PrecisionDecimal(entry.net).plus(PrecisionDecimal(row.net)).toNumber) ?? entry.net
                map[key] = entry
            }
            return order.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }.compactMap { map[$0] }
        }

        let historyByCategory = aggregate(historyRows)
        let currentActualByCategory = aggregate(currentRows) { $0 <= today }
        let scheduledActualByCategory = aggregate(currentRows) { $0 > today }

        func catKey(_ row: CategoryDayRow) -> String {
            row.categoryId.map(String.init) ?? "uncategorized"
        }

        // `extractCategories`: first sighting, sorted by path name.
        struct CategoryKey {
            let key: String
            let categoryId: Int?  // lint:allow raw-id a breakdown row's grouping key, not a stored entity id
            let general: String
            let detail: String
            let pathName: String
        }
        var seen: [String: CategoryKey] = [:]
        var seenOrder: [String] = []
        for row in currentActualByCategory + scheduledActualByCategory + historyByCategory {
            let key = catKey(row)
            if seen[key] == nil {
                seenOrder.append(key)
                seen[key] = CategoryKey(
                    key: key, categoryId: row.categoryId, general: row.general, detail: row.detail,
                    pathName: row.pathName)
            }
        }
        let categories = seenOrder.compactMap { seen[$0] }
            .sorted { $0.pathName.utf16.lexicographicallyPrecedes($1.pathName.utf16) }

        var refByDate: [String: Double] = [:]
        for point in referenceDaily { refByDate[point.date] = point.value }

        // Each category's simple-average forecast over its own history.
        var forecasts: [(cat: CategoryKey, series: [ForecastPoint])] = []
        // Each list is read by category below, so it is grouped once (consolidated-95 #35).
        let historyOf = Dictionary(grouping: historyByCategory, by: catKey)
        let currentOf = Dictionary(grouping: currentActualByCategory, by: catKey)
        let scheduledOf = Dictionary(grouping: scheduledActualByCategory, by: catKey)
        for cat in categories {
            let trainHistory = (historyOf[cat.key] ?? []).map { DailyNet(date: $0.date, net: $0.net) }
            let raw = trainHistory.isEmpty ? nil : try? PointForecast.simpleAverage(history: trainHistory, dates: future)
            let series = (raw ?? future.map { ForecastPoint(date: $0, value: 0) })
                .map { ForecastPoint(date: $0.date, value: $0.value.isFinite ? $0.value : 0) }
            forecasts.append((cat, series))
        }

        // `reconcileCategoryForecasts`: spread `ref - sum` over the categories by magnitude.
        var sumByDate: [String: Double] = [:]
        var totalAbsByDate: [String: Double] = [:]
        let valuesByDate = forecasts.map { forecast in
            Dictionary(forecast.series.map { ($0.date, $0.value) }, uniquingKeysWith: { first, _ in first })
        }
        for date in future {
            var sum = 0.0
            var absSum = 0.0
            for values in valuesByDate {
                let value = values[date] ?? 0
                sum += value
                absSum += abs(value)
            }
            sumByDate[date] = sum
            totalAbsByDate[date] = absSum
        }
        let catCount = max(forecasts.count, 1)
        let reconciled = forecasts.map { forecast -> (CategoryKey, [ForecastPoint]) in
            let series = forecast.series.map { point -> ForecastPoint in
                let ref = refByDate[point.date] ?? 0
                let sum = sumByDate[point.date] ?? 0
                let totalAbs = totalAbsByDate[point.date] ?? 0
                let diff = ref - sum
                let adjustment = totalAbs > 0 ? diff * (abs(point.value) / totalAbs) : diff / Double(catCount)
                return ForecastPoint(date: point.date, value: point.value + adjustment)
            }
            return (forecast.cat, series)
        }

        return reconciled.map { cat, series -> WireValue in
            // `buildActualByDate` / `buildCumulative` for this category.
            var byDate: [String: Double] = [:]
            for row in currentOf[cat.key] ?? [] {
                byDate[row.date, default: 0] += row.net
            }
            var actual: [(date: String, net: Double?, cumulative: Double?)] = []
            var cum = 0.0
            for (index, date) in all.enumerated() {
                if index + 1 > todayDay {
                    actual.append((date, nil, nil))
                    continue
                }
                let net = byDate[date] ?? 0
                cum += net
                actual.append((date, net, cum))
            }
            var actualCumByDate: [String: Double] = [:]
            for entry in actual where entry.cumulative != nil { actualCumByDate[entry.date] = entry.cumulative }
            let lastActualCum = todayDay > 0 ? (actualCumByDate[all[todayDay - 1]] ?? 0) : 0
            var scheduledByDate: [String: Double] = [:]
            for row in scheduledOf[cat.key] ?? [] {
                scheduledByDate[row.date] = row.net
            }
            var forecastByDate: [String: Double] = [:]
            for point in series { forecastByDate[point.date] = point.value }
            var running = lastActualCum
            let cumulative = all.enumerated().map { (index, date) -> ForecastPoint in
                if index + 1 <= todayDay { return ForecastPoint(date: date, value: actualCumByDate[date] ?? 0) }
                running += (forecastByDate[date] ?? 0) + (scheduledByDate[date] ?? 0)
                return ForecastPoint(date: date, value: running)
            }

            return .object(WireObject([
                ("category_id", cat.categoryId.map { WireValue.number(Double($0)) } ?? .null),
                ("general", .string(cat.general)),
                ("detail", .string(cat.detail)),
                ("path_name", .string(cat.pathName)),
                ("actual", actualJson(actual)),
                ("forecast", ForecastJSON.points(series)),
                ("cumulative", ForecastJSON.points(cumulative)),
            ]))
        }
    }

    // MARK: - The accuracy history

    /// One `cashflow_forecast_accuracy` row of `getAllAccuracyHistory`.
    struct AccuracyHistoryRow {
        let methodId: String  // lint:allow raw-id the forecast method's id text, not a database id
        let asOfMonth: String
        let mae: Double
        let rmse: Double
        let mape: Double?
        let sampleDays: Int
    }

    /// `getAllAccuracyHistory`: the most recent `limitMonths` months of accuracy for every
    /// method, method id ascending then month ascending.
    static func allAccuracyHistory(_ session: BackendSession, userId: String, limitMonths: Int) throws -> [AccuracyHistoryRow] {  // lint:allow raw-id the forecast method's id text, not a database id
        try session.rows(
            """
            SELECT user_id, method_id, to_char(as_of_month, 'YYYY-MM') AS as_of_month, mae, rmse, mape, sample_days
              FROM cashflow_forecast_accuracy
             WHERE user_id = ?
               AND as_of_month >= add_months(date_trunc('month', today()), ?)
             ORDER BY method_id, as_of_month ASC
            """,
            [.text(userId), .integer(Int64(-limitMonths))]).map { row in
            AccuracyHistoryRow(
                methodId: try row.text("method_id"),
                asOfMonth: try row.text("as_of_month"),
                mae: (try? row.optionalDouble("mae")) ?? 0,
                rmse: (try? row.optionalDouble("rmse")) ?? 0,
                mape: try? row.optionalDouble("mape"),
                sampleDays: Int((try? row.optionalInt64("sample_days")) ?? 0))
        }
    }

    // MARK: - The caches

    /// `mcCacheRepo.get` with `isFresh`: the payload and its computed_at, or nil.
    static func cachedPayload(
        _ session: BackendSession, userId: String, month: String, hash: String, stamp: String  // lint:allow raw-id the anonymous user id column, not an entity id
    ) throws -> (payload: WireObject, computedAt: String)? {
        guard let row = try session.row(
            """
            SELECT payload, computed_at FROM cashflow_forecast_mc
             WHERE user_id = ? AND month = ts_date(?) AND filter_hash = ? LIMIT 1
            """,
            [.text(userId), .text("\(month)-01"), .text(hash)])
        else { return nil }
        let instant = try row.instant("computed_at")
        guard nowMs(session) - Double(epochMilliseconds(instant.date)) < cacheTtlMs else { return nil }
        guard let payload = payload(ofStored: try row.text("payload"), stamp: stamp) else { return nil }
        return (payload, try cachedComputedAt(row))
    }

    /// The cache row's own `computed_at` as `toISOString()` writes it: a cached answer
    /// reports when it was computed, not the request time (Astra audit-102 #45).
    static func cachedComputedAt(_ row: SQLRow) throws -> String {
        let canonical = try row.text("computed_at")
        return SQLRow.isoMilliseconds(fromCanonical: canonical) ?? canonical
    }

    /// `mcCacheRepo.upsert`.
    static func writeCache(
        _ session: BackendSession, userId: String, month: String, hash: String,  // lint:allow raw-id the anonymous user id column, not an entity id
        stamp: String, mcPaths: Int, payload: WireObject
    ) throws {
        _ = try session.write(
            """
            INSERT INTO cashflow_forecast_mc (user_id, month, filter_hash, mc_paths, payload, computed_at)
            VALUES (?, ts_date(?), ?, ?, vision_jsonb(?), now())
            ON CONFLICT (user_id, month, filter_hash) DO UPDATE SET
              mc_paths = excluded.mc_paths, payload = excluded.payload, computed_at = now()
            """,
            [.text(userId), .text("\(month)-01"), .text(hash), .integer(Int64(mcPaths)),
             .text(stored(payload, stamp: stamp))])
    }

    /// `mcRollingCacheRepo.get` with `isFresh`.
    static func cachedRollingPayload(
        _ session: BackendSession, userId: String, todayIso: String, daysBack: Int, daysForward: Int,  // lint:allow raw-id the anonymous user id column, not an entity id
        hash: String, stamp: String
    ) throws -> (payload: WireObject, computedAt: String)? {
        guard let row = try session.row(
            """
            SELECT payload, computed_at FROM cashflow_forecast_mc_rolling
             WHERE user_id = ? AND today_iso = ts_date(?) AND days_back = ?
               AND days_forward = ? AND filter_hash = ? LIMIT 1
            """,
            [.text(userId), .text(todayIso), .integer(Int64(daysBack)), .integer(Int64(daysForward)), .text(hash)])
        else { return nil }
        let instant = try row.instant("computed_at")
        guard nowMs(session) - Double(epochMilliseconds(instant.date)) < cacheTtlMs else { return nil }
        guard let payload = payload(ofStored: try row.text("payload"), stamp: stamp) else { return nil }
        return (payload, try cachedComputedAt(row))
    }

    /// `mcRollingCacheRepo.upsert`.
    static func writeRollingCache(
        _ session: BackendSession, userId: String, todayIso: String, daysBack: Int,  // lint:allow raw-id the anonymous user id column, not an entity id
        daysForward: Int, hash: String, stamp: String, mcPaths: Int, payload: WireObject
    ) throws {
        _ = try session.write(
            """
            INSERT INTO cashflow_forecast_mc_rolling (user_id, today_iso, days_back, days_forward, filter_hash, mc_paths, payload, computed_at)
            VALUES (?, ts_date(?), ?, ?, ?, ?, vision_jsonb(?), now())
            ON CONFLICT (user_id, today_iso, days_back, days_forward, filter_hash) DO UPDATE SET
              mc_paths = excluded.mc_paths, payload = excluded.payload, computed_at = now()
            """,
            [.text(userId), .text(todayIso), .integer(Int64(daysBack)), .integer(Int64(daysForward)),
             .text(hash), .integer(Int64(mcPaths)), .text(stored(payload, stamp: stamp))])
    }

    /// `getLatestAccuracyByMethod` for an arbitrary user.
    static func latestAccuracy(_ session: BackendSession, userId: String) throws -> [ForecastEnsemble.Accuracy] {  // lint:allow raw-id the forecast method's id text, not a database id
        let rows = try session.rows(
            """
            SELECT user_id, method_id, to_char(as_of_month, 'YYYY-MM') AS as_of_month, mae, rmse, mape, sample_days
              FROM (SELECT *, row_number() OVER (PARTITION BY method_id ORDER BY as_of_month DESC) AS rn
                      FROM cashflow_forecast_accuracy WHERE user_id = ?)
             WHERE rn = 1
             ORDER BY method_id ASC
            """, [.text(userId)])
        return try rows.map { row in
            ForecastEnsemble.Accuracy(
                method: try row.text("method_id"),
                rmse: try row.optionalDouble("rmse"),
                sampleDays: (try? row.optionalInt64("sample_days")).map { Double($0) })
        }
    }

    /// `recordAccuracy`'s upsert for an arbitrary user.
    static func recordAccuracy(
        _ session: BackendSession, userId: String, methodId: String, asOfMonth: String,  // lint:allow raw-id the forecast method's id text, not a database id
        result: ForecastBacktest.MethodResult
    ) throws {
        let mape: SQLValue = result.mape.map { SQLValue.real($0) } ?? .null
        _ = try session.write(
            """
            INSERT INTO cashflow_forecast_accuracy (user_id, method_id, as_of_month, mae, rmse, mape, sample_days, recorded_at)
            VALUES (?, ?, ts_date(?), ?, ?, ?, ?, now())
            ON CONFLICT (user_id, method_id, as_of_month) DO UPDATE SET
              mae = excluded.mae, rmse = excluded.rmse, mape = excluded.mape,
              sample_days = excluded.sample_days, recorded_at = now()
            """,
            [.text(userId), .text(methodId), .text("\(asOfMonth)-01"),
             .real(result.mae), .real(result.rmse), mape,
             .integer(Int64(result.perMonth.reduce(0) { $0 + $1.sampleDays }))])
    }
}

// MARK: - The nightly MC refresh of `jobs/refreshCashflowForecastMc.ts`

extension CashflowForecast {
    /// `getActiveUserIds({ strict: true })` of `cashflowForecastMcRepository.ts`: the distinct
    /// users that ever triggered a forecast, `anonymous` always included; the strict read's
    /// failure is the job's failure.
    static func activeUserIds(_ session: BackendSession) throws -> [String] {
        let ids = try session
            .rows("SELECT DISTINCT user_id FROM cashflow_forecast_accuracy", [])
            .map { try $0.text("user_id") }
        return ids.contains("anonymous") ? ids : ids + ["anonymous"]
    }

    /// `refreshCashflowForecastMc`: the nightly job that materialises the MC + point-estimate
    /// cache of every known user with the default knobs (1000 paths, the 10/50/90 percentiles,
    /// the backtest, `_forceCache`), so daytime requests hit the cache instead of re-running
    /// the simulation. Bun's three-way concurrency is a throughput cap, not a result: the
    /// users run in the statement's order here, the counts are the same. The compute itself
    /// is pinned by the forecast corpus and its route tests; the warmup's call of the job by
    /// the `warmup-run` corpus.
    static func refreshNightlyMc(
        _ database: BackendDatabase
    ) async throws -> (success: Int, failed: Int) {
        let userIds = try await database.run { session in try activeUserIds(session) }
        var success = 0
        var failed = 0
        for userId in userIds {
            let options = MonthOptions(userId: userId, forceCache: true)
            do {
                try await ForecastSimulations.run({ try await database.run($0) }) { session, simulations in
                    _ = try computeMonth(session, options: options, simulations: simulations)
                }
                success += 1
            } catch {
                failed += 1
            }
        }
        return (success, failed)
    }
}
