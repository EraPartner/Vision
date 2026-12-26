import Foundation
import VisionNativeCore

/// The five keyed research adapters of `services/research/adapters/` (ADR-079, ADR-082):
/// Twelve Data, Finnhub, Financial Modeling Prep, Alpha Vantage and FRED, ported for Astra
/// audit-102 #70. Each method returns the TypeScript adapter's normalized shape, with an
/// `undefined` field left out of the object. A missing key throws `requireProviderKey`'s
/// `<ENV_VAR> not configured`; the aggregator treats any throw as "provider down" and falls
/// through to the next provider.
///
/// The tolerant zod schemas of `schemas.ts` read as: `looseString` keeps a string or null
/// and drops anything else, `numish` is `num()`, `looseArray` skips non-object rows and
/// reads a non-array as empty, and a failed `parseOr` yields the caller's fallback.
struct KeyedResearchContext: Sendable {
    let fetcher: any ProviderFetching
    let keys: ResearchProviderKeyService
    /// `Date.now()`, in milliseconds.
    let clock: @Sendable () async -> Double

    /// `DEFAULT_TIMEOUT_MS` and `MAX_BYTES` of `httpClient.ts`.
    static let timeout: TimeInterval = 8
    static let maxLength = 5 * 1024 * 1024

    /// `requireProviderKey(provider)`.
    func key(_ provider: String) throws -> String {
        let envVar = ResearchProviderKeysArea.providers.first { $0.provider == provider }?.envVar ?? provider
        guard let key = keys.providerKey(provider), !key.isEmpty else {
            throw YahooError("\(envVar) not configured")
        }
        return key
    }

    /// `getJson`: a GET that fails on a non-2xx answer, a body over the size cap, or text
    /// that is not JSON. The URL carries the API key, so no message repeats it.
    func getJson(_ urlString: String) async throws -> WireValue {
        guard let url = URL(string: urlString) else { throw YahooError("Invalid URL") }
        let response: ProviderResponse
        do {
            response = try await fetcher.get(url, timeout: Self.timeout)
        } catch let blocked as NetworkBlockedError {
            throw blocked
        } catch {
            throw YahooError((error as? any ProviderFailure)?.failureMessage ?? "fetch failed")
        }
        guard response.ok else { throw YahooError("HTTP \(response.status)") }
        let text = response.text
        if text.utf16.count > Self.maxLength { throw YahooError("response exceeded size cap") }
        guard let parsed = WireValue.parse(text) else { throw YahooError("JSON parse error") }
        return parsed
    }

    /// `encodeURIComponent`.
    static func encoded(_ text: String) -> String { PricesArea.requestEncoded(text) }
}

/// The JSON leaf readers the adapters share.
enum ResearchLeaf {
    /// `looseString`: a string or null stays, anything else is undefined.
    static func loose(_ value: WireValue?) -> WireValue? {
        switch value {
        case .string?, .null?: return value
        case .bool?, .number?, .array?, .object?, nil: return nil
        }
    }

    /// The text of a `looseString` leaf, nil for null or undefined.
    static func text(_ value: WireValue?) -> String? { value?.stringValue }

    /// `a || b` over `looseString` leaves: the first non-empty string, else the last value.
    static func or(_ values: WireValue?...) -> WireValue? {
        for value in values.dropLast() {
            if let text = loose(value)?.stringValue, !text.isEmpty { return .string(text) }
        }
        return values.last.flatMap { loose($0) }
    }

    /// `a ?? b`: the first value that is neither null nor undefined.
    static func coalesce(_ values: WireValue?...) -> WireValue? {
        values.first { $0 != nil && $0 != .null } ?? values.last ?? nil
    }

    /// `numish` / `num()`.
    static func num(_ value: WireValue?) -> Double? { MacroCatalog.num(value) }

    /// JavaScript truthiness of a JSON value (`undefined` is falsy).
    static func truthy(_ value: WireValue?) -> Bool {
        switch value {
        case nil, .null?: return false
        case .bool(let flag)?: return flag
        case .number(let number)?: return number != 0 && !number.isNaN
        case .string(let text)?: return !text.isEmpty
        case .array?, .object?: return true
        }
    }

    /// `isRecord`: a non-null, non-array object.
    static func record(_ value: WireValue?) -> WireObject? { value?.objectValue }

    /// `looseArray(z.looseObject(...))`: the object rows of an array, nothing otherwise.
    static func rows(_ value: WireValue?) -> [WireObject] {
        value?.arrayValue?.compactMap(\.objectValue) ?? []
    }

    /// A number as `JSON.stringify` writes it: NaN and the infinities are null.
    static func json(_ number: Double) -> WireValue { number.isFinite ? .number(number) : .null }

    /// `Date.parse(text)`, nil for NaN.
    static func dateParse(_ text: String) -> Double? { MacroCatalog.parsed(text) }

