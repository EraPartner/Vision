public import Foundation
public import VisionNativeCore

/// `assertNetworkAllowed(source)` of apps/node-backend/src/lib/networkPolicy.ts (ADR-271) in
/// front of a provider fetcher: a request to `source` is refused while offline mode is on or the
/// source is switched off in Settings › Privacy. Loopback addresses stay reachable. The policy is
/// read from `app_settings` on every request (one indexed row), so a change in the Privacy pane
/// applies to the next request.
public struct NetworkPolicyFetcher: ProviderFetching, Sendable {
    let base: any ProviderFetching
    let source: NetworkPolicy.Source
    let policy: @Sendable () async -> NetworkPolicy

    public init(
        _ base: any ProviderFetching, source: NetworkPolicy.Source,
        policy: @escaping @Sendable () async -> NetworkPolicy
    ) {
        self.base = base
        self.source = source
        self.policy = policy
    }

    public func preflight() async throws {
        let current = await policy()
        if current.offlineMode { throw NetworkBlockedError(.offline) }
        if !current.isEnabled(source) { throw NetworkBlockedError(.sourceOff) }
    }

    public func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
        if !Self.isLoopback(url) { try await preflight() }
        return try await base.get(url, timeout: timeout)
    }

    public func getWithoutRedirects(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
        if !Self.isLoopback(url) { try await preflight() }
        return try await base.getWithoutRedirects(url, timeout: timeout)
    }

    /// The wrapped fetcher's resolver, so a test fetcher's recorded answer survives the gate.
    public func resolve(_ host: String) throws -> [String] {
        try base.resolve(host)
    }

    /// `isLoopbackHost`: localhost, 127.0.0.0/8 and ::1.
    static func isLoopback(_ url: URL) -> Bool {
        guard let host = url.host(percentEncoded: false)?.lowercased() else { return false }
        if ["localhost", "::1", "[::1]"].contains(host) { return true }
        return host.range(of: #"^(::ffff:)?127(\.\d{1,3}){3}$"#, options: .regularExpression) != nil
    }
}

extension ProviderFetching {
    /// `get` with the TypeScript clients' `fetch failed: <url>` for every request that got no
    /// answer. A refusal by the Privacy settings and a cancellation keep their own error, so the
    /// caller can say why nothing was asked.
    func fetched(_ urlString: String, timeout: TimeInterval, failure: String? = nil) async throws -> ProviderResponse {
        guard let url = URL(string: urlString) else { throw YahooError(failure ?? "fetch failed: \(urlString)") }
        do {
            return try await get(url, timeout: timeout)
        } catch let blocked as NetworkBlockedError {
            throw blocked
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw YahooError(failure ?? "fetch failed: \(urlString)")
        }
    }
}

/// `aiEndpointGate(baseUrl)` of networkPolicy.ts in front of the Ollama fetcher: with offline
/// mode or "Use AI on this Mac only" on, a request to an endpoint that is not loopback is
/// refused before any byte is sent (Astra report 10 #1). A loopback endpoint (the default
/// `http://127.0.0.1:11434`) always goes ahead.
struct AiEndpointPolicyFetcher: OllamaFetching {
    let base: any OllamaFetching
    let policy: @Sendable () async -> NetworkPolicy

    init(_ base: any OllamaFetching, policy: @escaping @Sendable () async -> NetworkPolicy) {
        self.base = base
        self.policy = policy
    }

    /// `aiBlockFor`: offline mode first, then the local-only switch.
    func gate(_ url: URL) async throws {
        if NetworkPolicyFetcher.isLoopback(url) { return }
        let current = await policy()
        if current.offlineMode { throw NetworkBlockedError(.offline) }
        if current.aiLocalOnly { throw NetworkBlockedError(.remoteAi) }
    }

    func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
        try await gate(url)
        return try await base.get(url, timeout: timeout)
    }

    func getWithoutRedirects(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
        try await gate(url)
        return try await base.getWithoutRedirects(url, timeout: timeout)
    }

    func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
        try await gate(url)
        return try await base.post(url, json: json, timeoutMs: timeoutMs)
    }

    func postLines(
        _ url: URL, json: Data, timeoutMs: Int, onLine: (Data) async throws -> Void
    ) async throws -> ProviderResponse {
        try await gate(url)
        return try await base.postLines(url, json: json, timeoutMs: timeoutMs, onLine: onLine)
    }

    func resolve(_ host: String) throws -> [String] {
        try base.resolve(host)
    }
}

/// The text of `NetworkBlockedError` in networkPolicy.ts, so the AI routes and the health
/// answer name the Privacy switch that refused the request.
extension NetworkBlockedError: ProviderFailure {
    public var failureMessage: String {
        switch reason {
        case .offline: return "Offline mode is on (Settings \u{203A} Privacy)"
        case .remoteAi: return "AI is limited to this Mac (Settings \u{203A} Privacy)"
        case .sourceOff: return "The data source is switched off (Settings \u{203A} Privacy)"
        }
    }
}

extension NetworkPolicy {
    /// The policy stored in `app_settings`; the defaults when nothing is stored. A read that
    /// fails (a busy or unreadable file) fails closed as offline mode, so a database hiccup can
    /// never send a request the saved privacy choice forbids.
    static func stored(in database: BackendDatabase) async -> NetworkPolicy {
        do {
            let value = try await database.run { session -> WireValue? in
                guard let row = try session.row("SELECT value FROM user_settings WHERE key = ?", [.text("app_settings")])
                else { return nil }
                return SettingsArea.revive(key: "app_settings", try SettingsArea.stored(row))
            }
            return from(appSettings: value)
        } catch {
            return unreadable
        }
    }

    /// The policy while the stored one cannot be read: nothing leaves the Mac.
    static var unreadable: NetworkPolicy {
        var policy = NetworkPolicy.defaults
        policy.offlineMode = true
        return policy
    }

    static func from(appSettings value: WireValue?) -> NetworkPolicy {
        guard let fields = value?.objectValue else { return .defaults }
        return read(
            bool: { name in
                if case .bool(let flag)? = fields[name] { return flag }
                return nil
            },
            string: { name in fields[name]?.stringValue })
    }
}
