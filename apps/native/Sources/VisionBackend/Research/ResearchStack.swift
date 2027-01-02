import Foundation
import Synchronization
import VisionNativeCore

/// `services/research/{researchCache,quotaGovernor,capabilityMap,providerRegistry,researchAggregator}.ts`
/// (ADR-079/082): the stack the research routes ride — the type-aware TTL cache, the quota
/// governor with its persistent day counters, the static capability map, the adapter registry
/// and the race-to-first aggregator. Only the keyless adapters (Yahoo, Eurostat, DBnomics) make
/// outbound calls; the five keyed providers stay wired with their method sets so the capability
/// chains and the mapping service's support checks see them exactly as the TypeScript does,
/// but their calls are key-gated stubs: without a key they answer `requireProviderKey`'s own
/// error, and with one they fail as unimplemented (the corpus cannot carry a key, so both
/// runtimes agree on every recorded path either way).
final class ResearchStack: Sendable {
    enum Method: String, CaseIterable, Sendable {
        case search, quote, chart, fundamentals, analyst, news, macroSearch, macroSeries
    }

    // MARK: researchCache.ts

    /// `TTL_BY_TYPE`, in milliseconds.
    static let ttlByType: [String: Double] = [
        "search": 600_000, "quote": 600_000, "chart": 12 * 3_600_000,
        "fundamentals": 24 * 3_600_000, "analyst": 24 * 3_600_000, "news": 2 * 3_600_000,
        "macro_search": 3_600_000, "macro_series": 12 * 3_600_000,
    ]
    static let defaultTtl = 600_000.0

    /// One cached fetch: the envelope minus `source`.
    struct CachedFetch: Sendable {
        let provider: String?
        let data: WireValue?
    }

    /// The in-memory TTL cache of the fetches, by `Request.key`.
    final class Cache: Sendable {
        private let store = Mutex<[String: (value: CachedFetch, expiresAt: Double)]>([:])
        private let now: @Sendable () async -> Double

        init(now: @escaping @Sendable () async -> Double) {
            self.now = now
        }

        func get(_ key: String) async -> CachedFetch? {
            let instant = await now()
            return store.withLock { store in
                guard let entry = store[key] else { return nil }
                if instant >= entry.expiresAt {
                    store[key] = nil
                    return nil
                }
                return entry.value
            }
        }

        /// Expired entries are dropped on every write, so unique searches and chart series no
        /// longer accumulate for the whole session (Astra audit-102 #73).
        func set(_ key: String, _ value: CachedFetch, ttl: Double) async {
            let instant = await now()
            store.withLock { store in
                store = store.filter { $0.value.expiresAt > instant }
                store[key] = (value, instant + ttl)
            }
        }

        /// The number of entries held, expired or not.
        var count: Int { store.withLock { $0.count } }
    }

    // MARK: quotaGovernor.ts

    /// `PROVIDER_LIMITS`: the documented free-tier ceilings; an absent provider is unmetered.
    static let providerLimits: [String: (perMinute: Double?, perDay: Double?)] = [
        "twelve_data": (8, 800), "finnhub": (60, nil), "fmp": (nil, 250),
        "alpha_vantage": (5, 25), "fred": (120, nil),
    ]
    static let oneMinute = 60_000.0

    /// `createQuotaGovernor`: the providers' request budgets, a minute's in memory and a day's in
    /// `provider_quota`. A budget that cannot be read or written refuses the request.
    final class Governor: Sendable {
        private let database: BackendDatabase
        private let now: @Sendable () async -> Double
        private let minuteBuckets = Mutex<[String: (startMs: Double, count: Double)]>([:])

        init(database: BackendDatabase, now: @escaping @Sendable () async -> Double) {
            self.database = database
            self.now = now
        }

        /// Takes one request from the budget of `provider`; an unmetered provider has none.
        func reserve(_ provider: String) async -> Bool {
            guard let limit = ResearchStack.providerLimits[provider] else { return true }
            let instant = await now()
            if let perMinute = limit.perMinute, !takeFromMinute(provider, instant, limit: perMinute) { return false }
            guard let perDay = limit.perDay else { return true }
            if await takeFromDay(provider, instant, limit: perDay) { return true }
            // The request is not made, so the minute gets it back.
            minuteBuckets.withLock { $0[provider]?.count -= 1 }
            return false
        }

        /// Checks and counts under one lock, so requests made together cannot pass the limit.
        private func takeFromMinute(_ provider: String, _ instant: Double, limit: Double) -> Bool {
            minuteBuckets.withLock { buckets in
                var bucket = buckets[provider] ?? (startMs: instant, count: 0)
                if instant - bucket.startMs >= ResearchStack.oneMinute { bucket = (startMs: instant, count: 0) }
                guard bucket.count < limit else { return false }
                bucket.count += 1
                buckets[provider] = bucket
                return true
            }
        }

        /// `tryReserveDay`: one atomic upsert that stops at the limit.
        private func takeFromDay(_ provider: String, _ instant: Double, limit: Double) async -> Bool {
            guard let day = try? CalendarDays.utcDay(epochMilliseconds: Int(instant)) else { return false }
            let reserved = await DiagnosticLog.shared.attempt("provider quota") {
                try await database.run { session in
                    try session.row(
                        """
                        INSERT INTO provider_quota (provider, window_date, count, updated_at)
                        VALUES (?, ?, 1, now())
                        ON CONFLICT (provider, window_date)
                        DO UPDATE SET count = provider_quota.count + 1, updated_at = now()
                        WHERE provider_quota.count + 1 <= ?
                        RETURNING count
                        """,
                        [.text(provider), .text(day), .integer(Int64(limit))]) != nil
                }
            }
            return reserved ?? false
        }
    }

