import Foundation
import VisionNativeCore

/// The parts every cash flow forecast shares (`services/calculations/forecast/index.ts`): the
/// default options, the methods, the inputs and their stamp, and the JSON of a result. The month
/// and rolling forecasts are in `CashflowForecastRoutes.swift`; the insights digest reads the
/// month forecast at its defaults.
enum CashflowForecast {
    static let historyMonths = 36
    static let mcPaths = 1000
    static let mcPercentiles: [Double] = [10, 50, 90]
    static let cacheTtlMs: Double = 6 * 60 * 60 * 1000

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

    /// What `getCashflowForecastData` returns.
    struct ForecastInputs {
        var history: [DailyNet] = []
        var currentActual: [DailyNet] = []
        var scheduledActual: [DailyNet] = []
        var plannedCurrent: [DailyNet] = []
        /// The payments of the past that a plan in the overlay stands for (`PlannedHistory`).
        var coveredByPlans: [DailyNet] = []
        var unconvertedCount = 0
        var unconvertedCurrencies: Set<String> = []

        /// The four series as a memo key.
        var key: String {
            ([history, currentActual, scheduledActual, plannedCurrent]
                + (coveredByPlans.isEmpty ? [] : [coveredByPlans])).map { series in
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

    /// The two Monte Carlo methods with the paths, percentiles and seed bound (`McMethodModule`).
    static func mcMethodForecasts(
        _ seed: Double, paths: Int = mcPaths, percentiles: [Double]
    ) -> [(id: String, label: String, forecast: @Sendable ([DailyNet], [String]) throws -> SimulationSummary)] {
        let seasonality = SharedSeasonality()
        return [
            ("monte_carlo_parametric", "Monte Carlo (parametric)", { history, dates in
                try MonteCarloForecast.parametric(
                    history: history, dates: dates, paths: paths, percentiles: percentiles, seed: .number(seed),
                    seasonality: seasonality)
            }),
            ("monte_carlo_block_bootstrap", "Monte Carlo (block bootstrap)", { history, dates in
                try MonteCarloForecast.blockBootstrap(
                    history: history, dates: dates, paths: paths, percentiles: percentiles, seed: .number(seed),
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
}
