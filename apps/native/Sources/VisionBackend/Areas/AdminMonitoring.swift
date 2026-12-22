import Foundation
import Synchronization
public import VisionNativeCore

/// The route manifest of the in-process backend, for `GET /api/admin/endpoints`
/// (`services/routeManifest.ts`). The TypeScript backend scans its Express app after every
/// route is registered; here the box is filled the same way — once, at the end of
/// `InProcessBackend.live` — and the paths are the Express spelling the manifest's writer
/// uses (`:param`), so the endpoints page and the request metrics merge by `method:path`.
public final class AdminRouteManifest: Sendable {
    private let routes: Mutex<[(method: String, path: String)]> = Mutex([])

    public init() {}

    /// `buildRouteManifest`: the flat list, in registration order.
    public func set(_ entries: [(method: String, path: String)]) {
        routes.withLock { $0 = entries }
    }

    public var entries: [(method: String, path: String)] { routes.withLock { $0 } }
}

/// The request metrics of `middleware/requestMetrics.ts`: per-route request counts, error
/// counts and latency percentiles in a rolling 15-minute window of one-minute buckets,
/// capped and reservoir-sampled exactly as the Express middleware keeps them. The
/// TypeScript middleware observes the HTTP layer it is mounted in; here the in-process
/// transport records every request it serves itself (`RoutingAPITransport.send`), which
/// is the in-process backend's whole HTTP plane. The state is process-wide and resets on
/// restart, as the middleware's module-level stores do.
public final class AdminRequestMetrics: Sendable {
    public static let shared = AdminRequestMetrics()

    /// `WINDOW_MINUTES` and `BUCKET_MS`.
    static let windowMinutes = 15
    static let bucketMs: Int64 = 60_000
    /// `MAX_LATENCY_SAMPLES_PER_BUCKET`.
    static let maxLatencySamples = 1000
    /// `MAX_ROUTE_STORES`.
    static let maxRouteStores = 500

    /// `Bucket`: count, errors, the sampled latencies and the reservoir counter.
    struct Bucket: Sendable {
        var count = 0
        var errors = 0
        var latencies: [Int64] = []
        var sampled = 0
    }

    /// key = bucket start timestamp (floored to BUCKET_MS); the insertion order is the
    /// route's first-seen order, which the stable count sort keeps for ties.
    private let stores: Mutex<[String: [Int64: Bucket]]> = Mutex([:])

    public init() {}

    static func bucketKey(_ nowMs: Int64) -> Int64 {
        (nowMs / bucketMs) * bucketMs
    }

    static func nowMs() -> Int64 {
        Int64((Date().timeIntervalSince1970 * 1000).rounded(.down))
    }

    /// `requestMetrics`'s `res.on('finish')`: one served request, its route key, status
    /// and latency.
    public func record(routeKey: String, status: Int, startedMs: Int64, finishedMs: Int64) {
        let duration = finishedMs - startedMs
        let now = Self.nowMs()
        stores.withLock { stores in
            var store: [Int64: Bucket]
            if let existing = stores[routeKey] {
                store = existing
            } else {
                guard stores.count < Self.maxRouteStores else { return }
                store = [:]
            }
            // `evictOldBuckets`
            let cutoff = now - Int64(Self.windowMinutes) * Self.bucketMs
            for key in store.keys where key < cutoff { store[key] = nil }
            let key = Self.bucketKey(now)
            var bucket = store[key] ?? Bucket()
            bucket.count += 1
            // `recordLatency`'s reservoir sample: beyond the cap a random observation of
            // the stream replaces one of the samples.
            bucket.sampled += 1
            if bucket.latencies.count < Self.maxLatencySamples {
                bucket.latencies.append(duration)
            } else {
                let index = Int(Double.random(in: 0..<Double(bucket.sampled)).rounded(.down))
                if index < Self.maxLatencySamples {
                    bucket.latencies[index] = duration
                }
            }
            if status >= 400 { bucket.errors += 1 }
            store[key] = bucket
            stores[routeKey] = store
        }
    }

