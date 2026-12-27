import Foundation
import VisionNativeCore

/// `services/calculations/forecast/index.ts`'s month forecast, pared to the call the
/// insights digest makes: `computeCashflowForecast({ includeBreakdown: false })`, every
/// other option at its default (EUR, no exclusions, 36 months, 1000 MC paths at
/// p10/p50/p90, backtest on, `userId` "anonymous").
///
/// The in-process payload memo does not port: under these defaults the database cache
/// answers before the memo is consulted, so the memo is unreachable in this call graph.
/// The MC cache (`cashflow_forecast_mc`) does port — it is load-bearing, because the
/// accuracy rows the first call writes change the ensemble weights of a recomputation,
/// and the cached payload pins the digest's answers across calls.
enum CashflowForecast {
    static let historyMonths = 36
    static let mcPaths = 1000
    static let mcPercentiles: [Double] = [10, 50, 90]
    static let cacheTtlMs: Double = 6 * 60 * 60 * 1000
    static let userId = "anonymous"

    /// The point methods (`methods/simpleAverage.ts` …), in registry order.
    static let pointMethods: [(id: String, label: String, forecast: @Sendable ([DailyNet], [String]) throws -> [ForecastPoint])] = [
        ("simple_avg", "Simple average", { try PointForecast.simpleAverage(history: $0, dates: $1) }),
        ("weighted_avg", "Weighted average", { try PointForecast.weightedAverage(history: $0, dates: $1) }),
        ("ewma", "EWMA", { try PointForecast.ewma(history: $0, dates: $1) }),
        ("holt_winters", "Holt-Winters", { try PointForecast.holtWinters(history: $0, dates: $1) }),
        ("prophet_lite", "Prophet-lite", { try PointForecast.prophetLite(history: $0, dates: $1) }),
    ]

    // MARK: - Dates

    /// `currentMonthDates`: the app-timezone month of `today`, split into all its days and
    /// the days after today.
    static func currentMonthDates(_ today: String) -> (
        all: [String], future: [String], todayDay: Int, daysInMonth: Int, yyyymm: String
    ) {
        let year = Int(today.prefix(4)) ?? 1970
        let month = Int(today.dropFirst(5).prefix(2)) ?? 1
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let monthDays = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        let daysInMonth = monthDays[month - 1]
        let todayDay = Int(today.dropFirst(8).prefix(2)) ?? 1
        var all: [String] = []
        var future: [String] = []
        for day in 1...daysInMonth {
            let iso = FixedText.day(year, month, day)
            all.append(iso)
            if day > todayDay { future.append(iso) }
        }
        return (all, future, todayDay, daysInMonth, FixedText.month(year, month))
    }

    /// `now()` in milliseconds through the database's wall clock (the frozen clock of a
    /// corpus replay).
    static func nowMs(_ session: BackendSession) -> Double {
        Double(session.currentInstant().ms)
    }

    // MARK: - The inputs

    /// What `getCashflowForecastData` returns for the digest's defaults.
    struct ForecastInputs {
        var history: [DailyNet] = []
        var currentActual: [DailyNet] = []
        var scheduledActual: [DailyNet] = []
        var plannedCurrent: [DailyNet] = []
        var unconvertedCount = 0
        var unconvertedCurrencies: Set<String> = []

        /// The four series as a memo key.
        var key: String {
            [history, currentActual, scheduledActual, plannedCurrent].map { series in
                series.map { "\($0.date):\($0.net)" }.joined(separator: ",")
            }.joined(separator: "|")
        }

        /// The series and the amounts left out, as a short stamp: a stored forecast answers only
        /// while they are what it was computed from.
        var stamp: String {
            let text = "\(key)|\(unconvertedCount)|" + unconvertedCurrencies.sorted().joined(separator: ",")
            return SHA256Digest.hex(Array(text.utf8))
        }
    }

    /// One grouped (date, currency) row of the four `getCashflowForecastData` queries.
    private struct GroupedRow {
        let amount: Double
        let count: Int
        let currency: String
        let date: String
        var amountEur: Double?
    }

