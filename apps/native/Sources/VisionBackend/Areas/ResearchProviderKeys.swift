import Foundation
import Synchronization
import VisionNativeCore

/// `routes/research.ts`'s provider-key routes and
/// `services/research/researchProviderKeyService.ts` + `providerKeys.ts` (ADR-079): the
/// Settings surface for the keyed research providers. Keys are masked in responses and
/// never returned in full, and never logged.
///
/// The effective key resolves through the Settings-managed override (persisted in
/// `provider_api_keys`) before the environment variable. The override map hydrates from the table
/// before its first use on each connection.
enum ResearchProviderKeysArea {
    /// `ENV_VAR_BY_PROVIDER` in its declared order, with the Settings labels.
    static let providers: [(provider: String, label: String, envVar: String)] = [
        ("twelve_data", "Twelve Data", "TWELVE_DATA_API_KEY"),
        ("finnhub", "Finnhub", "FINNHUB_API_KEY"),
        ("fmp", "FMP", "FMP_API_KEY"),
        ("alpha_vantage", "Alpha Vantage", "ALPHA_VANTAGE_API_KEY"),
        ("fred", "FRED (economic data)", "FRED_API_KEY"),
    ]

    /// `mask`: the last four characters behind four bullets; a short key hides entirely.
    static func mask(_ key: String?) -> String? {
        guard let key else { return nil }
        return key.count > 4 ? "••••" + String(key.suffix(4)) : "••••"
    }

    static func register(
        _ backend: inout InProcessBackend, service: ResearchProviderKeyService
    ) {
        backend.serve(OpenAPIOperations.ResearchListProviderKeys.self) { _ in
            await service.hydrateIfNeeded()
            return HandlerResult(data: statuses(service))
        }
        backend.serve(OpenAPIOperations.ResearchSetProviderKey.self) { request in
            await service.hydrateIfNeeded()
            let provider = try Self.provider(request)
            let apiKey = try Self.apiKey(RequestBody.parseWire(request.body))
            try await service.setKey(provider, apiKey: apiKey)
            return HandlerResult(data: statuses(service))
        }
        backend.serve(OpenAPIOperations.ResearchClearProviderKey.self) { request in
            await service.hydrateIfNeeded()
            let provider = try Self.provider(request)
            _ = try await service.clearKey(provider)
            return HandlerResult(status: 204, data: .null)
        }
    }

    /// The masked statuses as the routes answer them.
    static func statuses(_ service: ResearchProviderKeyService) -> JSONValue {
        let items = service.listKeyStatuses()
        return .object(["items": .array(items.map { .object($0) }), "total": .int(items.count)])
    }

    /// `providerParamSchema` over one path segment: the refine's own message.
    static func provider(_ request: InProcessRequest) throws -> String {
        guard let provider = request.pathParameters["provider"] else {
            throw BackendHTTPError.validation("Invalid input: expected string, received undefined")
        }
        guard Self.providers.contains(where: { $0.provider == provider }) else {
            throw BackendHTTPError.validation("Unknown keyed provider: \(provider)")
        }
        return provider
    }

    /// `apiKeySchema` over `bodyFields(req.body).api_key`: a non-empty string after the
    /// trim, every other shape the schema's own message.
    static func apiKey(_ body: WireValue?) throws -> String {
        var value: WireValue?
        if case .object(let fields)? = body { value = fields["api_key"] }
        guard case .string(let text)? = value else {
            throw BackendHTTPError.validation("api_key must be a non-empty string")
        }
        return try apiKey(text: text)
    }

    static func apiKey(text: String) throws -> String {
        let trimmed = TextWhitespace.trim(text)
        guard !trimmed.isEmpty else {
            throw BackendHTTPError.validation("api_key must be a non-empty string")
        }
        return trimmed
    }
}

/// The key service: the override map hydrated from `provider_api_keys`, the effective-key
/// resolution and the masked statuses. One instance serves everything that asks a keyed provider
/// (ADR-286), so a Settings change is visible to all of them.
final class ResearchProviderKeyService: Sendable {
    private struct Saved {
        var keys: [String: String] = [:]
        /// The connection the keys were read from, nil before the first read.
        var connection: BackendChangeStamp?
    }

