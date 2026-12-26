import Foundation
import Synchronization
import Testing

@testable import VisionBackend

/// The AI model helpers a corpus cannot pin: `GET /api/ai/model/fit` reports the machine's
/// total memory (`os.totalmem()`), which differs between the recording host and the replay
/// host, so its shape and the tuner's arithmetic are pinned here over an injected memory
/// instead (`tuning.ts`'s `profileFromModelInfo`, `contextCeiling`, `profileSummary` and the
/// router's `sameModel` and `truncateTitle`).
@Suite struct AiModelTests {
    /// A stubbed Ollama: recorded answers by path, the bodies of `ollamaClient`'s endpoints.
    final class Stubbed: OllamaFetching, @unchecked Sendable {
        var answers: [String: String]
        var requests: [(String, String)] = []

        init(answers: [String: String]) { self.answers = answers }

        private func answer(_ url: URL) throws -> ProviderResponse {
            requests.append((url.path, url.absoluteString))
            guard let body = answers[url.path] else {
                throw Unreachable(url: url)
            }
            return ProviderResponse(status: 200, body: Data(body.utf8))
        }

        struct Unreachable: Error, ProviderFailure {
            let url: URL
            var failureMessage: String { "fetch failed: \(url.absoluteString)" }
        }

        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            try answer(url)
        }