    /// `Array.prototype.slice(0, end)`.
    static func prefix<T>(_ items: [T], _ end: Int) -> [T] {
        let stop = end < 0 ? max(0, items.count + end) : min(end, items.count)
        return Array(items.prefix(stop))
    }

    /// `makeChartRangeMap` over `CHART_RANGE_KEYS` and `lookup(map, range) ?? map["1mo"]`.
    static func chartRange<T>(_ values: [T], _ range: String?) -> T {
        let keys = ["1d", "5d", "1mo", "3mo", "6mo", "1y", "2y", "5y", "max"]
        let index = keys.firstIndex(of: range ?? "1mo") ?? 2
        return values[index]
    }
}

/// An object builder that leaves out `undefined` fields, as `JSON.stringify` does.
struct ResearchShape {
    var object = WireObject()

    mutating func put(_ key: String, _ value: WireValue?) {
        if let value { object[key] = value }
    }

    mutating func put(_ key: String, _ number: Double?) {
        if let number { object[key] = ResearchLeaf.json(number) }
    }

    mutating func put(_ key: String, _ text: String) { object[key] = .string(text) }
}

// MARK: - twelveDataAdapter.ts

enum TwelveDataAdapter {
    static let base = "https://api.twelvedata.com"

    /// `assertOk`: `{ status: "error", message }` is the provider's failure.
    private static func assertOk(_ payload: WireValue) throws -> WireValue {
        if let record = ResearchLeaf.record(payload), record["status"] == .string("error") {
            let message = record["message"]
            throw YahooError(
                ResearchLeaf.truthy(message) ? MacroCatalog.valueText(message) : "twelve_data error")
        }
        return payload
    }

    static func search(_ context: KeyedResearchContext, _ query: String) async throws -> WireObject {
        let url =
            "\(base)/symbol_search?symbol=\(KeyedResearchContext.encoded(query))&outputsize=8&apikey=\(try context.key("twelve_data"))"
        let payload = try assertOk(try await context.getJson(url))
        let items = ResearchLeaf.rows(ResearchLeaf.record(payload)?["data"]).map { row -> WireValue in
            var item = ResearchShape()
            item.put("symbol", ResearchLeaf.loose(row["symbol"]))
            item.put("name", ResearchLeaf.or(row["instrument_name"], row["symbol"]))
            item.put("type", ResearchLeaf.or(row["instrument_type"], .string("UNKNOWN")))
            item.put("exchange", ResearchLeaf.or(row["exchange"], .string("")))
            return .object(item.object)
        }
        return WireObject([("items", .array(items))])
    }

    static func quote(_ context: KeyedResearchContext, _ symbol: String) async throws -> WireObject {
        let url = "\(base)/quote?symbol=\(KeyedResearchContext.encoded(symbol))&apikey=\(try context.key("twelve_data"))"
        let payload = try assertOk(try await context.getJson(url))
        if payload == .null { throw YahooError("twelve_data: empty quote response") }
        let q = ResearchLeaf.record(payload) ?? WireObject()
        let week = q["fifty_two_week"]?.objectValue ?? WireObject()
        var out = ResearchShape()
        out.put("symbol", ResearchLeaf.or(q["symbol"], .string(symbol)))
        out.put("name", ResearchLeaf.or(q["name"], .string(symbol)))
        out.put("price", ResearchLeaf.num(q["close"]))
        out.put("change", ResearchLeaf.num(q["change"]))
        out.put("changePercent", ResearchLeaf.num(q["percent_change"]))
        out.put("currency", ResearchLeaf.loose(q["currency"]))
        out.put("exchange", ResearchLeaf.loose(q["exchange"]))
        out.put("type", ResearchLeaf.loose(q["type"]))
        out.put("open", ResearchLeaf.num(q["open"]))
        out.put("dayHigh", ResearchLeaf.num(q["high"]))
        out.put("dayLow", ResearchLeaf.num(q["low"]))
        out.put("prevClose", ResearchLeaf.num(q["previous_close"]))
        out.put("volume", ResearchLeaf.num(q["volume"]))
        out.put("avgVolume", ResearchLeaf.num(q["average_volume"]))
        out.put("high52w", ResearchLeaf.num(week["high"]))
        out.put("low52w", ResearchLeaf.num(week["low"]))
        return out.object
    }

