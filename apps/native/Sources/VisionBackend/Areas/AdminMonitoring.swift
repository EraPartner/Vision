import Foundation
import VisionNativeCore

/// `routes/admin.ts`'s provider-health routes over `services/providerHealthService.ts`: the
/// health list and the on-demand probes. The probe answers and upserts are the TypeScript ones; a research provider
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
        network: ProviderNetwork, keys: ResearchProviderKeyService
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
                provider, database: database, network: network, keys: keys)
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
        _ provider: String, database: BackendDatabase, network: ProviderNetwork,
        keys: ResearchProviderKeyService
    ) async throws -> HandlerResult {
        // Own keys only: a caller-supplied name such as "constructor" must not resolve to
        // anything but a definition.
        guard let definition = definitions.first(where: { $0.provider == provider }) else {
            throw BackendHTTPError(status: 404, code: "NOT_FOUND", message: "Not Found")
        }
        // Settings › Privacy (Astra report 10 #6): the probe goes through the same gate as the
        // provider's own requests, so offline mode or a switched-off source refuses it.
        let gated = network.fetcher(for: source(definition))
        // The saved Settings keys before the keyed check (Astra report 10 #10).
        await keys.hydrateIfNeeded()
        do {
            try await runProbe(definition, fetcher: gated, keys: keys)
            let stored = try await database.run { session in
                try ProviderHealth.record(session, definition.provider, failure: nil)
                return try storedRow(session, definition.provider)
            }
            return HandlerResult(
                data: .object([
                    "ok": .bool(true),
                    "provider": .object(healthJSON(definition, stored)),
                ]))
        } catch let blocked as NetworkBlockedError {
            // Nothing was asked, so the provider's record stays as it is.
            let stored = try await database.run { session in try storedRow(session, definition.provider) }
            return failedProbe(definition, blocked.failureMessage, stored)
        } catch let error as ProbeError {
            let stored = try await database.run { session in
                try ProviderHealth.record(session, definition.provider, failure: error.message)
                return try storedRow(session, definition.provider)
            }
            return failedProbe(definition, error.message, stored)
        }
    }

    private static func failedProbe(
        _ definition: ProviderDefinition, _ message: String, _ stored: HealthRow?
    ) -> HandlerResult {
        HandlerResult(
            data: .object([
                "ok": .bool(false),
                "error": .string(message),
                "provider": .object(healthJSON(definition, stored)),
            ]))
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
        try await fetcher.preflight()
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
        } catch let blocked as NetworkBlockedError {
            throw blocked
        } catch {
            // `err instanceof Error ? err.message : String(err)`: the fetcher's own
            // failure text, as the recorder's TypeError message reaches the answer.
            throw ProbeError(
                message: failureText(error))
        }
    }
}