    /// `percentile`: the ceil-index form the middleware's p50/p95 read.
    static func percentile(_ sorted: [Int64], _ p: Double) -> Int64? {
        guard !sorted.isEmpty else { return nil }
        let index = Int((p / 100 * Double(sorted.count)).rounded(.up)) - 1
        return sorted[Swift.max(0, index)]
    }

    /// `getMetrics`: the aggregated rows over the rolling window, most requested first.
    public func metrics() -> [[String: JSONValue]] {
        let now = Self.nowMs()
        let cutoff = now - Int64(Self.windowMinutes) * Self.bucketMs
        var results: [(routeKey: String, count: Int, errors: Int, latencies: [Int64])] = []
        stores.withLock { stores in
            for (routeKey, store) in stores {
                var count = 0
                var errors = 0
                var latencies: [Int64] = []
                for (key, bucket) in store where key >= cutoff {
                    count += bucket.count
                    errors += bucket.errors
                    latencies.append(contentsOf: bucket.latencies)
                }
                guard count > 0 else { continue }
                results.append((routeKey, count, errors, latencies))
            }
        }
        results.sort { $0.count > $1.count }
        return results.map { entry in
            // Sorted here, outside the lock every served request takes to record itself.
            let latencies = entry.latencies.sorted()
            // `Math.round((errors / count) * 10000) / 100`.
            let rate = Double(entry.errors) / Double(entry.count) * 10_000
            let errorRate = (rate.rounded()) / 100
            let method = entry.routeKey.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
            let path = entry.routeKey.split(separator: " ", maxSplits: 1).dropFirst().joined()
            return [
                "route": .string(entry.routeKey),
                "method": .string(method),
                "path": .string(path),
                "count": .int(entry.count),
                "errors": .int(entry.errors),
                "error_rate": .double(errorRate),
                "p50_ms": Self.percentile(latencies, 50).map { .int(Int($0)) } ?? .null,
                "p95_ms": Self.percentile(latencies, 95).map { .int(Int($0)) } ?? .null,
                "window_minutes": .int(Self.windowMinutes),
            ]
        }
    }
}

/// `routes/admin.ts`'s provider-health and endpoint routes over
/// `services/providerHealthService.ts`: the health list, the on-demand probes, and the
/// manifest. The probe answers and upserts are the TypeScript ones; a research provider
/// with a configured key probes through its native keyed adapter's own HTTP call.
enum AdminMonitoringArea {
    /// `PROBE_TIMEOUT_MS`.
    static let probeTimeout: TimeInterval = 10

    /// `PROVIDER_DEFINITIONS`, in the object's entry order (the health list's order):
    /// the provider key, its kind, its label and its probe.
    enum Probe: Sendable {
        case url(String)
        case yahoo
        case kinesis
        /// The research adapters' key gate: the env var the missing-key message names.
        case keyed(envVar: String)
    }

    struct ProviderDefinition: Sendable {
        let provider: String
        let kind: String
        let label: String
        let probe: Probe
    }

    static let definitions: [ProviderDefinition] = [
        ProviderDefinition(provider: "binance", kind: "price", label: "Binance", probe: .url("https://api.binance.com/api/v3/ticker/price?symbol=BTCUSDT")),
        ProviderDefinition(provider: "yahoo", kind: "price", label: "Yahoo Finance", probe: .yahoo),
        ProviderDefinition(provider: "kinesis", kind: "price", label: "Kinesis", probe: .kinesis),
        ProviderDefinition(provider: "ecb", kind: "fx", label: "ECB", probe: .url("https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")),
        ProviderDefinition(provider: "open.er-api", kind: "fx", label: "open.er-api.com", probe: .url("https://open.er-api.com/v6/latest/EUR")),
        ProviderDefinition(provider: "statbel", kind: "inflation", label: "Statbel", probe: .url("https://bestat.statbel.fgov.be/bestat/api/views/86586e27-90ac-47c6-87ce-64b63194e605/result/JSON")),
        ProviderDefinition(provider: "eurostat", kind: "inflation", label: "Eurostat", probe: .url("https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data/prc_hicp_midx?geo=BE&coicop=CP00&unit=I15")),
        ProviderDefinition(provider: "twelve_data", kind: "research", label: "Twelve Data", probe: .keyed(envVar: "TWELVE_DATA_API_KEY")),
        ProviderDefinition(provider: "finnhub", kind: "research", label: "Finnhub", probe: .keyed(envVar: "FINNHUB_API_KEY")),
        ProviderDefinition(provider: "fmp", kind: "research", label: "FMP", probe: .keyed(envVar: "FMP_API_KEY")),
        ProviderDefinition(provider: "alpha_vantage", kind: "research", label: "Alpha Vantage", probe: .keyed(envVar: "ALPHA_VANTAGE_API_KEY")),
    ]

