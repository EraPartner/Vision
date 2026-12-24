import Foundation

/// What the model session of one chat has read so far, so the next request can send only what is
/// new (ADR-291). The database stays the source of a chat: when its messages no longer continue
/// what the session read (a stopped or retried turn, a restored backup), the session is replaced.
struct AppleChatMemory: Sendable {
    /// A message as both a running turn and the stored history write it. The history does not
    /// store the calls of tools, only their results, so calls are not compared.
    private struct Message: Sendable, Equatable {
        var role: String
        var content: String

        init(role: String, content: String) {
            self.role = role
            self.content = TextWhitespace.trim(content)
        }

        init?(_ message: WireObject) {
            guard message["tool_calls"] == nil else { return nil }
            self.init(role: message["role"]?.stringValue ?? "", content: AppleFoundationModel.contentText(message))
        }
    }

    /// A session starts with at most 4,000 characters of the chat (`AppleFoundationModel.fit`)
    /// and is replaced before it holds more than this. With the system prompt and three tools that
    /// is near the 4,096 tokens of the model with an answer in it; the estimate can be too low, and
    /// then the model refuses and the request is sent again to a new session.
    static let maxCharacters = 6_000

    private let system: String
    private let tools: Set<String>
    private var messages: [Message]
    private var characters: Int
    private var awaitsToolResult = false

    /// The request that starts a session: the trimmed chat, as a turn without a session sends it.
    static func start(_ body: WireObject) -> (request: WireObject, memory: AppleChatMemory) {
        var request = AppleFoundationModel.fit(body)
        let memory = AppleChatMemory(body, fitted: request)
        request["session"] = .string("new")
        return (request, memory)
    }

    private init(_ body: WireObject, fitted: WireObject) {
        system = Self.system(fitted)
        tools = Self.toolNames(fitted)
        messages = Self.conversation(body).compactMap(Message.init)
        characters = Self.characters(Self.conversation(fitted))
    }

    /// The request that continues the session with the messages it has not read, and the memory
    /// after it. Nil when the session does not fit the request and a new one must start.
    func next(_ body: WireObject) -> (request: WireObject, memory: AppleChatMemory)? {
        var fitted = AppleFoundationModel.fit(body)
        // A session cannot get other instructions or more tools.
        guard Self.system(fitted) == system, Self.toolNames(fitted).isSubset(of: tools),
            let unread = unread(Self.conversation(body))
        else { return nil }
        let new = unread.map(AppleFoundationModel.trimmed)
        var memory = self
        memory.characters += Self.characters(new)
        guard memory.characters <= Self.maxCharacters else { return nil }
        memory.messages += unread.compactMap(Message.init)
        memory.awaitsToolResult = false
        fitted["messages"] = .array(new.map(WireValue.object))
        fitted["tools"] = nil
        fitted["session"] = .string("continue")
        return (fitted, memory)
    }

    /// Adds the reply that the session wrote.
    mutating func read(reply: String) {
        var content = ""
        for line in reply.split(separator: "\n") {
            guard let message = WireValue.parse(String(line))?.objectValue?["message"]?.objectValue else { continue }
            content += AppleFoundationModel.contentText(message)
            if let calls = message["tool_calls"] {
                awaitsToolResult = true
                characters += calls.jsonText.count
            }
        }
        characters += content.count
        if !awaitsToolResult { messages.append(Message(role: "assistant", content: content)) }
    }

    /// The messages after the ones the session has read. The request can lack the oldest ones,
    /// because the history it is built from has a limit.
    private func unread(_ conversation: [WireObject]) -> [WireObject]? {
        let known = conversation.enumerated().compactMap { index, message in
            Message(message).map { (index: index, message: $0) }
        }
        guard
            let count = stride(from: min(known.count, messages.count), to: 0, by: -1).first(where: { count in
                known.prefix(count).map(\.message) == Array(messages.suffix(count))
            })
        else { return nil }
        var rest = conversation[(known[count - 1].index + 1)...]
        if awaitsToolResult {
            // The call is the session's own; it waits for the result and nothing else.
            rest = rest.drop { $0["tool_calls"] != nil }
            guard rest.allSatisfy({ AppleFoundationModel.isRole($0, "tool") }) else { return nil }
        }
        return rest.isEmpty ? nil : Array(rest)
    }

    private static func conversation(_ body: WireObject) -> [WireObject] {
        (body["messages"]?.arrayValue ?? []).compactMap(\.objectValue)
            .filter { !AppleFoundationModel.isRole($0, "system") }
    }

    private static func system(_ body: WireObject) -> String {
        (body["messages"]?.arrayValue ?? []).compactMap(\.objectValue)
            .filter { AppleFoundationModel.isRole($0, "system") }
            .map(AppleFoundationModel.contentText).joined(separator: "\n\n")
    }

    private static func toolNames(_ body: WireObject) -> Set<String> {
        Set((body["tools"]?.arrayValue ?? []).map(AiChatPlan.name))
    }

    private static func characters(_ messages: [WireObject]) -> Int {
        messages.reduce(0) { $0 + AppleFoundationModel.contentText($1).count }
    }
}
