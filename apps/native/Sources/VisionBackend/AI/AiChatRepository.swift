import Foundation
import VisionNativeCore

/// The AI chat persistence layer of `repositories/aiChatRepository.ts` and the outgoing
/// presentation of `services/aiChatService.ts`: the `ai_conversations` and `ai_messages`
/// tables, their wire rows, and the tool-result presentation the UI cards read.
enum AiChatRepository {
    /// The conversation row as `res.json` writes it (`CONVERSATION_COLUMNS` aliased).
    static func conversationJSON(_ row: SQLRow) throws -> JSONValue {
        .object([
            "id": .string(try row.text("id")),
            "title": .string(try row.text("title")),
            "model": .string(try row.text("model")),
            "createdAt": .string(try row.instant("created_at").text),
            "updatedAt": .string(try row.instant("updated_at").text),
        ])
    }

    /// `MESSAGE_COLUMNS`: the columns the repository selects, in order.
    static let messageColumns =
        "id, conversation_id, role, content, tool_name, tool_args, tool_result, status, created_at"

    /// A stored jsonb column as `JSON.parse` reads it; SQL NULL stays null.
    static func jsonb(_ row: SQLRow, _ column: String) throws -> JSONValue {
        guard let text = try row.optionalText(column) else { return .null }
        guard let value = WireValue.parse(text) else {
            throw SQLRowDecodingError(column: column, problem: "not JSON")
        }
        return value.envelopeValue
    }

    /// The message row as `res.json` writes it, with the tool presentation added on the
    /// outgoing paths (`__presentAiToolMessage`).
    static func messageJSON(_ row: SQLRow, present: Bool) throws -> JSONValue {
        let content: String? = try row.optionalText("content")
        let toolName: String? = try row.optionalText("tool_name")
        var fields: [String: JSONValue] = [:]
        fields["id"] = .string(try row.text("id"))
        fields["conversationId"] = .string(try row.text("conversation_id"))
        fields["role"] = .string(try row.text("role"))
        fields["content"] = content.map { JSONValue.string($0) } ?? .null
        fields["toolName"] = toolName.map { JSONValue.string($0) } ?? .null
        fields["toolArgs"] = try jsonb(row, "tool_args")
        fields["toolResult"] = try jsonb(row, "tool_result")
        fields["status"] = .string(try row.text("status"))
        fields["createdAt"] = .string(try row.instant("created_at").text)
        if present, let presentation = try toolPresentation(row) {
            fields["toolPresentation"] = presentation
        }
        return .object(fields)
    }

    /// One persisted message row as the service and the routes read it.
    struct Message: Sendable {
        var id: String
        var conversationId: String  // lint:allow raw-id the router contract's own conversation id spelling
        var role: String
        var content: String?
        var toolName: String?
        var toolArgs: WireValue?
        var toolResult: WireValue?
        var status: String
        var createdAt: String

        init(_ row: SQLRow) throws {
            id = try row.text("id")
            conversationId = try row.text("conversation_id")
            role = try row.text("role")
            content = try row.optionalText("content")
            toolName = try row.optionalText("tool_name")
            toolArgs = try row.optionalText("tool_args").flatMap { WireValue.parse($0) }
            toolResult = try row.optionalText("tool_result").flatMap { WireValue.parse($0) }
            status = try row.text("status")
            createdAt = try row.instant("created_at").text
        }

        /// The row as `res.json` writes it, with the presentation added when there is one.
        func json(present: Bool = true) -> JSONValue {
            var fields: [String: JSONValue] = [:]
            fields["id"] = .string(id)
            fields["conversationId"] = .string(conversationId)
            fields["role"] = .string(role)
            fields["content"] = content.map { JSONValue.string($0) } ?? .null
            fields["toolName"] = toolName.map { JSONValue.string($0) } ?? .null
            fields["toolArgs"] = toolArgs?.envelopeValue ?? .null
            fields["toolResult"] = toolResult?.envelopeValue ?? .null
            fields["status"] = .string(status)
            fields["createdAt"] = .string(createdAt)
            if present, let result = toolResult, let presentation = AiToolPresentation.of(result) {
                fields["toolPresentation"] = presentation
            }
            return .object(fields)
        }

        /// The row as the SSE frames write it (`JSON.stringify` of the row object): the
        /// columns in the repository's order, the stored jsonb values in the text's own
        /// key order, with the presentation appended when there is one.
        func wire(present: Bool = true) -> WireObject {
            var object = WireObject()
            object["id"] = .string(id)
            object["conversationId"] = .string(conversationId)
            object["role"] = .string(role)
            object["content"] = content.map(WireValue.string) ?? .null
            object["toolName"] = toolName.map(WireValue.string) ?? .null
            object["toolArgs"] = toolArgs ?? .null
            object["toolResult"] = toolResult ?? .null
            object["status"] = .string(status)
            object["createdAt"] = .string(createdAt)
            if present, let result = toolResult, let presentation = AiToolPresentation.js(of: result) {
                object["toolPresentation"] = presentation
            }
            return object
        }
    }

