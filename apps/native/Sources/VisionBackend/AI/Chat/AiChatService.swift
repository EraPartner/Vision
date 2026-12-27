import Foundation
import Synchronization
import VisionNativeCore

/// The chat orchestrator of `services/aiChatService.ts`: the conversation ensure/rename, the
/// tool-call loop over the Ollama client, the streaming events the SSE route emits, and the
/// retry of an interrupted turn.
struct AiChatService {
    /// `MAX_TOOL_ITERATIONS`.
    static let maxToolIterations = 6

    /// `DEFAULT_CONVERSATION_TITLE`.
    static let defaultConversationTitle = "New conversation"

    /// The iteration-cap fallback message.
    static let iterationCapMessage =
        "I wasn't able to finish answering — I hit the tool-call iteration limit. Try rephrasing your question."

    /// The line under an answer that ended at the length limit (A13-25).
    static func cutOffNote(dutch: Bool) -> String {
        dutch
            ? "_Het antwoord is afgebroken omdat het te lang werd._"
            : "_The answer was cut off because it became too long._"
    }

    /// `AiChatServiceError` of the TypeScript service, as the routes' `BackendHTTPError`.
    struct Failure: Error, Sendable {
        let status: Int
        let code: String
        let message: String

        init(
            _ message: String, code: String = "AI_CHAT_ERROR", status: Int = 500
        ) {
            self.message = message
            self.code = code
            self.status = status == 0 ? 500 : status
        }
    }

    /// One persisted conversation row, with the in-flight title/model updates the turn
    /// applies (`ensureConversation` mutates the row it validated).
    struct Conversation: Sendable {
        var id: String
        var title: String
        var model: String
        var createdAt: String
        var updatedAt: String

        init(_ row: SQLRow) throws {
            id = try row.text("id")
            title = try row.text("title")
            model = try row.text("model")
            createdAt = try row.instant("created_at").text
            updatedAt = try row.instant("updated_at").text
        }

        /// The row as the SSE frames write it: the repository's column order.
        var wire: WireObject {
            var object = WireObject()
            object["id"] = .string(id)
            object["title"] = .string(title)
            object["model"] = .string(model)
            object["createdAt"] = .string(createdAt)
            object["updatedAt"] = .string(updatedAt)
            return object
        }

        /// The row as the route's envelope carries it.
        var json: JSONValue {
            .object([
                "id": .string(id),
                "title": .string(title),
                "model": .string(model),
                "createdAt": .string(createdAt),
                "updatedAt": .string(updatedAt),
            ])
        }
    }

    /// `ChatTurnResult`.
    struct Turn: Sendable {
        var conversation: Conversation
        var userMessage: AiChatRepository.Message
        var toolMessages: [AiChatRepository.Message]
        var assistantMessage: AiChatRepository.Message
        var usage: WireObject
        var iterations: Int
    }

    /// One event of a streamed turn, in the order the turn produces it. The in-process chat
    /// stream reads these values; `wireName`/`wirePayload` are only the route's SSE codec.
    enum Event: Sendable {
        /// The persisted user row of a new (not retried) turn.
        case userMessage(AiChatRepository.Message)
        /// One non-empty delta of the assistant's answer.
        case token(String)
        /// A tool the model (or the pre-call) is about to run, with its object arguments.
        case toolCall(name: String, args: WireValue)
        /// The persisted tool row with the tool's result.
        case toolResult(AiChatRepository.Message)

        /// The SSE event name the route writes.
        var wireName: String {
            switch self {
            case .userMessage: return "user_message"
            case .token: return "token"
            case .toolCall: return "tool_call"
            case .toolResult: return "tool_result"
            }
        }

        /// The SSE data payload the route writes.
        var wirePayload: WireValue {
            switch self {
            case .userMessage(let message), .toolResult(let message):
                return .object(WireObject([("message", .object(message.wire()))]))
            case .token(let delta):
                return .string(delta)
            case .toolCall(let name, let args):
                return .object(WireObject([("name", .string(name)), ("args", args)]))
            }
        }
    }

    /// The conversation turn tails of `conversationTurnTails`: a retry that arrives while
    /// the original request is still completing re-reads history after the original append.
    /// The in-process backend has no request aborts, so the queue only orders the bodies.
    final class TurnQueue: Sendable {
        private let tails = Mutex<[String: Task<Void, any Error>]>([:])

