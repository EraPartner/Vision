import Foundation

/// The AI configuration of `config/env.ts` (`settings.ollama` and `settings.aiChat`): the
/// environment variables with their defaults, read live (`getenv`) so a test can point the
/// backend at a stubbed Ollama the way the parity recorder's environment does.
enum AiSettings {
    private static func env(_ name: String) -> String? {
        guard let raw = getenv(name) else { return nil }
        let value = String(cString: raw)
        return value.isEmpty ? nil : value
    }

    private static func boolEnv(_ name: String, default defaultValue: Bool) -> Bool {
        guard let raw = env(name) else { return defaultValue }
        return ["1", "true"].contains(raw.lowercased())
    }

    private static func intEnv(_ name: String, default defaultValue: Int) -> Int {
        guard let raw = env(name), let parsed = Int(raw) else { return defaultValue }
        return parsed
    }

    /// `optionalIntEnv`: unset is nil.
    private static func optionalIntEnv(_ name: String) -> Int? {
        guard let raw = env(name), let parsed = Int(raw) else { return nil }
        return parsed
    }

    /// `defaultOllamaUrl` of `config.ts`: IPv4 loopback, `localhost` resolves IPv6 first.
    private static let defaultUrl = "http://127.0.0.1:11434"

    /// `settings.ollama.url`, trailing slashes stripped as `config.ts` does.
    static var ollamaUrl: String {
        var url = env("OLLAMA_URL") ?? defaultUrl
        while url.hasSuffix("/") { url.removeLast() }
        return url
    }

    /// `OLLAMA_DEFAULT_MODEL`.
    static var defaultModel: String { env("OLLAMA_DEFAULT_MODEL") ?? "llama3.1:8b" }

    /// `OLLAMA_REQUEST_TIMEOUT_MS`.
    static var requestTimeoutMs: Int { intEnv("OLLAMA_REQUEST_TIMEOUT_MS", default: 600_000) }

    /// `OLLAMA_HEALTH_TIMEOUT_MS`.
    static var healthTimeoutMs: Int { intEnv("OLLAMA_HEALTH_TIMEOUT_MS", default: 3_000) }

    /// `OLLAMA_STREAM_IDLE_TIMEOUT_MS`.
    static var streamIdleTimeoutMs: Int { intEnv("OLLAMA_STREAM_IDLE_TIMEOUT_MS", default: 120_000) }

    /// `OLLAMA_NUM_CTX`: nil pins the window as before; unset sizes per request.
    static var numCtx: Int? { optionalIntEnv("OLLAMA_NUM_CTX") }

    /// `OLLAMA_EMBEDDING_MODEL`.
    static var embeddingModel: String? { env("OLLAMA_EMBEDDING_MODEL") }

    /// `AI_CHAT_ENABLED`.
    static var aiChatEnabled: Bool { boolEnv("AI_CHAT_ENABLED", default: true) }

    /// `AI_CHAT_MAX_HISTORY`.
    static var maxHistoryMessages: Int { intEnv("AI_CHAT_MAX_HISTORY", default: 30) }

    /// `AI_CHAT_CONTEXT_BUDGET_CHARS`.
    static var contextBudgetChars: Int { intEnv("AI_CHAT_CONTEXT_BUDGET_CHARS", default: 24_000) }

    /// `AI_CHAT_MAX_TOOL_RESULT_CHARS`.
    static var maxToolResultChars: Int { intEnv("AI_CHAT_MAX_TOOL_RESULT_CHARS", default: 6_000) }

    /// `AI_CHAT_MAX_TOOL_ROWS`.
    static var maxToolRows: Int { intEnv("AI_CHAT_MAX_TOOL_ROWS", default: 500) }

    /// `AI_WEB_RESEARCH_ENABLED` / `AI_WEB_RESEARCH_MAX_SEARCHES` / `AI_WEB_RESEARCH_MAX_PAGES`.
    static var webResearchEnabled: Bool { boolEnv("AI_WEB_RESEARCH_ENABLED", default: false) }
    static var webResearchMaxSearches: Int { intEnv("AI_WEB_RESEARCH_MAX_SEARCHES", default: 3) }
    static var webResearchMaxPages: Int { intEnv("AI_WEB_RESEARCH_MAX_PAGES", default: 5) }
}
