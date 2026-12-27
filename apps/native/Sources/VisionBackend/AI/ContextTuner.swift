import Foundation
import Synchronization

/// The per-request Ollama sizing of `integrations/ollama/tuning.ts`: pick `num_ctx` from the
/// prompt, the model and the Mac's memory instead of one fixed window, with buckets so small
/// prompt changes never reload the model, and a ceiling from the model's weights, KV cache and
/// trained context length, never below today's 8k.
struct ContextTuner: Sendable {
    /// `CONTEXT_BUCKETS`.
    static let buckets = [4_096, 8_192, 16_384, 32_768]

    /// `DEFAULT_NUM_CTX`: the window Vision sent on every request before tuning; the floor.
    static let defaultNumCtx = 8_192

    /// `ANSWER_RESERVE_TOKENS`: tokens kept free for the reply.
    static let answerReserveTokens = 1_024

    /// `charsForTokens`: characters of prompt that fit in `tokens`, after the estimate's margin.
    static func charsForTokens(_ tokens: Int) -> Int {
        max(0, Int((Double(tokens) / 1.15) * 3.5))
    }

    /// `ACTIVE_KEEP_ALIVE`: how long the chat model stays loaded after a request or warm-up.
    static let activeKeepAlive = OllamaClient.KeepAlive.text("10m")

    /// `RELEASE_KEEP_ALIVE`: short linger after the chat page closes.
    static let releaseKeepAlive = OllamaClient.KeepAlive.text("2m")

    /// `MEMORY_TIGHT_WEIGHT_SHARE`: weights above this share of total RAM unload at once.
    static let memoryTightWeightShare = 0.25

    /// What sizing needs to know about one installed model.
    struct ModelProfile: Sendable, Equatable {
        var contextLength: Int?
        var weightBytes: Double?
        var kvBytesPerToken: Double?
    }

    /// What the memory advisor shows for one model.
    struct FitSummary: Sendable {
        var model: String
        var totalMemoryBytes: Double
        var weightBytes: Double?
        var kvBytesPerToken: Double?
        var maxNumCtx: Int?
    }

    /// `ContextChoice`.
    struct ContextChoice: Sendable, Equatable {
        var numCtx: Int
        var neededTokens: Int
        var overflow: Bool
    }

    /// `ModelResidency`.
    struct Residency: Sendable, Equatable {
        var active: OllamaClient.KeepAlive
        var release: OllamaClient.KeepAlive
    }

    private let loadProfile: @Sendable (String) async throws -> ModelProfile?
    private let totalMemoryBytes: Double
    private let fixedNumCtx: Int?
    private let now: @Sendable () -> Date
    /// The process-wide tuner's state, shared by every AI path (mutex-guarded).
    let state = TunerState()

    /// The profile cache and the loaded-window memory `createContextTuner` holds.
    /// Checked Sendable: every field lives behind one `Mutex` (ADR-274).
    final class TunerState: Sendable {
        private struct State: Sendable {
            var profiles: [String: (at: Date, profile: ModelProfile)] = [:]
            var loadedWindows: [String: Int] = [:]
            var residentModels: [String] = []
        }

        private let mutex = Mutex<State>(State())

        /// The remembered profile, unless it is too old.
        func profile(_ model: String, now: Date) -> ModelProfile? {
            mutex.withLock { state in
                guard let entry = state.profiles[model] else { return nil }
                return now.timeIntervalSince(entry.at) < ContextTuner.profileTtl ? entry.profile : nil
            }
        }

        func setProfile(_ model: String, _ profile: ModelProfile, at: Date) {
            mutex.withLock { $0.profiles[model] = (at, profile) }
        }

        func loadedWindow(_ model: String) -> Int? {
            mutex.withLock { $0.loadedWindows[model] }
        }

        func setLoadedWindow(_ model: String, _ window: Int?) {
            mutex.withLock { state in
                if let window { state.loadedWindows[model] = window } else { state.loadedWindows[model] = nil }
            }
        }