    // MARK: capabilityMap.ts

    /// `PROVIDERS`'s asset-class override keys.
    static let cryptoAssetClass = "crypto"
    static let metalsAssetClass = "metals"

    /// `CAPABILITY`: the ordered provider preference per data type and asset class.
    static func providerChain(_ method: Method, _ assetClass: String?) -> [String] {
        let cryptoOverride = assetClass == cryptoAssetClass
        let metalsOverride = assetClass == metalsAssetClass
        switch method {
        case .search:
            return ["yahoo", "twelve_data", "finnhub", "fmp"]
        case .quote:
            if cryptoOverride { return ["binance", "twelve_data", "yahoo"] }
            if metalsOverride { return ["kinesis", "yahoo", "twelve_data"] }
            return ["yahoo", "twelve_data", "finnhub", "fmp", "alpha_vantage"]
        case .chart:
            if cryptoOverride { return ["binance", "twelve_data", "yahoo"] }
            if metalsOverride { return ["kinesis", "yahoo", "twelve_data"] }
            return ["yahoo", "twelve_data", "finnhub", "alpha_vantage"]
        case .fundamentals:
            return ["fmp", "finnhub", "yahoo"]
        case .analyst:
            return ["yahoo", "finnhub", "fmp"]
        case .news:
            return ["yahoo", "finnhub"]
        case .macroSearch, .macroSeries:
            return []
        }
    }

    // MARK: providerRegistry.ts

    /// One adapter: only the methods the provider implements, as `adapterSupports` reads them.
    struct Adapter: Sendable {
        var search: (@Sendable (String) async throws -> WireObject)? = nil
        var quote: (@Sendable (String) async throws -> WireObject)? = nil
        var chart: (@Sendable (String, String?) async throws -> WireObject)? = nil
        var fundamentals: (@Sendable (String) async throws -> WireObject)? = nil
        var analyst: (@Sendable (String) async throws -> WireObject)? = nil
        var news: (@Sendable (String, Int?) async throws -> WireObject)? = nil
        var macroSearch: (@Sendable (String) async throws -> [WireValue])? = nil
        /// A macro search over the catalogue in the app, which asks nobody.
        var macroCatalogue: (@Sendable (String) -> [WireValue])? = nil
        var macroSeries: (@Sendable (String, String?) async throws -> WireObject)? = nil

        func supports(_ method: Method) -> Bool {
            switch method {
            case .search: return search != nil
            case .quote: return quote != nil
            case .chart: return chart != nil
            case .fundamentals: return fundamentals != nil
            case .analyst: return analyst != nil
            case .news: return news != nil
            case .macroSearch: return macroSearch != nil || macroCatalogue != nil
            case .macroSeries: return macroSeries != nil
            }
        }
    }

    // MARK: The aggregator

    /// `ResearchSource`: the provenance a fetch resolved to.
    enum Source: String, Sendable {
        case live, cache, unavailable
    }

    /// One fetch's envelope.
    struct FetchResult: Sendable {
        let provider: String?
        let data: WireValue?
        let source: Source
    }

    /// `searchMacro`'s envelope.
    struct MacroSearchResult: Sendable {
        let items: [WireValue]
        let source: Source
    }

    let database: BackendDatabase
    /// The way to the providers, asked first whether a request may leave at all.
    let network: NetworkPolicyFetcher
    private let keys: ResearchProviderKeyService
    let cache: Cache
    private let governor: Governor
    private let adapters: [String: Adapter]
    private let inFlight = Mutex<[String: Task<FetchResult, Never>]>([:])

    init(
        database: BackendDatabase, fetcher: NetworkPolicyFetcher, keys: ResearchProviderKeyService,
        localTimeZone: TimeZone = .current
    ) {
        self.database = database
        self.network = fetcher
        self.keys = keys
        // `Date.now()` through the session clock (the replay's wall); the session only fails
        // to open when the database is gone, where the system clock stands in.
        let clock: @Sendable () async -> Double = { @Sendable in
            (try? await database.run { session in Double(session.currentInstant().ms) })  // lint:allow hidden-read-failure the system clock stands in
                ?? (Date().timeIntervalSince1970 * 1000).rounded(.down)
        }
        self.cache = Cache(now: clock)
        self.governor = Governor(database: database, now: clock)
        self.adapters = ResearchStack.adapters(
            fetcher: fetcher, keys: keys, clock: clock,
            rates: { try await database.run { session in try AccountsArea.latestRatesToEur(session) } },
            localTimeZone: localTimeZone)
    }

    /// Loads the keys saved in Settings, which `isKeyed` needs to know them.
    func loadKeys() async { await keys.hydrateIfNeeded() }

    /// The effective-key gate of `providerKeys.ts`: keyless providers are always usable.
    func isKeyed(_ provider: String) -> Bool {
        guard let entry = ResearchProviderKeysArea.providers.first(where: { $0.provider == provider })
        else { return true }
        return keys.providerKey(entry.provider) != nil
    }