    static func chart(_ context: KeyedResearchContext, _ symbol: String, range: String?) async throws -> WireObject {
        let outputsize = ResearchLeaf.chartRange([2, 7, 23, 66, 130, 260, 520, 1300, 5000], range)
        let url =
            "\(base)/time_series?symbol=\(KeyedResearchContext.encoded(symbol))&interval=1day&outputsize=\(outputsize)&apikey=\(try context.key("twelve_data"))"
        let payload = try assertOk(try await context.getJson(url))
        let body = ResearchLeaf.record(payload)
        let meta = body?["meta"]?.objectValue ?? WireObject()
        var points: [WireValue] = []
        for row in ResearchLeaf.rows(body?["values"]) {
            let datetime = ResearchLeaf.loose(row["datetime"]).map(MacroCatalog.valueText) ?? "undefined"
            guard let time = ResearchLeaf.dateParse("\(datetime)T00:00:00Z"),
                let close = ResearchLeaf.num(row["close"])
            else { continue }
            var point = ResearchShape()
            point.put("time", time)
            point.put("close", close)
            point.put("high", ResearchLeaf.num(row["high"]))
            point.put("low", ResearchLeaf.num(row["low"]))
            point.put("volume", ResearchLeaf.num(row["volume"]))
            points.append(.object(point.object))
        }
        // Twelve Data answers newest first; the chart reads oldest first.
        var out = ResearchShape()
        out.put("symbol", ResearchLeaf.or(meta["symbol"], .string(symbol)))
        out.put("currency", ResearchLeaf.loose(meta["currency"]))
        out.put("points", .array(points.reversed()))
        return out.object
    }
}

// MARK: - finnhubAdapter.ts

enum FinnhubAdapter {
    static let base = "https://finnhub.io/api/v1"
    static let dayMs = 86_400_000.0

    static func search(_ context: KeyedResearchContext, _ query: String) async throws -> WireObject {
        let data = try await context.getJson(
            "\(base)/search?q=\(KeyedResearchContext.encoded(query))&token=\(try context.key("finnhub"))")
        let rows = ResearchLeaf.prefix(ResearchLeaf.rows(ResearchLeaf.record(data)?["result"]), 8)
        let items = rows.map { row -> WireValue in
            var item = ResearchShape()
            item.put("symbol", ResearchLeaf.loose(row["symbol"]))
            item.put("name", ResearchLeaf.or(row["description"], row["symbol"]))
            item.put("type", ResearchLeaf.or(row["type"], .string("UNKNOWN")))
            item.put("exchange", "")
            return .object(item.object)
        }
        return WireObject([("items", .array(items))])
    }

    static func quote(_ context: KeyedResearchContext, _ symbol: String) async throws -> WireObject {
        let data = try await context.getJson(
            "\(base)/quote?symbol=\(KeyedResearchContext.encoded(symbol))&token=\(try context.key("finnhub"))")
        if data == .null { throw YahooError("finnhub: empty quote response") }
        let q = ResearchLeaf.record(data) ?? WireObject()
        var out = ResearchShape()
        out.put("symbol", symbol)
        out.put("name", symbol)
        out.put("price", ResearchLeaf.num(q["c"]))
        out.put("change", ResearchLeaf.num(q["d"]))
        out.put("changePercent", ResearchLeaf.num(q["dp"]))
        out.put("open", ResearchLeaf.num(q["o"]))
        out.put("dayHigh", ResearchLeaf.num(q["h"]))
        out.put("dayLow", ResearchLeaf.num(q["l"]))
        out.put("prevClose", ResearchLeaf.num(q["pc"]))
        return out.object
    }

    static func chart(_ context: KeyedResearchContext, _ symbol: String, range: String?) async throws -> WireObject {
        let days = ResearchLeaf.chartRange([1.0, 5, 31, 93, 186, 366, 731, 1827, 7300], range)
        let to = (await context.clock() / 1000).rounded(.down)
        let from = to - days * 86_400
        let data = try await context.getJson(
            "\(base)/stock/candle?symbol=\(KeyedResearchContext.encoded(symbol))&resolution=D&from=\(Int(from))&to=\(Int(to))&token=\(try context.key("finnhub"))"
        )
        var out = ResearchShape()
        out.put("symbol", symbol)
        guard let candles = ResearchLeaf.record(data), candles["s"] == .string("ok") else {
            out.put("points", .array([]))
            return out.object
        }
        func column(_ key: String) -> [WireValue] { candles[key]?.arrayValue ?? [] }
        let close = column("c")
        let high = column("h")
        let low = column("l")
        let volume = column("v")
        func at(_ values: [WireValue], _ index: Int) -> WireValue? { index < values.count ? values[index] : nil }
        let points = column("t").enumerated().map { index, stamp -> WireValue in
            var point = ResearchShape()
            point.put("time", ResearchLeaf.json(stamp.wireNumber * 1000))
            point.put("close", ResearchLeaf.num(at(close, index)))
            point.put("high", ResearchLeaf.num(at(high, index)))
            point.put("low", ResearchLeaf.num(at(low, index)))
            point.put("volume", ResearchLeaf.num(at(volume, index)))
            return .object(point.object)
        }
        out.put("points", .array(points))
        return out.object
    }