        func run<T: Sendable>(
            _ conversationId: String, _ body: @escaping @Sendable () async throws -> T  // lint:allow raw-id a conversation UUID, not an entity identifier
        ) async throws -> T {
            let task: Task<T, any Error> = tails.withLock { tails in
                let previous = tails[conversationId]
                let task = Task<T, any Error> {
                    _ = try? await previous?.value  // lint:allow discarded-error the previous turn reports its own failure
                    return try await body()
                }
                tails[conversationId] = Task { _ = try await task.value }
                return task
            }
            // Stopping the chat cancels the turn's own task too, so the model request stops
            // and no answer is saved after the stop (Astra report 10 #7).
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        }
    }

    let database: BackendDatabase
    let stack: AiChatStack
    let research: ResearchStack?
    let market: MarketLookupService?
    let queue = TurnQueue()

    init(
        database: BackendDatabase, stack: AiChatStack, research: ResearchStack? = nil, market: MarketLookupService? = nil
    ) {
        self.database = database
        self.stack = stack
        self.research = research
        self.market = market
    }

    // MARK: - The thin wrappers of the route

    /// `listConversations`.
    func listConversations(_ page: PageParams) async throws -> (items: [SQLRow], total: Int) {
        try await database.run { session in
            try AiChatRepository.listConversations(session, page: page)
        }
    }

    /// `renameConversation`.
    func renameConversation(id: String, title: String) async throws -> SQLRow? {
        try await database.run { session in
            try AiChatRepository.renameConversation(
                session, id: id, title: AiChatArea.truncateTitle(title))
        }
    }

    /// `deleteConversation`.
    func deleteConversation(id: String) async throws -> Bool {
        let deleted = try await database.run { session in
            try AiChatRepository.deleteConversation(session, id: id)
        }
        if deleted { AppleHelperPool.shared.forget(chat: id) }
        return deleted
    }

    // MARK: - runChatTurn

    /// `runChatTurn`: one chat turn — the conversation, the persisted user row, the tool
    /// loop, and the final assistant row.
    func runTurn(
        conversationId: String?, message: String, model: String?, useTools: Bool,  // lint:allow raw-id a conversation UUID, not an entity identifier
        preCallTool: String?, retryLastTurn: Bool, streaming: Bool,
        onEvent: (@Sendable (Event) async -> Void)?
    ) async throws -> Turn {
        guard AiSettings.aiChatEnabled else {
            throw Failure("AI chat is disabled", code: "AI_CHAT_DISABLED", status: 503)
        }
        guard !TextWhitespace.trim(message).isEmpty else {
            throw Failure("message is required", code: "INVALID_INPUT", status: 400)
        }
        do {
            return try await runTurnInner(
                conversationId: conversationId, message: message, model: model, useTools: useTools,
                preCallTool: preCallTool, retryLastTurn: retryLastTurn, streaming: streaming,
                onEvent: onEvent)
        } catch let error as DatabaseError where error.code == "23503" {  // lint:allow string-literal-compare SQLSTATE, the TS repository own literal
            throw Failure(
                "Conversation \(conversationId ?? "") was deleted while a message was being appended",
                code: "CONVERSATION_DELETED", status: 410)
        }
    }

    private func runTurnInner(
        conversationId: String?, message: String, model: String?, useTools: Bool,  // lint:allow raw-id a conversation UUID, not an entity identifier
        preCallTool: String?, retryLastTurn: Bool, streaming: Bool,
        onEvent: (@Sendable (Event) async -> Void)?
    ) async throws -> Turn {
        if retryLastTurn && conversationId == nil {
            throw Failure(
                "conversationId is required to retry a turn", code: "INVALID_INPUT", status: 400)
        }
        let conversation = try await ensureConversation(
            conversationId, model: model, firstUserMessage: message)
        return try await queue.run(conversation.id) {
            try await self.runTurnLocked(
                conversation: conversation, message: message, model: model, useTools: useTools,
                preCallTool: preCallTool, retryLastTurn: retryLastTurn, streaming: streaming,
                onEvent: onEvent)
        }
    }

