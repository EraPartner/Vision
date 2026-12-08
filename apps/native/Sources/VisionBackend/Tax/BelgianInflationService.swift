import Foundation
import Synchronization

/// The orchestration of `services/belgianInflationService.ts` around the already-ported
/// parsing rules (`BelgianInflation.swift`): `getInflationRates`' decision layers — the
/// memory-cache freshness rule, the `belgian_inflation_rates` read/save, the Statbel and
/// Eurostat fetches with their retries and provider-health writes, and the background
/// refresh's single flight — plus `warmInflationCache` over them. Every outbound call is
/// an injected collaborator of `BelgianInflationDeps`, as `InflationRunDeps` is on the
/// TypeScript side; the recorded scenarios of `parity/plans/inflation-rates.jsonl` pin each
/// layer. The warn throttle (`logStatbelFallbackWarning`) only shapes log output, so it
/// stays on Bun's side of the port.
public enum BelgianInflationService {
    /// `STATBEL_REQUEST_TIMEOUT_MS`, as `AbortSignal.timeout`'s seconds.
    static let requestTimeout: TimeInterval = 10

    /// `STATBEL_MAX_RETRIES_PER_URL`: two retries after the first attempt, per URL.
    static let maxRetriesPerUrl = 2

    /// `STATBEL_RETRY_BASE_DELAY_MS`, multiplied by the attempt index plus one.
    static let retryBaseDelayMs = 500.0

    /// `CACHE_LIFETIME_MS`: how long the memory cache answers before the database is read.
    public static let cacheLifetimeMs = 24 * 60 * 60 * 1000.0

    /// `INFLATION_INSERT_CHUNK`: rows per upsert statement.
    static let insertChunk = 1000

    /// `STATBEL_CANDIDATE_URLS`, in order.
    static let statbelCandidateUrls = [
        "https://bestat.statbel.fgov.be/bestat/api/views/86586e27-90ac-47c6-87ce-64b63194e605/result/JSON",
        "https://bestat.economie.fgov.be/bestat/api/views/86586e27-90ac-47c6-87ce-64b63194e605/result/JSON",
    ]

    /// `EUROSTAT_HICP_INDEX_URL`.
    static let eurostatUrl =
        "https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data/prc_hicp_midx?geo=BE&coicop=CP00&unit=I15"

    /// An error whose message the corpus records: the transport failure, the HTTP status
    /// line, the empty-parse line or the network-policy refusal.
    public struct InflationError: Error, Sendable {
        public let message: String

        public init(_ message: String) {
            self.message = message
        }
    }

    /// `errorMessage`: an `Error`'s message, `undefined` for a thrown non-error.
    static func message(_ error: any Error) -> String {
        if let inflation = error as? InflationError { return inflation.message }
        return String(describing: error)
    }

    /// `InflationRatesResult`.
    public struct Result: Sendable {
        public let source: String
        public let rates: [BelgianInflation.Rate]

        init(source: String, rates: [BelgianInflation.Rate]) {
            self.source = source
            self.rates = rates
        }
    }

    /// `GetInflationRatesOptions`: the loose inputs the route hands over, unnormalised.
    public struct Options: Sendable {
        public var startMonth: WireValue?
        public var endMonth: WireValue?
        public var forceRefresh: WireValue?
        public var dbOnly: WireValue?
        public var scheduleBackgroundRefresh: WireValue?

        public init(
            startMonth: WireValue? = nil,
            endMonth: WireValue? = nil,
            forceRefresh: WireValue? = nil,
            dbOnly: WireValue? = nil,
            scheduleBackgroundRefresh: WireValue? = nil
        ) {
            self.startMonth = startMonth
            self.endMonth = endMonth
            self.forceRefresh = forceRefresh
            self.dbOnly = dbOnly
            self.scheduleBackgroundRefresh = scheduleBackgroundRefresh
        }

        /// The default warm call, as `warmInflationCache` builds it.
        static func warm(allowExternal: Bool) -> Options {
            Options(dbOnly: .bool(true), scheduleBackgroundRefresh: .bool(allowExternal))
        }
    }

