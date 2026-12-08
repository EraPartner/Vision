import Foundation

/// One yahoo-finance2 failure (`new Error(...)` the modules throw).
struct YahooError: Error, Sendable {
    let message: String

    init(_ message: String) { self.message = message }
}

/// `services/prices/yahooClient.ts`'s `getYahooClient()` and the yahoo-finance2 calls Vision
/// makes through it: `chart()` (`module-chart.js` with the `return: "array"` transform) for a
/// symbol's daily bars and `quote()` for a batch of live quotes. Only the observable surface
/// is ported: the URLs the module composes (`query2.finance.yahoo.com`, the module's parameter
/// order, `URLSearchParams` encoding, `Math.floor(date/1000)` periods) and the result shapes
/// (`{ meta, quotes }` and the quote array), so an answer served for the composed URL under
/// the TypeScript backend replays identically against this client. The lib's cookie jar and
/// consent-redirect crumb chase are reduced to the screen visit (cookies stay in the ephemeral
/// session), the `getcrumb` read and the `crumb` parameter: any fetch failure fails the call
/// exactly as an unreachable host fails the TypeScript one, and the quote batch needs its
/// crumb first, so a corpus that does not stub crumb URLs keeps the per-symbol chart
/// fallback the batch failure triggers there.
struct YahooClient: Sendable {
    /// `YF_QUERY_HOST`.
    static let queryHost = "query2.finance.yahoo.com"

    /// The header the consent cookies arrive on.
    static let cookieHeader = "set-cookie"

    /// The `{ raw }` epoch-seconds wrapper the date-time coercion reads.
    static let rawKey = "raw"
    static let fetchTimeout = 15.0

    private let fetcher: any ProviderFetching

    init(fetcher: any ProviderFetching) {
        self.fetcher = fetcher
    }

    // MARK: - chart()