    /// The probe's own failure: its message is what the answer reports and the upsert
    /// stores.
    struct ProbeError: Error, Sendable {
        let message: String
    }

    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase,
        fetcher: any ProviderFetching, keys: ResearchProviderKeyService, manifest: AdminRouteManifest
    ) {
        backend.serve(OpenAPIOperations.AdminProvidersHealth.self) { _ in
            try await database.run { session in
                try listHealth(session)
            }
        }
        backend.serve(OpenAPIOperations.AdminProviderProbe.self) { request in
            guard let provider = request.pathParameters["provider"] else {
                throw BackendHTTPError(status: 404, code: "NOT_FOUND", message: "Not Found")
            }
            return try await probe(
                provider, database: database, fetcher: fetcher, keys: keys)
        }
        backend.serve(OpenAPIOperations.AdminMetricsRequests.self) { _ in
            // One snapshot, so the total counts exactly the listed routes (consolidated-95 #94).
            let items = AdminRequestMetrics.shared.metrics()
            return HandlerResult(
                data: .object([
                    "items": .array(items.map(JSONValue.object)),
                    "total": .int(items.count),
                ]))
        }
        backend.serve(OpenAPIOperations.AdminListEndpoints.self) { _ in
            let items: [JSONValue] = manifest.entries.map {
                .object(["method": .string($0.method), "path": .string($0.path)])
            }
            return HandlerResult(
                data: .object(["items": .array(items), "total": .int(items.count)]))
        }
    }

    // MARK: - Health

    /// A stored `provider_health` row, as the health answers hold it.
    struct HealthRow: Sendable {
        var provider: String
        var lastSuccessAt: String?
        var lastErrorAt: String?
        var lastError: String?
        var consecutiveFailures: Int
        var updatedAt: String?

        init(_ row: SQLRow) throws {
            provider = try row.text("provider")
            lastSuccessAt = try Self.wireTimestamp(row, "last_success_at")
            lastErrorAt = try Self.wireTimestamp(row, "last_error_at")
            lastError = try row.optionalText("last_error")
            consecutiveFailures = Int(try row.int64("consecutive_failures"))
            updatedAt = try Self.wireTimestamp(row, "updated_at")
        }

        /// A driver-read TIMESTAMPTZ as the wire's millisecond instant text.
        static func wireTimestamp(_ row: SQLRow, _ column: String) throws -> String? {
            guard (try? row.value(column)) != .null else { return nil }
            return try row.instant(column).text
        }
    }

    /// `enrichRow` and `listProviderHealth`'s merged entry, in the definition's field order.
    static func healthJSON(
        _ definition: ProviderDefinition, _ stored: HealthRow?
    ) -> [String: JSONValue] {
        [
            "provider": .string(definition.provider),
            "label": .string(definition.label),
            "kind": .string(definition.kind),
            "last_success_at": stored?.lastSuccessAt.map(JSONValue.string) ?? .null,
            "last_error_at": stored?.lastErrorAt.map(JSONValue.string) ?? .null,
            "last_error": stored?.lastError.map(JSONValue.string) ?? .null,
            "consecutive_failures": .int(stored?.consecutiveFailures ?? 0),
            "updated_at": stored?.updatedAt.map(JSONValue.string) ?? .null,
        ]
    }

    /// `listProviderHealth`: all known providers with their stored state, providers
    /// without a row carrying null timestamps.
    static func listHealth(_ session: BackendSession) throws -> HandlerResult {
        let rows = try session.rows(
            """
            SELECT provider, kind, last_success_at, last_error_at, last_error,
              consecutive_failures, updated_at
              FROM provider_health
             ORDER BY kind ASC, provider ASC
            """)
        var byProvider: [String: HealthRow] = [:]
        for row in rows {
            let stored = try HealthRow(row)
            byProvider[stored.provider] = stored
        }
        let items: [JSONValue] = definitions.map { definition in
            .object(healthJSON(definition, byProvider[definition.provider]))
        }
        return HandlerResult(data: .object(["items": .array(items), "total": .int(items.count)]))
    }

    /// `providerHealthRepository.recordSuccess`: the success upsert, NOW() stamped.
    static func recordSuccess(_ session: BackendSession, _ definition: ProviderDefinition) throws {
        _ = try session.write(
            """
            INSERT INTO provider_health (provider, kind, last_success_at, consecutive_failures, updated_at)
            VALUES (?, ?, now(), 0, now())
            ON CONFLICT (provider) DO UPDATE SET
              last_success_at = now(), consecutive_failures = 0, updated_at = now()
            """,
            [.text(definition.provider), .text(definition.kind)])
    }

    /// `providerHealthRepository.recordError`: the error upsert with the failure counter
    /// incremented on conflict; the message truncated to 1000 characters.
    static func recordError(
        _ session: BackendSession, _ definition: ProviderDefinition, _ message: String
    ) throws {
        let lastError = String(message.prefix(1000))
        _ = try session.write(
            """
            INSERT INTO provider_health (provider, kind, last_error_at, last_error,
              consecutive_failures, updated_at)
            VALUES (?, ?, now(), ?, 1, now())
            ON CONFLICT (provider) DO UPDATE SET
              last_error_at = now(), last_error = excluded.last_error,
              consecutive_failures = provider_health.consecutive_failures + 1, updated_at = now()
            """,
            [.text(definition.provider), .text(definition.kind), .text(lastError)])
    }

    /// The stored row of one provider, as the probe's enriched answer holds it.
    static func storedRow(_ session: BackendSession, _ provider: String) throws -> HealthRow? {
        try session.row(
            """
            SELECT provider, kind, last_success_at, last_error_at, last_error,
              consecutive_failures, updated_at
              FROM provider_health WHERE provider = ?
            """,
            [.text(provider)]
        ).map { try HealthRow($0) }
    }

    // MARK: - Probe

    /// The probe's answer for a provider, or the route's forwarded 404 for an unknown one
    /// (`Object.assign(new Error(…), { status: 404 })` keeps only its status; the error
    /// handler answers the generic 4xx message).
    static func probe(
        _ provider: String, database: BackendDatabase, fetcher: any ProviderFetching,
        keys: ResearchProviderKeyService
    ) async throws -> HandlerResult {
        // Own keys only: a caller-supplied name such as "constructor" must not resolve to
        // anything but a definition.
        guard let definition = definitions.first(where: { $0.provider == provider }) else {
            throw BackendHTTPError(status: 404, code: "NOT_FOUND", message: "Not Found")
        }
        // Settings › Privacy (Astra report 10 #6): the probe goes through the same gate as the
        // provider's own requests, so offline mode or a switched-off source refuses it.
        let gated = NetworkPolicyFetcher(fetcher, source: source(definition), database: database)
        // The saved Settings keys before the keyed check (Astra report 10 #10).
        await keys.hydrateIfNeeded()
        do {
            try await runProbe(definition, fetcher: gated, keys: keys)
            let stored = try await database.run { session in
                try recordSuccess(session, definition)
                return try storedRow(session, definition.provider)
            }
            return HandlerResult(
                data: .object([
                    "ok": .bool(true),
                    "provider": .object(healthJSON(definition, stored)),
                ]))
        } catch let error as ProbeError {
            let stored = try await database.run { session in
                try recordError(session, definition, error.message)
                return try storedRow(session, definition.provider)
            }
            return HandlerResult(
                data: .object([
                    "ok": .bool(false),
                    "error": .string(error.message),
                    "provider": .object(healthJSON(definition, stored)),
                ]))
        }
    }

    /// The Settings › Privacy source a provider's requests belong to.
    static func source(_ definition: ProviderDefinition) -> NetworkPolicy.Source {
        switch definition.kind {
        case "fx": return .exchangeRates  // lint:allow string-literal-compare the definitions' own kind labels
        case "inflation": return .inflation  // lint:allow string-literal-compare the definitions' own kind labels
        default: return .marketData  // lint:allow switch-default price and research both carry tickers
        }
    }

    /// `def.probe()` of each definition: the plain URL probes, the Kinesis base URL, the
    /// Yahoo quote over the ported yahoo-finance2 client, and the keyed research adapters'
    /// own calls behind their key gate.
    static func runProbe(
        _ definition: ProviderDefinition, fetcher: any ProviderFetching,
        keys: ResearchProviderKeyService
    ) async throws {
        if case .keyed(let envVar) = definition.probe {
            // The adapter's own key gate comes before the network gate (`requireProviderKey`
            // builds the URL before `policyFetch` runs).
            guard keys.providerKey(definition.provider) != nil else {
                throw ProbeError(message: "\(envVar) not configured")
            }
        }
        do {
            try await fetcher.preflight()
        } catch {
            throw ProbeError(message: (error as? any ProviderFailure)?.failureMessage ?? String(describing: error))
        }
        switch definition.probe {
        case .url(let url):
            try await probeUrl(url, fetcher: fetcher)
        case .kinesis:
            let base = ProcessInfo.processInfo.environment["KINESIS_BASE_URL"]
                ?? "https://api.kinesis.money/api/market-data/trendlines"
            try await probeUrl(
                "\(base)/trendline?symbol=KAU_USD&timeframe=60&take=1", fetcher: fetcher)
        case .yahoo:
            let yahoo = YahooClient(fetcher: fetcher)
            let nowMs = Double((Date().timeIntervalSince1970 * 1000).rounded(.down))
            do {
                _ = try await yahoo.quote(symbols: ["AAPL"], nowMs: nowMs)
            } catch let error as YahooError {
                // `err.message` of the yahoo-finance2 call, as the probe's own failure.
                throw ProbeError(message: error.message)
            }
        case .keyed:
            // The adapter's own call, as `PROVIDER_DEFINITIONS` probes it (Astra audit-102 #70):
            // FMP through fundamentals (its role in the chain), the others through a quote.
            let context = KeyedResearchContext(
                fetcher: fetcher, keys: keys,
                clock: { (Date().timeIntervalSince1970 * 1000).rounded(.down) })
            do {
                switch definition.provider {
                case "twelve_data": _ = try await TwelveDataAdapter.quote(context, "AAPL")  // lint:allow string-literal-compare the definitions' own provider keys
                case "finnhub": _ = try await FinnhubAdapter.quote(context, "AAPL")  // lint:allow string-literal-compare the definitions' own provider keys
                case "fmp": _ = try await FMPAdapter.fundamentals(context, "AAPL")  // lint:allow string-literal-compare the definitions' own provider keys
                default: _ = try await AlphaVantageAdapter.quote(context, "AAPL")  // lint:allow switch-default alpha_vantage is the last keyed definition
                }
            } catch let error as YahooError {
                throw ProbeError(message: error.message)
            }
        }
    }

    /// `probeUrl`: a plain GET that must answer 2xx; an HTTP error status is the probe's
    /// own message, and an unreachable host surfaces as the fetch's own failure text.
    static func probeUrl(_ url: String, fetcher: any ProviderFetching) async throws {
        guard let url = URL(string: url) else {
            throw ProbeError(message: "the probe URL is not a URL")
        }
        do {
            let answer = try await fetcher.get(url, timeout: probeTimeout)
            guard answer.ok else { throw ProbeError(message: "HTTP \(answer.status)") }
        } catch let error as ProbeError {
            throw error
        } catch {
            // `err instanceof Error ? err.message : String(err)`: the fetcher's own
            // failure text, as the recorder's TypeError message reaches the answer.
            throw ProbeError(
                message: (error as? any ProviderFailure)?.failureMessage ?? String(describing: error))
        }
    }
}