    /// `adapterSupports`.
    func supports(_ provider: String, _ method: Method) -> Bool {
        adapters[provider]?.supports(method) ?? false
    }

    /// `usableChain`: the capability chain filtered by method support and the key gate, with the
    /// provider the user picked in front (ADR-081).
    func usableChain(_ method: Method, _ assetClass: String?, first preferred: String? = nil) -> [String] {
        let chain = Self.providerChain(method, assetClass)
        return ((preferred.map { [$0] } ?? []) + chain.filter { $0 != preferred })
            .filter { supports($0, method) && isKeyed($0) }
    }

    /// The symbols the user confirmed for `symbol` (ADR-079), per provider.
    private func confirmedSymbols(_ symbol: String?) async throws -> [String: String] {
        guard let symbol, !symbol.isEmpty else { return [:] }
        return try await database.run { session in
            let rows = try session.rows(
                """
                SELECT provider, provider_symbol FROM instrument_provider_map
                WHERE instrument_key = ? AND key_type = ? AND status = ? AND provider_symbol <> ''
                """,
                [
                    .text(symbol), .text(ResearchMappingsArea.internalKeyType),
                    .text(ResearchMappingService.confirmedStatus),
                ])
            return Dictionary(
                try rows.map { (try $0.text("provider"), try $0.text("provider_symbol")) },
                uniquingKeysWith: { _, latest in latest })
        }
    }

    /// One fetch: what is asked, and of whom. The cache and the in-flight map hold an answer under
    /// all of it, so a new key, a new mapping or another count asks again.
    private struct Request: Sendable {
        let method: Method
        let symbol: String?
        let assetClass: String?
        var range: String?
        var count: Int?
        /// The providers asked, in this order.
        let providers: [String]
        /// The confirmed symbols that replace `symbol`, per provider.
        let symbols: [String: String]

        func symbol(for provider: String) -> String? { symbols[provider] ?? symbol }

        /// The answer under the symbol that was asked for, whatever the provider calls it.
        func named(_ answer: WireObject, from provider: String) -> WireObject {
            guard let symbol, symbols[provider] != nil, answer["symbol"] != nil else { return answer }
            var answer = answer
            answer["symbol"] = .string(symbol)
            return answer
        }

        var key: String {
            let asked = providers.map { $0 + "=" + (symbol(for: $0) ?? "") }.joined(separator: ",")
            return [
                method.rawValue, assetClass ?? "", symbol ?? "", range ?? "", count.map { String($0) } ?? "", asked,
            ].joined(separator: ":")
        }
    }

    /// How one provider's turn went.
    enum Turn<Answer: Sendable>: Sendable {
        case answer(Answer)
        case overQuota
        case failed(any Error)

        var answer: Answer? {
            if case .answer(let answer) = self { return answer }
            return nil
        }
    }

    /// One provider's turn: the Privacy settings, its quota, the call, and the health record of how
    /// it went. A request the settings refuse is never made, so it costs no quota and says nothing
    /// about the provider's health.
    func ask<Answer: Sendable>(
        _ provider: String, _ call: @Sendable (Adapter) async throws -> Answer?
    ) async -> Turn<Answer> {
        do {
            try await network.preflight()
            guard await governor.reserve(provider) else { return .overQuota }
            guard let adapter = adapters[provider], let answer = try await call(adapter)
            else { throw YahooError("\(provider) has no such request") }
            await ProviderHealth.record(provider, in: database)
            return .answer(answer)
        } catch {
            await ProviderHealth.record(provider, failure: error, in: database)
            return .failed(error)
        }
    }

    /// `fetch`: cache first, then the coalesced race-to-first over the usable chain. `provider` is
    /// asked first; the others follow when it cannot answer.
    func fetch(
        _ method: Method, symbol: String? = nil, assetClass: String? = nil, range: String? = nil,
        count: Int? = nil, provider: String? = nil
    ) async throws -> FetchResult {
        // The saved Settings keys before the key gate, so a request made before the Settings
        // pane was opened still sees them (Astra report 6 #36).
        await keys.hydrateIfNeeded()
        let request = Request(
            method: method, symbol: symbol, assetClass: assetClass, range: range, count: count,
            providers: usableChain(method, assetClass, first: provider),
            // A search looks for the text itself.
            symbols: method == .search ? [:] : try await confirmedSymbols(symbol))
        let key = request.key
        if let cached = await cache.get(key) {
            return FetchResult(provider: cached.provider, data: cached.data, source: .cache)
        }
        // Look up and register under one lock, so two identical requests share one task, and
        // only the task that registered removes its own entry (Astra report 6 #37).
        let (work, registered) = inFlight.withLock { map -> (Task<FetchResult, Never>, Bool) in
            if let existing = map[key] { return (existing, false) }
            let task = Task<FetchResult, Never> { @Sendable in await self.race(request) }
            map[key] = task
            return (task, true)
        }
        let result = await work.value
        if registered {
            inFlight.withLock { map in
                if map[key] == work { map[key] = nil }
            }
        }
        return result
    }

