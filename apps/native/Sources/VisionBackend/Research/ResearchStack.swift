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

    /// The in-memory TTL cache, keyed exactly as the TypeScript composes its keys.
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

    /// The per-day counters mirrored in `provider_quota`; `tryReserveDay`'s atomic upsert is
    /// the ceiling a metered provider's reserve fails closed against.
    struct QuotaStore: Sendable {
        let getDayCount: @Sendable (String, String) async throws -> Double
        let addDayCount: @Sendable (String, String, Double) async throws -> Void
        let tryReserveDay: @Sendable (String, String, Double, Double) async throws -> Double?
    }

    /// `createQuotaGovernor`: the minute buckets and the day mirror, over the persistent store.
    final class Governor: Sendable {
        private let minuteBuckets = Mutex<[String: (startMs: Double, count: Double)]>([:])
        private let dayMirror = Mutex<[String: Double]>([:])
        private let store: QuotaStore?
        private let now: @Sendable () async -> Double

        init(store: QuotaStore?, now: @escaping @Sendable () async -> Double) {
            self.store = store
            self.now = now
        }

        private func limit(_ provider: String) -> (perMinute: Double?, perDay: Double?) {
            ResearchStack.providerLimits[provider] ?? (nil, nil)
        }

        private func minuteBucket(_ provider: String, _ instant: Double) -> (startMs: Double, count: Double) {
            minuteBuckets.withLock { buckets in
                if let bucket = buckets[provider], instant - bucket.startMs < ResearchStack.oneMinute {
                    return bucket
                }
                let bucket = (startMs: instant, count: 0.0)
                buckets[provider] = bucket
                return bucket
            }
        }

        private func dayKey(_ instant: Double) -> String {
            (try? CalendarDays.utcDay(epochMilliseconds: Int(instant))) ?? ""
        }

        private func dayCount(_ provider: String, _ key: String) async throws -> Double {
            let mirrorKey = "\(provider):\(key)"
            // Evict the mirror's entries for other days, as the TypeScript's own leak guard does.
            dayMirror.withLock { mirror in
                for other in mirror.keys where !other.hasSuffix(key) { mirror[other] = nil }
            }
            if let mirrored = dayMirror.withLock({ $0[mirrorKey] }) { return mirrored }
            var stored = 0.0
            if let store { stored = (try? await store.getDayCount(provider, key)) ?? 0 }
            dayMirror.withLock { $0[mirrorKey] = stored }
            return stored
        }

        /// `reserve`: unmetered providers answer true without touching anything.
        func reserve(_ provider: String, _ n: Double = 1) async -> Bool {
            let lim = limit(provider)
            if lim.perMinute == nil && lim.perDay == nil { return true }
            let instant = await now()
            let minute = minuteBucket(provider, instant)
            if let perMinute = lim.perMinute, minute.count + n > perMinute { return false }
            let key = dayKey(instant)
            if let perDay = lim.perDay {
                guard let store else { return false }
                guard let reserved = try? await store.tryReserveDay(provider, key, perDay, n)
                else { return false }
                dayMirror.withLock { $0["\(provider):\(key)"] = reserved }
            }
            if lim.perMinute != nil {
                minuteBuckets.withLock { buckets in
                    var bucket = buckets[provider] ?? (startMs: instant, count: 0)
                    bucket.count += n
                    buckets[provider] = bucket
                }
            }
            return true
        }

        /// `canSpend` + `spend`, the fallback pair a store-less governor answers through.
        func canSpend(_ provider: String) async -> Bool {
            let lim = limit(provider)
            if lim.perMinute == nil && lim.perDay == nil { return true }
            let instant = await now()
            if let perMinute = lim.perMinute, minuteBucket(provider, instant).count >= perMinute {
                return false
            }
            if let perDay = lim.perDay {
                let count = (try? await dayCount(provider, dayKey(instant))) ?? 0
                if count >= perDay { return false }
            }
            return true
        }

        func spend(_ provider: String, _ n: Double = 1) async {
            let lim = limit(provider)
            if lim.perMinute == nil && lim.perDay == nil { return }
            let instant = await now()
            if lim.perMinute != nil {
                minuteBuckets.withLock { buckets in
                    var bucket = buckets[provider] ?? (startMs: instant, count: 0)
                    bucket.count += n
                    buckets[provider] = bucket
                }
            }
            let key = dayKey(instant)
            let count = (try? await dayCount(provider, key)) ?? 0
            dayMirror.withLock { $0["\(provider):\(key)"] = count + n }
            if let store { try? await store.addDayCount(provider, key, n) }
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
        var macroSeries: (@Sendable (String, String?) async throws -> WireObject)? = nil

        func supports(_ method: Method) -> Bool {
            switch method {
            case .search: return search != nil
            case .quote: return quote != nil
            case .chart: return chart != nil
            case .fundamentals: return fundamentals != nil
            case .analyst: return analyst != nil
            case .news: return news != nil
            case .macroSearch: return macroSearch != nil
            case .macroSeries: return macroSeries != nil
            }
        }
    }

    // MARK: providerHealthService.ts's record sinks

    /// `PROVIDER_DEFINITIONS`: the providers whose health the aggregator records, with the
    /// kind each is stored under. A provider outside the roster is a no-op, as there.
    static let healthKinds: [String: String] = [
        "binance": "price", "yahoo": "price", "kinesis": "price",
        "ecb": "fx", "open.er-api": "fx", "statbel": "inflation", "eurostat": "inflation",
        "twelve_data": "research", "finnhub": "research", "fmp": "research",
        "alpha_vantage": "research",
    ]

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
    private let keys: ResearchProviderKeyService
    let cache: Cache
    private let governor: Governor
    private let adapters: [String: Adapter]
    private let inFlight = Mutex<[String: Task<FetchResult, Never>]>([:])

    init(
        database: BackendDatabase, fetcher: any ProviderFetching, keys: ResearchProviderKeyService
    ) {
        self.database = database
        self.keys = keys
        // `Date.now()` through the session clock (the replay's wall); the session only fails
        // to open when the database is gone, where the system clock stands in.
        let clock: @Sendable () async -> Double = { @Sendable in
            (try? await database.run { session in Double(session.currentInstant().ms) })
                ?? (Date().timeIntervalSince1970 * 1000).rounded(.down)
        }
        self.cache = Cache(now: clock)
        self.governor = Governor(store: ResearchStack.quotaStore(database), now: clock)
        self.adapters = ResearchStack.adapters(fetcher: fetcher, keys: keys, clock: clock)
    }

    /// `createDbQuotaStore`: the three `provider_quota` statements.
    static func quotaStore(_ database: BackendDatabase) -> QuotaStore {
        QuotaStore(
            getDayCount: { provider, day in
                try await database.run { session in
                    let row = try session.row(
                        "SELECT count FROM provider_quota WHERE provider = ? AND window_date = ?",
                        [.text(provider), .text(day)])
                    return (row.flatMap { try? $0.optionalInt64("count") }).map(Double.init) ?? 0
                }
            },
            addDayCount: { provider, day, delta in
                try await database.run { session in
                    _ = try session.write(
                        """
                        INSERT INTO provider_quota (provider, window_date, count, updated_at)
                        VALUES (?, ?, ?, now())
                        ON CONFLICT (provider, window_date)
                        DO UPDATE SET count = provider_quota.count + excluded.count
                        """,
                        [.text(provider), .text(day), .integer(Int64(delta))])
                }
            },
            tryReserveDay: { provider, day, limit, delta in
                try await database.run { session -> Double? in
                    let row = try session.row(
                        """
                        INSERT INTO provider_quota (provider, window_date, count, updated_at)
                        VALUES (?, ?, ?, now())
                        ON CONFLICT (provider, window_date)
                        DO UPDATE SET count = provider_quota.count + excluded.count, updated_at = now()
                        WHERE provider_quota.count + excluded.count <= ?
                        RETURNING count
                        """,
                        [.text(provider), .text(day), .integer(Int64(delta)), .integer(Int64(limit))])
                    return row.flatMap { try? $0.optionalInt64("count") }.map(Double.init)
                }
            })
    }

    /// `recordSuccess`/`recordError` of `providerHealthService.ts`: fire-and-forget upserts on
    /// `provider_health`, one row per known provider.
    func recordSuccess(_ provider: String) async {
        guard let kind = Self.healthKinds[provider] else { return }
        _ = try? await database.run { session in
            try session.write(
                """
                INSERT INTO provider_health (provider, kind, last_success_at, consecutive_failures, updated_at)
                VALUES (?, ?, now(), 0, now())
                ON CONFLICT (provider) DO UPDATE SET
                  last_success_at = now(), consecutive_failures = 0, updated_at = now()
                """,
                [.text(provider), .text(kind)])
        }
    }

    func recordError(_ provider: String, _ error: any Error) async {
        guard let kind = Self.healthKinds[provider] else { return }
        let message = String(Self.errorText(error).prefix(1000))
        _ = try? await database.run { session in
            try session.write(
                """
                INSERT INTO provider_health (provider, kind, last_error_at, last_error,
                  consecutive_failures, updated_at)
                VALUES (?, ?, now(), ?, 1, now())
                ON CONFLICT (provider) DO UPDATE SET
                  last_error_at = now(), last_error = excluded.last_error,
                  consecutive_failures = provider_health.consecutive_failures + 1, updated_at = now()
                """,
                [.text(provider), .text(kind), .text(message)])
        }
    }

    /// `errMessage`: the Error's own message, or the value's String form.
    static func errorText(_ error: any Error) -> String {
        if let error = error as? YahooError { return error.message }
        if let error = error as? BackendHTTPError { return error.message }
        return String(describing: error)
    }

    /// The effective-key gate of `providerKeys.ts`: keyless providers are always usable.
    func isKeyed(_ provider: String) -> Bool {
        guard let entry = ResearchProviderKeysArea.providers.first(where: { $0.provider == provider })
        else { return true }
        return keys.providerKey(entry.provider) != nil
    }

    func adapter(_ provider: String) -> Adapter? { adapters[provider] }

    /// `adapterSupports`.
    func supports(_ provider: String, _ method: Method) -> Bool {
        adapters[provider]?.supports(method) ?? false
    }

    /// `usableChain`: the capability chain filtered by method support and the key gate.
    func usableChain(_ method: Method, _ assetClass: String?) -> [String] {
        Self.providerChain(method, assetClass).filter { supports($0, method) && isKeyed($0) }
    }

    /// `reserveProvider`: the governor's atomic reserve, or its canSpend/spend fallback.
    func reserve(_ provider: String) async -> Bool {
        await governor.reserve(provider)
    }

    /// `fetch`: cache first, then the coalesced race-to-first over the usable chain.
    func fetch(
        _ method: Method, symbol: String? = nil, assetClass: String? = nil, range: String? = nil,
        count: Int? = nil
    ) async throws -> FetchResult {
        let dataType = method.rawValue
        let key = "\(dataType):\(assetClass ?? ""):\(symbol ?? ""):\(range ?? "")"
        if let cached = await cache.get(key) {
            return FetchResult(provider: cached.provider, data: cached.data, source: .cache)
        }
        // The saved Settings keys before the key gate, so a request made before the Settings
        // pane was opened still sees them (Astra report 6 #36).
        await keys.hydrateIfNeeded()
        // Look up and register under one lock, so two identical requests share one task, and
        // only the task that registered removes its own entry (Astra report 6 #37).
        let (work, registered) = inFlight.withLock { map -> (Task<FetchResult, Never>, Bool) in
            if let existing = map[key] { return (existing, false) }
            let task = Task<FetchResult, Never> { @Sendable in
                await self.race(
                    method, assetClass: assetClass, symbol: symbol, range: range, count: count)
            }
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

    private func race(
        _ method: Method, assetClass: String?, symbol: String?, range: String?, count: Int?
    ) async -> FetchResult {
        let dataType = method.rawValue
        for provider in usableChain(method, assetClass) {
            guard await reserve(provider) else { continue }
            do {
                guard let adapter = adapters[provider], let call = adapterMethod(adapter, method)
                else { throw YahooError("\(provider) adapter has no \(method.rawValue)()") }
                let data = try await call(symbol, range, count)
                await recordSuccess(provider)
                let cached = CachedFetch(provider: provider, data: .object(data))
                await cache.set(
                    "\(dataType):\(assetClass ?? ""):\(symbol ?? ""):\(range ?? "")", cached,
                    ttl: Self.ttlByType[dataType] ?? Self.defaultTtl)
                return FetchResult(provider: provider, data: .object(data), source: .live)
            } catch {
                await recordError(provider, error)
            }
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
                default: break
                }
                if !missing { merged[field] = value }
            }
        }
        return merged
    }

    /// `fetchFundamentals`: FMP and Yahoo in parallel, merged field-by-field with FMP preferred.
    func fetchFundamentals(symbol: String?, assetClass: String?) async -> FetchResult {
        let key = "fundamentals:merged:\(assetClass ?? ""):\(symbol ?? "")"
        if let cached = await cache.get(key) {
            return FetchResult(provider: cached.provider, data: cached.data, source: .cache)
        }
        await keys.hydrateIfNeeded()
        let order = ["fmp", "yahoo"].filter { supports($0, .fundamentals) && isKeyed($0) }
        let settled = await withTaskGroup(
            of: (String, WireObject?).self
        ) { group -> [(String, WireObject?)] in
            for provider in order {
                group.addTask { @Sendable in
                    guard await self.reserve(provider) else { return (provider, nil) }
                    do {
                        guard let adapter = self.adapters[provider], let call = adapter.fundamentals
                        else { throw YahooError("\(provider) adapter has no fundamentals()") }
                        let data = try await call(symbol ?? "")
                        await self.recordSuccess(provider)
                        return (provider, data)
                    } catch {
                        await self.recordError(provider, error)
                        return (provider, nil)
                    }
                }
            }
            var out: [(String, WireObject?)] = []
            for await entry in group { out.append(entry) }
            return out
        }
        let contributions = settled.compactMap { entry -> (String, WireObject)? in
            entry.1.map { (entry.0, $0) }
        }
        if contributions.isEmpty {
            return FetchResult(provider: nil, data: nil, source: .unavailable)
        }
        let provider = contributions.map(\.0).joined(separator: "+")
        let data = Self.mergeFundamentals(contributions.map { .object($0.1) })
        let cached = CachedFetch(provider: provider, data: .object(data))
        await cache.set(
            key, cached, ttl: Self.ttlByType["fundamentals"] ?? Self.defaultTtl)
        return FetchResult(provider: provider, data: .object(data), source: .live)
    }

    /// `searchMacro`: the parallel union over the macro providers' catalog searches.
    func searchMacro(_ query: String) async -> MacroSearchResult {
        let q = TextWhitespace.trim(query)
        if q.isEmpty { return MacroSearchResult(items: [], source: .live) }
        let key = "macro_search::\(UnicodeCase.lowercased(q))"
        if let cached = await cache.get(key), case .array(let items)? = cached.data {
            return MacroSearchResult(items: items, source: .cache)
        }
        await keys.hydrateIfNeeded()
        let providers = MacroCatalog.providers.filter { supports($0, .macroSearch) && isKeyed($0) }
        var items: [WireValue] = []
        for provider in providers {
            guard await reserve(provider) else { continue }
            if let call = adapters[provider]?.macroSearch {
                do {
                    items.append(contentsOf: try await call(q))
                    await recordSuccess(provider)
                } catch {
                    await recordError(provider, error)
                }
            }
        }
        let cached = CachedFetch(provider: nil, data: .array(items))
        await cache.set(key, cached, ttl: Self.ttlByType["macro_search"] ?? Self.defaultTtl)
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
        guard isKeyed(provider) else {
            return FetchResult(provider: nil, data: nil, source: .unavailable)
        }
        guard await reserve(provider) else {
            return FetchResult(provider: nil, data: nil, source: .unavailable)
        }
        do {
            guard let adapter = adapters[provider], let call = adapter.macroSeries
            else { throw YahooError("\(provider) adapter has no macroSeries()") }
            let data = try await call(seriesId, range)
            await recordSuccess(provider)
            let cached = CachedFetch(provider: provider, data: .object(data))
            await cache.set(key, cached, ttl: Self.ttlByType["macro_series"] ?? Self.defaultTtl)
            return FetchResult(provider: provider, data: .object(data), source: .live)
        } catch {
            await recordError(provider, error)
            return FetchResult(provider: nil, data: nil, source: .unavailable)
        }
    }

    // MARK: providerRegistry's ADAPTERS

    /// The adapter registry: every provider over its own calls; the keyed ones throw
    /// `requireProviderKey`'s message without a key.
    static func adapters(
        fetcher: any ProviderFetching, keys: ResearchProviderKeyService,
        clock: @escaping @Sendable () async -> Double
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
                    try await YahooResearchAdapter.chart(yahoo, symbol, range: range, now: await clock())
                },
                fundamentals: { symbol in try await YahooResearchAdapter.fundamentals(yahoo, symbol) },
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
                macroSearch: { query in MacroCatalog.search("eurostat", query) },
                macroSeries: { seriesId, range in
                    try await MacroAdapters.eurostatSeries(
                        fetcher, seriesId, range: range)
                }
            ),
            "dbnomics": Adapter(
                macroSearch: { query in MacroCatalog.search("dbnomics", query) },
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
        default: return nil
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
        _ yahoo: YahooClient, _ symbol: String, range: String?, now: Double
    ) async throws -> WireObject {
        let period1 = Self.rangeToDate(range, nowMs: now)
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
        default: break
        }
        return out
    }

    static func fundamentals(_ yahoo: YahooClient, _ symbol: String) async throws -> WireObject {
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
            freeCashFlow.isFinite, cap > 0
        {
            out["fcfYield"] = .number(freeCashFlow / cap)
        }
        return out
    }

    /// The adapter's own `rangeToDate` (`RANGE_TO_PERIOD1`, 1mo for an unknown range): the
    /// day ranges count back from now, the month and year ranges are `new Date(y, m - n, d)`
    /// at local midnight in the process's zone (the field overflow normalizes, as `Date`
    /// does), and `max` is the epoch.
    static func rangeToDate(_ range: String?, nowMs: Double) -> Double {
        func local(monthsBack: Int, yearsBack: Int) -> Double {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            let today = calendar.dateComponents(
                [.year, .month, .day], from: Date(timeIntervalSince1970: nowMs / 1000))
            var components = DateComponents()
            components.year = (today.year ?? 1970) - yearsBack
            components.month = (today.month ?? 1) - monthsBack
            components.day = today.day
            guard let date = calendar.date(from: components) else { return 0 }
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
                default: action["date"] = .null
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
        default:
            return .null
        }
    }
}