    static func fundamentals(_ context: KeyedResearchContext, _ symbol: String) async throws -> WireObject {
        let data = try await context.getJson(
            "\(base)/stock/metric?symbol=\(KeyedResearchContext.encoded(symbol))&metric=all&token=\(try context.key("finnhub"))"
        )
        let m = ResearchLeaf.record(data)?["metric"]?.objectValue ?? WireObject()
        // Finnhub reports most ratios as percentages; the contract reads fractions.
        func pct(_ value: WireValue?) -> Double? { ResearchLeaf.num(value).map { $0 / 100 } }
        func num(_ keys: String...) -> Double? { ResearchLeaf.num(firstPresent(keys)) }
        func firstPresent(_ keys: [String]) -> WireValue? {
            keys.lazy.compactMap { m[$0] }.first { $0 != .null } ?? keys.last.flatMap { m[$0] }
        }
        var out = ResearchShape()
        out.put("symbol", symbol)
        out.put("name", symbol)
        out.put("marketCap", num("marketCapitalization"))
        out.put("pe", num("peTTM", "peBasicExclExtraTTM"))
        out.put("pegRatio", num("pegTTM"))
        out.put("dividendYield", pct(m["dividendYieldIndicatedAnnual"]))
        out.put("payoutRatio", pct(firstPresent(["payoutRatioTTM", "payoutRatioAnnual"])))
        out.put("eps", num("epsTTM"))
        out.put("beta", num("beta"))
        out.put("priceToBook", num("pbAnnual", "pbQuarterly"))
        out.put("profitMargin", pct(m["netProfitMarginTTM"]))
        out.put("grossMargin", pct(m["grossMarginTTM"]))
        out.put("operatingMargin", pct(m["operatingMarginTTM"]))
        out.put("revenue", num("revenuePerShareTTM"))
        out.put("revenueGrowth", pct(firstPresent(["revenueGrowthTTMYoy", "revenueGrowthQuarterlyYoy"])))
        out.put("earningsGrowth", pct(m["epsGrowthTTMYoy"]))
        out.put("returnOnEquity", pct(m["roeTTM"]))
        out.put("debtToEquity", num("totalDebt/totalEquityAnnual", "totalDebt/totalEquityQuarterly"))
        out.put("currentRatio", num("currentRatioAnnual", "currentRatioQuarterly"))
        out.put("quickRatio", num("quickRatioAnnual", "quickRatioQuarterly"))
        out.put("interestCoverage", num("netInterestCoverageTTM", "netInterestCoverageAnnual"))
        return out.object
    }

    static func analyst(_ context: KeyedResearchContext, _ symbol: String) async throws -> WireObject {
        let recs = try await context.getJson(
            "\(base)/stock/recommendation?symbol=\(KeyedResearchContext.encoded(symbol))&token=\(try context.key("finnhub"))"
        )
        let latestRaw = recs.arrayValue?.first
        let consensus: [(String, Double)]? = ResearchLeaf.truthy(latestRaw)
            ? ["strongBuy", "buy", "hold", "sell", "strongSell"].map { key in
                (key, ResearchLeaf.num(latestRaw?.objectValue?[key]) ?? 0)
            }
            : nil
        // Price targets are tier-gated: best effort.
        let targets = (try? await context.getJson(
            "\(base)/stock/price-target?symbol=\(KeyedResearchContext.encoded(symbol))&token=\(try context.key("finnhub"))"
        )).flatMap(ResearchLeaf.record) ?? WireObject()
        var out = ResearchShape()
        out.put("symbol", symbol)
        if let consensus {
            out.put("consensus", .object(WireObject(consensus.map { ($0, ResearchLeaf.json($1)) })))
        }
        out.put("targetMean", ResearchLeaf.num(targets["targetMean"]))
        out.put("targetHigh", ResearchLeaf.num(targets["targetHigh"]))
        out.put("targetLow", ResearchLeaf.num(targets["targetLow"]))
        out.put("numberOfAnalysts", consensus.map { $0.reduce(0) { $0 + $1.1 } })
        out.put("recentActions", .array([]))
        return out.object
    }

