import Foundation
import VisionNativeCore

/// The conversation CRUD of `routes/ai.ts` over `repositories/aiChatRepository.ts` and the
/// wrappers of `services/aiChatService.ts`: the bounded list, the create with its loose
/// title/model schema, the read with messages, the rename and the delete. The chat routes
/// themselves (POST /api/ai/chat and its SSE stream) arrive with the chat sub-phase.
enum AiChatArea {
    /// `UUID_RE` of the router: case-insensitive, any case passes through unchanged.
    static let uuidPattern = "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"

    /// `MAX_TITLE_LENGTH`.
    static let maxTitleLength = 200

    /// `DEFAULT_CONVERSATION_TITLE`.
    static let defaultTitle = "New conversation"

    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, service: AiChatService
    ) {
        backend.serve(OpenAPIOperations.GetAiConversations.self) { request in
            let page = PageParams(
                limit: .clamped(request.query("limit"), min: 1, max: 200, fallback: 50),
                offset: .clamped(request.query("offset"), min: 0, fallback: 0))
            return try await database.run { HandlerResult(data: try conversations($0, page: page)) }
        }
        backend.serve(OpenAPIOperations.CreateAiConversation.self) { request in
            let input = try parseCreate(RequestBody.parse(request.body))
            return try await database.run { HandlerResult(status: 201, data: try create($0, input)) }
        }
        backend.serve(OpenAPIOperations.GetAiConversation.self) { request in
            let id = try conversationId(request.pathParameters["id"])
            return try await database.run { HandlerResult(data: try conversation($0, id: id)) }
        }
        backend.serve(OpenAPIOperations.UpdateAiConversation.self) { request in
            let id = try conversationId(request.pathParameters["id"])
            let title = try parseRename(RequestBody.parse(request.body))
            return try await database.run { HandlerResult(data: try rename($0, id: id, title: title)) }
        }
        backend.serve(OpenAPIOperations.DeleteAiConversation.self) { request in
            try await delete(database, id: conversationId(request.pathParameters["id"]))
            return HandlerResult(status: 204, data: .null)
        }
        backend.serve(AIChatStreamRequest.self) { request in
            try await chatStream(service, request)
        }
    }

    // MARK: - The conversations

    static func conversations(_ session: BackendSession, page: PageParams) throws -> JSONValue {
        let (rows, total) = try AiChatRepository.listConversations(session, page: page)
        let items = try rows.map { try AiChatRepository.conversationJSON($0) }
        return .object(listBody(items, total: total, page: page))
    }

    static func create(_ session: BackendSession, _ input: CreateInput) throws -> JSONValue {
        let conversation = try AiChatRepository.createConversation(
            session, title: titleOrFallback(truncateTitle(input.title)), model: input.model ?? AiSettings.defaultModel)
        return .object(["conversation": try AiChatRepository.conversationJSON(conversation), "messages": .array([])])
    }

    static func conversation(_ session: BackendSession, id: String) throws -> JSONValue {
        guard let row = try AiChatRepository.getConversation(session, id: id) else {
            throw BackendHTTPError.notFound("Conversation not found")
        }
        return .object([
            "conversation": try AiChatRepository.conversationJSON(row),
            "messages": .array(try AiChatRepository.getMessages(session, conversationId: id).map { $0.json() }),
        ])
    }

    static func rename(_ session: BackendSession, id: String, title: String) throws -> JSONValue {
        guard let row = try AiChatRepository.renameConversation(session, id: id, title: truncateTitle(title)) else {
            throw BackendHTTPError.notFound("Conversation not found")
        }
        return try AiChatRepository.conversationJSON(row)
    }

    /// Deletes a chat, and with it what the Apple model has read of it (ADR-291).
    static func delete(_ database: BackendDatabase, id: String) async throws {
        try await database.run { session in
            guard try AiChatRepository.deleteConversation(session, id: id) else {
                throw BackendHTTPError.notFound("Conversation not found")
            }
        }
        AppleHelperPool.shared.forget(chat: id)
    }

    // MARK: - POST /api/ai/chat/stream

    /// `MAX_MESSAGE_LENGTH`.
    static let maxMessageLength = 4000

    /// The parsed `chatBodySchema` transform.
    struct ChatBody: Sendable {
        var conversationId: String?  // lint:allow raw-id a conversation UUID, not an entity identifier
        var message: String
        var model: String?
        var useTools: Bool
        var insightsPreCall: Bool
        var retryLastTurn: Bool
    }

    /// The chat body of `chatBodySchema` (`omitPaths`): the UUID field, the bounded message,
    /// the optional model, and the three booleans, joined as `parseInput` joins them.
    static func parseChatBody(_ body: JSONValue?) throws -> ChatBody {
        guard let body, body != .null else {
            throw BackendHTTPError.validation("\"message\" is required")
        }
        guard case .object(let object) = body else {
            throw BackendHTTPError.validation(InputIssues.expected("object", received: body))
        }
        var issues: [String] = []

        var conversationId: String? = nil  // lint:allow raw-id a conversation UUID, not an entity identifier
        if let value = object["conversationId"], value != .null {
            if case .string(let id) = value, id.range(of: uuidPattern, options: .regularExpression) != nil {
                conversationId = id
            } else {
                issues.append("\"conversationId\" must be a UUID")
            }
        }

        var message: String?
        switch object["message"] {
        case nil, .null:
            issues.append("\"message\" is required")
        case .string(let text):
            if TextWhitespace.trim(text).isEmpty {
                issues.append("\"message\" is required")
            } else if text.utf16.count > maxMessageLength {
                issues.append("\"message\" must be <= \(maxMessageLength) chars")
            } else {
                message = text
            }
        default:
            issues.append("\"message\" is required")
        }

        var model: String? = nil
        if let value = object["model"], value != .null {
            if case .string(let text) = value, !TextWhitespace.trim(text).isEmpty {
                model = text
            } else {
                issues.append("\"model\" must be a non-empty string")
            }
        }

        // `z.boolean().optional()`: an absent key passes, an explicit null does not.
        func boolean(_ key: String, _ field: String) -> Bool? {
            guard let value = object[key] else { return nil }
            if case .bool(let flag) = value { return flag }
            issues.append("\"\(field)\" must be a boolean")
            return nil
        }

        let useTools = boolean("useTools", "useTools")
        let insightsPreCall = boolean("insightsPreCall", "insightsPreCall")
        let retryLastTurn = boolean("retryLastTurn", "retryLastTurn")

        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return ChatBody(
            conversationId: conversationId,
            message: message ?? "",
            model: model,
            useTools: useTools ?? true,
            insightsPreCall: insightsPreCall ?? false,
            retryLastTurn: retryLastTurn ?? false)
    }

    /// One SSE frame: `event: <name>\ndata: <json>\n\n`, the writer's own bytes.
    static func sseFrame(_ event: String, _ data: WireValue) -> String {
        let safeEvent = event.replacingOccurrences(of: "\r", with: "_")
            .replacingOccurrences(of: "\n", with: "_")
        return "event: \(safeEvent)\ndata: \(data.jsonText)\n\n"
    }

    /// `SSE_FLUSH_PADDING`: the comment line that pushes the response past the clients'
    /// internal 1–2 KB buffering threshold.
    static let ssePadding = ":" + String(repeating: " ", count: 2048) + "\n\n"

    /// The frames of one streamed turn, guarded for the service's `@Sendable` event callback.
    final class SseFrameBuffer: @unchecked Sendable {  // lint:allow unchecked-sendable a mutex-guarded text, every append behind the lock
        // lint:allow unchecked-sendable a mutex-guarded text, every append behind the lock
        private let mutex = NSLock()
        private var accumulated: String

        init(prefix: String) {
            accumulated = prefix
        }

        func append(_ frame: String) {
            mutex.lock()
            accumulated += frame
            mutex.unlock()
        }

        var text: String {
            mutex.lock()
            defer { mutex.unlock() }
            return accumulated
        }
    }

    /// The `complete` event's payload: the conversation, the final assistant row, the last
    /// usage and the loop count.
    static func completePayload(_ turn: AiChatService.Turn) -> WireValue {
        .object(WireObject([
            ("conversation", .object(turn.conversation.wire)),
            ("assistantMessage", .object(turn.assistantMessage.wire())),
            ("usage", .object(turn.usage)),
            ("iterations", .int(turn.iterations)),
        ]))
    }

    /// The generic failure of a streamed turn that is not a typed service failure.
    static let streamFailureDetail = "Failed to stream AI chat message"

    /// `POST /api/ai/chat/stream`: the validation through the envelope, then the SSE frames
    /// of one streamed turn, terminated by `complete` or an `error` frame.
    static func chatStream(_ service: AiChatService, _ request: InProcessRequest) async throws -> HandlerResult {
        let parsed = try parseChatBody(RequestBody.parse(request.body))

        let frames = SseFrameBuffer(prefix: ssePadding)
        do {
            let turn = try await service.runTurn(
                conversationId: parsed.conversationId,
                message: parsed.message,
                model: parsed.model,
                useTools: parsed.useTools,
                preCallTool: parsed.insightsPreCall ? "insightsDigest" : nil,
                retryLastTurn: parsed.retryLastTurn,
                streaming: true
            ) { event in
                frames.append(sseFrame(event.wireName, event.wirePayload))
            }
            frames.append(sseFrame("complete", completePayload(turn)))
        } catch let failure as AiChatService.Failure {
            frames.append(
                sseFrame(
                    "error",
                    .object(WireObject([
                        ("detail", .string(failure.message)),
                        ("code", .string(failure.code)),
                    ]))))
        } catch {
            frames.append(
                sseFrame(
                    "error",
                    .object(WireObject([
                        ("detail", .string(streamFailureDetail)),
                        ("code", .string("INTERNAL_SERVER_ERROR")),
                    ]))))
        }
        let text = frames.text
        return HandlerResult(
            status: 200,
            data: .null,
            headers: [
                "content-type": "text/event-stream",
                "cache-control": "no-cache",
                "connection": "keep-alive",
                "x-accel-buffering": "no",
            ],
            file: Data(text.utf8))
    }

    // MARK: - The inputs

    /// `requireConversationId`: `parseInput(conversationIdSchema, req.params.id)`, whose
    /// single issue message is the schema's own.
    static func conversationId(_ text: String?) throws -> String {
        guard let id = text, id.range(of: uuidPattern, options: .regularExpression) != nil else {
            throw BackendHTTPError.validation("Invalid conversation id")
        }
        return id
    }

    struct CreateInput: Sendable {
        var title: String?
        var model: String?
    }

    /// `nonBlankString`: the custom error message covers the type and the blank checks.
    private static func nonBlank(_ value: JSONValue?, message: String) -> (String?, String?) {
        switch value {
        case nil, .null:
            return (nil, message)
        case .string(let text):
            return TextWhitespace.trim(text).isEmpty ? (nil, message) : (text, nil)
        default:
            return (nil, message)
        }
    }

    /// `createConversationSchema` (`omitPaths`): `title` is a string up to 200 chars (an empty
    /// title is allowed — only type and length are checked) and `model` a non-blank string;
    /// an explicit null model fails, unlike the chat body's `.nullish()`.
    static func parseCreate(_ body: JSONValue?) throws -> CreateInput {
        guard let body else { return CreateInput(title: nil, model: nil) }
        guard case .object(let object) = body else {
            throw BackendHTTPError.validation(InputIssues.expected("object", received: body))
        }
        var issues: [String] = []
        var title: String?
        if let value = object["title"] {
            switch value {
            case .string(let text):
                if text.utf16.count > maxTitleLength {
                    issues.append("\"title\" must be a string up to \(maxTitleLength) chars")
                } else {
                    title = text
                }
            default:
                issues.append("\"title\" must be a string up to \(maxTitleLength) chars")
            }
        }
        var model: String?
        if let value = object["model"] {
            let (parsed, issue) = nonBlank(value, message: "\"model\" must be a non-empty string")
            if let issue {
                issues.append(issue)
            } else {
                model = parsed
            }
        }
        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return CreateInput(title: title, model: model)
    }

    /// `renameConversationSchema` (`omitPaths`): a required non-blank title up to 200 chars.
    static func parseRename(_ body: JSONValue?) throws -> String {
        guard let body else { throw BackendHTTPError.validation("\"title\" is required") }
        guard case .object(let object) = body else {
            throw BackendHTTPError.validation(InputIssues.expected("object", received: body))
        }
        let (title, issue) = nonBlank(object["title"], message: "\"title\" is required")
        if let issue { throw BackendHTTPError.validation(issue) }
        guard let title else { throw BackendHTTPError.validation("\"title\" is required") }
        if title.utf16.count > maxTitleLength {
            throw BackendHTTPError.validation("\"title\" must be <= \(maxTitleLength) chars")
        }
        return title
    }

    /// `truncateTitle`: trim, collapse whitespace runs, cap at 60 characters with an ellipsis.
    static func truncateTitle(_ text: String?, maxLen: Int = 60) -> String {
        var collapsed = ""
        var inWhitespace = false
        for scalar in TextWhitespace.trim(text ?? "").unicodeScalars {
            if TextWhitespace.contains(scalar) {
                if !inWhitespace { collapsed.append(" ") }
                inWhitespace = true
                continue
            }
            inWhitespace = false
            collapsed.unicodeScalars.append(scalar)
        }
        if collapsed.isEmpty { return defaultTitle }
        if collapsed.count <= maxLen { return collapsed }
        return String(collapsed.prefix(maxLen - 1)) + "…"
    }

    /// The route's `truncateTitle(title) || DEFAULT_CONVERSATION_TITLE`: the fallback when
    /// the trimmed title is empty.
    static func titleOrFallback(_ title: String) -> String {
        title.isEmpty ? defaultTitle : title
    }
}