    /// The four grouped queries of `getCashflowForecastData`, converted per row through
    /// the historical-rate fallback (`batchConvertGroupsWithHistoricalRateFallback`) and
    /// folded per day (`aggregateByDate`).
    static func loadInputs(
        _ session: BackendSession, today: String, includeTransfers: Bool
    ) throws -> ForecastInputs {
        let (all, _, _, _, _) = currentMonthDates(today)
        let monthAnchor = all.first ?? today

        let historySql = """
            SELECT dec_sum(t.amount) AS amount, count(*) AS "cnt::bigint", t.currency, t.date
            FROM transactions t
            WHERE t.is_active = true
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              AND t.date >= add_months(date_trunc('month', ?), -\(historyMonths))
              AND t.date < date_trunc('month', ?)
            GROUP BY t.date, t.currency
            """
        let currentSql = """
            SELECT dec_sum(t.amount) AS amount, count(*) AS "cnt::bigint", t.currency, t.date
            FROM transactions t
            WHERE t.is_active = true
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              AND t.date >= date_trunc('month', ?)
              AND t.date <= month_end(?)
            GROUP BY t.date, t.currency
            """
        // No transfer predicate on the planned overlays: `planned_transactions` has no
        // `is_transfer` column (ADR-083).
        let plannedHistorySql = """
            SELECT dec_sum(pt.amount) AS amount, count(*) AS "cnt::bigint", pt.currency, pt.planned_date AS date
            FROM planned_transactions pt
            WHERE pt.is_active = true
              AND pt.is_executed = false
              AND pt.planned_date >= add_months(date_trunc('month', ?), -\(historyMonths))
              AND pt.planned_date < date_trunc('month', ?)
            GROUP BY pt.planned_date, pt.currency
            """

        func grouped(_ sql: String, _ args: [SQLValue]) throws -> [GroupedRow] {
            try session.rows(sql, args).map { row in
                GroupedRow(
                    amount: (try? PrecisionDecimal.from(try row.text("amount")).toNumber) ?? 0,
                    count: Int(try row.optionalInt64("cnt::bigint") ?? 1),
                    currency: AccountsArea.storedCurrencyCode(try row.optionalText("currency")),
                    date: String(try row.text("date").prefix(10)))
            }
        }

        let anchor: [SQLValue] = [.text(monthAnchor), .text(monthAnchor)]
        let rawHistory = try grouped(historySql, anchor)
        let rawCurrent = try grouped(currentSql, anchor)
        let rawPlannedCurrent = try PlannedArea.dueTotals(session, from: monthAnchor, to: all.last ?? today).map {
            GroupedRow(amount: $0.amount.toNumber, count: $0.count, currency: $0.currency, date: $0.date)
        }
        let rawPlannedHistory = try grouped(plannedHistorySql, anchor)

        let currencies = (rawHistory + rawCurrent + rawPlannedCurrent + rawPlannedHistory).map(\.currency)
        let converter = try AggregationsArea.RateConverter(session, target: "EUR", currencies: currencies)

        func convert(_ rows: [GroupedRow]) throws -> (rows: [GroupedRow], unconverted: [(String, Int)]) {
            var converted: [GroupedRow] = []
            var unconverted: [(String, Int)] = []
            for row in rows {
                var next = row
                next.amountEur = converter.convert(row.amount, from: row.currency, on: row.date)
                if next.amountEur == nil { unconverted.append((row.currency, row.count)) }
                converted.append(next)
            }
            return (converted, unconverted)
        }

        let (histConv, histUnconverted) = try convert(rawHistory)
        let (currentConv, currentUnconverted) = try convert(rawCurrent)
        let (plannedCurConv, plannedCurUnconverted) = try convert(rawPlannedCurrent)
        let (_, plannedHistUnconverted) = try convert(rawPlannedHistory)

        var unconvertedCurrencies: Set<String> = []
        var unconvertedCount = 0
        // The plans of the history window count too, as in the month route: both answer from the
        // same stored forecast.
        let unconvertedRows: [(String, Int)] =
            histUnconverted + currentUnconverted + plannedCurUnconverted + plannedHistUnconverted
        for (currency, count) in unconvertedRows {
            unconvertedCurrencies.insert(currency)
            unconvertedCount += count
        }

        // `aggregateByDate`: per-day Decimal sums of the converted amounts, date ascending.
        func aggregate(_ rows: [GroupedRow], cutoff: ((String) -> Bool)? = nil) -> [DailyNet] {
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

        var inputs = ForecastInputs()
        inputs.history = aggregate(histConv)
        inputs.currentActual = aggregate(currentConv) { $0 <= today }
        inputs.scheduledActual = aggregate(currentConv) { $0 > today }
        inputs.plannedCurrent = aggregate(plannedCurConv)
        inputs.unconvertedCount = unconvertedCount
        inputs.unconvertedCurrencies = unconvertedCurrencies
        return inputs
    }

    // MARK: - The engine

    /// One method's output as `runForecastEngine` assembles it, with its cumulative
    /// series and the overlaid cumulative bands folded in.
    struct MethodResult {
        let id: String
        let label: String
        let daily: [ForecastPoint]
        let cumulative: [ForecastPoint]
        var bands: [(key: String, points: [ForecastPoint])]?
        var cumulativeBands: [(key: String, points: [ForecastPoint])]?
        let error: String?
    }

    /// What `runForecastEngine` returns.
    struct EngineOutput: Sendable {
        var actualDaily: [(date: String, net: Double?, cumulative: Double?)] = []
        var methods: [MethodResult] = []
        var planned: [DailyNet] = []
        var scheduled: [DailyNet] = []
        var ensembleWeights: [(id: String, weight: Double)] = []
    }

    /// `runForecastEngine` for the digest's fixed options (`includePlanned` false,
    /// default MC paths and percentiles).
    static func runEngine(
        history: [DailyNet], currentActual: [DailyNet], scheduledActual: [DailyNet],
        plannedCurrent: [DailyNet], all: [String], future: [String], todayIndex: Int,
        seed: Double, accuracy: [ForecastEnsemble.Accuracy]
    ) throws -> EngineOutput {
        let todayIso = todayIndex > 0 ? all[todayIndex - 1] : ""
        let trainHistory = try ForecastCalendar.densify(
            history + currentActual.filter { $0.date <= todayIso }, through: todayIso.isEmpty ? nil : todayIso)

        // `actualCumulativeDaily`: actuals through `todayIndex`, null after, cumulative on
        // JavaScript doubles.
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

        // `plannedDailyMap` / the scheduled overlay.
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

        // `ensemble.computeWeights` over the point methods, then its weighted forecast.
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
        for method in mcMethodForecasts(seed) {
            do {
                let summary = try method.forecast(trainHistory, future)
                outputs.append((method.id, method.label, summary.series, summary.bands, summary.cumulativeBands, nil))
                pathMedians[method.id] = summary.cumulativeSeries
            } catch {
                outputs.append((method.id, method.label, future.map { ForecastPoint(date: $0, value: 0) },
                    nil, nil, "forecast_failed"))
            }
        }

        // Fold the actuals-to-date into every method's cumulative series.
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
                running += (byDay[date] ?? 0) + (scheduledMap[date] ?? 0)
                out.append(ForecastPoint(date: date, value: running))
            }
            return out
        }