        func addResident(_ model: String) {
            mutex.withLock { state in
                if !state.residentModels.contains(model) { state.residentModels.append(model) }
            }
        }

        var resident: [String] {
            mutex.withLock { $0.residentModels }
        }

        func forget(_ model: String?) {
            mutex.withLock { state in
                guard let model else {
                    state.loadedWindows.removeAll()
                    state.residentModels.removeAll()
                    return
                }
                state.loadedWindows[model] = nil
                state.residentModels.removeAll { $0 == model }
            }
        }
    }

    /// How long a model's profile is remembered, in seconds.
    private static let profileTtl: TimeInterval = 10 * 60

    init(
        loadProfile: @escaping @Sendable (String) async throws -> ModelProfile?,
        totalMemoryBytes: Double,
        fixedNumCtx: Int? = AiSettings.numCtx,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.loadProfile = loadProfile
        self.totalMemoryBytes = totalMemoryBytes
        self.fixedNumCtx = fixedNumCtx
        self.now = now
    }

    /// `isTuned`.
    private func isTuned(_ model: String) -> Bool {
        fixedNumCtx == nil && model != AppleFoundationModel.name
    }

    /// The caller's own request asks for the profile, so a cancelled turn does not wait for it. Only
    /// an answer is remembered: Ollama may still be starting when it is asked first.
    private func profileFor(_ model: String) async -> ModelProfile? {
        let at = now()
        if let known = state.profile(model, now: at) { return known }
        guard let profile = try? await loadProfile(model) else { return nil }
        state.setProfile(model, profile, at: at)
        return profile
    }

    /// `estimateTokens`: rough token count for text or a JSON-serialisable value.
    static func estimateTokens(_ value: WireValue) -> Int {
        let text: String
        if case .string(let string) = value {
            text = string
        } else if case .null = value {
            text = ""
        } else {
            text = value.jsonText
        }
        return Int(ceil(Double(text.count) / 3.5))
    }

    /// `promptTokens`.
    static func promptTokens(_ messages: WireValue, _ tools: WireValue?) -> Int {
        var raw = estimateTokens(messages)
        if let tools { raw += estimateTokens(tools) }
        return Int(ceil(Double(raw) * 1.15)) + answerReserveTokens
    }

    /// `numberOrNull`: `context_length` and friends, arrays keep their max number.
    static func numberOrNull(_ value: WireValue?) -> Double? {
        switch value {
        case .array(let items):
            let numbers = items.compactMap { item -> Double? in
                if case .number(let number) = item, number.isFinite { return number }
                return nil
            }
            return numbers.max()
        case .number(let number):
            return number.isFinite && number > 0 ? number : nil
        case nil, .null?, .bool?, .string?, .object?:
            return nil
        }
    }

    /// `profileFromModelInfo`: context length and f16 KV bytes per token from `/api/show`'s
    /// `model_info`, keyed by the model's architecture.
    static func profileFromModelInfo(_ modelInfo: WireObject?, weightBytes: Double?) -> ModelProfile {
        func read(_ key: String) -> Double? {
            guard let arch = modelInfo?["general.architecture"]?.stringValue else { return nil }
            return numberOrNull(modelInfo?["\(arch).\(key)"])
        }
        let layers = read("block_count")
        let heads = read("attention.head_count")
        let kvHeads = read("attention.head_count_kv") ?? heads
        let embedding = read("embedding_length")
        let headDim: Double?
        if let embedding, let heads {
            headDim = embedding / heads
        } else {
            headDim = nil
        }
        let keyLength = read("attention.key_length") ?? headDim
        let valueLength = read("attention.value_length") ?? headDim
        let kvBytesPerToken: Double?
        if let layers, let kvHeads, let keyLength, let valueLength {
            kvBytesPerToken = layers * kvHeads * (keyLength + valueLength) * 2
        } else {
            kvBytesPerToken = nil
        }
        return ModelProfile(
            contextLength: read("context_length").map(Int.init),
            weightBytes: weightBytes,
            kvBytesPerToken: kvBytesPerToken)
    }

