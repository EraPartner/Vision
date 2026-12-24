import Foundation

/// The backend's process-wide AI stack: the Ollama client and the context tuner
/// (`getOllamaClient` / `getContextTuner` of the TypeScript backend), sharing the tuner's
/// loaded-window memory across every AI path of one backend instance.
struct AiChatStack: Sendable {
    let client: OllamaClient
    let tuner: ContextTuner

    /// `getContextTuner`'s `loadProfile`: `/api/show`'s `model_info` with the model's size on
    /// disk from `/api/tags`, matching by name with the implicit `:latest` tag.
    init(fetcher: any OllamaFetching, totalMemoryBytes: Double? = nil) {
        let client = OllamaClient(fetcher: fetcher)
        self.client = client
        self.tuner = ContextTuner(
            loadProfile: { model in
                let installed = try await client.listModels()
                let names = model.contains(":") ? [model] : [model, "\(model):latest"]
                let weightBytes = installed.first { entry in
                    entry.name.map(names.contains) ?? false
                }?.size
                return ContextTuner.profileFromModelInfo(
                    try await client.showModel(model), weightBytes: weightBytes)
            },
            totalMemoryBytes: totalMemoryBytes ?? Double(ProcessInfo.processInfo.physicalMemory))
    }
}

/// A fetcher that fails every request, the stand-in when a backend is built around a fetcher
/// that cannot POST (the routing tests' recorder); the AI routes then answer their upstream
/// failures, exactly as an unreachable Ollama does.
struct UnavailableOllamaFetcher: OllamaFetching {
    struct Unavailable: Error, ProviderFailure {
        let url: URL
        var failureMessage: String { "fetch failed: \(url.absoluteString)" }
    }

    func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
        throw Unavailable(url: url)
    }

    func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
        throw Unavailable(url: url)
    }

    func resolve(_ host: String) throws -> [String] { ["93.184.216.34"] }
}