    /// `InflationRunDeps`: the collaborators the orchestration runs over. The app passes the
    /// database, the live fetcher and the ported provider-health writer; the parity replay
    /// passes scripted ones.
    public struct Deps: Sendable {
        public var database: BackendDatabase
        public var fetcher: any ProviderFetching
        public var now: @Sendable () -> Double
        public var sleep: @Sendable (_ ms: Double) async -> Void
        public var networkAllowed: @Sendable () async throws -> Void
        public var recordProviderSuccess: @Sendable (_ provider: String) -> Void
        public var recordProviderError: @Sendable (_ provider: String, _ message: String) -> Void

        public init(
            database: BackendDatabase,
            fetcher: any ProviderFetching,
            now: @escaping @Sendable () -> Double,
            sleep: @escaping @Sendable (_ ms: Double) async -> Void,
            networkAllowed: @escaping @Sendable () async throws -> Void,
            recordProviderSuccess: @escaping @Sendable (_ provider: String) -> Void,
            recordProviderError: @escaping @Sendable (_ provider: String, _ message: String) -> Void
        ) {
            self.database = database
            self.fetcher = fetcher
            self.now = now
            self.sleep = sleep
            self.networkAllowed = networkAllowed
            self.recordProviderSuccess = recordProviderSuccess
            self.recordProviderError = recordProviderError
        }
    }

    // MARK: - The decision layers (`getInflationRates`)

    /// `getInflationRates` over the injected collaborators and the shared state. The first
    /// thrown error wins, as the layer order fixes it: a fresh cache answers before any
    /// read, database rows answer before any fetch (unless refreshed by force), and a failed
    /// external refresh falls back to the database rows it read.
    public static func rates(
        _ options: Options, state: BelgianInflationState, deps: Deps
    ) async throws -> Result {
        let normalizedStart = options.startMonth.flatMap { BelgianInflation.normalizeMonthInput($0) }
        let normalizedEnd = options.endMonth.flatMap { BelgianInflation.normalizeMonthInput($0) }
        let forceRefreshMode = options.forceRefresh.map { BelgianInflation.isTruthy($0) } ?? false
        let dbOnlyMode = !forceRefreshMode && (options.dbOnly.map { BelgianInflation.isTruthy($0) } ?? false)
        let scheduleBackgroundRefreshMode =
            !forceRefreshMode
            && (options.scheduleBackgroundRefresh.map { BelgianInflation.isTruthy($0) } ?? false)

        if !forceRefreshMode, !dbOnlyMode, let cache = state.memoryCache(),
            deps.now() - cache.timestamp < cacheLifetimeMs
        {
            return Result(
                source: "memory",
                rates: BelgianInflation.filterRates(
                    cache.rates, startMonth: normalizedStart, endMonth: normalizedEnd))
        }

        let dbRates = try await deps.database.run { session in
            try loadFromDatabase(session, startMonth: normalizedStart, endMonth: normalizedEnd)
        }
        if !forceRefreshMode && !dbRates.isEmpty {
            let allDbRates = try await deps.database.run { session in
                try loadFromDatabase(session, startMonth: nil, endMonth: nil)
            }
            state.setMemoryCache(allDbRates, timestamp: deps.now())

            if dbOnlyMode && scheduleBackgroundRefreshMode {
                scheduleBackgroundRefresh(state: state, deps: deps)
            }

            return Result(source: "database", rates: dbRates)
        }

        if dbOnlyMode {
            if scheduleBackgroundRefreshMode {
                scheduleBackgroundRefresh(state: state, deps: deps)
            }
            return Result(source: "database", rates: dbRates)
        }

        do {
            let external = try await refreshFromExternalAndPersist(state: state, deps: deps)
            return Result(
                source: external.source,
                rates: BelgianInflation.filterRates(
                    external.rates, startMonth: normalizedStart, endMonth: normalizedEnd))
        } catch {
            // Cache the *full* rate set, never a date-range-filtered subset — caching the
            // subset let a later wider-range call get a truncated cache hit.
            let allDbRates = try await deps.database.run { session in
                try loadFromDatabase(session, startMonth: nil, endMonth: nil)
            }
            state.setMemoryCache(allDbRates, timestamp: deps.now())
            let fallbackRates =
                !dbRates.isEmpty
                ? dbRates
                : BelgianInflation.filterRates(
                    allDbRates, startMonth: normalizedStart, endMonth: normalizedEnd)
            return Result(source: "database", rates: fallbackRates)
        }
    }