    /// `ensureConversation`.
    private func ensureConversation(
        _ conversationId: String?, model: String?, firstUserMessage: String  // lint:allow raw-id a conversation UUID, not an entity identifier
    ) async throws -> Conversation {
        if let conversationId {
            let existing = try await database.run { session -> Conversation? in
                guard let row = try AiChatRepository.getConversation(session, id: conversationId) else {
                    return nil
                }
                return try Conversation(row)
            }
            guard var conversation = existing else {
                throw Failure(
                    "Conversation \(conversationId) not found", code: "CONVERSATION_NOT_FOUND",
                    status: 404)
            }
            if let model, conversation.model != model {
                _ = try await database.run { session in
                    try AiChatRepository.updateConversationModel(session, id: conversationId, model: model)
                }
                conversation.model = model
            }
            if conversation.title == Self.defaultConversationTitle, !firstUserMessage.isEmpty {
                let newTitle = AiChatArea.truncateTitle(firstUserMessage)
                if newTitle != Self.defaultConversationTitle {
                    if let renamed = try await database.run({ session in
                        try AiChatRepository.renameConversation(session, id: conversationId, title: newTitle)
                    }) {
                        conversation.title = try renamed.text("title")
                    }
                }
            }
            return conversation
        }

        return try await database.run { session in
            try Conversation(
                AiChatRepository.createConversation(
                    session,
                    title: AiChatArea.truncateTitle(firstUserMessage),
                    model: model ?? AiSettings.defaultModel))
        }
    }

