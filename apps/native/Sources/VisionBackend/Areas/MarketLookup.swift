import Foundation
import Synchronization
import VisionNativeCore

/// `routes/marketLookup.ts` and `services/marketLookupService.ts` (ADR-067): the market
/// lookup surface over the Yahoo client — symbol search, batch quotes with the per-symbol
/// cache and in-flight coalescing, the historical chart, and the news feed.
///
/// The routes parse their query schemas (a repeated key is Express 5's array and answers
/// the zod issue), then delegate; the service owns everything non-HTTP. Only successful
/// quotes are cached, so a corpus whose crumb chase fails (its stubs carry no cookies)
/// stays deterministic on both sides: every quote degrades to the dropped symbol exactly
/// as the TypeScript one does.
enum MarketLookupArea {
    /// `QUOTE_CACHE_TTL_MS`.
    static let quoteCacheTtlMs = 60_000.0

    /// `QUOTE_FETCH_CONCURRENCY`, halved for the full mode's quote + summary pair.
    static let quoteFetchConcurrency = 6

    /// `CHART_INTERVALS`: the client's own interval vocabulary.
    static let chartIntervals = [
        "1m", "2m", "5m", "15m", "30m", "60m", "90m", "1h", "1d", "5d", "1wk", "1mo", "3mo",
    ]

    /// The `z.enum` issue of an unknown interval.
    static let intervalMessage =
        "interval: Invalid option: expected one of \"1m\"|\"2m\"|\"5m\"|\"15m\"|\"30m\"|\"60m\""
        + "|\"90m\"|\"1h\"|\"1d\"|\"5d\"|\"1wk\"|\"1mo\"|\"3mo\""

    /// `upstreamError`: the 502 whose message production masks.
    static func upstreamError(_ message: String) -> BackendHTTPError {
        BackendHTTPError(
            status: 502, code: "BAD_GATEWAY",
            message: "An internal server error occurred. Please try again later.")
    }

    static func register(
        _ backend: inout InProcessBackend, service: MarketLookupService
    ) {
        backend.serve(OpenAPIOperations.MarketSearch.self) { request in
            let q = try text(request, "q")
            guard let q, !q.isEmpty else {
                return HandlerResult(data: .object(["items": .array([])]))
            }
            return HandlerResult(data: .object(try await service.searchSymbols(q)))
        }
        backend.serve(OpenAPIOperations.MarketQuote.self) { request in
            let symbols = try symbolList(request, "symbols")
            let detail = try text(request, "detail")
            guard let symbols, !symbols.isEmpty else {
                throw BackendHTTPError.validation("symbols parameter required")
            }
            let basic = detail.map { TextWhitespace.trim($0) } == Self.basicDetail
            let list = symbols
                .split(separator: ",", omittingEmptySubsequences: false)
                .map { TextWhitespace.trim(String($0)) }
                .filter { !$0.isEmpty }
            let quotes = await service.getQuotes(list, basic: basic)
            return HandlerResult(data: .object(quotes))
        }
        backend.serve(OpenAPIOperations.MarketChart.self) { request in
            let symbol = try text(request, "symbol")
            let range = try text(request, "range")
            let interval = try chartInterval(request)
            guard let symbol, !symbol.isEmpty else {
                throw BackendHTTPError.validation("symbol parameter required")
            }
            do {
                let chart = try await service.getChart(
                    symbol, range: range, interval: interval)
                return HandlerResult(data: .object(chart))
            } catch let blocked as NetworkBlockedError {
                throw blocked
            } catch {
                throw Self.upstreamError("Market chart unavailable")
            }
        }
        backend.serve(OpenAPIOperations.MarketNews.self) { request in
            let symbols = try symbolList(request, "symbols")
            let count = try text(request, "count")
            let news = await service.getNews(symbols ?? "", count: count)
            return HandlerResult(data: .object(news))
        }
    }

    // MARK: - Query parsing

    /// A query parameter as Express's parser holds it: absent, one string, or the array of
    /// a repeated key (`InvestmentsArea.raw`).
    static func raw(_ request: InProcessRequest, _ key: String) -> WireValue? {
        let values = request.queryItems.filter { $0.name == key }
            .map { WireValue.string($0.value ?? "") }
        if values.isEmpty { return nil }
        return values.count == 1 ? values[0] : .array(values)
    }

    /// `z.string().optional()`: a repeated key is the zod issue
    /// `<field>: Invalid input: expected string, received array`.
    static func text(_ request: InProcessRequest, _ field: String) throws -> String? {
        switch raw(request, field) {
        case .string(let text)?: return text
        case nil: return nil
        case .null?, .bool?, .number?, .array?, .object?: throw BackendHTTPError.validation(
            "\(field): Invalid input: expected string, received array")
        }
    }

