import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Settings › Privacy (ADR-271): the policy as `parseNetworkPolicy` reads it, and the gate in
/// front of the Swift backend's provider fetches.
struct NetworkPolicyFetcherTests {
    final class CountingFetcher: ProviderFetching {
        let urls = Mutex<[String]>([])
        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            urls.withLock { $0.append(url.absoluteString) }
            return ProviderResponse(status: 200, body: Data("{}".utf8))
        }
    }

    final class PolicyBox: Sendable {
        let policy: Mutex<NetworkPolicy>
        init(_ policy: NetworkPolicy) { self.policy = Mutex(policy) }
    }

    @Test func policyReadsEachFieldAndFallsBackPerField() {
        #expect(NetworkPolicy.from(appSettings: nil) == .defaults)
        #expect(NetworkPolicy.from(appSettings: .array([.bool(true)])) == .defaults)
        let policy = NetworkPolicy.from(
            appSettings: .object(
                WireObject([
                    ("offlineMode", .bool(true)), ("networkExchangeRates", .bool(false)),
                    ("networkInflation", .string("no")), ("priceRefresh", .string("weekly")),
                    ("aiLocalOnly", .bool(true)),
                ])))
        #expect(policy.offlineMode && !policy.exchangeRates && policy.inflation && policy.marketData)
        #expect(policy.priceRefresh == .hourly && policy.aiLocalOnly)
    }

    @Test func switchedOffSourceAndOfflineModeRefuseBeforeTheRequest() async throws {
        let base = CountingFetcher()
        var policy = NetworkPolicy()
        policy.marketData = false
        let current = PolicyBox(policy)
        let read: @Sendable () async -> NetworkPolicy = { current.policy.withLock { $0 } }
        let market = NetworkPolicyFetcher(base, source: .marketData, policy: read)
        let rates = NetworkPolicyFetcher(base, source: .exchangeRates, policy: read)

        await #expect(throws: NetworkBlockedError(.sourceOff)) {
            try await market.get(URL(string: "https://query1.finance.yahoo.com/v8")!, timeout: 1)
        }
        await #expect(throws: NetworkBlockedError(.sourceOff)) { try await market.preflight() }
        _ = try await rates.get(URL(string: "https://www.ecb.europa.eu/x")!, timeout: 1)

        current.policy.withLock { $0.offlineMode = true }
        await #expect(throws: NetworkBlockedError(.offline)) {
            try await rates.get(URL(string: "https://www.ecb.europa.eu/x")!, timeout: 1)
        }
        // Loopback stays reachable in offline mode.
        _ = try await rates.get(URL(string: "http://127.0.0.1:3002/health")!, timeout: 1)
        #expect(base.urls.withLock { $0 } == ["https://www.ecb.europa.eu/x", "http://127.0.0.1:3002/health"])
    }

    /// The privacy settings allow an AI server on this Mac whatever they say of the internet, so
    /// that server must not send a question on.
    @Test func redirectsStayOnTheirSideOfThisMac() {
        func follows(_ from: String, _ to: String) -> Bool {
            URLSessionProviderFetcher.followsRedirect(from: URL(string: from), to: URL(string: to))
        }
        #expect(follows("https://query1.finance.yahoo.com/a", "https://finance.yahoo.com/b"))
        #expect(follows("http://127.0.0.1:11434/api/chat", "http://localhost:11434/api/chat"))
        #expect(!follows("http://127.0.0.1:11434/api/chat", "https://ai.example.com/api/chat"))
        #expect(!follows("https://prices.example.com/a", "http://127.0.0.1:11434/api/tags"))
    }

    final class CountingOllama: OllamaFetching {
        let urls = Mutex<[String]>([])
        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            urls.withLock { $0.append(url.absoluteString) }
            return ProviderResponse(status: 200, body: Data(#"{"models":[]}"#.utf8))
        }
        func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
            urls.withLock { $0.append(url.absoluteString) }
            return ProviderResponse(status: 200, body: Data(#"{"message":{"content":"ok"},"done":true}"#.utf8))
        }
        func resolve(_ host: String) throws -> [String] { ["10.0.0.2"] }
    }

    /// Astra report 10 #1: offline mode and "Use AI on this Mac only" refuse a remote Ollama
    /// endpoint before the chat body (ledger text) is sent; a loopback endpoint still answers.
    @Test func aiGateRefusesARemoteOllamaEndpoint() async throws {
        let base = CountingOllama()
        var policy = NetworkPolicy()
        policy.aiLocalOnly = true
        let current = PolicyBox(policy)
        let gated = AiEndpointPolicyFetcher(base) { current.policy.withLock { $0 } }
        let remote = URL(string: "http://192.168.1.20:11434/api/chat")!
        await #expect(throws: NetworkBlockedError(.remoteAi)) {
            _ = try await gated.post(remote, json: Data("{}".utf8), timeoutMs: 1000)
        }
        current.policy.withLock { $0 = NetworkPolicy(); $0.offlineMode = true }
        await #expect(throws: NetworkBlockedError(.offline)) {
            _ = try await gated.post(remote, json: Data("{}".utf8), timeoutMs: 1000)
        }
        await #expect(throws: NetworkBlockedError(.offline)) {
            _ = try await gated.postLines(remote, json: Data("{}".utf8), timeoutMs: 1000) { _ in }
        }
        _ = try await gated.post(URL(string: "http://127.0.0.1:11434/api/chat")!, json: Data("{}".utf8), timeoutMs: 1000)
        #expect(base.urls.withLock { $0 } == ["http://127.0.0.1:11434/api/chat"])

        // Through the client: the refusal is an Ollama network error naming the switch.
        let client = OllamaClient(fetcher: gated, baseUrl: "http://192.168.1.20:11434")
        do {
            _ = try await client.showModel("llama3")
            Issue.record("a remote endpoint was reached in offline mode")
        } catch let error as OllamaError {
            #expect(error.code == "NETWORK_ERROR")
            #expect(error.message.contains("Offline mode is on"))
        }
        #expect(base.urls.withLock { $0 } == ["http://127.0.0.1:11434/api/chat"])
    }
}