    /// `warmInflationCache`: the db-only warm call the warmup's inflation chain makes, which
    /// may schedule the background refresh while it answers.
    public static func warmCache(
        allowExternal: Bool, state: BelgianInflationState, deps: Deps
    ) async throws -> Result {
        try await rates(.warm(allowExternal: allowExternal), state: state, deps: deps)
    }

    // MARK: - The external fetch with retries and provider health

    /// `refreshFromExternalAndPersist`: fetch, save, then cache the fetched set.
    private static func refreshFromExternalAndPersist(
        state: BelgianInflationState, deps: Deps
    ) async throws -> Result {
        let external = try await fetchExternalRates(deps)
        let fetchedRates = external.rates
        try await deps.database.run { session in
            try saveToDatabase(session, rates: fetchedRates, source: external.source)
        }
        state.setMemoryCache(fetchedRates, timestamp: deps.now())
        return Result(source: external.source, rates: fetchedRates)
    }

    /// `fetchExternalInflationRates`: Statbel first, Eurostat as fallback; a switched-off
    /// source is not a provider failure, so it is neither retried nor recorded.
    private static func fetchExternalRates(
        _ deps: Deps
    ) async throws -> (source: String, rates: [BelgianInflation.Rate]) {
        try await deps.networkAllowed()
        do {
            let rates = try await fetchFromStatbel(deps)
            deps.recordProviderSuccess("statbel")
            return ("statbel", rates)
        } catch {
            deps.recordProviderError("statbel", message(error))
        }

        do {
            let rates = try await fetchFromEurostat(deps)
            deps.recordProviderSuccess("eurostat")
            return ("eurostat", rates)
        } catch {
            deps.recordProviderError("eurostat", message(error))
            throw error
        }
    }

