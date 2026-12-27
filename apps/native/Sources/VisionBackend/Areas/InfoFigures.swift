import Foundation
import VisionNativeCore

/// The P19 figure routes of `routes/info/portfolioSummary.ts`, `performance.ts` and
/// `netWorth.ts`: the live portfolio summary, the stored performance series with its metrics
/// and heatmap (`services/info/performanceHelpers.ts`, `calculations/portfolioMath.ts`), the
/// net-worth series (`repositories/infoRepositoryNetWorth.ts`) and the net worth per account
/// (`services/info/netWorthByAccount.ts`). The Bun response caches port as the response caches
/// of ADR-273: a hit needs its TTL unexpired and the write stamp unchanged.
enum InfoFiguresArea {
    static func number(_ value: Double) -> JSONValue { InfoArea.number(value) }

    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, caches: BackendResponseCaches? = nil
    ) {
        backend.serve(OpenAPIOperations.GetPortfolioSummary.self) { request in
            try await database.run { session in
                try InfoFiguresArea.portfolioSummary(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetPortfolioPerformance.self) { request in
            try await database.run { session in
                try InfoFiguresArea.performance(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetNetWorth.self) { request in
            try await database.run { session in
                try InfoFiguresArea.netWorth(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetNetWorthByAccount.self) { request in
            try await database.run { session in try InfoFiguresArea.netWorthByAccount(session, request: request) }
        }
    }

    // MARK: - Query parameters

    /// `singleQueryValue`: a repeated key is a 400.
    static func single(_ request: InProcessRequest, _ name: String) throws -> String? {
        let values = request.queryItems.filter { $0.name == name }.map { $0.value ?? "" }
        if values.count > 1 { throw BackendHTTPError.validation("\(name) must be a single value") }
        return values.first
    }

    /// `targetCurrencyQuerySchema`: `currency` or `target_currency`, upper-cased and trimmed,
    /// EUR when absent, empty or not a currency code.
    static func targetCurrency(_ request: InProcessRequest) throws -> String {  // lint:allow raw-currency the normalized query currency
        let currency = try single(request, "currency")
        let alias = try single(request, "target_currency")
        guard let raw = currency ?? alias, !raw.isEmpty else { return "EUR" }
        let text = TextWhitespace.trim(raw.uppercased())
        return AccountsArea.isCurrencyCode(text) ? text : "EUR"
    }

    // MARK: - GET /portfolio-summary

    static func portfolioSummary(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> Answer<PortfolioSummaryData> {
        let target = try targetCurrency(request)
        let active = try single(request, "active") ?? "true"
        guard active == "true" || active == "false" else {  // lint:allow string-literal-compare the zod enum values of the route
            throw BackendHTTPError.validation("Invalid option: expected one of \"true\"|\"false\"")
        }
        return try portfolioSummary(
            session, target: target, all: active == "false", caches: caches)  // lint:allow string-literal-compare the zod enum values of the route
    }

    /// The summary over typed inputs (ADR-275): the target currency and whether archived
    /// accounts join (`active=false` of the route).
    static func portfolioSummary(
        _ session: BackendSession, target: String, all: Bool, caches: BackendResponseCaches? = nil
    ) throws -> Answer<PortfolioSummaryData> {
        let build = { () throws -> Answer<PortfolioSummaryData> in
            let summary = try !all && caches != nil
                ? PortfolioSummaryResponse.active(session, target: target, caches: caches)
                : PortfolioSummaryResponse.build(
                    session, target: target, activeInvestmentsOnly: !all, includeArchivedPresentation: all)
            return try summary.answer()
        }
        guard let caches else { return try build() }
        return try caches.portfolioSummary.resolve(
            key: all ? "all:\(target)" : target, ttlMs: 60_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

    // MARK: - GET /portfolio-performance

    /// `PERIOD_OFFSETS`: period → lookback days.
    static let periodOffsets: [(String, Int64)] = [("1m", 30), ("3m", 90), ("6m", 180), ("1y", 365), ("3y", 1095)]
    static var performancePeriods: [String] { periodOffsets.map(\.0) + ["all"] }

    /// `Math.round`: half up toward positive infinity.
    static func roundHalfUp(_ value: Double) -> Double {
        let floor = value.rounded(.down)
        return value - floor >= 0.5 ? floor + 1 : floor
    }

    /// `toNumber(toDecimal(text))` of a stored NUMERIC (NULL is 0).
    static func snapshotNumber(_ text: String?) -> Double { PortfolioSummaryResponse.decimal(text).toNumber }

    struct PerformanceSnapshot {
        var date: String
        var invested: String?
        var value: String?
        var stocksEtfsValue: String?
        var cryptoValue: String?
        var metalsValue: String?
        var inflationAdjustedValue: String?
        var stocksEtfsInvested: String?
        var cryptoInvested: String?
        var metalsInvested: String?
        var valueFxNeutral: String?
        var gainLoss: Double = 0
        var returnPct: Double = 0
    }

    static func performance(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> Answer<PortfolioPerformanceData> {
        let target = try targetCurrency(request)
        let raw = try single(request, "period")
        if let raw, !raw.isEmpty, !performancePeriods.contains(raw) {
            throw BackendHTTPError.validation("period must be one of \(performancePeriods.joined(separator: ", "))")
        }
        let period = (raw?.isEmpty ?? true) ? "all" : raw ?? "all"
        return try performance(session, target: target, period: period, caches: caches)
    }

    /// The performance series over typed options (ADR-276): the native service passes the
    /// target currency and period directly; the parity envelope keeps the query parse above.
    static func performance(
        _ session: BackendSession, target: String, period: String, caches: BackendResponseCaches? = nil  // lint:allow raw-currency the normalized target currency of the route
    ) throws -> Answer<PortfolioPerformanceData> {
        let startDate = "2000-01-01"
        let build = { () throws -> Answer<PortfolioPerformanceData> in
            let endDate = session.today()
            let rows = try session.rows(
                """
                SELECT * FROM portfolio_performance_snapshots
                 WHERE currency = ? AND snapshot_date >= ? AND snapshot_date <= ?
                 ORDER BY snapshot_date ASC
                """,
                [.text(target), .text(startDate), .text(endDate)])
            var snapshots: [PerformanceSnapshot] = []
            for row in rows {
                var snapshot = PerformanceSnapshot(
                    date: String(try row.text("snapshot_date").prefix(10)),
                    invested: try row.optionalText("invested"), value: try row.optionalText("value"),
                    stocksEtfsValue: try row.optionalText("stocks_etfs_value"),
                    cryptoValue: try row.optionalText("crypto_value"),
                    metalsValue: try row.optionalText("metals_value"),
                    inflationAdjustedValue: try row.optionalText("inflation_adjusted_value"),
                    stocksEtfsInvested: try row.optionalText("stocks_etfs_invested"),
                    cryptoInvested: try row.optionalText("crypto_invested"),
                    metalsInvested: try row.optionalText("metals_invested"),
                    valueFxNeutral: try row.optionalText("value_fx_neutral"))
                let value = PortfolioSummaryResponse.decimal(snapshot.value)
                let invested = PortfolioSummaryResponse.decimal(snapshot.invested)
                let gainLoss = value.minus(invested)
                snapshot.gainLoss = gainLoss.toNumber
                snapshot.returnPct = invested.gt(.zero)
                    ? ((try? gainLoss.dividedBy(invested))?.times(PrecisionDecimal(100)).toNumber ?? 0) : 0
                snapshots.append(snapshot)
            }

            var filtered = snapshots
            if let days = periodOffsets.first(where: { $0.0 == period })?.1 {
                let cutoff = SQLTimestamps.formatDate(
                    try SQLTimestamps.addDays(try SQLTimestamps.parseDate(session.today()), -days))
                filtered = snapshots.filter { $0.date >= cutoff }
            }
            let live = try PortfolioSummaryResponse.active(session, target: target, caches: caches)
            let data = PortfolioPerformanceData(
                currency: try ScreenValue.currency(target), startDate: startDate, endDate: endDate,
                snapshots: try filtered.enumerated().map { index, snapshot in
                    try mapSnapshot(snapshot, isProvisional: index == filtered.count - 1)
                },
                metrics: try metrics(snapshots, live: live.totals), heatmap: try heatmap(snapshots),
                breakdownSummary: try breakdownSummary(live), totals: try live.totals.screenValue)
            return Answer(
                value: data,
                data: try {
                    // The wire's totals carry the dividends and the count of unpriced holdings.
                    guard case .object(var body) = try JSONValue.wire(data, omitting: ["value_fx_neutral"]) else {
                        return .null
                    }
                    body["totals"] = .object(live.totals.json)
                    return .object(body)
                }())
        }
        guard let caches else { return try build() }
        return try caches.performance.resolve(
            key: "\(target):\(period)", ttlMs: 300_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
    }

    /// `getBreakdownSummary`: the narrow per-investment shape of the live portfolio summary. A
    /// holding without a quote or an exchange rate has no value or return: it is left out.
    static func breakdownSummary(_ live: PortfolioSummaryResponse.Result) throws -> [PortfolioPerformanceBreakdown] {
        try breakdown(live.summaries.filter { !$0.valuationUnavailable })
    }

    static func breakdown(_ summaries: [PortfolioSummaryResponse.Summary]) throws -> [PortfolioPerformanceBreakdown] {
        try summaries.map { summary in
            PortfolioPerformanceBreakdown(
                id: summary.identity.id, name: summary.identity.name, symbol: summary.identity.symbol,
                assetClass: .init(rawValue: summary.assetClass),
                currency: try ScreenValue.currency(summary.originalCurrency),
                currentValue: try ScreenValue.decimal(summary.currentValue),
                totalInvested: try ScreenValue.decimal(summary.totalInvested),
                gainLoss: try ScreenValue.decimal(summary.gainLoss),
                gainLossPercent: try ScreenValue.decimal(summary.gainLossPercent),
                assetGain: try ScreenValue.decimal(summary.assetGain), fxGain: try ScreenValue.decimal(summary.fxGain),
                nativeCurrentValue: try ScreenValue.decimal(summary.nativeCurrentValue ?? 0),
                usedFallbackRate: summary.usedFallbackRate)
        }
    }

    /// `mapPortfolioPerformanceSnapshot`.
    static func mapSnapshot(
        _ s: PerformanceSnapshot, isProvisional: Bool
    ) throws -> PortfolioPerformanceSnapshot {
        func stored(_ text: String?) throws -> Decimal { try ScreenValue.decimal(snapshotNumber(text)) }
        let inflation = snapshotNumber(s.inflationAdjustedValue)
        return PortfolioPerformanceSnapshot(
            date: s.date, invested: try stored(s.invested), value: try stored(s.value),
            stocksEtfsValue: try stored(s.stocksEtfsValue), cryptoValue: try stored(s.cryptoValue),
            metalsValue: try stored(s.metalsValue), stocksEtfsInvested: try stored(s.stocksEtfsInvested),
            cryptoInvested: try stored(s.cryptoInvested), metalsInvested: try stored(s.metalsInvested),
            // `nonZeroOr(inflation, nanToZero(value))`.
            inflationAdjustedValue: try stored(
                inflation != 0 && !inflation.isNaN ? s.inflationAdjustedValue : s.value),
            gainLoss: try ScreenValue.decimal(s.gainLoss), returnPct: try ScreenValue.decimal(s.returnPct),
            isProvisional: isProvisional, valueFxNeutral: try s.valueFxNeutral.map { try stored($0) })
    }

    /// Days since 1970-01-01 of a `YYYY-MM-DD` day (the proleptic Gregorian calendar).
    static func dayNumber(_ ymd: String) -> Int {
        let parts = ymd.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return 0 }
        var year = parts[0]
        let month = parts[1]
        let day = parts[2]
        year -= month <= 2 ? 1 : 0
        let era = (year >= 0 ? year : year - 399) / 400
        let yoe = year - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// `computeMetrics` of `portfolioMath.ts`, in JavaScript numbers, with the live portfolio's
    /// value, invested amount, gain and return in place of the last snapshot's.
    static func metrics(
        _ snapshots: [PerformanceSnapshot], live: PortfolioSummaryResponse.Totals
    ) throws -> PortfolioPerformanceMetrics? {
        guard let first = snapshots.first, let last = snapshots.last else { return nil }
        let days = Double(max(1, dayNumber(last.date) - dayNumber(first.date)))
        let totalInvested = snapshotNumber(last.invested)
        let currentValue = snapshotNumber(last.value)
        let inflationAdjusted = snapshotNumber(last.inflationAdjustedValue)
        var cagr: Double = 0
        if totalInvested > 0, days > 0, currentValue > 0 {
            let years = days / 365.25
            let result = (pow(currentValue / totalInvested, 1 / years) - 1) * 100
            cagr = result.isFinite ? result : 0
        }
        let realReturnPct = totalInvested > 0 ? ((inflationAdjusted - totalInvested) / totalInvested) * 100 : 0
        let cumulativeInflation = currentValue > 0 && inflationAdjusted > 0
            ? (currentValue / inflationAdjusted - 1) * 100 : 0
        func round2(_ v: Double) -> Double { roundHalfUp(v * 100) / 100 }
        return PortfolioPerformanceMetrics(
            currentValue: try ScreenValue.decimal(live.totalPortfolioValue),
            totalInvested: try ScreenValue.decimal(live.totalInvested),
            totalGainLoss: try ScreenValue.decimal(live.totalGainLoss),
            totalReturnPct: try ScreenValue.decimal(live.totalReturnPct),
            annualizedReturn: try ScreenValue.decimal(round2(cagr)),
            realReturnPct: try ScreenValue.decimal(round2(realReturnPct)),
            cumulativeInflation: try ScreenValue.decimal(roundHalfUp(cumulativeInflation * 10) / 10))
    }

    /// `computeHeatmap`: contribution-adjusted returns between consecutive calendar months.
    static func heatmap(_ snapshots: [PerformanceSnapshot]) throws -> PortfolioHeatmap {
        guard snapshots.count >= 2 else {
            return PortfolioHeatmap(years: [], data: [:], maxAbsPct: 0)
        }
        let sorted = PortfolioSummaryResponse.stableSorted(snapshots) { $0.date < $1.date }
        var byMonth: [String: PerformanceSnapshot] = [:]
        for snapshot in sorted { byMonth[String(snapshot.date.prefix(7))] = snapshot }
        let monthKeys = byMonth.keys.sorted()
        var years: [Int] = []
        for key in monthKeys {
            let year = Int(key.prefix(4)) ?? 0
            if !years.contains(year) { years.append(year) }
        }
        years.sort()
        var data: [Int: [Double?]] = [:]
        for year in years { data[year] = Array(repeating: nil, count: 12) }
        var monthly: [Double] = []
        if monthKeys.count > 1 {
            for i in 1..<monthKeys.count {
                let prevKey = monthKeys[i - 1]
                let currKey = monthKeys[i]
                let py = Int(prevKey.prefix(4)) ?? 0
                let pm = Int(prevKey.suffix(2)) ?? 0
                let cy = Int(currKey.prefix(4)) ?? 0
                let cm = Int(currKey.suffix(2)) ?? 0
                guard cy * 12 + cm == py * 12 + pm + 1, let prev = byMonth[prevKey], let curr = byMonth[currKey]
                else { continue }
                let currValue = snapshotNumber(curr.value)
                let currInvested = snapshotNumber(curr.invested)
                let prevValue = snapshotNumber(prev.value)
                let prevInvested = snapshotNumber(prev.invested)
                var rounded: Double?
                if prevInvested > 0, currInvested > 0, prevValue > 0 {
                    let monthlyReturn = (currValue / currInvested / (prevValue / prevInvested) - 1) * 100
                    rounded = roundHalfUp(monthlyReturn * 100) / 100
                }
                data[cy, default: Array(repeating: nil, count: 12)][cm - 1] = rounded
                if let rounded { monthly.append(abs(rounded)) }
            }
        }
        return PortfolioHeatmap(
            years: years,
            data: Dictionary(
                uniqueKeysWithValues: try data.map { year, months in
                    (String(year), try months.map { try ScreenValue.decimal(ifPresent: $0) })
                }),
            maxAbsPct: try ScreenValue.decimal(monthly.max() ?? 0))
    }

    // MARK: - GET /net-worth

    static func netWorth(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> Answer<OpenAPI.NetWorthResponse> {
        try netWorth(
            session, target: try targetCurrency(request),
            page: PageParams.optional(
                limit: request.query("limit"), offset: request.query("offset"), maxLimit: 5000, defaultLimit: 50),
            caches: caches)
    }

    /// The net-worth series over a typed target currency and page (ADR-276): the native
    /// service passes the values directly; the parity envelope keeps the query parse above.
    static func netWorth(
        _ session: BackendSession, target: String, page: PageParams?, caches: BackendResponseCaches? = nil  // lint:allow raw-currency the normalized display currency
    ) throws -> Answer<OpenAPI.NetWorthResponse> {
        // `resolveLivePortfolioValue`: a failing summary leaves the stored value.
        let build = { () throws -> OpenAPI.NetWorthResponse in
            let live = try? PortfolioSummaryResponse.active(session, target: target, caches: caches)
            return try NetWorthSeries.build(session, target: target, liveInvestments: live?.totalPortfolioValue)
        }
        let data: OpenAPI.NetWorthResponse
        if let caches {
            data = try caches.netWorth.resolve(
                key: target, ttlMs: 300_000,
                nowMs: session.currentInstant().ms, stamp: session.changeStamp(), build)
        } else {
            data = try build()
        }
        let optional: Set = ["snapshotsTotal", "snapshotsLimit", "snapshotsOffset"]
        guard let page else { return Answer(data, omitting: optional) }
        let all = data.snapshots
        let start = min(page.offset.intValue, all.count)
        let end = min(page.offset.intValue + page.limit.intValue, all.count)
        return Answer(
            .init(
                unconvertedCurrencies: data.unconvertedCurrencies, current: data.current, monthlyChange: data.monthlyChange,
                monthlyChangePercent: data.monthlyChangePercent,
                snapshots: start < end ? Array(all.reversed()[start..<end]) : [], snapshotsTotal: all.count,
                snapshotsLimit: try page.limit.screenValue(), snapshotsOffset: try page.offset.screenValue()),
            omitting: optional)
    }

    // MARK: - GET /net-worth/by-account

    static func netWorthByAccount(_ session: BackendSession, request: InProcessRequest) throws
        -> Answer<OpenAPI.NetWorthByAccountResponse>
    {
        try netWorthByAccount(session, target: AccountsArea.storedCurrencyCode(try targetCurrency(request)))
    }

    /// The per-account net worth over a typed target currency (ADR-276): the native service
    /// passes the code directly; the parity envelope keeps the query parse above.
    static func netWorthByAccount(_ session: BackendSession, target: String) throws  // lint:allow raw-currency the normalized target currency of the route
        -> Answer<OpenAPI.NetWorthByAccountResponse>
    {
        let accounts = try AccountsArea.list(session, active: nil, page: nil).value.items
        let summary = try PortfolioSummaryResponse.build(session, target: target, figuresOnly: true)
        let rates = try AccountsArea.latestRatesToEur(session)

        var accountsById: [Int: OpenAPI.Account] = [:]  // lint:allow raw-id account ids of the response rows
        var cashById: [Int: Double?] = [:]  // lint:allow raw-id account ids of the response rows
        var ids: [Int?] = []  // lint:allow raw-id account ids of the response rows
        for account in accounts {
            let id = account.id.rawValue
            accountsById[id] = account
            guard account.inNetWorth, account.isActive else { continue }
            if !ids.contains(id) { ids.append(id) }
            if account.type == .cryptoExchange || account.type == .wallet {
                cashById[id] = .some(0)
                continue
            }
            let balance = PortfolioSummaryResponse.decimal((account.computedBalance ?? 0).description)
            let converted = (try? AccountsArea.convert(
                balance, from: account.currency.rawValue, to: target, rates: rates)) ?? nil
            cashById[id] = .some(converted.map { PortfolioSummaryResponse.round($0) })
        }
        var holdingsById: [Int?: [Double]] = [:]  // lint:allow raw-id account ids of the response rows
        for partition in summary.byAccount {
            let id = partition.accountId?.rawValue
            holdingsById[id, default: []].append(NumberText.fromString(partition.currentValue.description))
            if !ids.contains(id) { ids.append(id) }
        }
        let sortedIds = ids.sorted { a, b in
            guard let a else { return false }
            guard let b else { return true }
            return a < b
        }
        var rows: [OpenAPI.NetWorthByAccountRow] = []
        var totals: [Double] = []
        var unconverted: [AccountID] = []
        for accountId in sortedIds {
            let account = accountId.flatMap { accountsById[$0] }
            var cash: Double? = 0
            if let accountId, let stored = cashById[accountId] { cash = stored }
            let holdings = PortfolioSummaryResponse.round(PortfolioSummaryResponse.addAll(holdingsById[accountId] ?? []))
            let total = cash.map { PortfolioSummaryResponse.round(PortfolioSummaryResponse.addAll([$0, holdings])) }
            let name = account.map { ($0.displayName ?? "").isEmpty ? $0.name : $0.displayName ?? "" }
            rows.append(
                .init(
                    accountId: accountId.map { AccountID(rawValue: $0) }, name: name, type: account?.type.rawValue,
                    cashCurrency: account?.currency, cash: try ScreenValue.decimal(ifPresent: cash),
                    holdings: try ScreenValue.decimal(holdings), total: try ScreenValue.decimal(ifPresent: total),
                    unconverted: cash == nil))
            if let total { totals.append(total) }
            if cash == nil, let accountId { unconverted.append(AccountID(rawValue: accountId)) }
        }
        return Answer(
            .init(
                currency: try ScreenValue.currency(target), rows: rows,
                total: unconverted.isEmpty
                    ? try ScreenValue.decimal(PortfolioSummaryResponse.round(PortfolioSummaryResponse.addAll(totals))) : nil,
                unconvertedAccountIds: unconverted))
    }
}