    /// `symbolListSchema`: the union of a string and the array a repeated key builds, joined
    /// with commas.
    static func symbolList(_ request: InProcessRequest, _ field: String) throws -> String? {
        if case .array(let values)? = raw(request, field) {
            return values.compactMap { $0.stringValue }.joined(separator: ",")
        }
        return try text(request, field)
    }

    /// `detail=basic`.
    static let basicDetail = "basic"

    /// The `0m` bucket of the recommendation trend.
    static let currentPeriod = "0m"

    /// `getQuote`'s `quoteSummary` modules.
    static let summaryModules = [
        "summaryDetail", "defaultKeyStatistics", "price", "financialData", "recommendationTrend",
        "upgradeDowngradeHistory",
    ]

    /// The chart ranges `rangeToDate` reads: the calendar offsets from today's
    /// year/month/day (`1mo` the default the unknown ranges fall back to).
    static let dayRanges: [String: Int] = ["1d": 1, "5d": 5]
    /// The days an exchange can be closed in a row, such as Easter or the turn of the year. Yahoo
    /// gives bars of one minute for at most eight days, so "1d" cannot look further back.
    static let longestClosure = 6
    static let calendarRanges: [String: (years: Int, months: Int)] = [
        "1mo": (0, 1), "3mo": (0, 3), "6mo": (0, 6),
        "1y": (1, 0), "2y": (2, 0), "5y": (5, 0),
    ]
    static let maxRange = "max"

    /// `z.enum(CHART_INTERVALS).optional()`: any value outside the vocabulary answers the
    /// enum's own issue.
    static func chartInterval(_ request: InProcessRequest) throws -> String? {
        switch raw(request, "interval") {
        case nil:
            return nil
        case .string(let text)?:
            guard Self.chartIntervals.contains(text) else {
                throw BackendHTTPError.validation(Self.intervalMessage)
            }
            return text
        case .null?, .bool?, .number?, .array?, .object?:
            throw BackendHTTPError.validation(Self.intervalMessage)
        }
    }
}

/// Short in-memory histories of regular-session observations. Sampling reuses quote reads,
/// without making chart requests for every visible symbol. The graph shows observations
/// in order, never interpolated prices or an assumed exchange calendar.
struct MarketQuoteHistory: Sendable {
    private struct Sample: Sendable {
        let time: Double
        let price: Double
    }
    private struct Instrument: Hashable, Sendable {
        let symbol: String
        let currency: String
    }
    private var series: [Instrument: [Sample]] = [:]

    mutating func record(_ quote: WireObject, nowMs: Double) -> JSONValue? {
        guard let symbol = quote["symbol"]?.stringValue, !symbol.isEmpty,
            let currency = quote["currency"]?.stringValue, !currency.isEmpty,
            case .number(let time)? = quote["regularMarketTime"],
            time >= 946_684_800, time.rounded() == time, time * 1000 <= nowMs,
            case .number(let price)? = quote["regularMarketPrice"], price.isFinite
        else { return nil }
        let key = Instrument(symbol: symbol, currency: currency)
        var samples = series[key] ?? []
        var observation: [String: JSONValue] = ["time": .double(time)]
        if let state = quote["marketState"]?.stringValue {
            observation["state"] = .string(state)
        }
        // A slower concurrent read must not overwrite more recent samples.
        if let previous = samples.last, previous.time > time { return .object(observation) }
        if samples.last?.time == time { samples.removeLast() }
        samples.removeAll { time - $0.time > 86_400 }
        samples.append(Sample(time: time, price: price))
        if samples.count > 24 { samples.removeFirst() }
        if series[key] == nil, series.count >= 256,
            let oldest = series.min(by: { ($0.value.last?.time ?? 0) < ($1.value.last?.time ?? 0) })
        {
            series[oldest.key] = nil
        }
        series[key] = samples
        if samples.count >= 3, let first = samples.first {
            observation["from"] = .double(first.time)
            observation["prices"] = .array(samples.map { .double($0.price) })
        }
        return .object(observation)
    }
}

/// The non-HTTP half of `services/marketLookupService.ts`: the quote cache with in-flight
/// coalescing, and the search/chart/news fetch-and-shape logic. Every function returns the
/// response `data` payload the route emits, with `JSON.stringify`'s own key set (an
/// `undefined` leaf is dropped, a `null` kept).
final class MarketLookupService: Sendable {
    private let yahoo: YahooClient
    /// The request's instant and the zone the backend was started with (ADR-264).
    private let clock: @Sendable () async -> (instant: SQLTimestamps.Instant, zone: TimeZone)