    private let database: BackendDatabase
    private let saved = Mutex(Saved())

    init(database: BackendDatabase) {
        self.database = database
    }

    /// `hydrate`, before the keys are used: a failed read is tried again at the next use.
    func hydrateIfNeeded() async {
        do {
            _ = try await hydrate()
        } catch is CancellationError {
        } catch {
            DiagnosticLog.shared.failure("provider keys", error)
        }
    }

    /// Reads the saved keys, once per connection: a restore brings its own keys. Returns how many
    /// there are.
    func hydrate() async throws -> Int {
        try await database.run { session in
            let connection = session.connectionStamp()
            if let count = saved.withLock({ $0.connection == connection ? $0.keys.count : nil }) { return count }
            var keys: [String: String] = [:]
            for row in try session.rows("SELECT provider, api_key FROM provider_api_keys", []) {
                let (provider, key) = (try row.text("provider"), TextWhitespace.trim(try row.text("api_key")))
                if !provider.isEmpty, !key.isEmpty { keys[provider] = key }
            }
            saved.withLock { $0 = Saved(keys: keys, connection: connection) }
            return keys.count
        }
    }

    /// `envKey`: the provider's variable from the environment, trimmed, when set.
    static func envKey(_ envVar: String) -> String? {
        let value = ProcessInfo.processInfo.environment[envVar]
        guard let trimmed = value.map(TextWhitespace.trim), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// `providerKey`: the Settings override before the environment.
    func providerKey(_ provider: String) -> String? {
        if let override = saved.withLock({ $0.keys[provider] }) { return override }
        guard let envVar = ResearchProviderKeysArea.providers.first(where: { $0.provider == provider })?
            .envVar
        else { return nil }
        return Self.envKey(envVar)
    }

    /// `keySource`.
    func keySource(_ provider: String) -> String {
        if saved.withLock({ $0.keys[provider] != nil }) { return "settings" }
        if let envVar = ResearchProviderKeysArea.providers.first(where: { $0.provider == provider })?
            .envVar, Self.envKey(envVar) != nil
        {
            return "env"
        }
        return "none"
    }

    /// `listKeyStatuses`: the fixed roster in its declared order, never a full key.
    func listKeyStatuses() -> [[String: JSONValue]] {
        ResearchProviderKeysArea.providers.map { entry in
            let source = keySource(entry.provider)
            var status: [String: JSONValue] = [
                "provider": .string(entry.provider),
                "label": .string(entry.label),
                "envVar": .string(entry.envVar),
                "configured": .bool(source != "none"),
                "source": .string(source),
            ]
            if let masked = ResearchProviderKeysArea.mask(providerKey(entry.provider)) {
                status["masked"] = .string(masked)
            }
            return status
        }
    }

    /// `setKey`: the upsert and the override, so the change applies immediately.
    func setKey(_ provider: String, apiKey: String) async throws {
        guard ResearchProviderKeysArea.providers.contains(where: { $0.provider == provider }) else {
            throw BackendHTTPError.validation("Unknown keyed provider: \(provider)")
        }
        try await database.run { session in
            try session.write(
                """
                INSERT INTO provider_api_keys (provider, api_key, updated_at)
                VALUES (?, ?, now())
                ON CONFLICT (provider) DO UPDATE SET api_key = excluded.api_key, updated_at = now()
                """,
                [.text(provider), .text(apiKey)])
            saved.withLock { $0.keys[provider] = apiKey }
        }
    }

    /// `clearKey`: the idempotent hard delete and the override clear.
    func clearKey(_ provider: String) async throws -> Bool {
        guard ResearchProviderKeysArea.providers.contains(where: { $0.provider == provider }) else {
            throw BackendHTTPError.validation("Unknown keyed provider: \(provider)")
        }
        let removed = try await database.run { session -> Bool in
            let row = try session.row(
                "DELETE FROM provider_api_keys WHERE provider = ? RETURNING provider",
                [.text(provider)])
            saved.withLock { $0.keys[provider] = nil }
            return row != nil
        }
        return removed
    }
}