    static func news(_ context: KeyedResearchContext, _ symbol: String, count: Int?) async throws -> WireObject {
        let to = await context.clock()
        let from = to - 30 * dayMs
        let fromText = (try PriceHistory.dateOnly(from)) ?? ""
        let toText = (try PriceHistory.dateOnly(to)) ?? ""
        let rows = try await context.getJson(
            "\(base)/company-news?symbol=\(KeyedResearchContext.encoded(symbol))&from=\(fromText)&to=\(toText)&token=\(try context.key("finnhub"))"
        )
        let articles = ResearchLeaf.prefix(ResearchLeaf.rows(rows), count ?? 20).map { row -> WireValue in
            var article = ResearchShape()
            article.put("title", ResearchLeaf.loose(row["headline"]))
            article.put("link", ResearchLeaf.loose(row["url"]))
            article.put("publisher", ResearchLeaf.loose(row["source"]))
            if let datetime = ResearchLeaf.num(row["datetime"]), datetime != 0 {
                article.put("publishedAt", datetime * 1000)
            }
            if let image = ResearchLeaf.text(row["image"]), !image.isEmpty {
                article.put("thumbnail", image)
            }
            article.put("relatedSymbols", .array([.string(symbol)]))
            return .object(article.object)
        }
        return WireObject([("articles", .array(articles))])
    }
}

// MARK: - fmpAdapter.ts

enum FMPAdapter {
    static let base = "https://financialmodelingprep.com/stable"

    /// `first`: an array's first element, undefined otherwise.
    private static func first(_ value: WireValue?) -> WireValue? { value?.arrayValue?.first }

    static func search(_ context: KeyedResearchContext, _ query: String) async throws -> WireObject {
        let key = try context.key("fmp")
        let enc = KeyedResearchContext.encoded(query)
        // Stable split the legacy search into ticker and name lookups; both are merged.
        async let bySymbol = try? context.getJson("\(base)/search-symbol?query=\(enc)&limit=8&apikey=\(key)")
        async let byName = try? context.getJson("\(base)/search-name?query=\(enc)&limit=8&apikey=\(key)")
        let rows = ResearchLeaf.rows(await bySymbol) + ResearchLeaf.rows(await byName)
        var seen = Set<String>()
        var items: [WireValue] = []
        for row in rows {
            guard let symbol = ResearchLeaf.text(row["symbol"]), !symbol.isEmpty, !seen.contains(symbol) else {
                continue
            }
            seen.insert(symbol)
            var item = ResearchShape()
            item.put("symbol", symbol)
            item.put("name", ResearchLeaf.or(row["name"], .string(symbol)))
            item.put("type", "stock")
            item.put("exchange", ResearchLeaf.or(row["exchange"], row["exchangeFullName"], .string("")))
            items.append(.object(item.object))
        }
        return WireObject([("items", .array(items))])
    }

    static func quote(_ context: KeyedResearchContext, _ symbol: String) async throws -> WireObject {
        let raw = first(
            try await context.getJson(
                "\(base)/quote?symbol=\(KeyedResearchContext.encoded(symbol))&apikey=\(try context.key("fmp"))"))
        guard ResearchLeaf.truthy(raw) else { throw YahooError("fmp: no quote") }
        let q = ResearchLeaf.record(raw) ?? WireObject()
        var out = ResearchShape()
        out.put("symbol", ResearchLeaf.or(q["symbol"], .string(symbol)))
        out.put("name", ResearchLeaf.or(q["name"], .string(symbol)))
        out.put("price", ResearchLeaf.num(q["price"]))
        out.put("change", ResearchLeaf.num(q["change"]))
        out.put("changePercent", ResearchLeaf.num(q["changePercentage"]))
        out.put("exchange", ResearchLeaf.loose(q["exchange"]))
        out.put("open", ResearchLeaf.num(q["open"]))
        out.put("dayHigh", ResearchLeaf.num(q["dayHigh"]))
        out.put("dayLow", ResearchLeaf.num(q["dayLow"]))
        out.put("prevClose", ResearchLeaf.num(q["previousClose"]))
        out.put("volume", ResearchLeaf.num(q["volume"]))
        out.put("avgVolume", ResearchLeaf.num(q["averageVolume"]))
        out.put("high52w", ResearchLeaf.num(q["yearHigh"]))
        out.put("low52w", ResearchLeaf.num(q["yearLow"]))
        return out.object
    }

    /// Daily closes, newest first in the answer. Asked only when the user picks this provider for a
    /// chart (ADR-081): the automatic chain leaves its small day budget to the fundamentals.
    static func chart(_ context: KeyedResearchContext, _ symbol: String, range: String?) async throws -> WireObject {
        let days = ResearchLeaf.chartRange([1.0, 5, 31, 93, 186, 366, 731, 1827, 7300], range)
        let now = await context.clock()
        let from = try CalendarDays.utcDay(epochMilliseconds: Int(now - days * 86_400_000))
        let to = try CalendarDays.utcDay(epochMilliseconds: Int(now))
        let data = try await context.getJson(
            "\(base)/historical-price-eod/full?symbol=\(KeyedResearchContext.encoded(symbol))&from=\(from)&to=\(to)&apikey=\(try context.key("fmp"))"
        )
        let points = ResearchLeaf.rows(data).compactMap { row -> WireValue? in
            guard let time = ResearchLeaf.text(row["date"]).flatMap({ ResearchLeaf.dateParse("\($0)T00:00:00Z") }),
                let close = ResearchLeaf.num(row["close"])
            else { return nil }
            var point = ResearchShape()
            point.put("time", time)
            point.put("close", close)
            point.put("high", ResearchLeaf.num(row["high"]))
            point.put("low", ResearchLeaf.num(row["low"]))
            point.put("volume", ResearchLeaf.num(row["volume"]))
            return .object(point.object)
        }
        var out = ResearchShape()
        out.put("symbol", symbol)
        out.put("points", .array(points.reversed()))
        return out.object
    }

