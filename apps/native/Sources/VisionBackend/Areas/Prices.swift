import Foundation
import Synchronization
import VisionNativeCore

/// The in-memory price cache and the provider client of `services/prices/priceCache.ts` and
/// `yahooClient.ts`, as one service shared by every prices route of one backend instance (the
/// TypeScript holds them at module level for the same lifetime).
final class PricesService: Sendable {
    /// `PriceCachePayload` of `priceCache.ts`: a live quote with the source that produced it, or a
    /// history series. Both as the provider quotes them: holdings in different currencies share them.
    struct Payload: Sendable {
        var quote: PriceProviders.Quote?
        var series: PricesArea.Series?
    }

    private let cache = Mutex<PriceMemoryCache<Payload>>(PriceMemoryCache())
    let yahoo: YahooClient
    let fetcher: NetworkPolicyFetcher
    /// Where the daily rates of the currencies the providers quote in come from; nil where none
    /// are fetched.
    private let rates: NetworkPolicyFetcher?
    private let feeds = FxHistoricalCache()
    /// The last run that fetched rates, and from which day each currency was asked for.
    private let rateRuns = Mutex<(last: Task<Void, Never>?, asked: [String: String])>((nil, [:]))

    init(fetcher: NetworkPolicyFetcher, rates: NetworkPolicyFetcher? = nil) {
        self.fetcher = fetcher
        self.rates = rates
        self.yahoo = YahooClient(fetcher: fetcher)
    }

    /// Stores the ECB's daily rates of `codes` from the week before `day` on, unless they are
    /// there. The holdings of a backfill all ask at once: one run follows the other, and a currency
    /// is asked for once per launch and first day.
    func completeRates(of codes: [String], from day: String, in database: BackendDatabase) async {
        guard let rates else { return }
        let run = rateRuns.withLock { runs -> Task<Void, Never>? in
            let wanted = codes.filter { code in
                code != "EUR" && runs.asked[code].map { $0 > day } ?? true  // lint:allow string-literal-compare the base currency of the stored rates
            }
            guard !wanted.isEmpty else { return runs.last }
            for code in wanted { runs.asked[code] = day }
            let before = runs.last
            let feeds = feeds
            let task = Task<Void, Never> {
                await before?.value
                do {
                    let from = try await database.run { session in
                        try session.row("SELECT add_days(?, -7) AS day", [.text(day)])?.text("day") ?? day
                    }
                    try await FxBackfill.completeLedgerRates(
                        state: feeds, deps: FxBackfill.importDeps(database, rates), onlyNew: true,
                        quoted: wanted.map { (code: $0, from: from) })
                } catch {
                    DiagnosticLog.shared.failure("rates of the quoted currencies", error)
                }
            }
            runs.last = task
            return task
        }
        await run?.value
    }

    /// `cacheGet(key)`; `Date.now()` is passed by the caller, the fixed clock under replay.
    func cached(_ key: String, now: Double) -> Payload? {
        cache.withLock { $0.get(key, now: now) }
    }

    /// `cacheSet(key, data)`.
    func store(_ key: String, _ payload: Payload, now: Double) {
        cache.withLock { $0.set(key, payload, now: now) }
    }
}