    /// `fetchFromStatbel`: each candidate URL in turn, its attempts retried.
    private static func fetchFromStatbel(_ deps: Deps) async throws -> [BelgianInflation.Rate] {
        var lastError: (any Error)?
        for url in statbelCandidateUrls {
            do {
                return try await fetchWithRetries(url, parse: .statbel, deps: deps)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? InflationError("Failed to fetch Belgian inflation rates from Statbel")
    }

    /// `fetchFromEurostat`: the JSON-stat HICP index, its attempts retried.
    private static func fetchFromEurostat(_ deps: Deps) async throws -> [BelgianInflation.Rate] {
        try await fetchWithRetries(eurostatUrl, parse: .eurostat, deps: deps)
    }

    /// Which payload parser a URL's answer goes through, with the lines its failures
    /// report: the Statbel attempts name their URL, the Eurostat attempts its endpoint.
    private enum PayloadParser {
        case statbel
        case eurostat

        /// `HTTP ${status} from …`.
        func httpError(status: Int, urlString: String) -> InflationError {
            switch self {
            case .statbel: return InflationError("HTTP \(status) from \(urlString)")
            case .eurostat: return InflationError("HTTP \(status) from Eurostat HICP endpoint")
            }
        }

        /// The payload parsed to no monthly rate.
        func emptyError(urlString: String) -> InflationError {
            switch self {
            case .statbel: return InflationError("No monthly rates parsed from \(urlString)")
            case .eurostat:
                return InflationError("No monthly rates parsed from Eurostat HICP index response")
            }
        }
    }

    /// One URL's `fetchWithRetries`: `maxRetriesPerUrl` retries after the first attempt, the
    /// base delay times the attempt index between them, the last error rethrown. A payload
    /// that parses to nothing fails the attempt, as it does on the TypeScript side.
    private static func fetchWithRetries(
        _ urlString: String, parse: PayloadParser, deps: Deps
    ) async throws -> [BelgianInflation.Rate] {
        let url = URL(string: urlString) ?? URL(fileURLWithPath: urlString)
        var lastError: (any Error)?
        for attempt in 0...maxRetriesPerUrl {
            do {
                let response = try await deps.fetcher.get(url, timeout: requestTimeout)
                guard response.ok else {
                    throw parse.httpError(status: response.status, urlString: urlString)
                }
                guard let payload = WireValue.parse(response.body) else {
                    throw InflationError("fetch failed: body is not JSON: \(urlString)")
                }
                let rates: [BelgianInflation.Rate]
                switch parse {
                case .statbel:
                    let statbelRates = BelgianInflation.normalizeRatesFromStatbelPayload(payload)
                    rates =
                        !statbelRates.isEmpty
                        ? statbelRates : BelgianInflation.normalizeRatesFromPayload(payload)
                case .eurostat:
                    rates = BelgianInflation.normalizeRatesFromEurostatIndexPayload(payload)
                }
                if !rates.isEmpty { return rates }
                throw parse.emptyError(urlString: urlString)
            } catch {
                lastError = error
            }
            if attempt < maxRetriesPerUrl {
                await deps.sleep(retryBaseDelayMs * Double(attempt + 1))
            }
        }
        throw lastError ?? InflationError("Failed to fetch Belgian inflation rates from \(urlString)")
    }

    /// `scheduleBackgroundInflationRefresh`: the single-flight fire-and-forget refresh a
    /// db-only call may schedule. A refresh already in flight is left to finish.
    static func scheduleBackgroundRefresh(state: BelgianInflationState, deps: Deps) {
        state.scheduleBackgroundRefresh {
            _ = try? await refreshFromExternalAndPersist(state: state, deps: deps)
        }
    }

    // MARK: - The `belgian_inflation_rates` read/save

    /// `loadFromDatabase`: the month rows in range, as the compiled Kysely statement reads
    /// them. A row without a month key is dropped, as the TypeScript filters it.
    static func loadFromDatabase(
        _ session: BackendSession, startMonth: String?, endMonth: String?
    ) throws -> [BelgianInflation.Rate] {
        var sql = "SELECT month_date, monthly_rate FROM belgian_inflation_rates"
        var arguments: [SQLValue] = []
        if let startMonth {
            sql += " WHERE month_date >= ts_date(?)"
            arguments.append(.text("\(startMonth)-01"))
        }
        if let endMonth {
            sql += startMonth != nil ? " AND" : " WHERE"
            sql += " month_date <= ts_date(?)"
            arguments.append(.text("\(endMonth)-01"))
        }
        sql += " ORDER BY month_date asc"
        return try session.rows(sql, arguments).compactMap { row in
            let month = BelgianInflation.monthKeyFromDatabaseValue(.string(try row.text("month_date")))
            guard let month else { return nil }
            let rateText = try row.text("monthly_rate")
            guard let rate = Double(rateText), rate.isFinite else {
                throw SQLRowDecodingError(
                    column: "monthly_rate", problem: "not a number: \(rateText)")
            }
            return BelgianInflation.Rate(month: month, monthlyRate: rate)
        }
    }

    /// `saveToDatabase`: the chunked upsert, one statement per `insertChunk` rows, in one
    /// transaction. `vision_numeric` is the write plugin's decimal canonicalisation, so the
    /// NUMERIC(10,8) column holds the same text the TypeScript stores.
    static func saveToDatabase(
        _ session: BackendSession, rates: [BelgianInflation.Rate], source: String
    ) throws -> Void {
        guard !rates.isEmpty else { return }
        try session.transaction {
            var start = 0
            while start < rates.count {
                let chunk = rates[start..<min(start + insertChunk, rates.count)]
                var values: [String] = []
                var arguments: [SQLValue] = []
                for rate in chunk {
                    values.append("(ts_date(?), vision_numeric(?, 10, 8), ?)")
                    arguments.append(.text("\(rate.month)-01"))
                    arguments.append(.text(SQLArguments.wireText(rate.monthlyRate)))
                    arguments.append(.text(source))
                }
                _ = try session.rows(
                    """
                    INSERT INTO belgian_inflation_rates (month_date, monthly_rate, source) \
                    VALUES \(values.joined(separator: ", ")) \
                    ON CONFLICT (month_date) DO UPDATE SET \
                    monthly_rate = excluded.monthly_rate, source = excluded.source, \
                    fetched_at = NOW(), updated_at = NOW()
                    """,
                    arguments)
                start += insertChunk
            }
        }
    }

    /// `recordSuccess` / `recordError` of `providerHealthService` for an inflation provider,
    /// the same upsert `providerHealthRepository` runs, with its kind `inflation`. A failed
    /// write, like a failed fetch, is only logged there; the callers pass `try?`.
    public static func recordProviderHealth(
        _ session: BackendSession, _ provider: String, succeeded: Bool, message: String
    ) throws {
        if succeeded {
            try session.rows(
                """
                INSERT INTO provider_health (provider, kind, last_success_at, consecutive_failures, \
                updated_at) VALUES (?, 'inflation', now(), 0, now()) ON CONFLICT (provider) DO UPDATE \
                SET last_success_at = now(), consecutive_failures = 0, updated_at = now()
                """,
                [.text(provider)])
        } else {
            try session.rows(
                """
                INSERT INTO provider_health (provider, kind, last_error_at, last_error, \
                consecutive_failures, updated_at) VALUES (?, 'inflation', now(), ?, 1, now()) \
                ON CONFLICT (provider) DO UPDATE SET last_error_at = now(), last_error = ?, \
                consecutive_failures = provider_health.consecutive_failures + 1, updated_at = now()
                """,
                [.text(provider), .text(message), .text(message)])
        }
    }
}

/// The service's module-level state, as `belgianInflationService.ts` holds it: the memory
/// cache and the in-flight background refresh. One instance lives as long as the backend
/// does; the replay builds one per scenario.
public final class BelgianInflationState: Sendable {
    /// `memoryCache`: the cached full rate set and the instant it was cached.
    public struct MemoryCache: Sendable {
        public let rates: [BelgianInflation.Rate]
        public let timestamp: Double
    }

    private let lock = Mutex<State>(.init())

    private struct State {
        var memoryCache: MemoryCache?
        var backgroundRefresh: Task<Void, Never>?
    }

    public init() {}

    /// The cached set, if one is fresh enough for the caller to check.
    public func memoryCache() -> MemoryCache? {
        lock.withLock { $0.memoryCache }
    }

    /// `memoryCache = { rates, timestamp }`.
    public func setMemoryCache(_ rates: [BelgianInflation.Rate], timestamp: Double) {
        lock.withLock {
            $0.memoryCache = MemoryCache(rates: rates, timestamp: timestamp)
        }
    }

    /// `scheduleBackgroundInflationRefresh`'s single-flight guard: the refresh starts only
    /// when none is in flight; the task clears its own slot when it settles.
    public func scheduleBackgroundRefresh(_ run: @escaping @Sendable () async -> Void) {
        lock.withLock { state in
            guard state.backgroundRefresh == nil else { return }
            let task = Task<Void, Never> { [weak self] in
                await run()
                self?.finishBackgroundRefresh()
            }
            state.backgroundRefresh = task
        }
    }

    private func finishBackgroundRefresh() {
        lock.withLock { $0.backgroundRefresh = nil }
    }

    /// The in-flight background refresh, `inflationBackgroundRefresh`.
    public func backgroundRefresh() -> Task<Void, Never>? {
        lock.withLock { $0.backgroundRefresh }
    }

    /// `clearInflationMemoryCache`: the cache, the refresh slot and the warn-throttle state
    /// all reset; a refresh that already started keeps running, as the promise the
    /// TypeScript clears only drops the handle.
    public func clear() {
        lock.withLock {
            $0.memoryCache = nil
            $0.backgroundRefresh = nil
        }
    }
}