    /// One call's first row, or its failure.
    private static func firstRow(_ context: KeyedResearchContext, _ url: String) async -> Result<WireValue?, any Error> {
        do {
            return .success(first(try await context.getJson(url)))
        } catch {
            return .failure(error)
        }
    }

    static func fundamentals(_ context: KeyedResearchContext, _ symbol: String) async throws -> WireObject {
        let key = try context.key("fmp")
        let enc = KeyedResearchContext.encoded(symbol)
        // Profile and ratios are core; key metrics and growth are best-effort enrichment.
        async let profileCall = firstRow(context, "\(base)/profile?symbol=\(enc)&apikey=\(key)")
        async let ratiosCall = firstRow(context, "\(base)/ratios-ttm?symbol=\(enc)&apikey=\(key)")
        async let keyMetricsCall = firstRow(context, "\(base)/key-metrics-ttm?symbol=\(enc)&apikey=\(key)")
        async let growthCall = firstRow(context, "\(base)/financial-growth?symbol=\(enc)&limit=1&apikey=\(key)")
        let (profileResult, ratiosResult, keyMetricsResult, growthResult) =
            await (profileCall, ratiosCall, keyMetricsCall, growthCall)
        let profileRaw = (try? profileResult.get()) ?? nil
        let ratiosRaw = (try? ratiosResult.get()) ?? nil
        if !ResearchLeaf.truthy(profileRaw) && !ResearchLeaf.truthy(ratiosRaw) {
            var coreError: (any Error)?
            if case .failure(let error) = profileResult { coreError = error }
            if coreError == nil, case .failure(let error) = ratiosResult { coreError = error }
            let detail = coreError.map { " (\(($0 as? YahooError)?.message ?? String(describing: $0)))" } ?? ""
            throw YahooError("fmp: no fundamentals\(detail)")
        }
        let profile = ResearchLeaf.record(profileRaw)
        let ratios = ResearchLeaf.record(ratiosRaw)
        let keyMetrics = ResearchLeaf.record((try? keyMetricsResult.get()) ?? nil)
        let growth = ResearchLeaf.record((try? growthResult.get()) ?? nil)
        var out = ResearchShape()
        out.put("symbol", symbol)
        out.put("name", ResearchLeaf.or(profile?["companyName"], .string(symbol)))
        if let profile {
            out.put("currency", ResearchLeaf.loose(profile["currency"]))
            out.put("sector", ResearchLeaf.loose(profile["sector"]))
        }
        out.put("marketCap", ResearchLeaf.num(profile?["marketCap"]))
        out.put("pe", ResearchLeaf.num(ratios?["priceToEarningsRatioTTM"]))
        out.put("pegRatio", ResearchLeaf.num(ratios?["priceToEarningsGrowthRatioTTM"]))
        out.put("dividendYield", ResearchLeaf.num(ratios?["dividendYieldTTM"]))
        out.put("payoutRatio", ResearchLeaf.num(ratios?["dividendPayoutRatioTTM"]))
        out.put("eps", ResearchLeaf.num(ratios?["netIncomePerShareTTM"]))
        out.put("beta", ResearchLeaf.num(profile?["beta"]))
        out.put("priceToBook", ResearchLeaf.num(ratios?["priceToBookRatioTTM"]))
        out.put("profitMargin", ResearchLeaf.num(ratios?["netProfitMarginTTM"]))
        out.put("grossMargin", ResearchLeaf.num(ratios?["grossProfitMarginTTM"]))
        out.put("operatingMargin", ResearchLeaf.num(ratios?["operatingProfitMarginTTM"]))
        out.put("revenueGrowth", ResearchLeaf.num(growth?["revenueGrowth"]))
        out.put("earningsGrowth", ResearchLeaf.num(growth?["epsgrowth"]))
        out.put("returnOnEquity", ResearchLeaf.num(keyMetrics?["returnOnEquityTTM"]))
        out.put("debtToEquity", ResearchLeaf.num(ratios?["debtToEquityRatioTTM"]))
        out.put("currentRatio", ResearchLeaf.num(ratios?["currentRatioTTM"]))
        out.put("quickRatio", ResearchLeaf.num(ratios?["quickRatioTTM"]))
        out.put("interestCoverage", ResearchLeaf.num(ratios?["interestCoverageRatioTTM"]))
        out.put("fcfYield", ResearchLeaf.num(keyMetrics?["freeCashFlowYieldTTM"]))
        return out.object
    }