    /// `__presentAiToolMessage`: the presentation of a stored tool result, or nil when the
    /// row carries none (a non-tool row or a result without renderable rows).
    static func toolPresentation(_ row: SQLRow) throws -> JSONValue? {
        guard let text = try row.optionalText("tool_result"), let result = WireValue.parse(text) else {
            return nil
        }
        return AiToolPresentation.of(result)
    }

    // MARK: - The conversations

    static let conversationColumns = "id, title, model, created_at, updated_at"

    /// `listConversations`, newest first, with the window's full count.
    static func listConversations(_ session: BackendSession, page: PageParams) throws -> (
        items: [SQLRow], total: Int
    ) {
        let rows = try session.rows(
            """
            SELECT \(conversationColumns), CAST(COUNT(*) OVER () AS TEXT) AS total_count
            FROM ai_conversations
            ORDER BY updated_at DESC
            LIMIT ? OFFSET ?
            """,
            [page.limit.sqlValue, page.offset.sqlValue])
        // A page past the last row has no row to carry the total.
        guard let first = rows.first else {
            let count = try session.row("SELECT COUNT(*) AS total_count FROM ai_conversations")
            return (rows, Int(try count?.int64("total_count") ?? 0))
        }
        let total = Int(try first.text("total_count")) ?? 0
        return (rows, total)
    }

    static func getConversation(_ session: BackendSession, id: String) throws -> SQLRow? {
        try session.row(
            "SELECT \(conversationColumns) FROM ai_conversations WHERE id = ?", [.text(id)])
    }

    static func createConversation(_ session: BackendSession, title: String, model: String) throws -> SQLRow {
        guard
            let row = try session.row(
                """
                INSERT INTO ai_conversations (title, model)
                VALUES (?, ?)
                RETURNING \(conversationColumns)
                """,
                [.text(title), .text(model)])
        else {
            throw SQLRowDecodingError(column: "ai_conversations", problem: "the insert returned no row")
        }
        return row
    }

    static func renameConversation(_ session: BackendSession, id: String, title: String) throws -> SQLRow? {
        try session.row(
            """
            UPDATE ai_conversations SET title = ?, updated_at = now()
            WHERE id = ?
            RETURNING \(conversationColumns)
            """,
            [.text(title), .text(id)])
    }

    static func updateConversationModel(_ session: BackendSession, id: String, model: String) throws -> SQLRow? {
        try session.row(
            """
            UPDATE ai_conversations SET model = ?, updated_at = now()
            WHERE id = ?
            RETURNING \(conversationColumns)
            """,
            [.text(model), .text(id)])
    }

    static func deleteConversation(_ session: BackendSession, id: String) throws -> Bool {
        try session.row(
            "DELETE FROM ai_conversations WHERE id = ? RETURNING id", [.text(id)]) != nil
    }

    // MARK: - The messages

    /// `getMessages`, oldest first.
    static func getMessages(
        _ session: BackendSession,
        conversationId: String  // lint:allow raw-id the router contract's own conversation id spelling
    ) throws -> [Message] {
        try session.rows(
            "SELECT \(messageColumns) FROM ai_messages WHERE conversation_id = ? ORDER BY created_at, id",
            [.text(conversationId)]).map(Message.init)
    }

    /// `getMessages` for a chat turn: every row, but only the last `window` with their stored
    /// tool payloads and replies. An older row keeps its role, tool name and question, which is
    /// all a turn reads of it, so a long conversation does not parse every old tool result.
    static func getTurnHistory(
        _ session: BackendSession,
        conversationId: String,  // lint:allow raw-id the router contract's own conversation id spelling
        window: Int
    ) throws -> [Message] {
        try session.rows(
            """
            WITH recent AS (
              SELECT id FROM ai_messages WHERE conversation_id = ?1 ORDER BY created_at DESC, id DESC LIMIT ?2)
            SELECT id, conversation_id, role, tool_name, status, created_at,
                   CASE WHEN role = 'user' OR id IN (SELECT id FROM recent) THEN content END AS content,
                   CASE WHEN id IN (SELECT id FROM recent) THEN tool_args END AS tool_args,
                   CASE WHEN id IN (SELECT id FROM recent) THEN tool_result END AS tool_result
              FROM ai_messages WHERE conversation_id = ?1 ORDER BY created_at, id
            """,
            [.text(conversationId), .integer(Int64(max(0, window)))]).map(Message.init)
    }

    /// `jsonb()` of the repository: a value stored as canonical jsonb text, null for nil.
    static func jsonbText(_ value: WireValue?) -> SQLValue {
        guard let value else { return .null }
        return .text(value.jsonText)
    }