    private func race(_ request: Request) async -> FetchResult {
        for provider in request.providers {
            let turn = await ask(provider) { adapter in
                try await adapterMethod(adapter, request.method)?(
                    request.symbol(for: provider), request.range, request.count)
            }
            guard let answer = turn.answer.map({ request.named($0, from: provider) }) else { continue }
            let cached = CachedFetch(provider: provider, data: .object(answer))
            await cache.set(
                request.key, cached, ttl: Self.ttlByType[request.method.rawValue] ?? Self.defaultTtl)
            return FetchResult(provider: provider, data: .object(answer), source: .live)
        }
        return FetchResult(provider: nil, data: nil, source: .unavailable)
    }

    /// The adapter call one method dispatches to, as a uniform closure.
    private func adapterMethod(_ adapter: Adapter, _ method: Method)
        -> (@Sendable (String?, String?, Int?) async throws -> WireObject)?
    {
        typealias Call = @Sendable (String?, String?, Int?) async throws -> WireObject
        func bySymbol(_ call: (@Sendable (String) async throws -> WireObject)?) -> Call? {
            guard let call else { return nil }
            return { @Sendable symbol, _, _ in try await call(symbol ?? "") }
        }
        switch method {
        case .search: return bySymbol(adapter.search)
        case .quote: return bySymbol(adapter.quote)
        case .fundamentals: return bySymbol(adapter.fundamentals)
        case .analyst: return bySymbol(adapter.analyst)
        case .chart:
            guard let call = adapter.chart else { return nil }
            return { @Sendable symbol, range, _ in try await call(symbol ?? "", range) }
        case .news:
            guard let call = adapter.news else { return nil }
            return { @Sendable symbol, _, count in try await call(symbol ?? "", count) }
        case .macroSearch, .macroSeries:
            return nil
        }
    }

    /// `mergeFundamentals`: lowest precedence first, so the highest-precedence present value
    /// lands last. A null or non-finite number never clobbers a real value.
    static func mergeFundamentals(_ snapshots: [WireValue]) -> WireObject {
        var merged = WireObject()
        for snapshot in snapshots.reversed() {
            guard let object = snapshot.objectValue else { continue }
            for (field, value) in object.entries {
                var missing = false
                switch value {
                case .null: missing = true
                case .number(let number): missing = !number.isFinite
                case .bool, .string, .array, .object: break
                }
                if !missing { merged[field] = value }
            }
        }
        return merged
    }

    /// `fetchFundamentals`: FMP and Yahoo in parallel, merged field-by-field with FMP preferred.
    func fetchFundamentals(symbol: String?, assetClass: String?) async throws -> FetchResult {
        await keys.hydrateIfNeeded()
        let request = Request(
            method: .fundamentals, symbol: symbol, assetClass: assetClass,
            providers: ["fmp", "yahoo"].filter { supports($0, .fundamentals) && isKeyed($0) },
            symbols: try await confirmedSymbols(symbol))
        let key = "merged:" + request.key
        if let cached = await cache.get(key) {
            return FetchResult(provider: cached.provider, data: cached.data, source: .cache)
        }
        let answers = await withTaskGroup(of: (String, WireObject?).self) { group -> [String: WireObject] in
            for provider in request.providers {
                group.addTask { @Sendable in
                    let turn = await self.ask(provider) {
                        try await $0.fundamentals?(request.symbol(for: provider) ?? "")
                    }
                    return (provider, turn.answer.map { request.named($0, from: provider) })
                }
            }
            var answers: [String: WireObject] = [:]
            for await (provider, answer) in group { answers[provider] = answer }
            return answers
        }
        // The reader left: what is missing says nothing about the providers.
        if answers.count < request.providers.count { try Task.checkCancellation() }
        // In the order of preference: the answers arrive in any order.
        let contributors = request.providers.filter { answers[$0] != nil }
        if contributors.isEmpty {
            return FetchResult(provider: nil, data: nil, source: .unavailable)
        }
        let provider = contributors.joined(separator: "+")
        let data = Self.mergeFundamentals(contributors.compactMap { answers[$0].map(WireValue.object) })
        // Without one of the providers the answer is only half of it, so it is not kept for a day.
        let isComplete = contributors.count == request.providers.count
        await cache.set(
            key, CachedFetch(provider: provider, data: .object(data)),
            ttl: isComplete ? Self.ttlByType["fundamentals"] ?? Self.defaultTtl : Self.oneMinute)
        return FetchResult(provider: provider, data: .object(data), source: .live)
    }

    /// `searchMacro`: the parallel union over the macro providers' catalog searches.
    func searchMacro(_ query: String) async -> MacroSearchResult {
        let q = TextWhitespace.trim(query)
        if q.isEmpty { return MacroSearchResult(items: [], source: .live) }
        await keys.hydrateIfNeeded()
        let providers = MacroCatalog.providers.filter { supports($0, .macroSearch) && isKeyed($0) }
        // The providers are part of the key: a new FRED key counts for a search that was already made.
        let key = "macro_search:\(providers.joined(separator: ",")):\(UnicodeCase.lowercased(q))"
        if let cached = await cache.get(key), case .array(let items)? = cached.data {
            return MacroSearchResult(items: items, source: .cache)
        }
        var items: [WireValue] = []
        var complete = true
        for provider in providers {
            if let catalogue = adapters[provider]?.macroCatalogue {
                items.append(contentsOf: catalogue(q))
            } else if let found = await ask(provider, { try await $0.macroSearch?(q) }).answer {
                items.append(contentsOf: found)
            } else {
                complete = false
            }
        }
        // A union with a provider missing is asked again next time, not remembered.
        if complete {
            let cached = CachedFetch(provider: nil, data: .array(items))
            await cache.set(key, cached, ttl: Self.ttlByType["macro_search"] ?? Self.defaultTtl)
        }
        return MacroSearchResult(items: items, source: .live)
    }

