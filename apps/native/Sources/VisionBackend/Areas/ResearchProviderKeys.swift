import Foundation
import Synchronization
import VisionNativeCore

/// `routes/research.ts`'s provider-key routes and
/// `services/research/researchProviderKeyService.ts` + `providerKeys.ts` (ADR-079): the
/// Settings surface for the keyed research providers. Keys are masked in responses and
/// never returned in full, and never logged.
///
/// The effective key resolves through the Settings-managed override (persisted in
/// `provider_api_keys`) before the environment variable. The override map lives for the
/// service's lifetime and hydrates from the table when the backend is built, as the
/// TypeScript startup's `hydrate` does.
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
            let items = service.listKeyStatuses()
            return HandlerResult(
                data: .object([
                    "items": .array(items.map { .object($0) }),
                    "total": .int(items.count),
                ]))
        }
        backend.serve(OpenAPIOperations.ResearchSetProviderKey.self) { request in
            await service.hydrateIfNeeded()
            let provider = try Self.provider(request)
            let apiKey = try Self.apiKey(RequestBody.parseJavaScript(request.body))
            try await service.setKey(provider, apiKey: apiKey)
            let items = service.listKeyStatuses()
            return HandlerResult(
                data: .object([
                    "items": .array(items.map { .object($0) }),
                    "total": .int(items.count),
                ]))
        }
        backend.serve(OpenAPIOperations.ResearchClearProviderKey.self) { request in
            await service.hydrateIfNeeded()
            let provider = try Self.provider(request)
            _ = try await service.clearKey(provider)
            return HandlerResult(status: 204, data: .null)
        }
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
    static func apiKey(_ body: JSValue?) throws -> String {
        var value: JSValue?
        if case .object(let fields)? = body { value = fields["api_key"] }
        guard case .string(let text)? = value else {
            throw BackendHTTPError.validation("api_key must be a non-empty string")
        }
        let trimmed = JavaScriptWhitespace.trim(text)
        guard !trimmed.isEmpty else {
            throw BackendHTTPError.validation("api_key must be a non-empty string")
        }
        return trimmed
    }
}

/// The key service: the override map hydrated from `provider_api_keys`, the effective-key
/// resolution and the masked statuses. One instance serves the routes and the research
/// stack, so a Settings change is visible to both in the same process.
final class ResearchProviderKeyService: Sendable {
    private let database: BackendDatabase
    private let overrides = Mutex<[String: String]>([:])
    private let hydrated = Mutex(false)

    init(database: BackendDatabase) {
        self.database = database
    }

    /// `hydrate`'s rows, read once before the first answer (the backend is built once per
    /// launch, as the TypeScript startup is), so a restart keeps its persisted keys.
    func hydrateIfNeeded() async {
        guard hydrated.withLock({ !$0 }) else { return }
        let rows = (try? await database.run { session -> [(String, String)] in
            try session.rows("SELECT provider, api_key FROM provider_api_keys", [])
                .map { (try $0.text("provider"), try $0.text("api_key")) }
        }) ?? []
        overrides.withLock { map in
            map.removeAll()
            for (provider, key) in rows where !provider.isEmpty && !key.isEmpty {
                map[provider] = JavaScriptWhitespace.trim(key)
            }
        }
        hydrated.withLock { $0 = true }
    }

    /// `envKey`: the provider's variable from the environment, trimmed, when set.
    static func envKey(_ envVar: String) -> String? {
        let value = ProcessInfo.processInfo.environment[envVar]
        guard let trimmed = value.map(JavaScriptWhitespace.trim), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// `providerKey`: the Settings override before the environment.
    func providerKey(_ provider: String) -> String? {
        if let override = overrides.withLock({ $0[provider] }) { return override }
        guard let envVar = ResearchProviderKeysArea.providers.first(where: { $0.provider == provider })?
            .envVar
        else { return nil }
        return Self.envKey(envVar)
    }

    /// `keySource`.
    func keySource(_ provider: String) -> String {
        if overrides.withLock({ $0[provider] != nil }) { return "settings" }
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
        }
        overrides.withLock { $0[provider] = apiKey }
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
            return row != nil
        }
        overrides.withLock { $0[provider] = nil }
        return removed
    }
}
