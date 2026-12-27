import Foundation
import Synchronization

/// The Apple Foundation Models helper wrapper of `integrations/ollama/appleFoundation.ts`
/// (ADR-246): the packaged `vision-apple-ai` helper speaks the Ollama `/api/chat` request and
/// reply format over stdin/stdout, and this wrapper presents that one model behind the
/// Ollama client.
enum AppleFoundationModel {
    /// `APPLE_FOUNDATION_MODEL`.
    static let name = "apple-foundation"

    /// Budgets in characters (~4 per token) that leave ~1,000 tokens for the answer.
    private static let maxTools = 3
    private static let maxSystemChars = 4_500
    private static let maxMessageChars = 1_500
    static let maxConversationChars = 4_000
    private static let checkTtlMs = 60_000

    /// `appleHelperPath`: the helper's executable path, nil off the Mac or without one.
    static func helperPath(environment: [String: String] = [:]) -> String? {
        #if os(macOS)
        let env = environment.isEmpty
            ? Dictionary(uniqueKeysWithValues: ProcessInfo.processInfo.environment.map { ($0.key, $0.value) })
            : environment
        let candidate =
            env["APPLE_AI_HELPER"]
            ?? env["VISION_RUNTIME_ROOT"].map { ($0 as NSString).appendingPathComponent("vision-apple-ai") }
        guard let candidate else { return nil }
        return FileManager.default.isExecutableFile(atPath: candidate) ? candidate : nil
        #else
        return nil
        #endif
    }

    private static let lastCheck = Mutex<(at: Date, available: Bool)?>(nil)

    /// `appleModelAvailable`: the helper exists and reports the model ready (60 s cache).
    static func available(now: Date = Date()) -> Bool {
        if let check = lastCheck.withLock({ $0 }), now.timeIntervalSince(check.at) * 1000 < Double(checkTtlMs) {
            return check.available
        }
        let result = checkHelper()
        lastCheck.withLock { $0 = (now, result) }
        return result
    }