    /// `fetchMacroSeries`: provider-pinned, no fallback chain.
    func fetchMacroSeries(
        provider: String,
        seriesId: String,  // lint:allow raw-id the provider's own series identifier
        range: String?
    ) async -> FetchResult {
        let key = "macro_series::\(provider)::\(seriesId)::\(range ?? "")"
        if let cached = await cache.get(key) {
            return FetchResult(provider: cached.provider, data: cached.data, source: .cache)
        }
        guard supports(provider, .macroSeries) else {
            return FetchResult(provider: nil, data: nil, source: .unavailable)
        }
        await keys.hydrateIfNeeded()
        guard isKeyed(provider),
            let data = await ask(provider, { try await $0.macroSeries?(seriesId, range) }).answer
        else { return FetchResult(provider: nil, data: nil, source: .unavailable) }
        let cached = CachedFetch(provider: provider, data: .object(data))
        await cache.set(key, cached, ttl: Self.ttlByType["macro_series"] ?? Self.defaultTtl)
        return FetchResult(provider: provider, data: .object(data), source: .live)
    }

    // MARK: providerRegistry's ADAPTERS

    /// The adapter registry: every provider over its own calls; the keyed ones throw
    /// `requireProviderKey`'s message without a key.
    static func adapters(
        fetcher: any ProviderFetching, keys: ResearchProviderKeyService,
        clock: @escaping @Sendable () async -> Double,
        rates: @escaping YahooResearchAdapter.StoredRates,
        localTimeZone: TimeZone = .current
    ) -> [String: Adapter] {
        let yahoo = YahooClient(fetcher: fetcher)
        // The keyed providers over their own HTTP calls (Astra audit-102 #70).
        let keyed = KeyedResearchContext(fetcher: fetcher, keys: keys, clock: clock)
        return [
            "yahoo": Adapter(
                search: { query in try await YahooResearchAdapter.search(yahoo, query) },
                quote: { symbol in
                    try await YahooResearchAdapter.quote(yahoo, symbol, now: await clock())
                },
                chart: { symbol, range in
                    try await YahooResearchAdapter.chart(
                        yahoo, symbol, range: range, now: await clock(), timeZone: localTimeZone)
                },
                fundamentals: { symbol in
                    try await YahooResearchAdapter.fundamentals(yahoo, symbol, rates: rates)
                },
                analyst: { symbol in try await YahooResearchAdapter.analyst(yahoo, symbol) },
                news: { symbol, count in try await YahooResearchAdapter.news(yahoo, symbol, count: count) }
            ),
            "twelve_data": Adapter(
                search: { query in try await TwelveDataAdapter.search(keyed, query) },
                quote: { symbol in try await TwelveDataAdapter.quote(keyed, symbol) },
                chart: { symbol, range in try await TwelveDataAdapter.chart(keyed, symbol, range: range) }
            ),
            "finnhub": Adapter(
                search: { query in try await FinnhubAdapter.search(keyed, query) },
                quote: { symbol in try await FinnhubAdapter.quote(keyed, symbol) },
                chart: { symbol, range in try await FinnhubAdapter.chart(keyed, symbol, range: range) },
                fundamentals: { symbol in try await FinnhubAdapter.fundamentals(keyed, symbol) },
                analyst: { symbol in try await FinnhubAdapter.analyst(keyed, symbol) },
                news: { symbol, count in try await FinnhubAdapter.news(keyed, symbol, count: count) }
            ),
            "fmp": Adapter(
                search: { query in try await FMPAdapter.search(keyed, query) },
                quote: { symbol in try await FMPAdapter.quote(keyed, symbol) },
                chart: { symbol, range in try await FMPAdapter.chart(keyed, symbol, range: range) },
                fundamentals: { symbol in try await FMPAdapter.fundamentals(keyed, symbol) },
                analyst: { symbol in try await FMPAdapter.analyst(keyed, symbol) }
            ),
            "alpha_vantage": Adapter(
                quote: { symbol in try await AlphaVantageAdapter.quote(keyed, symbol) },
                chart: { symbol, range in try await AlphaVantageAdapter.chart(keyed, symbol, range: range) }
            ),
            "fred": Adapter(
                macroSearch: { query in try await FREDAdapter.macroSearch(keyed, query) },
                macroSeries: { seriesId, range in try await FREDAdapter.macroSeries(keyed, seriesId, range: range) }
            ),
            "eurostat": Adapter(
                macroCatalogue: { query in MacroCatalog.search("eurostat", query) },
                macroSeries: { seriesId, range in
                    try await MacroAdapters.eurostatSeries(
                        fetcher, seriesId, range: range)
                }
            ),
            "dbnomics": Adapter(
                macroCatalogue: { query in MacroCatalog.search("dbnomics", query) },
                macroSeries: { seriesId, range in
                    try await MacroAdapters.dbnomicsSeries(
                        fetcher, seriesId, range: range)
                }
            ),
        ]
    }
}