        /// `cumulativeBandsWithOverlays`: the actual anchor plus the deterministic
        /// scheduled overlay on each cumulative path quantile.
        func overlayBands(_ bands: [(key: String, points: [ForecastPoint])]) -> [(key: String, points: [ForecastPoint])] {
            bands.map { band in
                var overlay = 0.0
                return (band.key, band.points.map { point in
                    overlay += scheduledMap[point.date] ?? 0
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

    /// The two Monte Carlo methods with the digest's seed bound (`McMethodModule`).
    private static func mcMethodForecasts(
        _ seed: Double, percentiles: [Double] = mcPercentiles
    ) -> [(id: String, label: String, forecast: @Sendable ([DailyNet], [String]) throws -> SimulationSummary)] {
        let seasonality = SharedSeasonality()
        return [
            ("monte_carlo_parametric", "Monte Carlo (parametric)", { history, dates in
                try MonteCarloForecast.parametric(
                    history: history, dates: dates, paths: mcPaths, percentiles: percentiles, seed: .number(seed),
                    seasonality: seasonality)
            }),
            ("monte_carlo_block_bootstrap", "Monte Carlo (block bootstrap)", { history, dates in
                try MonteCarloForecast.blockBootstrap(
                    history: history, dates: dates, paths: mcPaths, percentiles: percentiles, seed: .number(seed),
                    seasonality: seasonality)
            }),
        ]
    }

    /// The `backtestMethods` array: every method with the seed bound, its Monte Carlo
    /// forecast reduced to the series.
    static func allMethods(seed: Double) -> [ForecastBacktest.Method] {
        pointMethods.map { method in
            ForecastBacktest.Method(id: method.id, label: method.label) { history, dates in
                try method.forecast(history, dates)
            }
        } + mcMethodForecasts(seed, percentiles: []).map { method in
            ForecastBacktest.Method(id: method.id, label: method.label) { history, dates in
                try method.forecast(history, dates).series
            }
        }
    }

    // MARK: - The month forecast

    /// `computeCashflowForecast({ includeBreakdown: false })`: the `data` payload of its
    /// envelope, as the JavaScript object the TypeScript builds.
    static func compute(_ session: BackendSession, includeTransfers: Bool) throws -> WireObject {
        let today = session.today()
        let (all, future, todayDay, daysInMonth, yyyymm) = currentMonthDates(today)

        // `filterHash` over the digest's fixed inputs: no exclusions, EUR, planned excluded,
        // 36 months, the transfer setting, and today as the effective date.
        let hash = "cumulative-bands-v2|EUR|||0|h\(historyMonths)|d\(all[todayDay - 1])|t\(includeTransfers ? 1 : 0)"
        // `buildSeed`: the FNV-1a hash of `yyyymm|filterHash`.
        let seed = Double(ForecastRandom.hash("\(yyyymm)|\(hash)"))

        // The cache probe: default MC params, so a fresh entry of the same inputs whose payload
        // carries the backtest diagnostics answers before anything is simulated.
        let inputs = try loadInputs(session, today: today, includeTransfers: includeTransfers)
        if let cached = try cachedPayload(session, month: yyyymm, hash: hash, stamp: inputs.stamp) {
            return cached
        }

        // When no current-month data is imported, forecast the full month.
        let effectiveTodayDay = inputs.currentActual.isEmpty ? 0 : todayDay
        let effectiveFuture = effectiveTodayDay == 0 ? all : future

        let accuracy = try latestAccuracy(session)
        let engine = try runEngine(
            history: inputs.history, currentActual: inputs.currentActual,
            scheduledActual: inputs.scheduledActual, plannedCurrent: inputs.plannedCurrent,
            all: all, future: effectiveFuture, todayIndex: effectiveTodayDay,
            seed: seed, accuracy: accuracy)

        // The walk-forward backtest over the same window, with its per-method accuracy
        // upserts — the digest's default `includeBacktest: true`.
        let trainHistory = try ForecastCalendar.densify(
            inputs.history + inputs.currentActual.filter { $0.date <= today }, through: today)
        let backtest = try ForecastBacktest.walkForward(
            history: trainHistory, methods: allMethods(seed: seed), asOfMonth: yyyymm)
        try session.transaction {
            for result in backtest {
                try recordAccuracy(session, methodId: result.id, asOfMonth: yyyymm, result: result)
            }
        }

        var payload = WireObject()
        payload["month"] = .string(yyyymm)
        payload["currency"] = .string("EUR")
        payload["days_in_month"] = .number(Double(daysInMonth))
        payload["current_day"] = .number(Double(todayDay))
        payload["actual"] = .array(engine.actualDaily.map { entry in
            .object(WireObject([
                ("date", .string(entry.date)),
                ("net", entry.net.map { ForecastJSON.number($0) } ?? .null),
                ("cumulative", entry.cumulative.map { ForecastJSON.number($0) } ?? .null),
            ]))
        })
        payload["scheduled_actual"] = .array(engine.scheduled.map(dailyNetJson))
        payload["planned"] = .array(engine.planned.map(dailyNetJson))
        payload["methods"] = .array(engine.methods.map(methodJson))
        var diagnostics = WireObject()
        diagnostics["history_months"] = .number(Double(historyMonths))
        diagnostics["ensemble_weights"] = weightsJson(engine.ensembleWeights)
        diagnostics["backtest"] = .array(backtest.map(backtestJson))
        payload["diagnostics"] = .object(diagnostics)
        payload["history_months"] = .number(Double(historyMonths))
        payload["include_planned"] = .bool(false)
        payload["unconverted_count"] = .number(Double(inputs.unconvertedCount))
        payload["unconverted_currencies"] =
            .array(inputs.unconvertedCurrencies.sorted().map(WireValue.string))

        try writeCache(session, month: yyyymm, hash: hash, stamp: inputs.stamp, payload: payload)
        return payload
    }

    // MARK: - JSON

    static func dailyNetJson(_ row: DailyNet) -> WireValue {
        .object(WireObject([("date", .string(row.date)), ("net", ForecastJSON.number(row.net))]))
    }

    static func weightsJson(_ weights: [(id: String, weight: Double)]) -> WireValue {
        var out = WireObject()
        for (id, weight) in weights { out[id] = ForecastJSON.number(weight) }
        return .object(out)
    }

    static func bandsJson(_ bands: [(key: String, points: [ForecastPoint])]?) -> WireValue {
        guard let bands else { return .null }
        var out = WireObject()
        for band in bands { out[band.key] = ForecastJSON.points(band.points) }
        return .object(out)
    }

    static func methodJson(_ method: MethodResult) -> WireValue {
        .object(WireObject([
            ("id", .string(method.id)),
            ("label", .string(method.label)),
            ("daily", ForecastJSON.points(method.daily)),
            ("cumulative", ForecastJSON.points(method.cumulative)),
            ("bands", bandsJson(method.bands)),
            ("cumulative_bands", bandsJson(method.cumulativeBands)),
            ("error", method.error.map(WireValue.string) ?? .null),
        ]))
    }

    static func backtestJson(_ result: ForecastBacktest.MethodResult) -> WireValue {
        .object(WireObject([
            ("method_id", .string(result.id)),
            ("label", .string(result.label)),
            ("mae", ForecastJSON.number(result.mae)),
            ("rmse", ForecastJSON.number(result.rmse)),
            ("mape", result.mape.map { ForecastJSON.number($0) } ?? .null),
            ("months", .number(Double(result.months))),
            ("per_month", .array(result.perMonth.map { month in
                .object(WireObject([
                    ("month", .string(month.month)),
                    ("mae", ForecastJSON.number(month.mae)),
                    ("rmse", ForecastJSON.number(month.rmse)),
                    ("mape", month.mape.map { ForecastJSON.number($0) } ?? .null),
                    ("sample_days", .number(Double(month.sampleDays))),
                ]))
            })),
        ]))
    }

    // MARK: - The MC cache

    /// Where a stored payload keeps the stamp of its inputs. One row holds one filter's latest
    /// forecast, so the stamp lives in the row and not in its key.
    private static let stampField = "inputs_stamp"

    /// A payload as it is stored: with the stamp of what it was computed from.
    static func stored(_ payload: WireObject, stamp: String) -> String {
        var stamped = payload
        stamped[stampField] = .string(stamp)
        return WireValue.object(stamped).jsonText
    }

    /// The payload of a stored forecast, or nil when it was computed from other inputs: a new
    /// planned payment, exchange rate or transaction makes it a miss.
    static func payload(ofStored text: String, stamp: String) -> WireObject? {
        guard case .object(var payload)? = WireValue.parse(Data(text.utf8)),
            payload[stampField] == .string(stamp)
        else { return nil }
        payload[stampField] = nil
        return payload
    }

    /// The `mcCacheRepo.get` probe with `isFresh` and the diagnostics check.
    static func cachedPayload(
        _ session: BackendSession, month: String, hash: String, stamp: String
    ) throws -> WireObject? {
        guard let row = try session.row(
            """
            SELECT payload, computed_at FROM cashflow_forecast_mc
             WHERE user_id = ? AND month = ts_date(?) AND filter_hash = ? LIMIT 1
            """,
            [.text(userId), .text("\(month)-01"), .text(hash)])
        else { return nil }
        let instant = try row.instant("computed_at")
        guard nowMs(session) - Double(epochMilliseconds(instant.date)) < cacheTtlMs else { return nil }
        guard let payload = payload(ofStored: try row.text("payload"), stamp: stamp),
            payload["diagnostics"]?["ensemble_weights"] != nil
        else { return nil }
        return payload
    }

    /// The `mcCacheRepo.upsert` of the default-parameter payload.
    static func writeCache(
        _ session: BackendSession, month: String, hash: String, stamp: String, payload: WireObject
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

    // MARK: - Accuracy

    /// `getLatestAccuracyByMethod`: the newest `as_of_month` row per method, in the
    /// repository's window-query order (method id ascending, month descending).
    static func latestAccuracy(_ session: BackendSession) throws -> [ForecastEnsemble.Accuracy] {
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

    /// `recordAccuracy`'s upsert, idempotent per (user, method, month).
    static func recordAccuracy(
        _ session: BackendSession, methodId: String, asOfMonth: String,  // lint:allow raw-id the forecast method's id text, not a database id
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
