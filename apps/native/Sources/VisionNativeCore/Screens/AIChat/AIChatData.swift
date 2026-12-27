public import Foundation

public enum AIChatMode: String, Sendable { case chat, investigation }
public enum AIChatStreamStatus: String, Sendable {
    case idle, streaming, stopped, interrupted
    case timedOut = "timed_out"
}

public struct AIChatMessage: Codable, Equatable, Sendable, Identifiable {
    public let raw: TaxValue
    public let id: AiMessageID
    public let role: OpenAPI.AiMessage.Role
    public let content: String?
    public let toolName: String?
    public let toolArgs: TaxValue?
    public let toolResult: TaxValue?
    public let toolPresentation: TaxValue?
    public let status: OpenAPI.AiMessage.Status?
    public let createdAt: String?
    /// The answer; one that Vision wrote in place of the model, because the turn failed, in the
    /// language of `strings`.
    public func shownContent(_ strings: any Localizing) -> String {
        let content = content ?? ""
        return role == .assistant && status == .error ? strings.authored(content) : content
    }
    public var isOptimistic: Bool { id.rawValue.hasPrefix("__optimistic_user__") }
    public init(raw: TaxValue, sparse: Bool = false) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        id = sparse ? AiMessageID(raw["id"]?.stringValue ?? "") : AiMessageID(try ResearchDecode.string(raw["id"]))
        role = OpenAPI.AiMessage.Role(rawValue: try ResearchDecode.string(raw["role"]))
        content = try ResearchDecode.optionalString(raw["content"])
        toolName = try ResearchDecode.optionalString(raw["toolName"])
        toolArgs = raw["toolArgs"]
        toolResult = raw["toolResult"]
        toolPresentation = raw["toolPresentation"]
        status = try ResearchDecode.optionalString(raw["status"]).map { OpenAPI.AiMessage.Status(rawValue: $0) }
        createdAt = try ResearchDecode.optionalString(raw["createdAt"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}
public struct AIChatConversation: Codable, Equatable, Sendable, Identifiable {
    public let raw: TaxValue
    public let id: AiConversationID
    public let title: String
    public let model: String
    public let createdAt: String?
    public let updatedAt: String?
    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        id = AiConversationID(try ResearchDecode.string(raw["id"]))
        title = try ResearchDecode.string(raw["title"])
        model = try ResearchDecode.string(raw["model"])
        createdAt = try ResearchDecode.optionalString(raw["createdAt"])
        updatedAt = try ResearchDecode.optionalString(raw["updatedAt"])
    }
    /// The title the backend gives a conversation until its first question.
    private static let defaultTitle = "New conversation"
    public func shownTitle(_ strings: any Localizing) -> String {
        if title.isEmpty { return strings.t(.aiChatUntitled) }
        return title == Self.defaultTitle ? strings.t(.aiChatNewConversation) : title
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}
public struct AIChatConversationDetail: Codable, Equatable, Sendable {
    public let conversation: AIChatConversation
    public var messages: [AIChatMessage]
    public init(conversation: AIChatConversation, messages: [AIChatMessage]) {
        self.conversation = conversation
        self.messages = messages
    }
}
public struct AIChatConversationPage: Codable, Equatable, Sendable {
    public let items: [AIChatConversation]
    public let total: Int
    public let limit: Int
    public let offset: Int
    public init(items: [AIChatConversation], total: Int, limit: Int, offset: Int) {
        self.items = items
        self.total = total
        self.limit = limit
        self.offset = offset
    }
}
public struct AIChatOllamaStatus: Codable, Equatable, Sendable {
    public let ok: Bool
    public let enabled: Bool
    public let baseUrl: String
    public let displayUrl: String?
    public let defaultModel: String
    public let modelCount: Int?
    public let error: String?
    public let code: String?
    public let hint: String?

    public init(
        ok: Bool, enabled: Bool, baseUrl: String, displayUrl: String? = nil, defaultModel: String,
        modelCount: Int? = nil, error: String? = nil, code: String? = nil, hint: String? = nil
    ) {
        self.ok = ok
        self.enabled = enabled
        self.baseUrl = baseUrl
        self.displayUrl = displayUrl
        self.defaultModel = defaultModel
        self.modelCount = modelCount
        self.error = error
        self.code = code
        self.hint = hint
    }
    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        ok = try ResearchDecode.required(raw["ok"], Bool.self)
        enabled = try ResearchDecode.required(raw["enabled"], Bool.self)
        baseUrl = try ResearchDecode.string(raw["baseUrl"])
        defaultModel = try ResearchDecode.string(raw["defaultModel"])
        displayUrl = try ResearchDecode.optionalString(raw["displayUrl"])
        modelCount = try raw["modelCount"].flatMap { $0 == .null ? nil : try $0.decode(Int.self) }
        error = try ResearchDecode.optionalString(raw["error"])
        code = try ResearchDecode.optionalString(raw["code"])
        hint = try ResearchDecode.optionalString(raw["hint"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
}
public struct AIChatOllamaModel: Codable, Equatable, Sendable, Identifiable {
    public let name: String
    public let size: Decimal?
    public let family: String?
    public let parameterSize: String?
    public let quantization: String?
    public let modifiedAt: String?

    public init(
        name: String, size: Decimal? = nil, family: String? = nil, parameterSize: String? = nil,
        quantization: String? = nil, modifiedAt: String? = nil
    ) {
        self.name = name
        self.size = size
        self.family = family
        self.parameterSize = parameterSize
        self.quantization = quantization
        self.modifiedAt = modifiedAt
    }
    public var id: String { name }
    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        name = try ResearchDecode.string(raw["name"])
        size = try ResearchDecode.optionalDecimal(raw["size"])
        family = try ResearchDecode.optionalString(raw["family"])
        parameterSize = try ResearchDecode.optionalString(raw["parameterSize"])
        quantization = try ResearchDecode.optionalString(raw["quantization"])
        modifiedAt = try ResearchDecode.optionalString(raw["modifiedAt"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
}
public struct AIChatSendRequest: Equatable, Sendable {
    public let conversationID: AiConversationID
    public let message: String
    public var model: String?
    public var useTools: Bool
    public var insightsPreCall: Bool
    public var retryLastTurn: Bool
    public init(
        conversationID: AiConversationID, message: String, model: String? = nil, useTools: Bool = true,
        insightsPreCall: Bool = false, retryLastTurn: Bool = false
    ) {
        self.conversationID = conversationID
        self.message = message
        self.model = model
        self.useTools = useTools
        self.insightsPreCall = insightsPreCall
        self.retryLastTurn = retryLastTurn
    }
    public var raw: TaxValue {
        var fields: [String: TaxValue] = [
            "conversationId": .string(conversationID.rawValue), "message": .string(message), "useTools": .bool(useTools),
        ]
        if let model { fields["model"] = .string(model) }
        if insightsPreCall { fields["insightsPreCall"] = .bool(true) }
        if retryLastTurn { fields["retryLastTurn"] = .bool(true) }
        return .object(fields)
    }
}
public struct AIChatComplete: Equatable, Sendable {
    public let raw: TaxValue
    public let conversation: AIChatConversation?
    public let assistantMessage: AIChatMessage?
    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        conversation = try? raw["conversation"].map { try AIChatConversation(raw: $0) }
        assistantMessage = try? raw["assistantMessage"].map { try AIChatMessage(raw: $0, sparse: true) }
    }
}
public enum AIChatEvent: Equatable, Sendable {
    case userMessage(AIChatMessage)
    case token(String)
    /// The answer starts again: the text shown so far does not count.
    case answerRestarted
    case toolCall(name: String, args: TaxValue)
    case toolResult(AIChatMessage)
    case complete(AIChatComplete)
    case error(detail: String, code: String?)
}
public enum AIChatText: Sendable {
    private static func matches(_ column: String, _ pattern: String) -> Bool {
        column.range(of: pattern, options: .regularExpression) != nil
    }
    /// Ids and years: neither an amount nor a number to group.
    private static func isLabel(_ column: String) -> Bool {
        matches(column, "(^|[_.])([iI]d|[yY]ear)$|[a-z](Id|Year)$")
    }
    private static func isExactQuantity(_ column: String) -> Bool {
        matches(column, "(^|[_.])([uU]nits?|[qQ]uantity|[pP]rice|[rR]ate)($|[_.A-Z])|[a-z](Units?|Quantity|Price|Rate)($|[_.A-Z])")
    }
    /// One value of a tool's table. Amounts take two decimals; units, prices, rates and anything below
    /// one keep eight, so 0.0042 bitcoin is not 0.
    public static func cell(_ value: TaxValue?, column: String, locale: Locale) -> String {
        switch value {
        case nil, .null: return "—"
        case .number(let number):
            if isLabel(column) { return VisionFormat.plain(number) }
            let digits = isExactQuantity(column) || abs(number) < 1 ? 8 : 2
            return BalancePrivacy.amount(
                number.formatted(
                    Decimal.FormatStyle(locale: locale).precision(.fractionLength(0...digits)).rounded(
                        rule: .toNearestOrAwayFromZero)))
        case .string(let text):
            // Some tools answer an amount as text.
            return AnalysisNumberText.isExact(text) && !isLabel(column) ? BalancePrivacy.amount(text) : text
        case .bool(let flag): return flag ? "true" : "false"
        case .some(let value): return json(value, pretty: false)
        }
    }
    /// A value as JSON, its numbers masked while balances are hidden.
    public static func json(_ value: TaxValue, pretty: Bool) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting =
            pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(BalancePrivacy.isHidden ? masked(value, column: "") : value) else {
            return "—"
        }
        return String(decoding: data, as: UTF8.self)
    }
    private static func masked(_ value: TaxValue, column: String) -> TaxValue {
        switch value {
        case .number where !isLabel(column): return .string(BalancePrivacy.mask)
        case .string(let text) where AnalysisNumberText.isExact(text) && !isLabel(column):
            return .string(BalancePrivacy.mask)
        case .array(let values): return .array(values.map { masked($0, column: column) })
        case .object(let fields):
            return .object(Dictionary(uniqueKeysWithValues: fields.map { ($0.key, masked($0.value, column: $0.key)) }))
        case .null, .bool, .number, .string: return value
        }
    }
    public static func javascriptString(_ value: TaxValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let value): return value ? "true" : "false"
        case .string(let value): return value
        case .number(let value): return NSDecimalNumber(decimal: value).stringValue
        case .object: return "[object Object]"
        case .array(let values): return values.map { $0 == .null ? "" : javascriptString($0) }.joined(separator: ",")
        }
    }
}
public enum AIChatStreamError: Error, Equatable, Sendable, LocalizedError {
    case timedOut, missingTerminal
    case terminal(detail: String, code: String?)
    public var errorDescription: String? {
        switch self {
        case .timedOut: return AuthoredTexts.shown("Chat stream timed out")
        case .missingTerminal: return AuthoredTexts.shown("Stream ended without terminal event")
        case .terminal(let detail, _): return AuthoredTexts.shown(detail)
        }
    }
}
/// How a streaming turn ended; the failures carry their message.
public enum AIChatStreamEnd: Equatable, Sendable {
    case stopped
    case interrupted(String)
    case timedOut(String)
}

/// One conversation's stream. `status` is the lifecycle and `error` belongs to it: both change
/// only through `begin()` and `end(_:)`, so "streaming" is never paired with an end state or an
/// error, and a stopped turn never keeps one (the TypeScript store's separate `isStreaming`
/// flag allowed those combinations).
public struct AIChatStreamSnapshot: Equatable, Sendable {
    public private(set) var status: AIChatStreamStatus = .idle
    public var assistantDraft = ""
    public var toolMessages: [AIChatMessage] = []
    public var userMessage: AIChatMessage?
    /// The failure an interrupted or timed-out stream ended with; nil otherwise.
    public private(set) var error: String?
    public var lastRequest: AIChatSendRequest?
    public init() {}

    public var isStreaming: Bool { status == .streaming }

    /// Starts a turn: streaming, no error.
    public mutating func begin() {
        status = .streaming
        error = nil
    }

    /// Ends the turn as stopped, interrupted or timed out.
    public mutating func end(_ outcome: AIChatStreamEnd) {
        switch outcome {
        case .stopped:
            status = .stopped
            error = nil
        case .interrupted(let message):
            status = .interrupted
            error = message
        case .timedOut(let message):
            status = .timedOut
            error = message
        }
    }
}