/// `services/research/adapters/yahooAdapter.ts`: the Yahoo research adapter over the ported
/// `YahooClient`, one method per data type, each returning the adapter's normalized shape.
enum YahooResearchAdapter {
    /// `looseString` as a reply field: a string stays, everything else degrades to undefined.
    static func text(_ value: WireValue?) -> String? {
        if case .string(let text)? = value { return text }
        return nil
    }

    /// `optNumber` as a reply field: a number stays, null stays, anything else degrades.
    static func number(_ value: WireValue?) -> WireValue? {
        switch value {
        case .number(let number)?: return .number(number)
        case .null?: return .null
        case nil, .bool?, .string?, .array?, .object?: return nil
        }
    }

    /// The first present string of a `||` chain, as its own value.
    static func first(_ values: [String?]) -> String? {
        for value in values {
            if let value, !value.isEmpty { return value }
        }
        return nil
    }

    static func search(_ yahoo: YahooClient, _ query: String) async throws -> WireObject {
        let payload = try await yahoo.search(query: query, quotesCount: 8, newsCount: 0)
        guard let body = payload.objectValue else {
            throw YahooError("Yahoo search returned no result")
        }
        var items: [WireValue] = []
        for entry in body["quotes"]?.arrayValue ?? [] {
            guard let quote = entry.objectValue else { continue }
            guard let symbol = text(quote["symbol"]), !symbol.isEmpty else { continue }
            let name = first([text(quote["shortname"]), text(quote["longname"])]) ?? symbol
            items.append(
                .object(
                    WireObject([
                        ("symbol", .string(symbol)),
                        ("name", .string(name)),
                        ("type", .string(text(quote["quoteType"]) ?? "UNKNOWN")),
                        (
                            "exchange",
                            .string(
                                first([text(quote["exchDisp"]), text(quote["exchange"])]) ?? "")
                        ),
                    ])))
        }
        return WireObject([("items", .array(items))])
    }

    static func quote(_ yahoo: YahooClient, _ symbol: String, now: Double) async throws -> WireObject {
        let quotes = try await yahoo.quote(symbols: [symbol], nowMs: now)
        guard let q = quotes.arrayValue?.first?.objectValue else {
            throw YahooError("Yahoo quote returned no result")
        }
        var out = WireObject()
        if let value = text(q["symbol"]) { out["symbol"] = .string(value) }
        if let value = first([text(q["shortName"]), text(q["longName"])]) ?? text(q["symbol"]) {
            out["name"] = .string(value)
        }
        for (field, key) in [
            ("price", "regularMarketPrice"), ("change", "regularMarketChange"),
            ("changePercent", "regularMarketChangePercent"), ("open", "regularMarketOpen"),
            ("dayHigh", "regularMarketDayHigh"), ("dayLow", "regularMarketDayLow"),
            ("prevClose", "regularMarketPreviousClose"), ("volume", "regularMarketVolume"),
            ("avgVolume", "averageDailyVolume3Month"), ("high52w", "fiftyTwoWeekHigh"),
            ("low52w", "fiftyTwoWeekLow"),
        ] {
            if let value = number(q[key]) { out[field] = value }
        }
        out["currency"] = .string(text(q["currency"]) ?? "USD")
        if let value = first([text(q["fullExchangeName"]), text(q["exchange"])]) {
            out["exchange"] = .string(value)
        }
        if let value = text(q["quoteType"]) { out["type"] = .string(value) }
        return out
    }

    static func chart(
        _ yahoo: YahooClient, _ symbol: String, range: String?, now: Double,
        timeZone: TimeZone = .current
    ) async throws -> WireObject {
        let period1 = Self.rangeToDate(range, nowMs: now, timeZone: timeZone)
        let payload = try await yahoo.chart(
            symbol: symbol, period1Ms: period1, period2Ms: nil, nowMs: now, interval: "1d")
        let result = payload.objectValue
        var points: [WireValue] = []
        for entry in result?["quotes"]?.arrayValue ?? [] {
            guard let bar = entry.objectValue else { continue }
            guard case .number(let close)? = bar["close"] else { continue }
            var point = WireObject()
            if case .number(let time)? = bar["date"] { point["time"] = .number(time) }
            point["close"] = .number(close)
            for field in ["high", "low", "volume"] {
                if let value = number(bar[field]) { point[field] = value }
            }
            points.append(.object(point))
        }
        var out = WireObject([("points", .array(points))])
        let meta = result?["meta"]?.objectValue
        out["symbol"] = .string((meta.flatMap { text($0["symbol"]) }) ?? symbol)
        switch meta?["currency"] {
        case .string(let currency)?: out["currency"] = .string(currency)
        case .null?: out["currency"] = .null
        case nil, .bool?, .number?, .array?, .object?: break
        }
        return out
    }

    /// The latest stored euro rate per currency.
    typealias StoredRates = @Sendable () async throws -> [String: PrecisionDecimal]

