import Foundation
import VisionNativeCore

/// The three P20 forecast routes of `routes/aggregations.ts`: the methods forecast
/// (`/cashflow-forecast-methods`, backtest on by default — its diagnostics are core to
/// comparing methods), the rolling window (`/cashflow-forecast-rolling`, backtest off by
/// default, `days_back + days_forward` capped at 730) and the accuracy history
/// (`/cashflow-forecast-accuracy`, the user from `x-actor`). Each nests the forecast's own
/// `{ data, meta }` envelope inside the unified one, with `meta.computedAt` and the
/// `meta.source` the service answered (`live` or `cache`; the accuracy route reads the
/// database and answers `db`).
enum ForecastRoutesArea {
    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, caches: BackendResponseCaches? = nil
    ) {
        backend.serve(OpenAPIOperations.GetCashflowForecastMethods.self) { request in
            try await database.run { session in
                try ForecastRoutesArea.methods(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetCashflowForecastRolling.self) { request in
            try await database.run { session in
                try ForecastRoutesArea.rolling(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetCashflowForecastAccuracy.self) { request in
            try await database.run { session in try ForecastRoutesArea.accuracy(session, request: request) }
        }
    }

    /// `forecastMethodsQuery`.
    static func methods(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> HandlerResult {
        var issues: [String] = []
        let options = try monthOptions(request, issues: &issues, includeBacktestDefault: true)
        var month = options
        month.includeBreakdown = AggregationsArea.boolean(request, "include_breakdown", default: false)
        try AggregationsArea.queryIssues(issues)
        return try methods(session, options: month, caches: caches)
    }

    /// The methods forecast over typed options (ADR-276): the native service passes the
    /// values directly; the parity envelope keeps the query parse above.
    static func methods(
        _ session: BackendSession, options: CashflowForecast.MonthOptions, caches: BackendResponseCaches? = nil
    ) throws -> HandlerResult {
        let (payload, source, computedAt) = try CashflowForecast.computeMonth(session, options: options, caches: caches)
        return try AggregationsArea.envelope(session, data: .object(payload), source: source, computedAt: computedAt)
    }

    /// `forecastRollingQuery`.
    static func rolling(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> HandlerResult {
        var issues: [String] = []
        let options = try monthOptions(request, issues: &issues, includeBacktestDefault: false)
        let daysBack = AggregationsArea.clampedInt(request, "days_back", max: 365, fallback: 90)
        let daysForward = AggregationsArea.clampedInt(request, "days_forward", max: 365, fallback: 90)
        if daysBack + daysForward > 730 {
            issues.append("days_back + days_forward must be <= 730")
        }
        try AggregationsArea.queryIssues(issues)
        let rollingOptions = CashflowForecast.RollingOptions(
            excludedCategoryIds: options.excludedCategoryIds,
            excludedRecipientIds: options.excludedRecipientIds,
            targetCurrency: options.targetCurrency,
            includePlanned: options.includePlanned,
            historyMonths: options.historyMonths,
            daysBack: daysBack,
            daysForward: daysForward,
            mcPaths: options.mcPaths,
            mcPercentiles: options.mcPercentiles,
            includeBacktest: options.includeBacktest,
            userId: options.userId)
        return try rolling(session, options: rollingOptions, caches: caches)
    }

    /// The rolling forecast over typed options (ADR-276): the native service passes the
    /// values directly; the parity envelope keeps the query parse above.
    static func rolling(
        _ session: BackendSession, options: CashflowForecast.RollingOptions, caches: BackendResponseCaches? = nil
    ) throws -> HandlerResult {
        let (payload, source, computedAt) = try CashflowForecast.computeRolling(
            session, options: options, caches: caches)
        return try AggregationsArea.envelope(session, data: .object(payload), source: source, computedAt: computedAt)
    }

    /// `req.get("x-actor")` — a case-insensitive header read — else "anonymous".
    private static func actor(_ request: InProcessRequest) -> String {
        for (name, value) in request.headers where name.lowercased() == "x-actor" { return value }  // lint:allow string-literal-compare the case-insensitive header name
        return "anonymous"
    }

    /// The query fields the two forecast endpoints share (`monteCarloFields` and the
    /// currency/exclusion pair), with the endpoint's own `include_backtest` default.
    private static func monthOptions(
        _ request: InProcessRequest, issues: inout [String], includeBacktestDefault: Bool
    ) throws -> CashflowForecast.MonthOptions {
        CashflowForecast.MonthOptions(
            excludedCategoryIds: AggregationsArea.idList(request, "excluded_category_ids", &issues),
            excludedRecipientIds: AggregationsArea.idList(request, "excluded_recipient_ids", &issues),
            targetCurrency: AggregationsArea.targetCurrency(request),
            includePlanned: AggregationsArea.boolean(request, "include_planned", default: false),
            historyMonths: AggregationsArea.clampedInt(request, "history_months", max: 120, fallback: 36),
            mcPaths: AggregationsArea.clampedInt(request, "mc_paths", max: 5000, fallback: 1000),
            mcPercentiles: AggregationsArea.percentiles(request, "mc_percentiles"),
            includeBacktest: AggregationsArea.boolean(request, "include_backtest", default: includeBacktestDefault),
            userId: actor(request))
    }

    /// `forecastAccuracyQuery` and the route's grouping: every method's latest row plus its
    /// full history, newest month first.
    static func accuracy(_ session: BackendSession, request: InProcessRequest) throws -> HandlerResult {
        try accuracy(
            session,
            limitMonths: AggregationsArea.clampedInt(request, "limit_months", max: 48, fallback: 24),
            userId: actor(request))
    }

    /// The accuracy history over typed options (ADR-276): the native service passes the
    /// values directly; the parity envelope keeps the query parse above.
    static func accuracy(_ session: BackendSession, limitMonths: Int, userId: String) throws -> HandlerResult {  // lint:allow raw-id the route's x-actor label, not an entity identifier
        let rows = try CashflowForecast.allAccuracyHistory(session, userId: userId, limitMonths: limitMonths)

        var byMethod: [String: [CashflowForecast.AccuracyHistoryRow]] = [:]
        var order: [String] = []
        for row in rows {
            if byMethod[row.methodId] == nil { order.append(row.methodId) }
            byMethod[row.methodId, default: []].append(row)
        }

        var methods: [WireValue] = []
        for methodId in order {
            guard let history = byMethod[methodId] else { continue }
            let sorted = history.sorted {
                $1.asOfMonth.utf16.lexicographicallyPrecedes($0.asOfMonth.utf16)
            }
            guard let latest = sorted.first else { continue }
            methods.append(.object(WireObject([
                ("method_id", .string(methodId)),
                ("as_of_month", .string(latest.asOfMonth)),
                ("mae", ForecastJSON.number(latest.mae)),
                ("rmse", ForecastJSON.number(latest.rmse)),
                ("mape", latest.mape.map { ForecastJSON.number($0) } ?? .null),
                ("sample_days", .number(Double(latest.sampleDays))),
                ("history", .array(sorted.map { row in
                    .object(WireObject([
                        ("month", .string(row.asOfMonth)),
                        ("mae", ForecastJSON.number(row.mae)),
                        ("rmse", ForecastJSON.number(row.rmse)),
                        ("mape", row.mape.map { ForecastJSON.number($0) } ?? .null),
                        ("sample_days", .number(Double(row.sampleDays))),
                    ]))
                })),
            ])))
        }

        return HandlerResult(data: WireValue.object(WireObject([
            ("data", .object(WireObject([
                ("methods", .array(methods)),
                ("limit_months", .number(Double(limitMonths))),
            ]))),
            ("meta", .object(WireObject([
                ("source", .string("db")),  // lint:allow string-literal-compare the accuracy route's fixed source label
                ("userId", .string(userId)),
            ]))),
        ])).envelopeValue)
    }
}