    /// `execFile(helper, ["--check"])`'s `available === true`.
    private static func checkHelper() -> Bool {
        #if os(macOS)
        guard let helper = helperPath() else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: helper)
        process.arguments = ["--check"]
        let pipe = Pipe()
        process.standardOutput = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard
                let parsed = WireValue.parse(data)?.objectValue,
                parsed["available"] == .bool(true)
            else { return false }
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }

    /// `words`: split `([a-z])([A-Z])` pairs with a space, lowercase, split on anything
    /// that is not a letter or a digit, keep the words of four or more characters.
    static func words(_ text: String) -> [String] {
        let characters = Array(text)
        var spaced = ""
        for (index, character) in characters.enumerated() {
            spaced.append(character)
            if index + 1 < characters.count, character.isLowercase, characters[index + 1].isUppercase {
                spaced.append(" ")
            }
        }
        return spaced.lowercased()
            .split { !($0.isLetter || $0.isNumber) }
            .map(String.init)
            .filter { $0.count >= 4 }
    }

    /// `truncate`.
    private static func truncate(_ text: String, _ max: Int) -> String {
        text.count > max ? String(text.prefix(max)) + "…" : text
    }

    static func contentText(_ message: WireObject) -> String {
        message["content"]?.stringValue ?? ""
    }

    /// The message's `role` as the trimming's two checks read it.
    static func isRole(_ message: WireObject, _ role: String) -> Bool {
        message["role"]?.stringValue == role
    }

    /// The message with its text cut to what one message may take.
    static func trimmed(_ message: WireObject) -> WireObject { trimmed(message, to: maxMessageChars) }

    private static func trimmed(_ message: WireObject, to limit: Int) -> WireObject {
        var trimmed = message
        trimmed["content"] = .string(truncate(contentText(message), limit))
        return trimmed
    }

    /// `fitForAppleModel`: keep the trimmed system prompt, the last question, the newest messages
    /// that fit next to it, and the few tools whose names and descriptions share the most words with the last question.
    static func fit(_ body: WireObject) -> WireObject {
        let messages = (body["messages"]?.arrayValue ?? []).compactMap { $0.objectValue }
        var system: [WireObject] = []
        for message in messages where isRole(message, "system") {
            var trimmed = message
            trimmed["content"] = .string(truncate(contentText(message), maxSystemChars))
            system.append(trimmed)
        }
        // The question comes first: a few long tool results after it would push it out (A13-17).
        // One message takes at most 1,500 of the 4,000 characters, so the newest one fits too.
        // A request of one message, an investigation with its evidence, has all the room.
        let unsent = messages.filter { !isRole($0, "system") }
        let spoken = unsent.map { trimmed($0, to: unsent.count == 1 ? maxConversationChars : maxMessageChars) }
        let asked = spoken.lastIndex { isRole($0, "user") }
        var budget = maxConversationChars - (asked.map { contentText(spoken[$0]).count } ?? 0)
        var kept = Set(asked.map { [$0] } ?? [])
        for index in spoken.indices.reversed() where index != asked {
            let count = contentText(spoken[index]).count
            if count > budget { break }
            kept.insert(index)
            budget -= count
        }
        let conversation = kept.sorted().map { spoken[$0] }

        let question = messages.last(where: { isRole($0, "user") }).map(contentText) ?? ""
        let stems = Set(words(question).map { String($0.prefix(5)) })
        let tools = (body["tools"]?.arrayValue ?? []).compactMap { $0.objectValue }
            .map { tool -> (WireObject, Int) in
                let function = tool["function"]?.objectValue
                let haystack = words("\(function?["name"]?.stringValue ?? "") \(function?["description"]?.stringValue ?? "")")
                return (tool, haystack.filter { stems.contains(String($0.prefix(5))) }.count)
            }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .prefix(maxTools)
            .map { $0.0 }

        var fitted = WireObject()
        for (key, value) in body.entries where key != "messages" && key != "tools" {
            fitted[key] = value
        }
        fitted["messages"] = .array((system + conversation).map(WireValue.object))
        if !tools.isEmpty { fitted["tools"] = .array(tools.map(WireValue.object)) }
        return fitted
    }

    /// `runHelper`: the helper's stdout with its exit-code status. `onPart` gets the lines of the
    /// answer as the helper writes them. The helper stays for the next turn (`AppleHelperPool`),
    /// with the model session of `chat`.
    static func runHelper(
        _ helper: String, _ body: WireObject, chat: String?, timeoutMs: Int,
        onPart: (AppleHelperPool.ReplyPart) async throws -> Void
    ) async throws -> (status: Int, body: String) {
        let reply = try await AppleHelperPool.shared.stoppableAnswer(
            path: helper, chat: chat, body: body, timeoutMs: timeoutMs, onPart: onPart)
        return (reply.code == 0 ? 200 : 500, reply.body)
    }

    /// `withAppleFoundation`'s `/api/chat` branch: the helper answer when the model is the
    /// Apple Foundation model, else nil (the request goes to Ollama unchanged). Requests with the
    /// same `chat` can share a model session; one without gets its own.
    static func chatAnswer(
        _ body: WireValue?, chat: String?, timeoutMs: Int,
        onPart: (AppleHelperPool.ReplyPart) async throws -> Void = { _ in }
    ) async throws -> (status: Int, body: String)? {
        guard let object = body?.objectValue, object["model"]?.stringValue == name else { return nil }
        guard let helper = helperPath(), available() else {
            return (503, "{\"error\":\"Apple Foundation Models are not available on this Mac\"}")
        }
        return try await runHelper(helper, object, chat: chat, timeoutMs: timeoutMs, onPart: onPart)
    }

    /// `withAppleFoundation`'s `/api/tags` branch: the Apple model listed with Ollama's when
    /// the helper reports it ready; the unmodified answer otherwise (and alone when Ollama is
    /// down, which the branch serves by swallowing the Ollama failure).
    static func tagsAnswer(_ answer: WireValue?) -> WireValue? {
        guard available() else { return answer }
        var models = answer?.objectValue?["models"]?.arrayValue ?? []
        var entry = WireObject()
        entry["name"] = .string(name)
        entry["model"] = .string(name)
        var details = WireObject()
        details["family"] = .string("apple")
        entry["details"] = .object(details)
        models.append(.object(entry))
        var merged = WireObject()
        merged["models"] = .array(models)
        return .object(merged)
    }
}