    /// Yahoo gives a company's market value in the currency it trades in, and its cash flow in the
    /// one of its accounts: dollars and Taiwanese dollars for TSM. The yield compares both in the
    /// trading currency, and stays out without a stored rate.
    private static func freeCashFlowYield(
        _ freeCashFlow: Double, marketCap: Double, trading: String?, accounts: String?, rates: StoredRates
    ) async throws -> Double? {
        // Totals are in whole pounds also when the share price is in pence.
        guard let trading = trading.flatMap({ ResearchMoney.code($0)?.rawValue }),
            let accounts = accounts.flatMap({ ResearchMoney.code($0)?.rawValue }), accounts != trading
        else { return freeCashFlow / marketCap }
        let stored = try await rates()
        return PricesArea.latestConvert(freeCashFlow, accounts, trading, stored).map { $0 / marketCap }
    }

    static func fundamentals(
        _ yahoo: YahooClient, _ symbol: String, rates: StoredRates
    ) async throws -> WireObject {
        let summary = try await yahoo.quoteSummary(
            symbol: symbol,
            modules: ["summaryDetail", "defaultKeyStatistics", "price", "financialData", "assetProfile"])
        let sd = summary?["summaryDetail"]?.objectValue
        let ks = summary?["defaultKeyStatistics"]?.objectValue
        let pr = summary?["price"]?.objectValue
        let fd = summary?["financialData"]?.objectValue
        let ap = summary?["assetProfile"]?.objectValue
        var out = WireObject()
        out["symbol"] = .string(symbol)
        out["name"] = .string(first([text(pr?["longName"]), text(pr?["shortName"])]) ?? symbol)
        if let value = text(pr?["currency"]) { out["currency"] = .string(value) }
        if let value = text(fd?["financialCurrency"]) { out["financialCurrency"] = .string(value) }
        if let value = text(ap?["sector"]) { out["sector"] = .string(value) }
        let marketCap = firstNumber([sd?["marketCap"], pr?["marketCap"]])
        if let marketCap { out["marketCap"] = marketCap }
        for (field, values) in [
            ("pe", [sd?["trailingPE"], ks?["trailingPE"]]),
            ("forwardPE", [sd?["forwardPE"], ks?["forwardPE"]]),
            ("dividendYield", [sd?["dividendYield"], pr?["dividendYield"]]),
        ] {
            if let value = firstNumber(values) { out[field] = value }
        }
        if let value = number(sd?["payoutRatio"]) { out["payoutRatio"] = value }
        if let value = firstNumber([pr?["epsTrailingTwelveMonths"], ks?["trailingEps"]]) {
            out["eps"] = value
        }
        if let value = firstNumber([sd?["beta"], ks?["beta"]]) { out["beta"] = value }
        if let value = number(ks?["priceToBook"]) { out["priceToBook"] = value }
        for (field, key) in [
            ("profitMargin", "profitMargins"), ("grossMargin", "grossMargins"),
            ("operatingMargin", "operatingMargins"), ("revenue", "totalRevenue"),
            ("revenueGrowth", "revenueGrowth"), ("earningsGrowth", "earningsGrowth"),
            ("returnOnEquity", "returnOnEquity"), ("freeCashFlow", "freeCashflow"),
        ] {
            if let value = number(fd?[key]) { out[field] = value }
        }
        if case .number(let debtToEquity)? = fd?["debtToEquity"], debtToEquity.isFinite {
            out["debtToEquity"] = .number(debtToEquity / 100)
        }
        if let value = number(fd?["currentRatio"]) { out["currentRatio"] = value }
        if let value = number(fd?["quickRatio"]) { out["quickRatio"] = value }
        if let marketCap, case .number(let cap) = marketCap,
            case .number(let freeCashFlow)? = fd?["freeCashflow"],
            freeCashFlow.isFinite, cap > 0,
            let yield = try await freeCashFlowYield(
                freeCashFlow, marketCap: cap, trading: text(pr?["currency"]),
                accounts: text(fd?["financialCurrency"]), rates: rates)
        {
            out["fcfYield"] = .number(yield)
        }
        return out
    }

    /// The adapter's own `rangeToDate` (`RANGE_TO_PERIOD1`, 1mo for an unknown range): the
    /// day ranges count back from now, the month and year ranges from local midnight in the
    /// process's zone (or `timeZone`, for a replay of a corpus recorded in another zone), and
    /// `max` is the epoch. A month too short for the day starts on its last day: one month
    /// before 31 March is 28 February, where the TypeScript's `Date` gives 3 March.
    static func rangeToDate(_ range: String?, nowMs: Double, timeZone: TimeZone = .current) -> Double {
        func local(monthsBack: Int, yearsBack: Int) -> Double {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let today = calendar.startOfDay(for: Date(timeIntervalSince1970: nowMs / 1000))
            guard let date = calendar.date(byAdding: DateComponents(year: -yearsBack, month: -monthsBack), to: today)
            else { return 0 }
            return (date.timeIntervalSince1970 * 1000).rounded()
        }
        switch range ?? "" {
        case "1d": return nowMs - 1 * 86_400_000  // lint:allow string-literal-compare the TypeScript chart range keys
        case "5d": return nowMs - 5 * 86_400_000  // lint:allow string-literal-compare the TypeScript chart range keys
        case "3mo": return local(monthsBack: 3, yearsBack: 0)  // lint:allow string-literal-compare the TypeScript chart range keys
        case "6mo": return local(monthsBack: 6, yearsBack: 0)  // lint:allow string-literal-compare the TypeScript chart range keys
        case "1y": return local(monthsBack: 0, yearsBack: 1)  // lint:allow string-literal-compare the TypeScript chart range keys
        case "2y": return local(monthsBack: 0, yearsBack: 2)  // lint:allow string-literal-compare the TypeScript chart range keys
        case "5y": return local(monthsBack: 0, yearsBack: 5)  // lint:allow string-literal-compare the TypeScript chart range keys
        case "max": return 0  // lint:allow string-literal-compare the TypeScript chart range keys
        default: return local(monthsBack: 1, yearsBack: 0)
        }
    }

