import Foundation
import VisionNativeCore

/// The conversation CRUD of `routes/ai.ts` over `repositories/aiChatRepository.ts` and the
/// wrappers of `services/aiChatService.ts`: the bounded list, the create with its loose
/// title/model schema, the read with messages, the rename and the delete. The chat routes
/// themselves (POST /api/ai/chat and its SSE stream) arrive with the chat sub-phase.
enum AiChatArea {
    /// `UUID_RE` of the router: case-insensitive, any case passes through unchanged.
    static let uuidPattern = "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"

    /// `MAX_TITLE_LENGTH`.
    static let maxTitleLength = 200

    /// `DEFAULT_CONVERSATION_TITLE`.
    static let defaultTitle = "New conversation"

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetAiConversations.self) { request in
            let page = PageParams(
                limit: .clamped(request.query("limit"), min: 1, max: 200, fallback: 50),
                offset: .clamped(request.query("offset"), min: 0, fallback: 0))
            return try await database.run { session in
                let (rows, total) = try AiChatRepository.listConversations(session, page: page)
                let items = try rows.map { try AiChatRepository.conversationJSON($0) }
                return HandlerResult(data: .object(listBody(items, total: total, page: page)))
            }
        }
        backend.serve(OpenAPIOperations.CreateAiConversation.self) { request in
            let input = try parseCreate(RequestBody.parse(request.body))
            return try await database.run { session in
                let conversation = try AiChatRepository.createConversation(
                    session,
                    title: titleOrFallback(truncateTitle(input.title)),
                    model: input.model ?? AiSettings.defaultModel)
                return HandlerResult(
                    status: 201,
                    data: .object([
                        "conversation": try AiChatRepository.conversationJSON(conversation),
                        "messages": .array([]),
                    ]))
            }
        }
        backend.serve(OpenAPIOperations.GetAiConversation.self) { request in
            let id = try pathId(request)
            return try await database.run { session in
                guard let row = try AiChatRepository.getConversation(session, id: id) else {
                    throw BackendHTTPError.notFound("Conversation not found")
                }
                let messages = try AiChatRepository.getMessages(session, conversationId: id)
                    .map { try $0.json() }
                return HandlerResult(
                    data: .object([
                        "conversation": try AiChatRepository.conversationJSON(row),
                        "messages": .array(messages),
                    ]))
            }
        }
        backend.serve(OpenAPIOperations.UpdateAiConversation.self) { request in
            let id = try pathId(request)
            let title = try parseRename(RequestBody.parse(request.body))
            return try await database.run { session in
                guard
                    let row = try AiChatRepository.renameConversation(session, id: id, title: truncateTitle(title))
                else {
                    throw BackendHTTPError.notFound("Conversation not found")
                }
                return HandlerResult(data: .object(try AiChatRepository.conversationJSON(row)))
            }
        }
        backend.serve(OpenAPIOperations.DeleteAiConversation.self) { request in
            let id = try pathId(request)
            return try await database.run { session in
                guard try AiChatRepository.deleteConversation(session, id: id) else {
                    throw BackendHTTPError.notFound("Conversation not found")
                }
                return HandlerResult(status: 204, data: .null)
            }
        }
    }

    // MARK: - The inputs

    /// `requireConversationId`: `parseInput(conversationIdSchema, req.params.id)`, whose
    /// single issue message is the schema's own.
    static func pathId(_ request: InProcessRequest) throws -> String {
        guard let id = request.pathParameters["id"], id.range(of: uuidPattern, options: .regularExpression) != nil
        else {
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
            return JavaScriptWhitespace.trim(text).isEmpty ? (nil, message) : (text, nil)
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
                if text.count > maxTitleLength {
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
        if title.count > maxTitleLength {
            throw BackendHTTPError.validation("\"title\" must be <= \(maxTitleLength) chars")
        }
        return title
    }

    /// `truncateTitle`: trim, collapse whitespace runs, cap at 60 characters with an ellipsis.
    static func truncateTitle(_ text: String?, maxLen: Int = 60) -> String {
        var collapsed = ""
        var inWhitespace = false
        for scalar in JavaScriptWhitespace.trim(text ?? "").unicodeScalars {
            if JavaScriptWhitespace.contains(scalar) {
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