    /// `appendMessage`; the repository's conversation-deleted mapping stays with the routes
    /// (the Swift driver reports the foreign-key violation the same way).
    @discardableResult
    static func appendMessage(
        _ session: BackendSession,
        conversationId: String,  // lint:allow raw-id the router contract's own conversation id spelling
        role: String, content: String? = nil,
        toolName: String? = nil, toolArgs: WireValue? = nil, toolResult: WireValue? = nil,
        status: String = "complete"
    ) throws -> Message {
        guard
            let row = try session.row(
                """
                INSERT INTO ai_messages (conversation_id, role, content, tool_name, tool_args, tool_result, status)
                VALUES (?, ?, ?, ?, vision_jsonb(?), vision_jsonb(?), ?)
                RETURNING \(messageColumns)
                """,
                [
                    .text(conversationId), .text(role),
                    content.map(SQLValue.text) ?? .null,
                    toolName.map(SQLValue.text) ?? .null,
                    jsonbText(toolArgs), jsonbText(toolResult), .text(status),
                ])
        else {
            throw SQLRowDecodingError(column: "ai_messages", problem: "the insert returned no row")
        }
        return try Message(row)
    }
}

/// `toolResultPresentation` of `@vision/shared-utils/ai-chat`: the card inference over the
/// wire-normalized tool envelope. Never modifies the result.
enum AiToolPresentation {
    /// `stringifyUnknown`: nullish is "", everything else keeps `String()` semantics.
    static func stringify(_ value: WireValue?) -> String {
        switch value {
        case nil, .null?: return ""
        case .string(let text)?: return text
        case let value?: return value.wireString
        }
    }

    /// The presentation value, or nil when the result carries none.
    static func of(_ result: WireValue) -> JSONValue? {
        js(of: result)?.envelopeValue
    }

    /// The presentation as the SSE frames write it: the TypeScript object's own key order.
    static func js(of result: WireValue) -> WireValue? {
        guard let envelope = result.objectValue else { return nil }
        let rows = rowValues(envelope["ok"] == .bool(true) ? (envelope["data"] ?? .null) : .null)
        let meta = envelope["meta"]?.objectValue ?? WireObject()
        let columns = meta["columns"]?.arrayValue?.compactMap { $0.stringValue } ?? []
        let preferred = columns.isEmpty ? nil : columns
        let columnNames: [String]
        if let preferred, !preferred.isEmpty {
            columnNames = preferred
        } else if let first = rows.first {
            columnNames = first.keys
        } else {
            columnNames = []
        }
        let xKey = meta["xKey"]?.stringValue ?? rows.first?.keys.first ?? ""
        let yKeys: [String]
        if let preferred = meta["yKeys"]?.arrayValue?.compactMap({ $0.stringValue }), !preferred.isEmpty {
            yKeys = preferred
        } else if let first = rows.first {
            yKeys = first.keys.filter { $0 != xKey && isNumber(first[$0]) }
        } else {
            yKeys = []
        }
        let renderAs =
            meta["renderAs"]?.stringValue ?? (rows.isEmpty ? "json" : "table")
        let key = yKeys.first
        let pieData: [(name: String, value: Double)] = key.map { key in
            rows.map { row in
                let value = isNumber(row[key]) ? (row[key]?.wireNumber ?? 0) : 0
                return (name: stringify(row[xKey]), value: value)
            }
        } ?? []
        let sum = pieData.reduce(0) { $0 + $1.value }
        var previousEnd = 0.0
        var pieRows: [WireValue] = []
        if sum > 0 {
            for row in pieData {
                let percent = row.value / sum
                let startAngle = previousEnd
                let endAngle = startAngle + percent * 360
                previousEnd = endAngle
                var pieRow = WireObject()
                pieRow["name"] = .string(row.name)
                pieRow["value"] = .number(row.value)
                pieRow["percent"] = .number(percent)
                pieRow["labelPercent"] = .number(percent * 100)
                pieRow["startAngle"] = .number(startAngle)
                pieRow["endAngle"] = .number(endAngle)
                pieRows.append(.object(pieRow))
            }
        }
        var object = WireObject()
        object["renderAs"] = .string(renderAs)
        object["rows"] = .array(rows.map { WireValue.object($0) })
        object["columns"] = .array(columnNames.map(WireValue.string))
        object["xKey"] = .string(xKey)
        object["yKeys"] = .array(yKeys.map(WireValue.string))
        object["rowCount"] = .int(rows.count)
        object["pieRenderable"] = .bool(!pieRows.isEmpty)
        object["pieRows"] = .array(pieRows)
        return .object(object)
    }

    /// `toolResultRows`: arrays keep their object rows; an object is one row.
    static func rowValues(_ data: WireValue) -> [WireObject] {
        switch data {
        case .array(let items):
            return items.compactMap { $0.objectValue }
        case .object(let object):
            return [object]
        default:
            return []
        }
    }

    /// `typeof first[key] === "number"`.
    static func isNumber(_ value: WireValue?) -> Bool {
        if case .number? = value { return true }
        return false
    }
}