    /// `firstNumber`: the first present finite number of a `??` chain.
    static func firstNumber(_ values: [WireValue?]) -> WireValue? {
        for value in values {
            if case .number(let number)? = value, number.isFinite { return .number(number) }
        }
        return nil
    }

    static func analyst(_ yahoo: YahooClient, _ symbol: String) async throws -> WireObject {
        let summary = try await yahoo.quoteSummary(
            symbol: symbol, modules: ["recommendationTrend", "upgradeDowngradeHistory", "financialData"])
        let trend = summary?["recommendationTrend"]?.objectValue?["trend"]?.arrayValue ?? []
        let current = trend.first {
            $0.objectValue?["period"]?.stringValue == MarketLookupArea.currentPeriod
        } ?? trend.first
        var out = WireObject()
        out["symbol"] = .string(symbol)
        if let bucket = current?.objectValue {
            func bucketNumber(_ value: WireValue?) -> WireValue {
                if case .number(let number)? = value { return .number(number) }
                return .number(0)
            }
            out["consensus"] = .object(
                WireObject([
                    ("strongBuy", bucketNumber(bucket["strongBuy"])),
                    ("buy", bucketNumber(bucket["buy"])),
                    ("hold", bucketNumber(bucket["hold"])),
                    ("sell", bucketNumber(bucket["sell"])),
                    ("strongSell", bucketNumber(bucket["strongSell"])),
                ]))
        }
        let fd = summary?["financialData"]?.objectValue
        for (field, key) in [
            ("targetMean", "targetMeanPrice"), ("targetHigh", "targetHighPrice"),
            ("targetLow", "targetLowPrice"), ("numberOfAnalysts", "numberOfAnalystOpinions"),
        ] {
            if let value = number(fd?[key]) { out[field] = value }
        }
        var actions: [WireValue] = []
        for entry in summary?["upgradeDowngradeHistory"]?.objectValue?["history"]?.arrayValue ?? []
        where actions.count < 10 {
            guard let item = entry.objectValue else { continue }
            var action = WireObject()
            if let date = item["epochGradeDate"] {
                switch date {
                case .number(let ms): action["date"] = .string(Self.iso(ms))
                case .null, .bool, .string, .array, .object: action["date"] = .null
                }
            }
            if let value = text(item["firm"]) { action["firm"] = .string(value) }
            if let value = text(item["toGrade"]) { action["toGrade"] = .string(value) }
            if let value = text(item["fromGrade"]), !value.isEmpty {
                action["fromGrade"] = .string(value)
            }
            if let value = text(item["action"]) { action["action"] = .string(value) }
            actions.append(.object(action))
        }
        out["recentActions"] = .array(actions)
        return out
    }

    /// `JSON.stringify(new Date(ms))`: the canonical UTC instant.
    static func iso(_ milliseconds: Double) -> String {
        let instant = SQLTimestamps.Instant(ms: Int64(milliseconds))
        return (try? SQLTimestamps.formatInstant(instant))
            .flatMap { SQLRow.isoMilliseconds(fromCanonical: $0) } ?? "Invalid Date"
    }

    static func news(_ yahoo: YahooClient, _ symbol: String, count: Int?) async throws -> WireObject {
        let newsCount = Swift.min(count ?? 20, 50)
        let payload = try await yahoo.search(query: symbol, quotesCount: 0, newsCount: newsCount)
        guard let body = payload.objectValue else {
            throw YahooError("Yahoo search returned no result")
        }
        var articles: [WireValue] = []
        for entry in body["news"]?.arrayValue ?? [] {
            guard let item = entry.objectValue else { continue }
            var article = WireObject()
            if let value = item["title"] { article["title"] = value }
            if let value = item["link"] { article["link"] = value }
            if let value = item["publisher"] { article["publisher"] = value }
            article["publishedAt"] = Self.publishedAt(item["providerPublishTime"])
            if let thumbnail = MarketLookupService.pickBestThumbnail(item["thumbnail"]) {
                article["thumbnail"] = .string(thumbnail)
            }
            article["relatedSymbols"] = .array([.string(symbol)])
            articles.append(.object(article))
        }
        return WireObject([("articles", .array(articles))])
    }

    /// The adapter's `publishedAt`: the coercion leaves absent, null and empty answers as
    /// `undefined` (the dropped key), every other value is the Date it built, whose
    /// `getTime()` is the milliseconds (NaN, which `JSON.stringify` writes as null, for an
    /// unparseable text the coercion passed through).
    static func publishedAt(_ value: WireValue?) -> WireValue? {
        switch value {
        case nil, .null?, .string("")?:
            return nil
        case .number(let number)?:
            return .number(number)
        case .string(let text)?:
            if let ms = MarketLookupService.parsedDate(text) { return .number(ms) }
            return .null
        case .bool?, .array?, .object?:
            return .null
        }
    }
}