    /// `runChatTurnLocked`.
    private func runTurnLocked(
        conversation: Conversation, message: String, model: String?, useTools: Bool,
        preCallTool: String?, retryLastTurn: Bool, streaming: Bool,
        onEvent: (@Sendable (Event) async -> Void)?
    ) async throws -> Turn {
        let activeModel = model ?? (conversation.model.isEmpty ? AiSettings.defaultModel : conversation.model)

        let (today, history) = try await database.run { session in
            // A retry drops the rows after the question below, so it cannot tell its window yet.
            (
                session.today(),
                try retryLastTurn
                    ? AiChatRepository.getMessages(session, conversationId: conversation.id)
                    : AiChatRepository.getTurnHistory(
                        session, conversationId: conversation.id, window: AiSettings.maxHistoryMessages)
            )
        }
        var historyBeforeTurn = history
        var effectiveMessage = message
        let userMessage: AiChatRepository.Message

        if retryLastTurn {
            guard
                let lastUserIndex = history.lastIndex(where: { $0.role == "user" })  // lint:allow string-literal-compare the repository role literal
            else {
                throw Failure(
                    "No user turn is available to retry", code: "TURN_NOT_RETRYABLE", status: 409)
            }
            let lastUser = history[lastUserIndex]
            if history[(lastUserIndex + 1)...].contains(where: { $0.role == "assistant" }) {  // lint:allow string-literal-compare the repository role literal
                throw Failure(
                    "The latest turn is already complete", code: "TURN_ALREADY_COMPLETE", status: 409)
            }
            // The tables of the stopped attempt go: this one makes its own (A13-19).
            try await database.run { session in
                try AiChatRepository.deleteToolMessages(
                    session, conversationId: conversation.id, ids: history[(lastUserIndex + 1)...].map(\.id))
            }
            userMessage = lastUser
            effectiveMessage = userMessage.content ?? ""
            historyBeforeTurn = Array(history[..<lastUserIndex])
        } else {
            userMessage = try await appendMessage(
                conversationId: conversation.id, role: "user", content: message)
            await onEvent?(.userMessage(userMessage))
        }

        let allToolSchemas = useTools ? AiChatTools.schemas : []
        var toolSchemas = AiChatPlan.toolsForTurn(
            activeModel,
            schemas: allToolSchemas,
            question: effectiveMessage,
            previousQuestion: historyBeforeTurn.last(where: { $0.role == "user" })?.content,  // lint:allow string-literal-compare the repository role literal
            usedTools: historyBeforeTurn.compactMap { row in
                row.role == "tool" && row.toolName != nil ? row.toolName : nil  // lint:allow string-literal-compare the repository role literal
            },
            required: preCallTool.map { [$0] } ?? [])
        let toolNames = useTools ? AiChatTools.names : []
        let budget = await AiChatPlan.historyBudgetChars(activeModel, tools: toolSchemas, tuner: stack.tuner)
        var baseMessages = AiChatPrompts.buildChatMessages(
            toolNames: toolNames,
            today: today,
            history: historyBeforeTurn,
            userInput: effectiveMessage,
            maxHistoryMessages: AiSettings.maxHistoryMessages,
            contextBudgetChars: budget,
            maxToolResultChars: AiSettings.maxToolResultChars,
            historyStep: AiChatPlan.historyStepFor(activeModel))

        var toolMessages: [AiChatRepository.Message] = []
        var iterations = 0
        var lastUsage = WireObject()
        lastUsage["evalCount"] = .null
        lastUsage["promptEvalCount"] = .null
        lastUsage["totalDurationMs"] = .null

        let toolCache = AiChatTools.ToolCache()
        var question = baseMessages.count - 1

        // ADR-110 §4: the server-side pre-call, its result injected before the model turn.
        if let preCallTool {
            if let event = await preCall(
                preCallTool, conversation: conversation, cache: toolCache, onEvent: onEvent) {
                toolMessages.append(event.message)
                baseMessages.append(contentsOf: event.messages)
            }
        }

        while iterations < Self.maxToolIterations {
            iterations += 1
            var plan = try await AiChatPlan.planModelCall(
                activeModel, messages: baseMessages.map(\.json), tools: toolSchemas,
                tuner: stack.tuner)
            if plan.context.overflow, !AiChatPlan.isAppleModel(activeModel) {
                AiChatPlan.shorten(
                    &baseMessages, question: &question, tools: toolSchemas, window: plan.context.numCtx)
                plan = try await AiChatPlan.planModelCall(
                    activeModel, messages: baseMessages.map(\.json), tools: toolSchemas,
                    tuner: stack.tuner)
            }
            let response: OllamaClient.ChatResult
            do {
                if streaming {
                    response = try await stack.client.chatStream(
                        model: activeModel,
                        messages: baseMessages.map(\.json),
                        tools: toolSchemas.isEmpty ? nil : toolSchemas,
                        options: plan.options,
                        keepAlive: plan.keepAlive,
                        chat: conversation.id
                    ) { delta in
                        guard !delta.isEmpty else { return }
                        await onEvent?(.token(delta))
                    }
                } else {
                    response = try await stack.client.chat(
                        model: activeModel,
                        messages: baseMessages.map(\.json),
                        tools: toolSchemas.isEmpty ? nil : toolSchemas,
                        options: plan.options,
                        keepAlive: plan.keepAlive,
                        chat: conversation.id)
                }
            } catch let error as OllamaError {
                throw Failure(
                    "AI provider call failed: \(error.message)",
                    code: error.code ?? "OLLAMA_ERROR",
                    status: error.code == "ABORTED" ? 499 : 502)  // lint:allow string-literal-compare the Ollama client error code literal
            }

            var usage = WireObject()
            usage["evalCount"] = response.evalCount.map { WireValue.number($0) } ?? .null
            usage["promptEvalCount"] = response.promptEvalCount.map { WireValue.number($0) } ?? .null
            usage["totalDurationMs"] = response.totalDurationMs.map { WireValue.number($0) } ?? .null
            lastUsage = usage

            if response.toolCalls.isEmpty {
                // A model can use all its room to think and say nothing. That is no answer, and as a
                // failed turn it can be tried again (A13-25).
                guard !TextWhitespace.trim(response.content).isEmpty else {
                    throw Failure("The AI model gave an empty answer", code: "EMPTY_ANSWER", status: 502)
                }
                var answer = response.content
                if response.doneReason == "length" {  // lint:allow string-literal-compare Ollama's own reason for an answer that hit the limit
                    let dutch = try await database.run { session in try AiToolSupport.usesDutch(session) }
                    answer += "\n\n" + Self.cutOffNote(dutch: dutch)
                }
                let assistant = try await appendMessage(
                    conversationId: conversation.id, role: "assistant",
                    content: answer)
                return Turn(
                    conversation: conversation,
                    userMessage: userMessage,
                    toolMessages: toolMessages,
                    assistantMessage: assistant,
                    usage: lastUsage,
                    iterations: iterations)
            }

            baseMessages.append(
                AiChatPrompts.Message(
                    role: "assistant",
                    content: response.content,
                    toolCalls: response.toolCalls.map(Self.promptToolCall),
                    name: nil))

            toolSchemas = AiChatPlan.withCalledTools(
                toolSchemas, all: allToolSchemas,
                calledNames: response.toolCalls.compactMap { call in
                    Self.normalizeToolCall(call).name
                })

            for rawCall in response.toolCalls {
                let (name, rawArgs) = Self.normalizeToolCall(rawCall)
                guard let name else { continue }
                let argsRecord: WireValue
                if case .object = rawArgs ?? .null {
                    argsRecord = rawArgs ?? .object(WireObject())
                } else {
                    argsRecord = .object(WireObject())
                }
                await onEvent?(.toolCall(name: name, args: argsRecord))
                let dispatched = await AiChatTools.dispatch(
                    name, rawArgs,
                    AiChatTools.Context(
                        database: database, maxRows: AiSettings.maxToolRows, cache: toolCache,
                        stack: stack, research: research, market: market))
                let toolRow = try await appendMessage(
                    conversationId: conversation.id, role: "tool", toolName: name,
                    toolArgs: dispatched.args, toolResult: dispatched.result)
                toolMessages.append(toolRow)
                await onEvent?(.toolResult(toolRow))
                baseMessages.append(
                    AiChatPrompts.Message(
                        role: "tool",
                        content: AiChatPrompts.serializeToolResultForPrompt(
                            dispatched.result, maxChars: AiSettings.maxToolResultChars),
                        toolCalls: nil,
                        name: name))
            }
        }

        let fallback = try await appendMessage(
            conversationId: conversation.id, role: "assistant", content: Self.iterationCapMessage,
            status: "error")
        return Turn(
            conversation: conversation,
            userMessage: userMessage,
            toolMessages: toolMessages,
            assistantMessage: fallback,
            usage: lastUsage,
            iterations: iterations)
    }