    init(fetcher: NetworkPolicyFetcher, database: BackendDatabase) {
        self.yahoo = YahooClient(fetcher: fetcher)
        self.clock = { @Sendable in
            // lint:allow hidden-read-failure the system clock stands in
            (try? await database.run { session in (session.currentInstant(), session.time.timeZone) })
                ?? (SQLTimestamps.Instant(ms: Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))), .current)
        }
    }

    /// The whole request's instant, as the recorder's `setSystemTime` pinned it.
    func now() async -> Double {
        Double((await clock()).instant.ms)
    }

    /// The cache and the in-flight map of `getCachedQuote`.
    private struct CachedQuote: Sendable {
        let fields: [String: JSONValue]
        let observation: JSONValue?
    }
    private let history = Mutex(MarketQuoteHistory())
    private let quoteCache = Mutex<[String: (quote: CachedQuote, expiresAt: Double)]>([:])
    private let inFlight = Mutex<[String: Task<CachedQuote?, Never>]>([:])

    // MARK: - Tolerant payload leaves (`adapters/schemas.ts` over the client's answers)

    /// `looseString`: a string leaf, nil for anything else.
    static func looseString(_ value: WireValue?) -> String? {
        if case .string(let text)? = value { return text }
        return nil
    }

    /// `looseString`'s own output: an explicit null survives as null, so a reply key that
    /// echoes the leaf keeps it where `JSON.stringify` does.
    enum LooseLeaf: Equatable, Sendable {
        case text(String)
        case null

        /// The reply field: `undefined` stays dropped at the caller.
        var json: JSONValue? {
            switch self {
            case .text(let value): return .string(value)
            case .null: return .null
            }
        }
    }

    static func looseLeaf(_ value: WireValue?) -> LooseLeaf? {
        switch value {
        case .string(let text)?: return .text(text)
        case .null?: return .null
        case nil, .bool?, .number?, .array?, .object?: return nil
        }
    }

    /// `optNumber` as a reply leaf: the number, a kept `null`, or a dropped `undefined`.
    static func number(_ value: WireValue?) -> JSONValue? {
        switch value {
        case .number(let number)?: return .double(number)
        case .null?: return .null
        case nil, .bool?, .string?, .array?, .object?: return nil
        }
    }

    /// A string leaf as a reply field: dropped when the tolerant read found nothing.
    static func text(_ value: String?) -> JSONValue? {
        value.map(JSONValue.string)
    }

    /// `nonZeroOr(parseInt(count, 10), 20)`, capped at 50.
    static func newsCount(_ count: String?) -> Int {
        let parsed = count.flatMap { IntegralDouble.parse($0) }
        let nonZero = parsed.flatMap { $0 == 0 ? nil : $0 } ?? 20
        return IntegralDouble.saturating(Swift.min(nonZero, 50))
    }

    // MARK: - search

    /// `searchSymbols`: the `{ items }` payload of `GET /api/market/search`. A fetch failure
    /// is the 502 `upstreamError`; a payload that is not an object is the plain
    /// `requireYahooPayload` error, the 500 the production handler masks.
    func searchSymbols(_ query: String) async throws -> [String: JSONValue] {
        let payload: WireValue
        do {
            payload = try await yahoo.search(query: query, quotesCount: 8, newsCount: 0)
        } catch let blocked as NetworkBlockedError {
            throw blocked
        } catch {
            throw MarketLookupArea.upstreamError("Market search unavailable")
        }
        guard let body = payload.objectValue else {
            throw YahooError("Yahoo search returned no result")
        }
        var items: [JSONValue] = []
        for entry in body["quotes"]?.arrayValue ?? [] {
            guard let quote = entry.objectValue else { continue }
            guard let symbol = Self.looseString(quote["symbol"]), !symbol.isEmpty else { continue }
            let name = Self.looseString(quote["shortname"])
                ?? Self.looseString(quote["longname"]) ?? symbol
            items.append(
                .object([
                    "symbol": .string(symbol),
                    "name": .string(name),
                    "type": .string(Self.looseString(quote["quoteType"]) ?? "UNKNOWN"),
                    "exchange": .string(
                        Self.looseString(quote["exchDisp"]) ?? Self.looseString(quote["exchange"]) ?? ""),
                ]))
        }
        return ["items": .array(items)]
    }

    // MARK: - quotes

    /// `mapQuoteCore`: the price fields of one `quote()` answer.
    static func quoteCore(_ quote: WireObject) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        let symbol = Self.looseString(quote["symbol"])
        if let symbol { out["symbol"] = .string(symbol) }
        // `||`: an empty string falls through like an absent one.
        func filled(_ key: String) -> String? { Self.looseString(quote[key]).flatMap { $0.isEmpty ? nil : $0 } }
        // `q.shortName || q.longName || q.symbol`: the last operand is kept as it is.
        let name = filled("shortName") ?? filled("longName") ?? symbol
        if let name { out["name"] = .string(name) }
        if let price = Self.number(quote["regularMarketPrice"]) { out["price"] = price }
        if let change = Self.number(quote["regularMarketChange"]) { out["change"] = change }
        if let changePercent = Self.number(quote["regularMarketChangePercent"]) {
            out["changePercent"] = changePercent
        }
        out["currency"] = .string(filled("currency") ?? "USD")
        if let exchange = filled("fullExchangeName") ?? Self.looseString(quote["exchange"]) {
            out["exchange"] = .string(exchange)
        }
        if let type = Self.looseString(quote["quoteType"]) { out["type"] = .string(type) }
        if let open = Self.number(quote["regularMarketOpen"]) { out["open"] = open }
        if let dayHigh = Self.number(quote["regularMarketDayHigh"]) { out["dayHigh"] = dayHigh }
        if let dayLow = Self.number(quote["regularMarketDayLow"]) { out["dayLow"] = dayLow }
        if let prevClose = Self.number(quote["regularMarketPreviousClose"]) {
            out["prevClose"] = prevClose
        }
        if let volume = Self.number(quote["regularMarketVolume"]) { out["volume"] = volume }
        if let avgVolume = Self.number(quote["averageDailyVolume3Month"]) {
            out["avgVolume"] = avgVolume
        }
        if let high52w = Self.number(quote["fiftyTwoWeekHigh"]) { out["high52w"] = high52w }
        if let low52w = Self.number(quote["fiftyTwoWeekLow"]) { out["low52w"] = low52w }
        return out
    }

    /// `buildQuote`'s summary merge: each field falls back through the service's
    /// precedence order (`??` skips null and undefined alike), missing everywhere
    /// meaning the dropped key.
    static func firstNumber(_ values: [WireValue?]) -> JSONValue? {
        for value in values {
            if case .number(let number)? = value { return .double(number) }
        }
        return nil
    }

    /// `buildQuote`: one symbol's quote; `nil` when the upstream quote is unavailable. The
    /// full mode merges the summary modules' fields over the core.
    static func buildQuote(_ quote: WireObject?, summary: WireObject?) -> [String: JSONValue]? {
        guard let quote else { return nil }
        var out = quoteCore(quote)
        guard let summary else { return out }
        let sd = summary["summaryDetail"]?.objectValue
        let ks = summary["defaultKeyStatistics"]?.objectValue
        let pr = summary["price"]?.objectValue
        if let marketCap = firstNumber([sd?["marketCap"], pr?["marketCap"], quote["marketCap"]]) {
            out["marketCap"] = marketCap
        }
        if let pe = firstNumber([sd?["trailingPE"], ks?["trailingPE"], quote["trailingPE"]]) {
            out["pe"] = pe
        }
        if let forwardPE = firstNumber([sd?["forwardPE"], ks?["forwardPE"], quote["forwardPE"]]) {
            out["forwardPE"] = forwardPE
        }
        if let dividendYield = firstNumber([
            sd?["dividendYield"], pr?["dividendYield"], quote["dividendYield"],
        ]) {
            out["dividendYield"] = dividendYield
        }
        if let eps = firstNumber([
            pr?["epsTrailingTwelveMonths"], ks?["trailingEps"], quote["epsTrailingTwelveMonths"],
        ]) {
            out["eps"] = eps
        }
        if let beta = firstNumber([sd?["beta"], ks?["beta"], quote["beta"]]) {
            out["beta"] = beta
        }
        if let priceToBook = firstNumber([ks?["priceToBook"], quote["priceToBook"]]) {
            out["priceToBook"] = priceToBook
        }

        var consensus = JSONValue.null
        if let trend = summary["recommendationTrend"]?.objectValue?["trend"]?.arrayValue {
            let current = trend.first {
                $0.objectValue?["period"]?.stringValue == MarketLookupArea.currentPeriod
            } ?? trend.first
            if let bucket = current?.objectValue {
                func bucketNumber(_ value: WireValue?) -> JSONValue {
                    if case .number(let number)? = value { return WireValue.number(number).envelopeValue }
                    return .int(0)
                }
                consensus = .object([
                    "strongBuy": bucketNumber(bucket["strongBuy"]),
                    "buy": bucketNumber(bucket["buy"]),
                    "hold": bucketNumber(bucket["hold"]),
                    "sell": bucketNumber(bucket["sell"]),
                    "strongSell": bucketNumber(bucket["strongSell"]),
                ])
            }
        }
        out["analystConsensus"] = consensus

        var actions: [JSONValue] = []
        for entry in summary["upgradeDowngradeHistory"]?.objectValue?["history"]?.arrayValue ?? [] {
            guard actions.count < 10, let item = entry.objectValue else { continue }
            // `fromGrade: h.fromGrade || null` and `priceTarget: ... ?? null` are always there;
            // an undefined firm, grade or action is left out, as `JSON.stringify` drops it.
            let fromGrade = Self.looseString(item["fromGrade"]).flatMap { $0.isEmpty ? nil : $0 }
            var action: [String: JSONValue] = [
                "fromGrade": fromGrade.map(JSONValue.string) ?? .null,
                "priceTarget": Self.number(item["currentPriceTarget"]) ?? .null,
            ]
            let optional: [(String, JSONValue?)] = [
                ("date", Self.analystDate(item["epochGradeDate"])),
                ("firm", Self.text(Self.looseString(item["firm"]))),
                ("toGrade", Self.text(Self.looseString(item["toGrade"]))),
                ("action", Self.text(Self.looseString(item["action"]))),
            ]
            for (key, value) in optional { if let value { action[key] = value } }
            actions.append(.object(action))
        }
        out["recentAnalystActions"] = .array(actions)
        return out
    }

    /// An analyst action's `date: h.epochGradeDate` as the reply's `JSON.stringify` writes
    /// it: the Date yahoo-finance2's coercion made (the client's milliseconds, or a
    /// date-shaped string) as its `toISOString()` text, null for a null or Invalid Date,
    /// a string the coercion could not read kept as it is, and an absent one dropped.
    static func analystDate(_ value: WireValue?) -> JSONValue? {
        func iso(_ milliseconds: Double) -> JSONValue {
            guard milliseconds.isFinite, abs(milliseconds) <= 8.64e15 else { return .null }
            let instant = SQLTimestamps.Instant(ms: Int64(milliseconds))
            guard let canonical = try? SQLTimestamps.formatInstant(instant),
                let text = SQLRow.isoMilliseconds(fromCanonical: canonical)
            else { return .null }
            return .string(text)
        }
        switch value {
        case nil: return nil
        case .number(let milliseconds)?: return iso(milliseconds)
        case .string(let text)?:
            if let milliseconds = Self.parsedDate(text) { return iso(milliseconds) }
            return .string(text)
        case .null?, .bool?, .array?, .object?: return .null
        }
    }

    /// `yahooDateMs` then `JSON.stringify` of the Date it read: the epoch milliseconds, or
    /// null when the Date constructor answered Invalid Date.
    static func yahooDate(_ value: WireValue?) -> JSONValue {
        switch value {
        case .number(let number)?:
            return .double(number)
        case .string(let text)?:
            if let ms = Self.parsedDate(text) { return .double(ms) }
            return .null
        case nil, .null?, .bool?, .array?, .object?:
            return .null
        }
    }

    /// `new Date(text)` for the date-time shapes the module's coercion leaves as strings.
    static func parsedDate(_ text: String) -> Double? {
        let bytes = Array(text.utf8)
        func digits(_ index: Int) -> Bool { (48...57).contains(bytes[index]) }
        func number(_ range: Range<Int>) -> Int {
            range.reduce(0) { $0 * 10 + Int(bytes[$1] - 48) }
        }
        guard bytes.count >= 10,
            digits(0), digits(1), digits(2), digits(3), bytes[4] == 45,
            digits(5), digits(6), bytes[7] == 45, digits(8), digits(9)
        else { return nil }
        if bytes.count == 10 {
            return Double(
                CalendarDays.carriedEpochMilliseconds(year: number(0..<4), monthIndex: number(5..<7) - 1, day: number(8..<10)))
        }
        guard bytes.count >= 20, bytes[10] == 84, digits(11), digits(12), bytes[13] == 58, digits(14), digits(15),
            bytes[16] == 58, digits(17), digits(18)
        else { return nil }
        var index = 19
        var millisecond = 0
        if bytes[index] == 46 {
            // A fraction of one digit or more; its first three are the milliseconds.
            index += 1
            let start = index
            while index < bytes.count, digits(index) { index += 1 }
            guard index > start else { return nil }
            let fraction = Array(bytes[start..<min(index, start + 3)])
            millisecond = fraction.reduce(0) { $0 * 10 + Int($1 - 48) }
            for _ in fraction.count..<3 { millisecond *= 10 }
        }
        // `Z`, or an explicit `±HH:MM` offset, which `new Date` honours (Astra audit-102 #77).
        var offsetMinutes = 0
        if index == bytes.count - 1, bytes[index] == 90 {
            offsetMinutes = 0
        } else if index == bytes.count - 6, bytes[index] == 43 || bytes[index] == 45,
            digits(index + 1), digits(index + 2), bytes[index + 3] == 58, digits(index + 4), digits(index + 5)
        {
            let hours = number(index + 1..<index + 3)
            let minutes = number(index + 4..<index + 6)
            guard hours <= 23, minutes <= 59 else { return nil }
            offsetMinutes = (hours * 60 + minutes) * (bytes[index] == 43 ? 1 : -1)
        } else {
            return nil
        }
        return Double(
            CalendarDays.carriedEpochMilliseconds(
                year: number(0..<4), monthIndex: number(5..<7) - 1, day: number(8..<10),
                hour: number(11..<13), minute: number(14..<16), second: number(17..<19))
        ) + Double(millisecond) - Double(offsetMinutes * 60_000)
    }

    /// `getCachedQuote`: the cache hit, the shared in-flight fetch, or a fresh build. Only
    /// successful quotes are cached; a failure answers nil so one bad symbol cannot fail
    /// the batch.
    private func cachedQuote(_ symbol: String, basic: Bool) async -> CachedQuote? {
        let key = (basic ? "basic" : "full") + ":" + symbol
        let now = await now()
        if let cached = quoteCache.withLock({ $0[key] }), now < cached.expiresAt {
            return cached.quote
        }
        let task = inFlight.withLock { flights -> Task<CachedQuote?, Never> in
            if let existing = flights[key] { return existing }
            let task = Task<CachedQuote?, Never> {
                let quote = await self.buildQuote(symbol, basic: basic)
                if let quote {
                    // Expired quotes are dropped on every write (Astra audit-102 #73).
                    self.quoteCache.withLock { cache in
                        cache = cache.filter { $0.value.expiresAt > now }
                        cache[key] = (quote, now + MarketLookupArea.quoteCacheTtlMs)
                    }
                }
                self.inFlight.withLock { $0[key] = nil }
                return quote
            }
            flights[key] = task
            return task
        }
        return await task.value
    }

    /// `buildQuote`: one symbol's live quote through the Yahoo client. A rejected quote
    /// answers nil; a rejected summary leaves the merge without its fields.
    private func buildQuote(_ symbol: String, basic: Bool) async -> CachedQuote? {
        let now = await now()
        func mapped(_ quote: WireObject?, summary: WireObject?) -> CachedQuote? {
            guard let quote, let fields = Self.buildQuote(quote, summary: summary) else { return nil }
            let observation = history.withLock { $0.record(quote, nowMs: now) }
            return CachedQuote(fields: fields, observation: observation)
        }
        do {
            if basic {
                let quotes = try await yahoo.quote(symbols: [symbol], nowMs: now)
                return mapped(quotes.arrayValue?.first?.objectValue, summary: nil)
            }
            async let quoteTask = yahoo.quote(symbols: [symbol], nowMs: now)
            let summary = try? await yahoo.quoteSummary(symbol: symbol, modules: MarketLookupArea.summaryModules)
            guard let quote = try await quoteTask.arrayValue?.first?.objectValue else { return nil }
            // A rejected or unparsable summary is `s = undefined` in the full path: the
            // fallbacks still run, with a null consensus and no analyst actions.
            return mapped(quote, summary: summary?.objectValue ?? WireObject())
        } catch {
            return nil
        }
    }

    /// `getQuotes`: the canonical `{ items, total }` payload; a failed symbol is dropped
    /// rather than failing the batch.
    func getQuotes(_ symbolList: [String], basic: Bool, nativeObservations: Bool = false) async -> [String: JSONValue] {
        var unique: [String] = []
        for symbol in symbolList where !unique.contains(symbol) { unique.append(symbol) }
        let concurrency = basic
            ? MarketLookupArea.quoteFetchConcurrency
            : MarketLookupArea.quoteFetchConcurrency / 2
        var answers: [String: CachedQuote?] = [:]
        await withTaskGroup(of: (String, CachedQuote?).self) { group in
            var next = 0
            func addNext() {
                let symbol = unique[next]
                next += 1
                group.addTask { await (symbol, self.cachedQuote(symbol, basic: basic)) }
            }
            for _ in 0..<Swift.min(concurrency, unique.count) { addNext() }
            while let (symbol, quote) = await group.next() {
                answers[symbol] = quote
                if next < unique.count { addNext() }
            }
        }
        var items: [JSONValue] = []
        for symbol in symbolList {
            if let quote = answers[symbol] ?? nil {
                var fields = quote.fields
                if nativeObservations { fields["marketObservation"] = quote.observation }
                items.append(.object(fields))
            }
        }
        return [
            "items": .array(items),
            "total": .int(items.count),
        ]
    }

    // MARK: - chart

    /// `rangeToDate`: the range's boundary in the app timezone, as `period1`'s epoch
    /// milliseconds (`Date.UTC` carries the month and year arithmetic). A range in days starts
    /// earlier, so it still holds its trading days when the exchange is closed (`lastSessions`).
    static func rangeToDate(_ range: String?, nowMs: Double, parts: (year: Int, month: Int, day: Int))
        -> Double
    {
        let (year, month, day) = parts
        if let days = MarketLookupArea.dayRanges[range ?? ""] {
            return nowMs - Double(days + MarketLookupArea.longestClosure) * 86_400_000
        }
        if range == MarketLookupArea.maxRange { return 0 }
        let calendar = MarketLookupArea.calendarRanges[range ?? ""] ?? (0, 1)
        return Double(
            CalendarDays.carriedEpochMilliseconds(
                year: year - calendar.years, monthIndex: month - 1 - calendar.months, day: day))
    }

    /// The bars of the last `count` trading days, which on a Sunday are not the last days: "1D" is
    /// Friday then. A market that never closes, one without a gap in its last 24 hours, keeps the full
    /// last `count` times 24 hours. A day is one at the exchange, `utcOffset` seconds from UTC.
    static func lastSessions(_ count: Int, of bars: [WireObject], utcOffset: Double) -> [WireObject] {
        func time(_ bar: WireObject) -> Double { bar["date"]?.wireNumber ?? 0 }
        func day(_ bar: WireObject) -> Double { ((time(bar) + utcOffset * 1000) / 86_400_000).rounded(.down) }
        guard let last = bars.map(time).max(), let first = Set(bars.map(day)).sorted().suffix(count).first
        else { return bars }
        let recent = bars.map(time).filter { $0 > last - 86_400_000 }.sorted()
        let closes = zip(recent, recent.dropFirst()).contains { $1 - $0 > sessionGap }
        return bars.filter { day($0) >= first || !closes && time($0) > last - Double(count) * 86_400_000 }
    }

    /// The time without a bar after which a market was closed: longer than a lunch break or a daily
    /// pause of the futures markets, shorter than a night.
    private static let sessionGap = 4.0 * 3_600_000

    /// `getChart`: the `{ symbol, currency, items, total }` payload of
    /// `GET /api/market/chart`; an unusable payload answers the empty collection.
    func getChart(_ symbol: String, range: String?, interval: String?) async throws
        -> [String: JSONValue]
    {
        let reading = await clock()
        let now = Double(reading.instant.ms)
        let parts = AppTimeZone(zone: reading.zone).parts(at: Date(timeIntervalSince1970: now / 1000))
        let period1 = Self.rangeToDate(
            range ?? "1mo", nowMs: now, parts: (parts.year, parts.month, parts.day))
        let payload = try await yahoo.chart(
            symbol: symbol, period1Ms: period1, period2Ms: nil, nowMs: now,
            interval: interval ?? "1d")
        guard let result = payload.objectValue else {
            return ["items": .array([]), "total": .int(0)]
        }
        let meta = result["meta"]?.objectValue
        var bars = (result["quotes"]?.arrayValue ?? []).compactMap(\.objectValue)
            .filter { $0["close"]?.numberValue != nil }
        if let days = MarketLookupArea.dayRanges[range ?? ""] {
            bars = Self.lastSessions(days, of: bars, utcOffset: meta?["gmtoffset"]?.numberValue ?? 0)
        }
        var points: [JSONValue] = []
        for bar in bars {
            guard case .number(let close)? = bar["close"] else { continue }
            var point: [String: JSONValue] = [
                "time": Self.yahooDate(bar["date"]),
                "close": .double(close),
            ]
            if let high = Self.number(bar["high"]) { point["high"] = high }
            if let low = Self.number(bar["low"]) { point["low"] = low }
            if let volume = Self.number(bar["volume"]) { point["volume"] = volume }
            points.append(.object(point))
        }
        var out: [String: JSONValue] = [
            "items": .array(points),
            "total": .int(points.count),
        ]
        if let meta {
            if let symbol = Self.looseLeaf(meta["symbol"])?.json { out["symbol"] = symbol }
            if let currency = Self.looseLeaf(meta["currency"])?.json { out["currency"] = currency }
        }
        return out
    }

    // MARK: - news

    /// `normalizeThumbnailUrl`.
    static func normalizeThumbnailUrl(_ value: WireValue?) -> String? {
        guard let url = Self.looseString(value) else { return nil }
        let trimmed = TextWhitespace.trim(url)
        if trimmed.isEmpty { return nil }
        if trimmed.hasPrefix("//") { return "https:" + trimmed }
        if trimmed.hasPrefix("http://") { return "https://" + trimmed.dropFirst(7) }
        if trimmed.hasPrefix("https://") { return trimmed }
        return nil
    }

    /// `pickBestThumbnail`: the last resolution that normalizes.
    static func pickBestThumbnail(_ thumbnail: WireValue?) -> String? {
        let resolutions = thumbnail?.objectValue?["resolutions"]?.arrayValue ?? []
        for entry in resolutions.reversed() {
            if let candidate = normalizeThumbnailUrl(entry.objectValue?["url"]) { return candidate }
        }
        return nil
    }

    /// One symbol's search, shaped as `getNews` reads it; a failed search throws and the
    /// symbol is dropped, as the settled promise filter does.
    private static func newsItems(
        yahoo: YahooClient, symbol: String, newsCount: Int
    ) async throws -> [[String: JSONValue]] {
        let payload = try await yahoo.search(query: symbol, quotesCount: 0, newsCount: newsCount)
        guard let body = payload.objectValue else {
            throw YahooError("Yahoo search returned no result")
        }
        var items: [[String: JSONValue]] = []
        for entry in body["news"]?.arrayValue ?? [] {
            guard let item = entry.objectValue else { continue }
            var news: [String: JSONValue] = [
                "publishedAt": Self.publishedAt(item["providerPublishTime"]),
                "thumbnail": Self.pickBestThumbnail(item["thumbnail"]).map(JSONValue.string) ?? .null,
                "relatedSymbols": .array([.string(symbol)]),
            ]
            if let title = Self.looseLeaf(item["title"])?.json { news["title"] = title }
            if let link = Self.looseLeaf(item["link"])?.json { news["link"] = link }
            if let publisher = Self.looseLeaf(item["publisher"])?.json {
                news["publisher"] = publisher
            }
            items.append(news)
        }
        return items
    }

    /// `getNews`: the deduplicated, newest-first feed of `GET /api/market/news`. A symbol
    /// whose search fails is dropped, as the settled promise filter does.
    func getNews(_ symbols: String, count: String?) async -> [String: JSONValue] {
        let querySymbols = symbols.isEmpty ? "SPY,QQQ,DIA" : symbols
        let newsCount = Self.newsCount(count)

        let requested = querySymbols.split(separator: ",", omittingEmptySubsequences: false)
            .map { TextWhitespace.trim(String($0)) }
            .prefix(10)
        // `Promise.allSettled(symbols.map(search))`: the searches run together, so one slow
        // symbol does not hold back the rest (Astra audit-102 #78), and the feed keeps the
        // symbols' order before the dedup and the sort.
        let yahoo = self.yahoo
        let perSymbol = await withTaskGroup(of: (Int, [[String: JSONValue]]).self) { group in
            for (index, symbol) in requested.enumerated() {
                group.addTask {
                    (
                        index,
                        await DiagnosticLog.shared.attempt("news \(symbol)") {
                            try await Self.newsItems(yahoo: yahoo, symbol: symbol, newsCount: newsCount)
                        } ?? []
                    )
                }
            }
            var settled = [[[String: JSONValue]]](repeating: [], count: requested.count)
            for await (index, items) in group { settled[index] = items }
            return settled
        }
        let allNews = perSymbol.flatMap { $0 }

        var seen = Set<String?>()
        var articles: [[String: JSONValue]] = []
        for item in allNews {
            let title = item["title"]?.stringValue
            if seen.contains(title) { continue }
            seen.insert(title)
            articles.append(item)
        }
        articles.sort { item, other in
            let a = item["publishedAt"]?.doubleValue ?? 0
            let b = other["publishedAt"]?.doubleValue ?? 0
            return b < a
        }
        // `.slice(0, newsCount)`: a negative end counts back from the end (`?count=-1` drops
        // the last article); `prefix` would trap on it.
        let end = newsCount < 0 ? max(articles.count + newsCount, 0) : newsCount
        let capped = Array(articles.prefix(end))
        let items = capped.map { JSONValue.object($0) }
        return [
            "items": .array(items),
            "total": .int(items.count),
        ]
    }

    /// The news `publishedAt`: null for a null, empty or raw-zero publish time, the Date
    /// the coercion built otherwise (a Date's milliseconds, or `new Date(text)` for the
    /// strings the coercion left alone — an Invalid Date answers null, as `JSON.stringify`
    /// writes NaN).
    static func publishedAt(_ value: WireValue?) -> JSONValue {
        switch value {
        case nil, .null, .string(""):
            return .null
        case .number(let number):
            return .double(number)
        case .string(let text):
            if let ms = Self.parsedDate(text) { return .double(ms) }
            return .null
        case .bool?, .array?, .object?:
            return .null
        }
    }
}
