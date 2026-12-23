import Foundation
import VisionNativeCore

/// The backend's only way out to data providers (ADR-286). The plain fetcher stays private to
/// this type and every fetcher it hands out carries its Settings › Privacy gate (ADR-271), so a
/// service cannot be built over a fetcher that ignores offline mode or a switched-off source.
struct ProviderNetwork: Sendable {
    private let base: any ProviderFetching
    private let policy: @Sendable () async -> NetworkPolicy

    /// The policy is read from `database`'s `app_settings` on every request.
    init(_ base: any ProviderFetching, database: BackendDatabase) {
        self.base = base
        self.policy = { await NetworkPolicy.stored(in: database) }
    }

    /// The fetcher of everything that requests `source`.
    func fetcher(for source: NetworkPolicy.Source) -> NetworkPolicyFetcher {
        NetworkPolicyFetcher(base, source: source, policy: policy)
    }

    /// Ollama's fetcher. A base that cannot POST (the routing tests' recorder) answers as an
    /// unreachable Ollama.
    var ollama: AiEndpointPolicyFetcher {
        AiEndpointPolicyFetcher(base as? any OllamaFetching ?? UnavailableOllamaFetcher(), policy: policy)
    }
}