    static func analyst(_ context: KeyedResearchContext, _ symbol: String) async throws -> WireObject {
        let key = try context.key("fmp")
        let enc = KeyedResearchContext.encoded(symbol)
        async let targetsCall = firstRow(context, "\(base)/price-target-consensus?symbol=\(enc)&apikey=\(key)")
        async let gradesCall = try? context.getJson("\(base)/grades?symbol=\(enc)&limit=10&apikey=\(key)")
        async let consensusCall = firstRow(context, "\(base)/grades-consensus?symbol=\(enc)&apikey=\(key)")
        let targets = ResearchLeaf.record((try? await targetsCall.get()) ?? nil)
        let grades = await gradesCall
        let consensusRaw = (try? await consensusCall.get()) ?? nil
        let recentActions = ResearchLeaf.prefix(ResearchLeaf.rows(grades), 10).map { row -> WireValue in
            var action = ResearchShape()
            if let date = ResearchLeaf.text(row["date"]), !date.isEmpty {
                action.put("date", ResearchLeaf.json(ResearchLeaf.dateParse(date) ?? .nan))
            }
            action.put("firm", ResearchLeaf.loose(row["gradingCompany"]))
            action.put("toGrade", ResearchLeaf.loose(row["newGrade"]))
            action.put("fromGrade", ResearchLeaf.loose(row["previousGrade"]))
            action.put("action", ResearchLeaf.loose(row["action"]))
            return .object(action.object)
        }
        let consensus: [(String, Double)]? = ResearchLeaf.truthy(consensusRaw)
            ? ["strongBuy", "buy", "hold", "sell", "strongSell"].map { key in
                (key, ResearchLeaf.num(consensusRaw?.objectValue?[key]) ?? 0)
            }
            : nil
        var out = ResearchShape()
        out.put("symbol", symbol)
        if let consensus {
            out.put("consensus", .object(WireObject(consensus.map { ($0, ResearchLeaf.json($1)) })))
        }
        out.put(
            "targetMean",
            ResearchLeaf.num(targets?["targetConsensus"]) ?? ResearchLeaf.num(targets?["targetMedian"]))
        out.put("targetHigh", ResearchLeaf.num(targets?["targetHigh"]))
        out.put("targetLow", ResearchLeaf.num(targets?["targetLow"]))
        out.put("numberOfAnalysts", consensus.map { $0.reduce(0) { $0 + $1.1 } })
        out.put("recentActions", .array(recentActions))
        return out.object
    }
}

// MARK: - alphaVantageAdapter.ts

enum AlphaVantageAdapter {
    static let base = "https://www.alphavantage.co/query"

    /// `assertData`: a rate-limit or information answer carries no data.
    private static func assertData(_ payload: WireValue) throws -> WireValue {
        if let record = ResearchLeaf.record(payload) {
            for key in ["Note", "Information", "Error Message"] where ResearchLeaf.truthy(record[key]) {
                throw YahooError(MacroCatalog.valueText(record[key]))
            }
        }
        return payload
    }

    static func quote(_ context: KeyedResearchContext, _ symbol: String) async throws -> WireObject {
        let url =
            "\(base)?function=GLOBAL_QUOTE&symbol=\(KeyedResearchContext.encoded(symbol))&apikey=\(try context.key("alpha_vantage"))"
        let payload = try assertData(try await context.getJson(url))
        let q = ResearchLeaf.record(payload)?["Global Quote"]?.objectValue ?? WireObject()
        guard ResearchLeaf.truthy(q["05. price"]) else { throw YahooError("alpha_vantage: no quote") }
        let percent = ResearchLeaf.truthy(q["10. change percent"]) ? MacroCatalog.valueText(q["10. change percent"]) : ""
        let percentText = percent.range(of: "%").map { percent.replacingCharacters(in: $0, with: "") } ?? percent
        var out = ResearchShape()
        if let quoted = ResearchLeaf.text(q["01. symbol"]), !quoted.isEmpty {
            out.put("symbol", quoted)
        } else {
            out.put("symbol", symbol)
        }
        out.put("name", symbol)
        out.put("price", ResearchLeaf.num(q["05. price"]))
        out.put("change", ResearchLeaf.num(q["09. change"]))
        out.put("changePercent", ResearchLeaf.num(.string(percentText)))
        out.put("open", ResearchLeaf.num(q["02. open"]))
        out.put("dayHigh", ResearchLeaf.num(q["03. high"]))
        out.put("dayLow", ResearchLeaf.num(q["04. low"]))
        out.put("prevClose", ResearchLeaf.num(q["08. previous close"]))
        out.put("volume", ResearchLeaf.num(q["06. volume"]))
        return out.object
    }