        func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
            try answer(url)
        }

        func resolve(_ host: String) throws -> [String] { ["127.0.0.1"] }
    }

    /// `getContextTuner`'s `loadProfile` inputs: one llama model's GGUF metadata and size.
    private static let llamaInfo = WireObject([
        ("general.architecture", .string("llama")),
        ("llama.block_count", .int(32)),
        ("llama.context_length", .int(131_072)),
        ("llama.embedding_length", .int(4_096)),
        ("llama.attention.head_count", .int(32)),
        ("llama.attention.head_count_kv", .int(8)),
        ("llama.attention.key_length", .int(128)),
        ("llama.attention.value_length", .int(128)),
    ])

    private static func tags(_ size: Double) -> String {
        "{\"models\":[{\"name\":\"llama3.1:8b\",\"size\":\(size)}]}"
    }

    /// `profileFromModelInfo`: the KV cache bytes per token from the architecture fields.
    @Test func profileArithmetic() {
        let profile = ContextTuner.profileFromModelInfo(Self.llamaInfo, weightBytes: 4_000_000_000)
        #expect(profile.contextLength == 131_072)
        #expect(profile.weightBytes == 4_000_000_000)
        // 32 layers * 8 KV heads * (128 + 128) * 2 bytes.
        #expect(profile.kvBytesPerToken == 131_072)
        // Without a profile the ceiling is today's fixed window.
        #expect(ContextTuner.contextCeiling(nil, totalMemoryBytes: 16_000_000_000) == 8_192)
    }

    /// `contextCeiling`: the RAM share, the headroom and the trained context length cap the
    /// buckets, never below 8k.
    @Test func ceilingArithmetic() {
        // 12e9 * 0.75 - 4 GiB - 4e9 = ~3.705e9 spare bytes; / 131072 = ~28257 tokens.
        let profile = ContextTuner.profileFromModelInfo(Self.llamaInfo, weightBytes: 4_000_000_000)
        #expect(ContextTuner.contextCeiling(profile, totalMemoryBytes: 16_000_000_000) == 16_384)
        // A huge memory still caps at the largest bucket.
        #expect(ContextTuner.contextCeiling(profile, totalMemoryBytes: 1e12) == 32_768)
        // A trained context below the RAM ceiling wins.
        let short = ContextTuner.ModelProfile(contextLength: 4_096, weightBytes: 1_000, kvBytesPerToken: 1)
        #expect(ContextTuner.contextCeiling(short, totalMemoryBytes: 16_000_000_000) == 4_096)
    }

    /// `GET /api/ai/model/fit` over the stubbed client: the memory advisor facts, with the
    /// total memory injected the way a corpus cannot.
    @Test func modelFitSummary() async throws {
        let stub = Stubbed(answers: [
            "/api/tags": Self.tags(4_000_000_000),
            "/api/show": "{\"model_info\":\(WireValue.object(Self.llamaInfo).jsonText)}",
        ])
        let stack = AiChatStack(fetcher: stub, totalMemoryBytes: 16_000_000_000)
        let summary = await stack.tuner.profileSummary("llama3.1:8b")
        #expect(summary.model == "llama3.1:8b")
        #expect(summary.totalMemoryBytes == 16_000_000_000)
        #expect(summary.weightBytes == 4_000_000_000)
        #expect(summary.kvBytesPerToken == 131_072)
        #expect(summary.maxNumCtx == 16_384)
        // The Apple Foundation model keeps the fixed defaults and nulls.
        let apple = await stack.tuner.profileSummary("apple-foundation")
        #expect(apple.weightBytes == nil && apple.kvBytesPerToken == nil && apple.maxNumCtx == nil)
    }

    /// `choose`: the bucket rounds up to the next window, and the loaded window never steps
    /// down while the model stays loaded.
    @Test func chooseBucketsAndLoadedWindows() async throws {
        let tuner = ContextTuner(
            loadProfile: { _ in ContextTuner.profileFromModelInfo(Self.llamaInfo, weightBytes: 4_000_000_000) },
            totalMemoryBytes: 16_000_000_000, fixedNumCtx: nil)
        let messages: WireValue = .array([
            .object(WireObject([("role", .string("user")), ("content", .string(String(repeating: "x", count: 5_000)))])),
        ])
        let first = await tuner.choose("llama3.1:8b", messages, nil)
        // 5000 chars / 3.5 = ~1429 tokens, * 1.15 + 1024 ≈ 2667 → the 4k bucket.
        #expect(first.numCtx == 4_096)
        #expect(first.overflow == false)
        let bigger: WireValue = .array([
            .object(WireObject([("role", .string("user")), ("content", .string(String(repeating: "x", count: 20_000)))])),
        ])
        let second = await tuner.choose("llama3.1:8b", bigger, nil)
        // ~5700 + 1024 ≈ 6727 → the 8k bucket, and the loaded window never steps down.
        #expect(second.numCtx == 8_192)
        let smaller = await tuner.choose("llama3.1:8b", messages, nil)
        #expect(smaller.numCtx == 8_192)
        tuner.forget("llama3.1:8b")
        let afterForget = await tuner.choose("llama3.1:8b", messages, nil)
        #expect(afterForget.numCtx == 4_096)
    }

    /// Ollama may still be starting when a model is first asked about. Before, the small default
    /// window then stayed for ten minutes.
    @Test func aProfileThatCouldNotBeReadIsAskedForAgain() async {
        struct NotRunning: Error {}
        let reads = Mutex(0)
        let tuner = ContextTuner(
            loadProfile: { _ in
                guard reads.withLock({ $0 += 1; return $0 }) > 1 else { throw NotRunning() }
                return ContextTuner.profileFromModelInfo(Self.llamaInfo, weightBytes: 4_000_000_000)
            }, totalMemoryBytes: 16_000_000_000, fixedNumCtx: nil)
        let unknown = await tuner.ceilingFor("llama3.1:8b")
        let known = await tuner.ceilingFor("llama3.1:8b")
        #expect(known > unknown)
        #expect(await tuner.ceilingFor("llama3.1:8b") == known)
        #expect(reads.withLock { $0 } == 2)
    }

    /// `residencyFor`: a quarter-of-RAM model unloads at once; an unknown size lingers.
    @Test func residencyDecisions() async throws {
        let tuner = ContextTuner(
            loadProfile: { _ in ContextTuner.ModelProfile(contextLength: nil, weightBytes: 5_000_000_000, kvBytesPerToken: nil) },
            totalMemoryBytes: 16_000_000_000, fixedNumCtx: nil)
        let tight = await tuner.residencyFor("llama3.1:8b")
        #expect(tight.active == OllamaClient.KeepAlive.text("10m"))
        #expect(tight.release == OllamaClient.KeepAlive.seconds(0))
        let unknown = ContextTuner(
            loadProfile: { _ in nil }, totalMemoryBytes: 16_000_000_000, fixedNumCtx: nil)
        let linger = await unknown.residencyFor("llama3.1:8b")
        #expect(linger.release == OllamaClient.KeepAlive.text("2m"))
    }

    /// `sameModel`: the implicit `:latest` tag matches a request that omits it.
    @Test func residencyModelMatching() {
        #expect(AiModelsArea.sameModel("llama3.1:latest", "llama3.1") == true)
        #expect(AiModelsArea.sameModel("llama3.1:8b", "llama3.1:8b") == true)
        #expect(AiModelsArea.sameModel("llama3.1:8b", "llama3.1") == false)
        #expect(AiModelsArea.sameModel(nil, "llama3.1") == false)
    }

    /// `truncateTitle`: trim, collapse, cap with an ellipsis, empty keeps the default.
    @Test func titleTruncation() {
        #expect(AiChatArea.truncateTitle("  Groceries   month ") == "Groceries month")
        #expect(AiChatArea.truncateTitle(nil) == "New conversation")
        #expect(AiChatArea.truncateTitle("   ") == "New conversation")
        #expect(
            AiChatArea.truncateTitle(String(repeating: "x", count: 65))
                == String(repeating: "x", count: 59) + "…")
        // The 60-character cap applies after the whitespace collapse.
        #expect(
            AiChatArea.truncateTitle("ab " + String(repeating: "c", count: 60))
                == "ab " + String(repeating: "c", count: 56) + "…")
    }

    /// The loose `/api/tags` and `/api/show` answers degrade: a model without details or size
    /// reports null facts and the default window.
    @Test func looseProfilesDegrade() async throws {
        let stub = Stubbed(answers: [
            "/api/tags": "{\"models\":[{\"name\":\"tiny\"}]}",
            "/api/show": "{}",
        ])
        let stack = AiChatStack(fetcher: stub, totalMemoryBytes: 16_000_000_000)
        let summary = await stack.tuner.profileSummary("tiny")
        #expect(summary.weightBytes == nil)
        #expect(summary.kvBytesPerToken == nil)
        #expect(summary.maxNumCtx == 8_192)
    }
}