    /// `contextCeiling`: the largest window this model may use on this Mac, never below 8k.
    static func contextCeiling(_ profile: ModelProfile?, totalMemoryBytes: Double) -> Int {
        let largest = buckets.last ?? defaultNumCtx
        var ceiling = defaultNumCtx
        if let weightBytes = profile?.weightBytes, let kvBytesPerToken = profile?.kvBytesPerToken {
            let spare = totalMemoryBytes * 0.75 - 4 * 1024 * 1024 * 1024 - weightBytes
            let tokens = floor(spare / kvBytesPerToken)
            let fitting = buckets.filter { Double($0) <= tokens }
            ceiling = max(defaultNumCtx, fitting.last ?? 0)
        }
        ceiling = min(ceiling, largest)
        if let contextLength = profile?.contextLength { ceiling = min(ceiling, contextLength) }
        return ceiling
    }

    /// `ceilingFor`.
    func ceilingFor(_ model: String) async -> Int {
        if let fixedNumCtx { return fixedNumCtx }
        if !isTuned(model) { return Self.defaultNumCtx }
        return Self.contextCeiling(await profileFor(model), totalMemoryBytes: totalMemoryBytes)
    }

    /// `choose`: the window for one request with these messages and tools.
    func choose(_ model: String, _ messages: WireValue, _ tools: WireValue?) async -> ContextChoice {
        let neededTokens = Self.promptTokens(messages, tools)
        let ceiling = await ceilingFor(model)
        if model != AppleFoundationModel.name { state.addResident(model) }
        if !isTuned(model) {
            return ContextChoice(numCtx: ceiling, neededTokens: neededTokens, overflow: neededTokens > ceiling)
        }
        let bucket = Self.buckets.first { $0 >= neededTokens } ?? ceiling
        let numCtx = min(ceiling, max(bucket, state.loadedWindow(model) ?? 0))
        state.setLoadedWindow(model, numCtx)
        return ContextChoice(numCtx: numCtx, neededTokens: neededTokens, overflow: neededTokens > numCtx)
    }

    /// `warmWindow`: the window to preload a model with.
    func warmWindow(_ model: String) async -> Int {
        if let fixedNumCtx {
            if model != AppleFoundationModel.name { state.addResident(model) }
            return fixedNumCtx
        }
        if !isTuned(model) { return Self.defaultNumCtx }
        let numCtx: Int
        if let loaded = state.loadedWindow(model) {
            numCtx = loaded
        } else {
            numCtx = min(Self.defaultNumCtx, await ceilingFor(model))
        }
        state.setLoadedWindow(model, numCtx)
        state.addResident(model)
        return numCtx
    }

    /// `residencyFor`: keep_alive while chatting and after leaving.
    func residencyFor(_ model: String) async -> Residency {
        let weightBytes = (await profileFor(model))?.weightBytes
        let memoryTight = weightBytes.map { $0 > totalMemoryBytes * Self.memoryTightWeightShare } ?? false
        return Residency(
            active: Self.activeKeepAlive,
            release: memoryTight ? .seconds(0) : Self.releaseKeepAlive)
    }

    /// `profileSummary`: memory advisor facts for one model; nulls when Ollama can't say.
    func profileSummary(_ model: String) async -> FitSummary {
        if model == AppleFoundationModel.name {
            return FitSummary(
                model: model, totalMemoryBytes: totalMemoryBytes, weightBytes: nil,
                kvBytesPerToken: nil, maxNumCtx: nil)
        }
        let profile = await profileFor(model)
        return FitSummary(
            model: model,
            totalMemoryBytes: totalMemoryBytes,
            weightBytes: profile?.weightBytes,
            kvBytesPerToken: profile?.kvBytesPerToken,
            maxNumCtx: await ceilingFor(model))
    }

    /// `forget`.
    func forget(_ model: String? = nil) {
        state.forget(model)
    }
}