    /// `urlSearchParams` serialization of `application/x-www-form-urlencoded`: space is `+`
    /// and only `A–Z a–z 0–9 * - . _` stay literal.
    private static func formEncoded(_ text: String) -> String {
        var out = ""
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: " "): out += "+"
            case UInt8(ascii: "*"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"):
                out.append(Character(UnicodeScalar(byte)))
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"):
                out.append(Character(UnicodeScalar(byte)))
            default:
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// `yahooFinance.chart(symbol, { period1, period2?, interval: "1d", includePrePost: false })`:
    /// the module's `transformWith` (the second date defaults to now, `Date`s become
    /// `Math.floor(ms / 1000)`, equal periods throw) then the `return: "array"` result shape.
    func chart(
        symbol: String, period1Ms: Double, period2Ms: Double?, nowMs: Double, interval: String = "1d"
    ) async throws -> WireValue {
        let period1 = Int((period1Ms / 1000).rounded(.down))
        let period2 = Int(((period2Ms ?? nowMs) / 1000).rounded(.down))
        if period1 == period2 {
            throw YahooError(
                "yahooFinance.chart() options `period1` and `period2` cannot share the same value.")
        }
        // `https://${YF_QUERY_HOST}/v8/finance/chart/` + symbol, with the module's defaults in
        // their declared order and the override dates appended by the transform.
        let params: [(String, String)] = [
            ("useYfid", "true"), ("interval", interval), ("includePrePost", "false"),
            ("events", "div|split|earn"), ("lang", "en-US"), ("period1", String(period1)),
            ("period2", String(period2)),
        ]
        let query = params.map { Self.formEncoded($0.0) + "=" + Self.formEncoded($0.1) }
            .joined(separator: "&")
        let urlString = "https://\(Self.queryHost)/v8/finance/chart/\(symbol)?\(query)"

        guard let url = URL(string: urlString),
            let response = try? await fetcher.get(url, timeout: Self.fetchTimeout)
        else { throw YahooError("fetch failed: \(urlString)") }
        guard let body = WireValue.parse(response.body)?.objectValue, let chartBody = body["chart"]?.objectValue else {
            throw YahooError("Unexpected result: undefined")
        }
        guard let chart = chartBody["result"]?.arrayValue?.first else {
            throw YahooError("Unexpected result: \(body["chart"]?.jsonText ?? "undefined")")
        }

        // The module's result transform: no timestamp means exactly one empty quote object
        // (an odd answer throws), otherwise the indicator rows pair with the timestamps.
        guard let timestamps = chart["timestamp"]?.arrayValue else {
            let quote = chart["indicators"]?.objectValue?["quote"]?.arrayValue ?? []
            if quote.count != 1 {
                throw YahooError("No timestamp with quotes.length !== 1, please report with your query")
            }
            if let first = quote.first?.objectValue, !first.isEmpty {
                throw YahooError(
                    "No timestamp with unexpected quote, please report with your query\(WireValue.object(first).jsonText)")
            }
            return .object(WireObject([("meta", chart["meta"] ?? .null), ("quotes", .array([]))]))
        }

        let indicator = chart["indicators"]?.objectValue?["quote"]?
            .arrayValue?.first?.objectValue
        // The bars' `high` column decides the count check the module makes before building.
        let highs = indicator?["high"]?.arrayValue
        if let highs, highs.count != timestamps.count {
            throw YahooError(
                "Timestamp count mismatch, please report this with the query you used")
        }
        var quotes: [WireValue] = []
        for (index, timestamp) in timestamps.enumerated() {
            var bar = WireObject()
            bar["date"] = .number(timestamp.wireNumber * 1000)
            for field in ["high", "volume", "open", "low", "close"] {
                // A column shorter than the timestamps reads `undefined` past its end, as the
                // module's `quote[field][i]` does, instead of trapping.
                let column = indicator?[field]?.arrayValue ?? []
                bar[field] = column.indices.contains(index) ? column[index] : .null
            }
            quotes.append(.object(bar))
        }
        return .object(WireObject([("meta", chart["meta"] ?? .null), ("quotes", .array(quotes))]))
    }

    // MARK: - quote()

    /// `yahooFinance.quote(symbols)`: the crumb the v7 endpoint needs is chased first (its own
    /// fetch fails the call when unreachable), then `quoteResponse.result` filtered of
    /// `quoteType: "NONE"`.
    func quote(symbols: [String], nowMs: Double) async throws -> WireValue {
        let crumb = try await self.crumb()
        guard let url = URL(
            string: "https://\(Self.queryHost)/v7/finance/quote?symbols=\(Self.formEncoded(symbols.joined(separator: ",")))"
                + "&crumb=\(Self.formEncoded(crumb))"
        ), let response = try? await fetcher.get(url, timeout: Self.fetchTimeout)
        else { throw YahooError("quote fetch failed") }
        guard let body = WireValue.parse(response.body)?.objectValue else {
            throw YahooError("Unexpected result: undefined")
        }
        guard let results = body["quoteResponse"]?.objectValue?["result"]?.arrayValue else {
            throw YahooError("Unexpected result: \(body["quoteResponse"]?.jsonText ?? "undefined")")
        }
        return .array(results.filter { $0.objectValue?["quoteType"] != WireValue.string("NONE") })
    }

    /// `getCrumb` of the lib: the cookie page (whose set-cookie header the session's consent
    /// cookies come from) then the `getcrumb` read, per call — the lib refetches whenever the
    /// jar holds no unexpired cookie, which is every call against a stub without cookies.
    private func crumb() async throws -> String {
        guard let crumbURL = URL(string: "https://finance.yahoo.com/quote/AAPL") else {
            throw YahooError("the crumb URL is not a URL")
        }
        // The screen sets the session's consent cookies; a visit that yields none is the
        // lib's `No set-cookie header present` failure. `getcrumb` answers the crumb for
        // them as plain text, and the quote request must carry it. An unreachable host
        // surfaces as the fetch's own rejection (`fetch failed: <url>`), as it does through
        // the lib.
        guard let page = try? await fetcher.get(crumbURL, timeout: Self.fetchTimeout) else {
            throw YahooError("fetch failed: \(crumbURL.absoluteString)")
        }
        let hasCookie = page.headers.keys.contains { $0.lowercased() == Self.cookieHeader }
        guard hasCookie else {
            throw YahooError(
                "No set-cookie header present in Yahoo's response.  Something must have "
                    + "changed, please report.")
        }
        guard let getCrumbURL = URL(string: "https://query1.finance.yahoo.com/v1/test/getcrumb") else {
            throw YahooError("the crumb URL is not a URL")
        }
        guard let answer = try? await fetcher.get(getCrumbURL, timeout: Self.fetchTimeout) else {
            throw YahooError("fetch failed: \(getCrumbURL.absoluteString)")
        }
        let text = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard answer.ok, !text.isEmpty, !text.contains("<") else { throw YahooError("Could not get crumb") }
        return text
    }

    // MARK: - search()

    /// `yahooFinance.search(query, { quotesCount, newsCount }, NO_VALIDATE)`: the merged
    /// query options in the module defaults' order with the runtime `q` last, and the
    /// result schema's date-time coercion of `news[].providerPublishTime` applied in place
    /// (a number and a `{ raw }` object become dates of their seconds, a date-shaped string
    /// a date, anything else stays as it was — `validateResult: false` only suppresses the
    /// throw the coercion errors would raise).
    func search(query: String, quotesCount: Int, newsCount: Int) async throws -> WireValue {
        let params: [(String, String)] = [
            ("lang", "en-US"), ("region", "US"), ("quotesCount", String(quotesCount)),
            ("newsCount", String(newsCount)), ("enableFuzzyQuery", "false"),
            ("quotesQueryId", "tss_match_phrase_query"),
            ("multiQuoteQueryId", "multi_quote_single_token_query"),
            ("newsQueryId", "news_cie_vespa"), ("enableCb", "true"), ("enableNavLinks", "true"),
            ("enableEnhancedTrivialQuery", "true"), ("q", query),
        ]
        let urlString = "https://\(Self.queryHost)/v1/finance/search?"
            + params.map { Self.formEncoded($0.0) + "=" + Self.formEncoded($0.1) }.joined(separator: "&")
        guard let url = URL(string: urlString),
            let response = try? await fetcher.get(url, timeout: Self.fetchTimeout)
        else { throw YahooError("fetch failed: \(urlString)") }
        guard var body = WireValue.parse(response.body)?.objectValue else {
            throw YahooError("Yahoo search returned no result")
        }
        var news = body["news"]?.arrayValue ?? []
        for index in news.indices {
            guard var item = news[index].objectValue else { continue }
            item["providerPublishTime"] = Self.coercedDateTime(item["providerPublishTime"])
            news[index] = .object(item)
        }
        body["news"] = .array(news)
        return .object(body)
    }

    /// The `date-time` coercion of `validateAndCoerceTypes` for one leaf: `nil` for the
    /// `{}` an object-shaped null becomes, a date value for the shapes the coercion
    /// accepts, and the untouched leaf for everything else (whose coercion error the
    /// suppressed validation would have raised).
    static func coercedDateTime(_ value: WireValue?) -> WireValue? {
        switch value {
        case nil, .null:
            return value ?? .null
        case .number(let number):
            return .number(number * 1000)
        case .object(let object):
            if object.entries.isEmpty { return .null }
            for (key, raw) in object.entries where key == Self.rawKey {
                if case .number(let number) = raw { return .number(number * 1000) }
            }
            return value
        case .string:
            // Both accepted shapes and the leftovers reach `new Date(value)` unchanged.
            return value
        default:
            return value
        }
    }

    /// The two string shapes the date-time coercion accepts.
    static func dateTimeText(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        func digits(_ range: Range<Int>) -> Bool {
            range.allSatisfy { (48...57).contains(bytes[$0]) }
        }
        guard bytes.count == 10 || bytes.count == 20, digits(0..<4), bytes[4] == 45,
            digits(5..<7), bytes[7] == 45, digits(8..<10)
        else { return false }
        if bytes.count == 10 { return true }
        return bytes[10] == 84 && digits(11..<13) && bytes[13] == 58 && digits(14..<16)
            && bytes[16] == 58 && digits(17..<19) && bytes[19] == 90
    }

    // MARK: - quoteSummary()

    /// `yahooFinance.quoteSummary(symbol, { modules }, NO_VALIDATE)`: the crumb chase, the
    /// module's merged options (`formatted=false`, the joined modules), and the result
    /// transform (`quoteSummary.result[0]`, nil when the array holds nothing). The
    /// history's `epochGradeDate` carries the date-time coercion.
    func quoteSummary(symbol: String, modules: [String]) async throws -> WireValue? {
        let crumb = try await self.crumb()
        let params: [(String, String)] = [
            ("formatted", "false"), ("modules", modules.joined(separator: ",")), ("crumb", crumb),
        ]
        let urlString = "https://\(Self.queryHost)/v10/finance/quoteSummary/\(symbol)?"
            + params.map { Self.formEncoded($0.0) + "=" + Self.formEncoded($0.1) }.joined(separator: "&")
        guard let url = URL(string: urlString),
            let response = try? await fetcher.get(url, timeout: Self.fetchTimeout)
        else { throw YahooError("fetch failed: \(urlString)") }
        guard let body = WireValue.parse(response.body)?.objectValue else {
            throw YahooError("Unexpected result: undefined")
        }
        guard let summary = body["quoteSummary"]?.objectValue else {
            throw YahooError("Unexpected result: \(body.jsonText)")
        }
        guard var first = summary["result"]?.arrayValue?.first?.objectValue else { return nil }
        if var history = first["upgradeDowngradeHistory"]?.objectValue?["history"]?.arrayValue {
            for index in history.indices {
                guard var item = history[index].objectValue else { continue }
                item["epochGradeDate"] = Self.coercedDateTime(item["epochGradeDate"])
                history[index] = .object(item)
            }
            first["upgradeDowngradeHistory"] = .object(WireObject([("history", .array(history))]))
        }
        return .object(first)
    }
}