    static func chart(_ context: KeyedResearchContext, _ symbol: String, range: String?) async throws -> WireObject {
        let days = ResearchLeaf.chartRange([2.0, 7, 31, 93, 186, 366, 731, 1827, 100_000], range)
        let outputsize = days > 100 ? "full" : "compact"
        let url =
            "\(base)?function=TIME_SERIES_DAILY&symbol=\(KeyedResearchContext.encoded(symbol))&outputsize=\(outputsize)&apikey=\(try context.key("alpha_vantage"))"
        let payload = try assertData(try await context.getJson(url))
        let series = ResearchLeaf.record(payload)?["Time Series (Daily)"]?.objectValue ?? WireObject()
        let cutoff = await context.clock() - days * 86_400_000
        var points: [(time: Double, point: WireObject)] = []
        for (date, value) in series.entries {
            let bar = value.objectValue ?? WireObject()
            guard let time = ResearchLeaf.dateParse("\(date)T00:00:00Z"), time >= cutoff,
                let close = ResearchLeaf.num(bar["4. close"])
            else { continue }
            var point = ResearchShape()
            point.put("time", time)
            point.put("close", close)
            point.put("high", ResearchLeaf.num(bar["2. high"]))
            point.put("low", ResearchLeaf.num(bar["3. low"]))
            point.put("volume", ResearchLeaf.num(bar["5. volume"]))
            points.append((time, point.object))
        }
        points.sort { $0.time < $1.time }
        var out = ResearchShape()
        out.put("symbol", symbol)
        out.put("points", .array(points.map { .object($0.point) }))
        return out.object
    }
}

// MARK: - fredAdapter.ts

enum FREDAdapter {
    static let base = "https://api.stlouisfed.org/fred"

    static func macroSearch(_ context: KeyedResearchContext, _ query: String) async throws -> [WireValue] {
        let url =
            "\(base)/series/search?search_text=\(KeyedResearchContext.encoded(query))"
            + "&api_key=\(try context.key("fred"))&file_type=json&limit=15&order_by=popularity&sort_order=desc"
        let data = try await context.getJson(url)
        return ResearchLeaf.rows(ResearchLeaf.record(data)?["seriess"]).compactMap { row -> WireValue? in
            guard let id = ResearchLeaf.text(row["id"]), !id.isEmpty else { return nil }
            var item = ResearchShape()
            item.put("provider", "fred")
            item.put("seriesId", id)
            item.put("title", ResearchLeaf.or(row["title"], .string(id)))
            item.put("units", nonEmpty(row["units_short"], row["units"]))
            item.put("frequency", nonEmpty(row["frequency"], row["frequency_short"]))
            item.put("source", "FRED")
            return .object(item.object)
        }
    }

    /// `a || b || undefined`: the first non-empty string.
    private static func nonEmpty(_ values: WireValue?...) -> WireValue? {
        for value in values {
            if let text = ResearchLeaf.text(value), !text.isEmpty { return .string(text) }
        }
        return nil
    }

    static func macroSeries(
        _ context: KeyedResearchContext,
        _ seriesId: String,  // lint:allow raw-id the provider's own series identifier
        range: String?
    ) async throws -> WireObject {
        let key = try context.key("fred")
        let enc = KeyedResearchContext.encoded(seriesId)
        // The full series, trimmed here and anchored on the last point (`macroRange`).
        async let observationsCall = context.getJson(
            "\(base)/series/observations?series_id=\(enc)&api_key=\(key)&file_type=json&sort_order=asc")
        async let metaCall = try? context.getJson("\(base)/series?series_id=\(enc)&api_key=\(key)&file_type=json")
        let observations = try await observationsCall
        let meta = await metaCall
        var points: [(time: Double, close: Double)] = []
        for row in ResearchLeaf.rows(ResearchLeaf.record(observations)?["observations"]) {
            guard let time = ResearchLeaf.dateParse(ResearchLeaf.text(row["date"]) ?? ""),
                let close = ResearchLeaf.num(row["value"])
            else { continue }
            points.append((time, close))
        }
        let m = ResearchLeaf.rows(ResearchLeaf.record(meta)?["seriess"]).first
        var out = ResearchShape()
        out.put("provider", "fred")
        out.put("seriesId", seriesId)
        out.put("title", ResearchLeaf.or(m?["title"], .string(seriesId)))
        out.put("units", nonEmpty(m?["units_short"], m?["units"]))
        out.put("frequency", nonEmpty(m?["frequency"]))
        out.put(
            "points",
            .array(
                MacroCatalog.trim(points, range ?? "5y").map { point in
                    .object(WireObject([("time", .number(point.time)), ("close", .number(point.close))]))
                }))
        return out.object
    }
}