    /// The pre-call of ADR-110 §4: dispatch, persist, emit, inject; a failure falls through
    /// to the normal loop.
    private func preCall(
        _ tool: String, conversation: Conversation, cache: AiChatTools.ToolCache,
        onEvent: (@Sendable (Event) async -> Void)?
    ) async -> (message: AiChatRepository.Message, messages: [AiChatPrompts.Message])? {
        do {
            await onEvent?(.toolCall(name: tool, args: .object(WireObject())))
            let dispatched = await AiChatTools.dispatch(
                tool, .object(WireObject()),
                AiChatTools.Context(
                    database: database, maxRows: AiSettings.maxToolRows, cache: cache,
                    stack: stack, research: research, market: market))
            let toolRow = try await appendMessage(
                conversationId: conversation.id, role: "tool", toolName: tool,
                toolArgs: dispatched.args, toolResult: dispatched.result)
            await onEvent?(.toolResult(toolRow))
            return (
                toolRow,
                [
                    AiChatPrompts.Message(
                        role: "assistant", content: "", toolCalls: [
                            AiChatPrompts.ToolCall(id: nil, name: tool, arguments: .string("{}"))
                        ], name: nil),
                    AiChatPrompts.Message(
                        role: "tool",
                        content: AiChatPrompts.serializeToolResultForPrompt(
                            dispatched.result, maxChars: AiSettings.maxToolResultChars),
                        toolCalls: nil, name: tool),
                ]
            )
        } catch {
            return nil
        }
    }

    /// `normalizeToolCall`: the tool name and the raw, uncoerced arguments.
    static func normalizeToolCall(_ call: OllamaClient.ToolCall) -> (name: String?, rawArgs: WireValue?) {
        (call.name, call.arguments)
    }

    /// The prompt `tool_calls[]` entry of an assistant message.
    static func promptToolCall(_ call: OllamaClient.ToolCall) -> AiChatPrompts.ToolCall {
        AiChatPrompts.ToolCall(id: call.id, name: call.name, arguments: call.arguments)
    }

    /// `aiChatRepository.appendMessage`.
    private func appendMessage(
        conversationId: String, role: String, content: String? = nil, toolName: String? = nil,  // lint:allow raw-id a conversation UUID, not an entity identifier
        toolArgs: WireValue? = nil, toolResult: WireValue? = nil, status: String = "complete"
    ) async throws -> AiChatRepository.Message {
        // A stopped turn saves nothing more, even when its model call ignored the stop.
        try Task.checkCancellation()
        return try await database.run { session in
            try AiChatRepository.appendMessage(
                session, conversationId: conversationId, role: role, content: content,
                toolName: toolName, toolArgs: toolArgs, toolResult: toolResult, status: status)
        }
    }
}