/// `routes/investments.ts` (the `POST /refresh-prices` and `GET /:id/price-history` routes),
/// `services/investmentService.ts` (`refreshPrices`, `getPriceHistory`),
/// `services/priceProviderService.ts` (`fetchLivePricesDetailed`, `fetchHistoricalPrices`)
/// and the `prices/` layer they orchestrate: the provider registry (Binance, Yahoo, custom
/// JSON behind the SSRF guard, Kinesis), `asset_price_history` persistence, and the
/// historical-rate conversion a remapped Kinesis series needs. `listInvestmentProviders` is
/// served by `InvestmentsArea`.
///
/// Bun's 60 s `investmentsCache` over these reads is not ported (ADR-270 decision 4): Swift
/// reads fresh and its refresh leaves no Bun cache stale behind. The provider-health writes
/// of `fetchLivePricesDetailed`'s task runners land in `provider_health` as Bun's do.
enum PricesArea {
    static let timeouts = (binance: 8.0, yahoo: 15.0, custom: 10.0, kinesis: 15.0)
    static let binanceBase = "https://data-api.binance.vision"
    static let kinesisBase = "https://api.kinesis.money/api/market-data/trendlines"
    static let kinesisDefaultTimeframe = 60.0
    static let kinesisDefaultFromDate = "2019-01-01T08:47:55.843Z"

    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, service: PricesService
    ) {
        backend.serve(OpenAPIOperations.RefreshInvestmentPrices.self) { _ in
            try await refresh(database: database, service: service)
        }
        backend.serve(OpenAPIOperations.GetInvestmentPriceHistory.self) { request in
            try await history(request, database: database, service: service)
        }
    }

    // MARK: - One investment as the price layer reads it (`mapInvestmentRow`'s provider columns)

    struct Investment: Sendable {
        let id: Int  // lint:allow raw-id `InvestmentRow.id`, a table id the price layer keys maps by
        /// `price_provider`, exactly as stored (nil or "" reads as "manual").
        let provider: String?
        let settings: PriceProviders.Settings
        /// `currency`, exactly as stored.
        let currency: String?
        /// `Number(current_price)`, the stored price `refreshPrices` compares against.
        let currentPrice: Double?

        init(_ row: SQLRow) throws {
            id = try row.integerId("id")
            provider = try row.optionalText("price_provider")
            settings = PriceProviders.Settings(
                name: try row.optionalText("name"),
                symbol: try row.optionalText("symbol"),
                providerID: try row.optionalText("price_provider_id"),
                url: try row.optionalText("price_provider_url"),
                latestURL: try row.optionalText("price_provider_latest_url"),
                latestPath: try row.optionalText("price_provider_latest_path"),
                historyURL: try row.optionalText("price_provider_history_url"),
                historyPath: try row.optionalText("price_provider_history_path"),
                historyTimestampPath: try row.optionalText("price_provider_history_ts_path"),
                historyPricePath: try row.optionalText("price_provider_history_price_path"))
            currency = try row.optionalText("currency")
            currentPrice = try row.optionalDoubleText("current_price")
        }

        /// `investment.price_provider || "manual"`.
        var providerOrManual: String {
            guard let provider, !provider.isEmpty else { return "manual" }
            return provider
        }

        /// `investment.price_provider_id`, exactly as stored.
        var providerID: String? { settings.providerID }  // lint:allow raw-id the provider's own symbol text, not an entity id

    }

    /// `selectInvestmentsWithTickerPref`, the reads' join.
    static let investmentSelect = """
        SELECT i.*, COALESCE(tp.show_in_ticker, 1) AS show_in_ticker \
        FROM investments i LEFT JOIN investment_ticker_prefs tp ON tp.investment_id = i.id
        """

    /// `investmentRepository.getAll({ limit: 1000, active: true })`.
    static func activeInvestments(_ session: BackendSession) throws -> [Investment] {
        try session.rows("\(investmentSelect) WHERE i.is_active = 1 ORDER BY i.name LIMIT 1000")
            .map { try Investment($0) }
    }

    /// `investmentRepository.getById(id)`.
    static func investment(_ session: BackendSession, _ id: InvestmentID) throws -> Investment? {
        try session.row("\(investmentSelect) WHERE i.id = ?", [.integer(Int64(id.rawValue))])
            .map { try Investment($0) }
    }

    /// Whether the stored holding still has the source and the currency `investment` was read with.
    /// A provider answers seconds later; the user may have saved another source meanwhile
    /// (bug sweep A09-15).
    static func isUnchanged(_ session: BackendSession, _ investment: Investment) throws -> Bool {
        let id = SQLValue.integer(Int64(investment.id))
        guard let row = try session.row("SELECT * FROM investments WHERE id = ?", [id]) else { return false }
        let stored = try Investment(row)
        // The backfill reads its holdings without the name.
        var before = investment.settings
        var after = stored.settings
        before.name = nil
        after.name = nil
        return before == after && stored.providerOrManual == investment.providerOrManual
            && QuoteCurrency.own(stored) == QuoteCurrency.own(investment)
    }

    /// `hasLivePriceRefreshConfig`.
    static func hasLivePriceRefreshConfig(_ investment: Investment) -> Bool {
        guard let provider = investment.provider, !provider.isEmpty, provider != "manual" else {
            return false
        }
        if provider == "custom" {  // lint:allow string-literal-compare the recorded provider name, from the investment column
            return !PriceProviders.customLatest(investment.settings).latestURL.isEmpty
                || !PriceProviders.customHistory(investment.settings).historyURL.isEmpty
        }
        if provider == "yahoo" {  // lint:allow string-literal-compare the recorded provider name, from the investment column
            return !(investment.providerID ?? "").isEmpty
                || !(investment.settings.symbol ?? "").isEmpty
        }
        if provider == "kinesis" {  // lint:allow string-literal-compare the recorded provider name, from the investment column
            if !(investment.providerID ?? "").isEmpty { return true }
            return !PriceProviders.kinesis(investment.settings).symbol.isEmpty
        }
        return !(investment.providerID ?? "").isEmpty
    }

    // MARK: - POST /refresh-prices (`refreshPrices`)

    static func refresh(database: BackendDatabase, service: PricesService) async throws
        -> Answer<PortfolioPriceRefresh>
    {
        let investments = try await database.run { session in
            try activeInvestments(session)
        }
        let toRefresh = investments.filter(hasLivePriceRefreshConfig)
        if toRefresh.isEmpty {
            return Answer(
                .init(updated: 0, message: "No investments with live price providers"),
                omitting: ["total", "prices", "priceSources"])
        }

        // One instant for the whole refresh, as the recorder's `setSystemTime` pinned it.
        let now = try await database.run { session in session.currentInstant() }
        let detailed = await livePricesDetailed(
            toRefresh, now: Double(now.ms), service: service, database: database,
            cachedPrices: Dictionary(uniqueKeysWithValues: toRefresh.map { ($0.id, $0.currentPrice ?? 0) }))

        var prices: [String: Decimal?] = [:]
        var priceSources: [String: String] = [:]
        for entry in detailed.entries where !entry.price.isNaN {
            prices[String(entry.id)] = .some(entry.price.isFinite ? try ScreenValue.decimal(entry.price) : nil)
            priceSources[String(entry.id)] = entry.source
        }
        let updated = try await storeLivePrices(detailed.entries, of: toRefresh, at: now, database: database)
        return Answer(
            .init(updated: updated, total: toRefresh.count, prices: prices, priceSources: priceSources),
            omitting: ["message"])
    }

    /// Writes the prices a provider just answered to their investments, dated `now`, in one
    /// UPDATE, and answers how many rows it wrote. A stored price or an old close that stood in
    /// for a missing answer is not written: it would look fresh. `investments` are the holdings as
    /// they were asked about: one the user gave another source or currency meanwhile keeps its price.
    static func storeLivePrices(
        _ entries: [ResolvedEntry], of investments: [Investment], at now: SQLTimestamps.Instant,
        database: BackendDatabase
    ) async throws -> Int {
        let stamp = try SQLTimestamps.formatInstant(now)
        let fresh = entries.filter { !$0.price.isNaN && !["cached", "historical_fallback"].contains($0.source) }
        guard !fresh.isEmpty else { return 0 }
        return try await database.run { session in
            let unchanged = Set(try investments.filter { try isUnchanged(session, $0) }.map(\.id))
            let rows = fresh.filter { unchanged.contains($0.id) }.map { entry in
                WireValue.object(WireObject([
                    ("id", .number(Double(entry.id))),
                    ("current_price", .string(SQLArguments.wireText(entry.price))),
                    ("price_updated_at", .string(stamp)),
                ]))
            }
            guard !rows.isEmpty else { return 0 }
            _ = try session.rows(
                """
                UPDATE investments SET current_price = vision_numeric(u.value ->> 'current_price', 18, 6), \
                price_updated_at = vision_ts(u.value ->> 'price_updated_at'), updated_at = now() \
                FROM json_each(?) AS u WHERE investments.id = u.value ->> 'id'
                """,
                [.text(WireValue.array(rows).jsonText)])
            return Int(try session.row("SELECT changes()")?.int64("changes()") ?? 0)
        }
    }

    // MARK: - fetchLivePricesDetailed

    /// One resolved price, in `results`' insertion order (`Record<number, ResolvedPrice>`).
    struct ResolvedEntry: Sendable {
        let id: Int  // lint:allow raw-id as above
        let price: Double
        let source: String
    }

    struct Resolved: Sendable {
        private(set) var entries: [ResolvedEntry] = []
        /// Each investment's place in `entries` (consolidated-95 #79).
        private var places: [Int: Int] = [:]  // lint:allow raw-id as above

        /// The first price of an investment stays.
        mutating func set(_ id: Int, price: Double, source: String) {  // lint:allow raw-id as above
            guard places[id] == nil else { return }
            places[id] = entries.count
            entries.append(ResolvedEntry(id: id, price: price, source: source))
        }

        subscript(_ id: Int) -> ResolvedEntry? {  // lint:allow raw-id as above
            places[id].map { entries[$0] }
        }
    }

    /// `fetchLivePricesDetailed`: the memory cache, then the four providers, then the stored
    /// price, then the persisted-history fallback, in the TypeScript's order. Provider fetch
    /// failures are swallowed to their log there, so no failure throws here either.
    static func livePricesDetailed(
        _ investments: [Investment], now: Double, service: PricesService, database: BackendDatabase,
        cachedPrices: [Int: Double]  // lint:allow raw-id investment ids, as above
    ) async -> Resolved {
        var results = Resolved()
        var quotes: [(investment: Investment, quote: PriceProviders.Quote)] = []
        var stale: [String: [Investment]] = [:]
        for investment in investments {
            guard let key = cacheKey(investment) else { continue }
            if let quote = service.cached(key, now: now)?.quote {
                quotes.append((investment, quote))
            } else {
                stale[investment.providerOrManual, default: []].append(investment)
            }
        }

        // The task runners' order: the id-based providers first, then the investment-based ones.
        let providers: [(name: String, ask: ([Investment]) async -> ProviderAnswer)] = [
            ("binance", { await binanceQuotes(over: $0, service: service) }),
            ("yahoo", { await yahooQuotes(over: $0, now: now, service: service) }),
            ("custom", { await customQuotes(over: $0, service: service) }),
            ("kinesis", { await kinesisQuotes(over: $0, service: service) }),
        ]
        for provider in providers {
            guard let bucket = stale[provider.name] else { continue }
            let answer = await provider.ask(bucket)
            for investment in bucket {
                guard let quote = answer.quotes[investment.id], PriceHistory.isValid(quote.price),
                    let key = cacheKey(investment)
                else { continue }
                quotes.append((investment, quote))
                service.store(key, PricesService.Payload(quote: quote), now: now)
            }
            await ProviderHealth.record(provider.name, failure: answer.failure, in: database)
        }

        // Each quote in its holding's currency. One without a stored rate counts as unanswered.
        let rates = await latestRates(for: quotes, database: database)
        for (investment, quote) in quotes {
            guard let price = QuoteCurrency.price(quote.price, in: quote.currency, for: investment, rates: rates),
                PriceHistory.isValid(price)
            else { continue }
            results.set(investment.id, price: price, source: (quote.source ?? .live).rawValue)
        }

        // The stored-price tier, then the offline fallback.
        for investment in investments where results[investment.id] == nil {
            let cachedPrice = cachedPrices[investment.id] ?? Double.nan
            if PriceHistory.isValid(cachedPrice) {
                results.set(investment.id, price: cachedPrice, source: "cached")
            }
        }
        let fallbackIDs: [Int] = investments.filter {  // lint:allow raw-id as above
            results[$0.id] == nil && $0.providerOrManual != "manual"
        }.map { $0.id }
        if !fallbackIDs.isEmpty {
            let latest = try? await database.run { session in
                try latestStoredPoints(session, fallbackIDs)
            }
            for id in fallbackIDs {
                if let entry = latest?[id], let price = entry.price, PriceHistory.isValid(price) {
                    results.set(id, price: price, source: "historical_fallback")
                }
            }
        }
        return results
    }

    /// The latest stored rates, read only when one of `quotes` is in another currency than its
    /// holding. Rates that cannot be read are missing rates.
    private static func latestRates(
        for quotes: [(investment: Investment, quote: PriceProviders.Quote)], database: BackendDatabase
    ) async -> [String: PrecisionDecimal] {
        let converts = quotes.contains {
            QuoteCurrency.unit($0.quote.currency, for: $0.investment).code != QuoteCurrency.own($0.investment)
        }
        guard converts else { return [:] }
        do {
            return try await database.run { session in try AccountsArea.latestRatesToEur(session) }
        } catch {
            DiagnosticLog.shared.failure("rates of the live prices", error)
            return [:]
        }
    }

    // MARK: - The live strategies (`PROVIDERS`)

    /// The key of an investment's live quote in the memory cache: its provider and what the
    /// provider is asked, so a changed symbol or address is asked anew. Nil for a holding no
    /// provider can price.
    static func cacheKey(_ investment: Investment) -> String? {
        let symbol: String
        switch investment.providerOrManual {
        case "binance": symbol = binancePair(investment)  // lint:allow string-literal-compare the recorded provider name, from the investment column
        case "yahoo": symbol = PriceProviders.yahooSymbol(investment.settings)  // lint:allow string-literal-compare the recorded provider name, from the investment column
        case "kinesis": symbol = PriceProviders.kinesis(investment.settings).symbol  // lint:allow string-literal-compare the recorded provider name, from the investment column
        case "custom":  // lint:allow string-literal-compare the recorded provider name, from the investment column
            let latest = PriceProviders.customLatest(investment.settings)
            guard !latest.latestURL.isEmpty else { return nil }
            symbol = "\(latest.latestURL)|\(latest.latestPath)|\(customHistoryKey(investment))"
        default: return nil  // lint:allow switch-default manual holdings and unknown providers have no live price
        }
        return symbol.isEmpty ? nil : "\(investment.providerOrManual):\(symbol)"
    }

    /// Where a custom provider's closes come from, as one text.
    private static func customHistoryKey(_ investment: Investment) -> String {
        let config = PriceProviders.customHistory(investment.settings)
        return [config.historyURL, config.historyPath, config.timestampPath, config.pricePath].joined(separator: "|")
    }

    /// What an investment's stored closes were fetched from; nil for one that is priced by hand.
    /// Closes of another source are another instrument's (bug sweep A09-3).
    static func closeSource(_ investment: Investment) -> String? {
        guard investment.providerOrManual == "custom" else { return cacheKey(investment) }  // lint:allow string-literal-compare the recorded provider name, from the investment column
        return "custom:\(customHistoryKey(investment))"
    }

    /// One provider's answer for the holdings it was asked about, by investment id.
    struct ProviderAnswer: Sendable {
        var quotes: [Int: PriceProviders.Quote] = [:]  // lint:allow raw-id investment ids, as above
        /// Why nothing came back, nil when the provider answered.
        var failure: (any Error)?
    }

    /// `PROVIDERS.binance` over one bucket: the batched `/ticker/price` answer.
    static func binanceQuotes(over bucket: [Investment], service: PricesService) async -> ProviderAnswer {
        do {
            let response = try await service.fetcher.fetched(
                "\(binanceBase)/api/v3/ticker/price", timeout: timeouts.binance)
            let quotes = PriceProviders.binanceQuotes(try payload(response), ids: bucket.map(binancePair))
            return bySymbol(Dictionary(quotes.map { ($0.symbol, $0.quote) }) { $1 }, bucket, binancePair)
        } catch {
            return ProviderAnswer(failure: error)
        }
    }

    /// `PROVIDERS.yahoo` over one bucket: the batched quote and the per-symbol chart fallback every
    /// unresolved symbol gets.
    static func yahooQuotes(over bucket: [Investment], now: Double, service: PricesService) async -> ProviderAnswer {
        func symbol(_ investment: Investment) -> String { PriceProviders.yahooSymbol(investment.settings) }
        var symbols: [String] = []
        for investment in bucket where !symbols.contains(symbol(investment)) { symbols.append(symbol(investment)) }

        var quotes: [String: PriceProviders.Quote] = [:]
        var failure: (any Error)?
        do {
            let batch = try await service.yahoo.quote(symbols: symbols, nowMs: now)
            for (symbol, quote) in PriceProviders.yahooQuotes(batch, ids: symbols).quotes { quotes[symbol] = quote }
        } catch {
            failure = error
        }
        let closes = await forEachConcurrent(symbols.filter { quotes[$0] == nil }) {
            symbol -> Found<String, PriceProviders.Quote>? in
            let payload = try? await service.yahoo.chart(
                symbol: symbol, period1Ms: now - 5 * PriceHistory.dayMs, period2Ms: nil, nowMs: now)
            guard let close = PriceProviders.yahooLatestClose(payload), PriceHistory.isValid(close) else { return nil }
            return Found(
                key: symbol,
                value: PriceProviders.Quote(price: close, currency: PriceProviders.yahooUnit(payload), source: .close))
        }
        for close in closes { quotes[close.key] = close.value }
        var answer = bySymbol(quotes, bucket, symbol)
        // The chart answers where the crumb-guarded quote does not: Yahoo itself is reachable then.
        if closes.isEmpty { answer.failure = failure }
        return answer
    }

    /// The quotes of `bucket` out of a provider's answer by symbol.
    private static func bySymbol(
        _ quotes: [String: PriceProviders.Quote], _ bucket: [Investment], _ symbol: (Investment) -> String
    ) -> ProviderAnswer {
        var answer = ProviderAnswer()
        for investment in bucket { answer.quotes[investment.id] = quotes[symbol(investment)] }
        return answer
    }

    /// The JSON of a 2xx answer.
    private static func payload(_ response: ProviderResponse) throws -> WireValue {
        guard response.ok else { throw YahooError("HTTP \(response.status)") }
        guard let payload = WireValue.parse(response.body) else { throw YahooError("JSON parse error") }
        return payload
    }

    /// `PROVIDERS.custom` over one bucket: the SSRF-guarded latest fetch with its history
    /// fallbacks. The address is the user's own, so nobody's health depends on it.
    static func customQuotes(over bucket: [Investment], service: PricesService) async -> ProviderAnswer {
        let found = await forEachConcurrent(bucket) { investment -> Found<Int, Double>? in  // lint:allow raw-id investment ids, as above
            let latest = PriceProviders.customLatest(investment.settings)
            let history = PriceProviders.customHistory(investment.settings)
            var price: Double?
            do {
                if !latest.latestURL.isEmpty {
                    let data = try await fetchJSON(latest.latestURL, service: service)
                    price = PriceHistory.number(PriceProviders.read(data, latest.latestPath))
                    if !PriceHistory.isValid(price), !history.historyURL.isEmpty {
                        if history.historyURL == latest.latestURL {
                            price = PriceProviders.customPoints(data, history).last?.price
                        } else {
                            let historyData = try await fetchJSON(history.historyURL, service: service)
                            price = PriceProviders.customPoints(historyData, history).last?.price
                        }
                    }
                } else if !history.historyURL.isEmpty {
                    let historyData = try await fetchJSON(history.historyURL, service: service)
                    price = PriceProviders.customPoints(historyData, history).last?.price
                }
            } catch {
                if !history.historyURL.isEmpty && history.historyURL != latest.latestURL {
                    if let historyData = try? await fetchJSON(history.historyURL, service: service) {
                        price = PriceProviders.customPoints(historyData, history).last?.price
                    }
                }
            }
            guard let price, PriceHistory.isValid(price) else { return nil }
            return Found(key: investment.id, value: price)
        }
        var answer = ProviderAnswer()
        for entry in found { answer.quotes[entry.key] = PriceProviders.Quote(price: entry.value, source: .live) }
        return answer
    }

    /// `PROVIDERS.kinesis` over one bucket: the latest price of the trendline answer.
    static func kinesisQuotes(over bucket: [Investment], service: PricesService) async -> ProviderAnswer {
        typealias Turn = (id: Int, quote: PriceProviders.Quote?, failure: (any Error)?)  // lint:allow raw-id investment ids, as above
        let turns = await forEachConcurrent(bucket) { investment -> Turn? in
            let config = PriceProviders.kinesis(
                investment.settings,
                defaultTimeframe: kinesisDefaultTimeframe, defaultFromDate: kinesisDefaultFromDate)
            guard !config.symbol.isEmpty else { return nil }
            let answered: WireValue
            do {
                answered = try payload(
                    try await service.fetcher.fetched(
                        "\(kinesisBase)?symbolIds=\(requestEncoded(config.symbol))"
                            + "&timeFrame=\(SQLArguments.wireText(config.timeframe))&fromDate=\(config.fromDate)",
                        timeout: timeouts.kinesis))
            } catch {
                return (investment.id, nil, error)
            }
            guard let price = PriceProviders.kinesisLatest(answered, symbol: config.symbol),
                PriceHistory.isValid(price)
            else { return (investment.id, nil, nil) }
            let unit = PriceProviders.kinesisUnit(config.symbol)
            return (investment.id, PriceProviders.Quote(price: price, currency: unit, source: .live), nil)
        }
        var answer = ProviderAnswer()
        for turn in turns { answer.quotes[turn.id] = turn.quote }
        // One answered request shows that Kinesis is there.
        if turns.allSatisfy({ $0.failure != nil }) { answer.failure = turns.first?.failure }
        return answer
    }

    /// One provider answer, keyed by the investment id or symbol it prices.
    struct Found<Key: Sendable, Value: Sendable>: Sendable {
        let key: Key
        let value: Value
    }

    /// `PROVIDER_FETCH_CONCURRENCY` of `priceProviderRegistry.ts`.
    static let providerFetchConcurrency = 6

    /// `forEachConcurrent(items, PROVIDER_FETCH_CONCURRENCY, ...)`: at most `limit` bodies run
    /// at once, so one unreachable provider costs one timeout per slot, not per holding. The
    /// answers come back in completion order; callers key them by id or symbol.
    static func forEachConcurrent<Item: Sendable, Answer: Sendable>(
        _ items: [Item], limit: Int = providerFetchConcurrency,
        _ body: @escaping @Sendable (Item) async -> Answer?
    ) async -> [Answer] {
        await withTaskGroup(of: Answer?.self) { group in
            var answers: [Answer] = []
            var next = 0
            while next < items.count && next < limit {
                let item = items[next]
                group.addTask { await body(item) }
                next += 1
            }
            while let answer = await group.next() {
                if let answer { answers.append(answer) }
                if next < items.count {
                    let item = items[next]
                    group.addTask { await body(item) }
                    next += 1
                }
            }
            return answers
        }
    }

    /// `convertCodeAtLatestRates(...).toNumber()` through the stored latest rates.
    static func latestConvert(
        _ amount: Double, _ source: String, _ target: String, _ rates: [String: PrecisionDecimal]
    ) -> Double? {
        guard let decimal = try? PrecisionDecimal.from(SQLArguments.wireText(amount)),
            let converted = try? AccountsArea.convert(decimal, from: source, to: target, rates: rates)
        else { return nil }
        return converted.toNumber
    }

    /// `_fetchJson` of `priceProviderRegistry.ts`: the SSRF-guarded GET with manual redirects,
    /// every hop re-validated, at most three followed, the answer JSON-parsed.
    struct UpstreamError: Error, Sendable {
        let message: String
    }

    static func fetchJSON(_ url: String, service: PricesService) async throws -> WireValue {
        var current = url
        for hop in 0...3 {
            try await service.fetcher.preflight()
            let fetcher = service.fetcher
            _ = try URLSafety.assertPublicHTTP(current, resolve: { try fetcher.resolve($0) })
            guard let fetchURL = URL(string: current),
                let response = try? await service.fetcher.getWithoutRedirects(fetchURL, timeout: timeouts.custom)
            else { throw UpstreamError(message: "fetch failed: \(current)") }
            if (300..<400).contains(response.status) {
                guard let location = response.headers["location"] else {
                    throw UpstreamError(message: "HTTP \(response.status) redirect without Location")
                }
                if hop >= 3 { throw UpstreamError(message: "too many redirects") }
                guard let next = URL(string: location, relativeTo: fetchURL)?.absoluteString else {
                    throw UpstreamError(message: "Invalid redirect: \(location)")
                }
                current = next
                continue
            }
            guard response.ok else { throw UpstreamError(message: "HTTP \(response.status)") }
            guard let data = WireValue.parse(response.body) else {
                throw UpstreamError(message: "The payload is not JSON")
            }
            return data
        }
        throw UpstreamError(message: "Too many redirects")
    }

    /// `encodeURIComponent`, the custom-provider URL parameters' encoding.
    static func requestEncoded(_ text: String) -> String {
        var out = ""
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"),
                UInt8(ascii: "."), UInt8(ascii: "!"), UInt8(ascii: "~"), UInt8(ascii: "*"),
                UInt8(ascii: "'"), UInt8(ascii: "("), UInt8(ascii: ")"):
                out.append(Character(UnicodeScalar(byte)))
            default:
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    // MARK: - GET /:id/price-history (`getPriceHistory`)

    struct History: Sendable {
        let investment: InvestmentID
        let provider: String?
        let points: [PricePoint]

        /// The history as the research chart holds it, which names the provider.
        func screenValue() throws -> ResearchPriceHistoryData {
            guard let provider else { throw ResearchDecode.failure("Expected research string") }
            return ResearchPriceHistoryData(
                investmentId: investment, provider: provider,
                points: try points.map {
                    .init(timestampMs: try ScreenValue.decimal($0.timestampMs), price: try ScreenValue.decimal($0.price))
                })
        }

        var handlerResult: HandlerResult {
            HandlerResult(data: .object([
                "investment_id": .int(investment.rawValue),
                "provider": provider.map(JSONValue.string) ?? .null,
                "points": .array(points.map { $0.jsonValue.envelopeValue }),
            ]))
        }
    }

    static func history(
        _ request: InProcessRequest, database: BackendDatabase, service: PricesService
    ) async throws -> HandlerResult {
        try await history(
            id: try InvestmentsArea.pathId(request),
            from: queryMs(request, "from_ms"), to: queryMs(request, "to_ms"),
            dbOnly: QueryInput.boolean(request.query("db_only"), default: true),
            database: database, service: service
        ).handlerResult
    }

    /// The price history over typed options (ADR-276): the native service passes the
    /// investment and its bounds directly; the parity envelope keeps the query parse above.
    static func history(
        id: InvestmentID, from: Double?, to: Double?, dbOnly: Bool, database: BackendDatabase, service: PricesService
    ) async throws -> History {
        let investment = try await database.run { session in
            try PricesArea.investment(session, id)
        }
        guard let investment else { throw BackendHTTPError.notFound("Investment not found") }

        let now = try await database.run { session in session.currentInstant() }
        let points = try await historicalPoints(
            investment, from: from, to: to,
            dbOnly: dbOnly,
            force: false, now: Double(now.ms), database: database, service: service)

        return History(investment: id, provider: investment.provider, points: points)
    }

    /// `Number(req.query.<bound>)` of a possibly repeated parameter: absent, and every value
    /// JavaScript reads NaN from, mean "no bound" (`fetchHistoricalPrices`' own re-read).
    static func queryMs(_ request: InProcessRequest, _ name: String) -> Double? {
        guard let raw = request.query(name) else { return nil }
        let number = WireValue.string(raw).wireNumber
        return number.isFinite ? number : nil
    }

    // MARK: - fetchHistoricalPrices

    /// A provider's daily closes as it quotes them.
    struct Series: Sendable {
        var points: [PricePoint]
        /// The provider's own text for the currency or hundredth the closes are in; nil when it
        /// names none.
        var unit: String?
        /// The splits the closes are adjusted for.
        var splits: [Split] = []
    }

    /// `fetchHistoricalPrices(investment, { fromMs, toMs, dbOnly, force })`, its db_only
    /// default applied by the caller.
    static func historicalPoints(
        _ investment: Investment, from: Double?, to: Double?, dbOnly: Bool, force: Bool,
        now: Double, database: BackendDatabase, service: PricesService
    ) async throws -> [PricePoint] {
        let isKinesis = investment.providerOrManual == "kinesis"  // lint:allow string-literal-compare the recorded provider name, from the investment column
        let cached = try await database.run { session in
            try storedPoints(session, investment.id, from: from, to: to)
        }
        if dbOnly {
            return filter(isKinesis ? PriceProviders.sanitizingKinesisSpikes(cached) : cached, from: from, to: to)
        }

        let stale = PriceHistory.needsRefresh(normalized: cached, from: from, to: to)
        if !force && !stale {
            guard isKinesis else { return filter(cached, from: from, to: to) }
            let sanitized = PriceProviders.sanitizingKinesisSpikes(cached)
            let changed = PriceHistory.changedPrices(cached, sanitized)
            if changed > 0 {
                _ = try? await database.run { session in
                    try storePoints(session, investment.id, sanitized, "kinesis")
                }
            }
            return filter(sanitized, from: from, to: to)
        }
        return try await fetchedPoints(
            investment, cached, from: from, to: to, now: now, database: database, service: service
        ).points
    }

    /// The provider's closes from `from` to `to`, in the holding's currency, stored and read back;
    /// `cached`, the stored ones, when the provider has no usable answer. `isAnswered` says which.
    /// With `replacing` the stored days between the first and the last close that the answer does
    /// not have go: they were stored from something else.
    static func fetchedPoints(
        _ investment: Investment, _ cached: [PricePoint], from: Double?, to: Double?, replacing: Bool = false,
        now: Double, database: BackendDatabase, service: PricesService
    ) async throws -> (points: [PricePoint], isAnswered: Bool) {
        let unanswered = (points: filter(cached, from: from, to: to), isAnswered: false)
        guard let request = try await historyRequest(investment, from: from, to: to, now: now, database: database)
        else { return unanswered }
        let series: Series
        if let known = service.cached(request.key, now: now)?.series {
            series = known
        } else {
            do {
                series = try await request.fetch(service)
            } catch {
                return unanswered
            }
            service.store(request.key, PricesService.Payload(series: series), now: now)
        }
        let traded = undoingSplits(series, for: request.units)
        let converted = try await QuoteCurrency.closes(
            traded, in: series.unit, for: investment, database: database, service: service)
        // No rate for any of the closes: the stored series wins over a wrong one.
        guard converted.isEmpty == traded.isEmpty else { return unanswered }

        let inWindow = filter(converted, from: from, to: to)
        let answered = filter(traded, from: from, to: to)
        let isStored = try await database.run { session in
            try session.transaction {
                guard try isUnchanged(session, investment) else { return false }
                if replacing, let first = try answered.first.flatMap({ try PriceHistory.dateOnly($0.timestampMs) }),
                    let last = try answered.last.flatMap({ try PriceHistory.dateOnly($0.timestampMs) })
                {
                    try session.write(
                        "DELETE FROM asset_price_history WHERE investment_id = ? AND price_date BETWEEN ? AND ?",
                        [.integer(Int64(investment.id)), .text(first), .text(last)])
                }
                try storePoints(session, investment.id, inWindow, investment.providerOrManual)
                return true
            }
        }
        guard isStored else { return unanswered }
        let persisted = try await database.run { session in
            try storedPoints(session, investment.id, from: from, to: to)
        }
        // The normalized union when nothing survived persistence.
        let resolved = !persisted.isEmpty ? persisted : try PriceHistory.normalize(cached + inWindow)
        return (filter(resolved, from: from, to: to), true)
    }

    /// What one provider is asked for the closes of an investment.
    struct HistoryRequest: Sendable {
        /// The key of the answer in the memory cache.
        let key: String
        /// How the bookings count the units, for a provider that adjusts its closes for splits.
        var units = BookedUnits()
        let fetch: @Sendable (PricesService) async throws -> Series
    }

    /// The request for `investment`'s closes; nil for one that is priced by hand or that names
    /// nothing to ask for.
    static func historyRequest(
        _ investment: Investment, from: Double?, to: Double?, now: Double, database: BackendDatabase
    ) async throws -> HistoryRequest? {
        guard cacheKey(investment) != nil else { return nil }
        let settings = investment.settings
        switch investment.providerOrManual {
        case "yahoo":  // lint:allow string-literal-compare the recorded provider name, from the investment column
            let symbol = PriceProviders.yahooSymbol(settings)
            let units = try await database.run { session in try bookedUnits(session, investment.id) }
            let startDay = Int(((from ?? now - 5 * 365 * PriceHistory.dayMs) / PriceHistory.dayMs).rounded(.down))
            // Yahoo adjusts the closes for the splits of all time, but names only those of the days
            // it is asked for: a holding whose old units may need one asks up to today.
            let endMs = units.mayPredateSplits ? max(to ?? now, now) : to ?? now
            let endDay = Int((endMs / PriceHistory.dayMs).rounded(.down))
            return HistoryRequest(key: "yahoo-history:\(symbol):\(startDay):\(endDay)", units: units) { service in
                try chartSeries(
                    try await service.yahoo.chart(
                        symbol: symbol, period1Ms: Double(startDay) * PriceHistory.dayMs,
                        period2Ms: Double(endDay + 1) * PriceHistory.dayMs, nowMs: now))
            }
        case "binance":  // lint:allow string-literal-compare the recorded provider name, from the investment column
            let pair = binancePair(investment)
            let startMs = from ?? now - 365 * PriceHistory.dayMs
            let endMs = to ?? now
            let days = [startMs, endMs].map { String(Int(($0 / PriceHistory.dayMs).rounded(.down))) }
            return HistoryRequest(key: "binance-history:\(pair):\(days.joined(separator: ":"))") { service in
                let klines = try await binanceKlines(pair, start: startMs, end: endMs, service: service)
                var points: [PricePoint] = []
                for kline in klines {
                    let timestamp = kline.first?.wireNumber ?? .nan
                    let price = kline.count > 4 ? PriceHistory.number(kline[4]) : nil
                    if timestamp.isFinite, PriceHistory.isValid(price), let price {
                        points.append(PricePoint(timestampMs: timestamp, price: price))
                    }
                }
                return Series(
                    points: try PriceHistory.normalize(points), unit: PriceProviders.binanceQuoteCurrency(pair))
            }
        case "kinesis":  // lint:allow string-literal-compare the recorded provider name, from the investment column
            let config = PriceProviders.kinesis(
                settings, defaultTimeframe: kinesisDefaultTimeframe, defaultFromDate: kinesisDefaultFromDate)
            let timeframe = SQLArguments.wireText(config.timeframe)
            return HistoryRequest(key: "kinesis-history:\(config.symbol):\(timeframe)") { service in
                let response = try await service.fetcher.fetched(
                    "\(kinesisBase)?symbolIds=\(requestEncoded(config.symbol))&timeFrame=\(timeframe)&fromDate=\(config.fromDate)",
                    timeout: timeouts.kinesis)
                return Series(
                    points: PriceProviders.kinesisTrendline(try payload(response).objectValue?[config.symbol]),
                    unit: PriceProviders.kinesisUnit(config.symbol))
            }
        default:  // lint:allow switch-default `cacheKey` left only the custom address
            // The custom strategy: the guarded history fetch, its cache and its persistence.
            let config = PriceProviders.customHistory(settings)
            return HistoryRequest(key: "custom-history:\(customHistoryKey(investment))") { service in
                let data = try await fetchJSON(config.historyURL, service: service)
                return Series(points: try PriceHistory.normalize(PriceProviders.customPoints(data, config)))
            }
        }
    }

    /// `filterPointsByRange(points, { fromMs, toMs })`.
    static func filter(_ points: [PricePoint], from: Double?, to: Double?) -> [PricePoint] {
        PriceHistory.filter(points, from: from.map(WireValue.number), to: to.map(WireValue.number))
    }

    /// The Binance pair an investment's symbol names; empty when it has none that is priced in money.
    static func binancePair(_ investment: Investment) -> String {
        PriceProviders.binancePair(investment.providerID)
    }

    /// `normalizeHistoryPoints` of a `chart()` answer's bars (`fetchHistoricalPrices`' Yahoo
    /// branch): one point per bar that survives validation, on the exchange's own calendar day. A
    /// bar carries the time the exchange opened, which in Sydney is still the day before in UTC.
    static func chartSeries(_ payload: WireValue) throws -> Series {
        let fields = payload.objectValue
        let meta = fields?["meta"]?.objectValue
        let zone = meta?["exchangeTimezoneName"]?.stringValue.flatMap(TimeZone.init(identifier:))
        let offset = PriceHistory.number(meta?["gmtoffset"]) ?? 0
        func local(_ timestampMs: Double) -> Double {
            let seconds = zone.map { Double($0.secondsFromGMT(for: Date(timeIntervalSince1970: timestampMs / 1000))) }
            return timestampMs + (seconds ?? offset) * 1000
        }

        var points: [PricePoint] = []
        for bar in fields?["quotes"]?.arrayValue ?? [] {
            guard let bar = bar.objectValue else { continue }
            let timestamp = bar["date"]?.wireNumber ?? .nan
            let price = PriceHistory.number(bar["close"])
            if timestamp.isFinite, PriceHistory.isValid(price), let price {
                points.append(PricePoint(timestampMs: local(timestamp), price: price))
            }
        }
        var splits: [Split] = []
        for split in fields?["splits"]?.arrayValue ?? [] {
            guard let split = split.objectValue, let date = PriceHistory.number(split["date"]),
                let new = PriceHistory.number(split["numerator"]), let old = PriceHistory.number(split["denominator"]),
                new > 0, old > 0, let day = try PriceHistory.dateOnly(local(date))
            else { continue }
            splits.append(Split(day: day, ratio: new / old))
        }
        return Series(points: try PriceHistory.normalize(points), unit: PriceProviders.yahooUnit(payload), splits: splits)
    }

    // MARK: - Splits

    /// A stock split as the provider reports it: `ratio` new units for one old unit.
    struct Split: Equatable, Sendable {
        let day: String
        let ratio: Double
    }

    /// What the bookings say about the units of an investment before a split.
    struct BookedUnits: Equatable, Sendable {
        /// The days a split is booked on.
        var splits: [String] = []
        /// The periods in which units were held.
        var windows: [QuoteBackfill.HoldingWindow] = []

        /// Whether some of the units can be those of before a split.
        var mayPredateSplits: Bool { !splits.isEmpty || windows.contains { $0.toDate != nil } }

        /// The first day the units are counted in are those of after `split`; nil when every booking
        /// already counts in them. A booked split says that the units before it are the old ones.
        /// Brokers book it some days around the day the exchange applied it. A position that was sold
        /// before the split never had one to book, and its units are the old ones too. Units held
        /// through a split that is not booked were restated by the broker: they are today's.
        func firstDay(after split: Split) -> String? {
            func distance(_ day: String) -> Double { abs(PriceHistory.noon(day) - PriceHistory.noon(split.day)) }
            if let day = splits.min(by: { distance($0) < distance($1) }), distance(day) <= 30 * PriceHistory.dayMs {
                return day
            }
            let isHeld = windows.contains { window in
                window.fromDate <= split.day && window.toDate.map { $0 >= split.day } ?? true
            }
            return isHeld || windows.isEmpty ? nil : split.day
        }
    }

    static func bookedUnits(_ session: BackendSession, _ id: Int) throws -> BookedUnits {  // lint:allow raw-id as above
        let transactions = try session.rows(
            """
            SELECT id, type, date, COALESCE(units, '0') AS units FROM portfolio_transactions \
            WHERE investment_id = ? AND type IN ('buy', 'gift', 'sell', 'split') ORDER BY date, id
            """,
            [.integer(Int64(id))]
        ).map { row in
            QuoteBackfill.HoldingTx(
                id: try row.integerId("id"), type: try row.text("type"), date: String(try row.text("date").prefix(10)),
                units: NumberText.fromString(try row.text("units")))
        }
        return BookedUnits(
            splits: transactions.filter { $0.type == "split" }.map(\.date),  // lint:allow string-literal-compare the stored portfolio_txn_type value
            windows: QuoteBackfill.holdingWindows(transactions))
    }

    /// The closes per unit as the user's bookings count units that day (bug sweep A09-13). Yahoo
    /// states every close in today's units, so the closes of the days with the old units are
    /// multiplied back by the split's ratio.
    static func undoingSplits(_ series: Series, for units: BookedUnits) -> [PricePoint] {
        var points = series.points
        for split in series.splits {
            guard let day = units.firstDay(after: split), !isTraded(series.points, around: split) else { continue }
            let start = PriceHistory.noon(day) - 12 * 3_600_000
            for index in points.indices where points[index].timestampMs < start { points[index].price *= split.ratio }
        }
        return points
    }

    /// Whether the closes still jump by the ratio on the day of a split: the provider names the split,
    /// but has not restated the closes before it yet. A small ratio cannot be told from a day's move
    /// and counts as restated.
    private static func isTraded(_ points: [PricePoint], around split: Split) -> Bool {
        let start = PriceHistory.noon(split.day) - 12 * 3_600_000
        guard split.ratio >= 1.5 || split.ratio <= 1 / 1.5, let before = points.last(where: { $0.timestampMs < start }),
            let after = points.first(where: { $0.timestampMs >= start })
        else { return false }
        let jump = log(before.price / after.price)
        return abs(jump - log(split.ratio)) < abs(jump)
    }

    /// `_fetchBinanceKlines`: the daily-candle walk over the window, paginating past the
    /// 1000-row answer limit.
    static func binanceKlines(
        _ symbol: String, start: Double, end: Double, service: PricesService
    ) async throws -> [[WireValue]] {
        var collected: [[WireValue]] = []
        var cursor = start
        for _ in 0..<30 {
            let url = "\(binanceBase)/api/v3/klines?symbol=\(requestEncoded(symbol))&interval=1d"
                + "&startTime=\(SQLArguments.wireText(cursor))&endTime=\(SQLArguments.wireText(end))&limit=1000"
            guard let fetchURL = URL(string: url),
                let response = try? await service.fetcher.get(fetchURL, timeout: timeouts.binance)
            else { throw UpstreamError(message: "fetch failed: \(url)") }
            guard response.ok else {
                throw UpstreamError(message: "Binance API error: \(response.status)")
            }
            guard let data = WireValue.parse(response.body)?.arrayValue else { return collected }
            if data.isEmpty { return collected }
            collected += data.compactMap { row in
                if case .array(let kline) = row { return kline }
                return nil
            }
            if data.count < 1000 { return collected }
            let lastOpen = data.last?.arrayValue?.first?.wireNumber ?? .nan
            guard lastOpen.isFinite else { return collected }
            let next = lastOpen + PriceHistory.dayMs
            if next > end { return collected }
            cursor = next
        }
        return collected
    }

    /// `buildHistoricalRateIndex` + `findRateOnOrBeforeInIndex`: the stored rates, per currency in
    /// day order, searched for the rate on or before a day. One screen asks for the same
    /// currencies many times, so the session keeps what it read until a rate changes.
    static func historicalRateIndex(
        _ session: BackendSession, currencies: [String]
    ) throws -> [String: [(day: String, rate: Double)]] {
        let unique = Set(currencies.map { AccountsArea.storedCurrencyCode($0) }).subtracting(["EUR"])
        guard !unique.isEmpty else { return [:] }
        return try session.historicalRates.index(session, currencies: unique)
    }

    /// `findRateOnOrBeforeInIndex`: the rate on or before `day`, nil when none exists. EUR is
    /// the index's base and always 1, as `searchRateIndex` answers it.
    static func findRate(
        _ index: [String: [(day: String, rate: Double)]], _ currency: String, _ day: String
    ) -> Double? {
        if currency == "EUR" { return 1 }  // lint:allow string-literal-compare the fixed base currency of the FX index
        guard let entries = index[currency] else { return nil }
        var lo = 0
        var hi = entries.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            if entries[mid].day == day { return entries[mid].rate }
            if entries[mid].day < day { lo = mid + 1 } else { hi = mid - 1 }
        }
        return hi >= 0 ? entries[hi].rate : nil
    }

    // MARK: - asset_price_history persistence (`priceCache.ts`)

    /// `loadHistoricalPointsFromDatabase`: the day-bounded rows, normalized.
    static func storedPoints(
        _ session: BackendSession, _ id: Int, from: Double?, to: Double?  // lint:allow raw-id as above
    ) throws -> [PricePoint] {
        var sql = "SELECT price_date, close_price FROM asset_price_history WHERE investment_id = ?"
        var arguments: [SQLValue] = [.integer(Int64(id))]
        if let from, from.isFinite, let fromDay = try PriceHistory.dateOnly(from) {
            sql += " AND price_date >= ?"
            arguments.append(.text(fromDay))
        }
        if let to, to.isFinite, let toDay = try PriceHistory.dateOnly(to) {
            sql += " AND price_date <= ?"
            arguments.append(.text(toDay))
        }
        sql += " ORDER BY price_date ASC"
        let rows = try session.rows(sql, arguments)
        var points: [PricePoint] = []
        for row in rows {
            points.append(
                PricePoint(
                    timestampMs: PriceHistory.noon(try row.text("price_date")),
                    price: NumberText.fromString(try row.optionalText("close_price") ?? "")))
        }
        return try PriceHistory.normalize(points)
    }

    /// Whether the rows stored on the days of `points` are as many as the points and all carry
    /// `source`: re-saving unchanged points would then rewrite nothing (consolidated-95 #37).
    static func isStored(
        _ session: BackendSession, _ id: Int, _ points: [PricePoint], source: String  // lint:allow raw-id as above
    ) throws -> Bool {
        guard let first = points.first, let last = points.last,
            let firstDay = try PriceHistory.dateOnly(first.timestampMs),
            let lastDay = try PriceHistory.dateOnly(last.timestampMs)
        else { return false }
        let row = try session.rows(
            """
            SELECT count(*) AS stored, count(*) FILTER (WHERE source IS ?) AS from_source \
            FROM asset_price_history WHERE investment_id = ? AND price_date BETWEEN ? AND ?
            """,
            [.text(source), .integer(Int64(id)), .text(firstDay), .text(lastDay)]).first
        return try row?.int64("stored") == Int64(points.count) && row?.int64("from_source") == Int64(points.count)
    }

    /// `loadLatestHistoricalPointByInvestmentIds`: the newest persisted point per investment.
    static func latestStoredPoints(  // lint:allow raw-id as above
        _ session: BackendSession, _ ids: [Int]
    ) throws -> [Int: (timestampMs: Double, price: Double?)] {
        let unique = Set(ids).sorted()  // lint:allow raw-id as above
        guard !unique.isEmpty else { return [:] }
        let idsJSON = "[\(unique.map(String.init).joined(separator: ","))]"
        // One step into the unique (investment_id, price_date) index per investment, instead of
        // ranking its whole history (consolidated-95 #78).
        let rows = try session.rows(
            """
            SELECT aph.investment_id, aph.price_date, aph.close_price \
            FROM json_each(?) AS wanted \
            JOIN asset_price_history AS aph ON aph.rowid = \
              (SELECT newest.rowid FROM asset_price_history AS newest \
               WHERE newest.investment_id = wanted.value \
               ORDER BY newest.price_date DESC LIMIT 1)
            """,
            [.text(idsJSON)])
        var latest: [Int: (timestampMs: Double, price: Double?)] = [:]  // lint:allow raw-id as above
        for row in rows {
            latest[try row.integerId("investment_id")] = (
                timestampMs: PriceHistory.noon(try row.text("price_date")),
                price: try row.optionalText("close_price").map { NumberText.fromString($0) }
            )
        }
        return latest
    }

    /// `saveHistoricalPointsToDatabase`: one `json_each` upsert of the points that survive
    /// normalization, rewriting only the rows whose price or source changed.
    static func storePoints(
        _ session: BackendSession, _ id: Int, _ points: [PricePoint], _ source: String?
    ) throws {  // lint:allow raw-id as above
        let normalized = try PriceHistory.normalize(points)
        guard !normalized.isEmpty else { return }
        var rowsJSON = ""
        for point in normalized {
            guard let day = try PriceHistory.dateOnly(point.timestampMs), PriceHistory.isValid(point.price)
            else { continue }
            let row = "{\"d\":\(WireValue.string(day).jsonText),\"p\":\(WireValue.string(SQLArguments.wireText(point.price)).jsonText)}"
            rowsJSON += (rowsJSON.isEmpty ? "" : ",") + row
        }
        guard !rowsJSON.isEmpty else { return }
        let sourceText = source.flatMap { $0.isEmpty ? nil : $0 } ?? "provider"
        _ = try session.rows(
            """
            INSERT INTO asset_price_history (investment_id, price_date, close_price, source) \
            SELECT ?, p.value ->> 'd', vision_numeric(p.value ->> 'p', 18, 6), ? \
            FROM json_each(?) AS p WHERE true \
            ON CONFLICT (investment_id, price_date) DO UPDATE SET \
              close_price = excluded.close_price, source = excluded.source, \
              fetched_at = now(), updated_at = now() \
            WHERE asset_price_history.close_price IS NOT excluded.close_price \
               OR asset_price_history.source IS NOT excluded.source
            """,
            [.integer(Int64(id)), .text(sourceText), .text("[\(rowsJSON)]")])
    }
}
