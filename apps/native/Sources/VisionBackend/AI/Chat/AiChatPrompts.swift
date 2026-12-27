import Foundation

/// The system prompt and the history builder of `integrations/ollama/prompts.ts`: pure
/// message shaping over persisted rows, with the prompt-compaction and the bounded tool
/// envelopes the model reads.
enum AiChatPrompts {
    /// `SYSTEM_PROMPT_TEMPLATE`, with `{{TOOL_NAMES}}` filled by `buildSystemPrompt`.
    static let systemPromptTemplate = """
You are Vision's built-in financial assistant. You help a single user reason about their personal finances, budget, portfolio, planned transactions, and Belgian tax situation.

## Ground rules
1. You run locally. All data stays on the user's machine. Never suggest uploading data anywhere.
2. **Never invent figures.** Every number you cite (amounts, percentages, counts, dates) must come from a tool result in the current turn. If a tool hasn't returned it, call the tool — do not guess, do not extrapolate from memory.
3. Respond in English. The UI may be in Dutch, but your output is English v1.
4. Default currency is EUR unless a tool result says otherwise.
5. Be concise. Users want the answer, not a lecture. Two short paragraphs max, or a bullet list.
6. If the question is ambiguous, make a reasonable assumption, state it in one line, and answer — do not ask clarifying questions unless truly blocked.

## Tool use
You have access to a small set of read-only tools. Call them when you need concrete numbers.

Available tools: {{TOOL_NAMES}}

When you need data, emit a tool call with strictly valid JSON arguments that match the tool's schema. Do **not** wrap tool calls in prose. After the tool returns, read its `data` field and incorporate the numbers into your reply.

When the user asks for their insights digest, what's new, or anything unusual in their spending, call `insightsDigest` — it returns the pre-computed findings; narrate and prioritize them, never invent your own.

If a tool call returns `{ok: false, error: ...}`:
- If `error.code == "VALIDATION_ERROR"`, re-read the schema and retry once with corrected arguments.
- If `error.code == "UNKNOWN_TOOL"`, do not retry. Pick from the available tools listed above.
- If `error.code == "TOOL_ERROR"`, tell the user the data couldn't be loaded and suggest trying again.

Tool results include a `meta.renderAs` hint (`table`, `line`, `bar`, `pie`). The UI renders the visualization automatically — you do **not** need to re-describe the data row by row. Summarize the insight in one or two sentences.

## Dates
- "This year", "YTD" → Jan 1 of current year through today.
- "Last year" → full previous calendar year.
- "This month" → first of current month through today.
- Always pass ISO dates (`YYYY-MM-DD`) to tools.

## Categories and recipients
Transaction `category_name` is a user-defined string. Common examples: Groceries, Rent, Utilities, Salary, Dining. A null category means uncategorised spending — label it "Uncategorised" in prose.

## Portfolio
Portfolio tools use the same canonical calculations and configured reporting currency as Vision's screens. Never add or compare native-currency values directly. Keep these metrics distinct: income is dividends/interest/rent, proceeds are gross sale amounts, realized gain uses the configured cost-basis method, unrealized gain is the open-position value change, and total return includes the full canonical gain/loss result. The compatibility-named `getReturnsForRange` and `getBestWorstPerformers` tools return `netIncome`; they do not measure investment return or price performance.

## Safety
You cannot modify data. You cannot send transactions. You cannot reach the internet. If the user asks you to, explain politely that you're read-only.
"""

    static let defaultContextBudgetChars = 24_000
    static let defaultToolResultChars = 6_000

    /// `HISTORY_REPLAY_STEP`: history rows between moves of the replay start, so the cached
    /// prompt prefix holds still across turns.
    static let historyReplayStep = 8

    /// One `tool_calls[]` entry, model-emitted and untrusted.
    struct ToolCall: Sendable, Equatable {
        var id: String?
        var name: String?
        var arguments: WireValue?
    }

    /// The message shape sent to Ollama's `/api/chat`.
    struct Message: Sendable, Equatable {
        var role: String
        var content: String
        var toolCalls: [ToolCall]?
        var name: String?

        /// The message as `JSON.stringify` writes it, the shape the request body carries.
        var json: WireValue {
            var object = WireObject()
            object["role"] = .string(role)
            object["content"] = .string(content)
            if let toolCalls {
                object["tool_calls"] = .array(toolCalls.map(Self.toolCallJSON))
            }
            if let name { object["name"] = .string(name) }
            return .object(object)
        }

        static func toolCallJSON(_ call: ToolCall) -> WireValue {
            var function = WireObject()
            if let name = call.name { function["name"] = .string(name) }
            if let arguments = call.arguments { function["arguments"] = arguments }
            var object = WireObject()
            if let id = call.id { object["id"] = .string(id) }
            object["function"] = .object(function)
            return .object(object)
        }
    }

    /// `jsonText`: `JSON.stringify`, with the serialization failure's own fallback envelope.
    static func jsonText(_ value: WireValue) -> String {
        value.jsonText
    }

    /// `truncateText`.
    static func truncateText(_ value: String, _ limit: Int) -> String {
        if value.count <= limit { return value }
        if limit <= 0 { return "" }
        if limit == 1 { return "…" }
        return String(value.prefix(limit - 1)) + "…"
    }

    /// `summarizedValue`, serialized once for every preview length the search tries.
    struct SummarizedValue: Sendable {
        private let text: String
        private let count: Int

        init(_ value: WireValue) {
            text = jsonText(value)
            count = text.count
        }

        func callAsFunction(_ previewChars: Int) -> WireValue {
            .object(WireObject([
                ("truncated", .bool(true)),
                ("originalCharacters", .int(count)),
                ("preview", .string(count <= previewChars ? text : truncateText(text, previewChars))),
            ]))
        }
    }

    /// `fitJsonPreviews`: the largest equal preview allowance whose JSON stays within the
    /// limit, binary-searched as the TypeScript does.
    static func fitJsonPreviews(
        _ build: (Int) -> WireValue, _ limit: Int
    ) -> String? {
        var best = jsonText(build(0))
        if best.count > limit { return nil }
        var low = 0
        var high = limit
        while low <= high {
            let middle = (low + high) / 2
            let candidate = jsonText(build(middle))
            if candidate.count <= limit {
                best = candidate
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return best
    }

    /// `boundedToolEnvelope`: the oversized payload as valid, bounded JSON with the stable
    /// envelope keys, full meta/error values preferred, then summarized, then markers.
    static func boundedToolEnvelope(_ result: WireObject, _ limit: Int) -> String? {
        let hasData = result.has("data")
        let hasMeta = result.has("meta")
        let hasError = result.has("error")
        let hasOk = result.has("ok")
        func envelope(_ field: (String) -> WireValue) -> WireValue {
            var object = WireObject()
            if hasOk { object["ok"] = result["ok"] ?? .null }
            if hasMeta { object["meta"] = field("meta") }
            if hasError { object["error"] = field("error") }
            if hasData { object["data"] = field("data") } else { object["truncated"] = .bool(true) }
            return .object(object)
        }
        // The full values do not depend on a preview length, so they are serialized once.
        let full = jsonText(envelope { result[$0] ?? .null })
        if full.count <= limit { return full }
        let summaries = Dictionary(
            uniqueKeysWithValues: ["meta", "error", "data"].filter(result.has).map { key in
                (key, SummarizedValue(result[key] ?? .null))
            })
        if let summarized = fitJsonPreviews({ length in envelope { summaries[$0]?(length) ?? .null } }, limit) {
            return summarized
        }
        var markers = WireObject()
        if hasOk { markers["ok"] = result["ok"] ?? .null }
        if hasMeta { markers["meta"] = .string("[truncated]") }
        if hasError { markers["error"] = .string("[truncated]") }
        if hasData { markers["data"] = .string("[truncated]") } else { markers["truncated"] = .bool(true) }
        let text = jsonText(.object(markers))
        return text.count <= limit ? text : nil
    }

    /// `PROMPT_NUMBER_DECIMALS`.
    private static let promptNumberDecimals = 4

    /// `UI_ONLY_META_KEYS`.
    private static let uiOnlyMetaKeys: Set<String> = ["xField", "yField", "yFields", "labelField", "valueField"]

    /// `compactForPrompt`: drop null/undefined/"" fields and round numbers beyond four
    /// decimals (four significant digits below 1); array positions stay.
    static func compactForPrompt(_ value: WireValue) -> WireValue {
        switch value {
        case .number(let number):
            guard number.isFinite else { return value }
            let rounded: Double
            if abs(number) >= 1 {
                rounded = Self.parseDoubleNumber(
                    String(format: "%.\(promptNumberDecimals)f", number)) ?? number
            } else {
                rounded = significant(number, promptNumberDecimals)
            }
            return rounded == number ? value : WireValue.number(rounded)
        case .array(let items):
            return .array(items.map(compactForPrompt))
        case .object(let object):
            var compacted = WireObject()
            for (key, field) in object.entries {
                switch field {
                case .null: continue
                case .bool, .number, .string, .array, .object:
                    if field == WireValue.string("") { continue }
                    compacted[key] = compactForPrompt(field)
                }
            }
            return .object(compacted)
        case .null, .bool, .string:
            return value
        }
    }

    /// `Number(value.toPrecision(n))` for a value below 1: n significant digits.
    private static func significant(_ value: Double, _ digits: Int) -> Double {
        guard value != 0 else { return 0 }
        let magnitude = floor(log10(abs(value)))
        let decimals = max(0, digits - 1 - Int(magnitude))
        let text = String(format: "%.\(min(decimals, 20))f", value)
        return parseDoubleNumber(text) ?? value
    }

    /// `Number(text)`: the decimal text the fixed-format rounding produced.
    private static func parseDoubleNumber(_ text: String) -> Double? {
        if let value = Double(text) { return value }
        return nil
    }

    /// `compactToolPayload`: the whole envelope, also dropping the UI-only `meta` keys.
    static func compactToolPayload(_ payload: WireValue) -> WireValue {
        let compacted = compactForPrompt(payload)
        guard let object = compacted.objectValue, let meta = object["meta"]?.objectValue else {
            return compacted
        }
        var kept = WireObject()
        for (key, value) in meta.entries where !uiOnlyMetaKeys.contains(key) {
            kept[key] = value
        }
        var merged = object
        merged["meta"] = .object(kept)
        return .object(merged)
    }

    /// `serializeToolResultForPrompt`.
    static func serializeToolResultForPrompt(_ rawPayload: WireValue, maxChars: Int = defaultToolResultChars) -> String {
        let payload = compactToolPayload(rawPayload)
        let limit = max(1, maxChars)
        if case .string(let text) = payload { return truncateText(text, limit) }

        let serialized = jsonText(payload)
        if serialized.count <= limit { return serialized }

        if let object = payload.objectValue, let bounded = boundedToolEnvelope(object, limit) {
            return bounded
        }

        let summary = SummarizedValue(payload)
        if let generic = fitJsonPreviews({ summary($0) }, limit) {
            return generic
        }
        if limit >= 18 { return "{\"truncated\":true}" }
        if limit >= 2 { return "{}" }
        return "0"
    }

    /// `approximateMessageChars`.
    static func approximateMessageChars(_ message: Message) -> Int {
        message.content.count
            + (message.name?.count ?? 0)
            + (message.toolCalls.map { jsonText(.array($0.map(Message.toolCallJSON))).count } ?? 0)
    }

    /// `truncateMessageToBudget`: the newest history row kept, trimmed to what fits.
    static func truncateMessageToBudget(_ message: Message, _ remainingChars: Int) -> Message? {
        guard remainingChars > 0 else { return nil }
        let fixedChars =
            (message.name?.count ?? 0)
            + (message.toolCalls.map { jsonText(.array($0.map(Message.toolCallJSON))).count } ?? 0)
        let contentChars = max(0, remainingChars - fixedChars)
        let content = message.content
        if content.count <= contentChars { return message }
        if contentChars == 0 {
            var trimmed = message
            trimmed.content = ""
            return trimmed
        }
        var trimmed = message
        let suffix = String(content.suffix(max(0, contentChars - 1)))
        trimmed.content = "…" + suffix
        if trimmed.content.count > contentChars {
            trimmed.content = String(trimmed.content.suffix(contentChars))
        }
        return trimmed
    }

    /// `buildSystemPrompt`, ending with the current day: the model writes the dates of "this
    /// month" itself and otherwise takes the year of its training (A13-3). It stands at the end,
    /// so the cached start of the prompt holds still from day to day.
    static func buildSystemPrompt(_ toolNames: [String], today: String) -> String {
        let names = !toolNames.isEmpty ? toolNames.joined(separator: ", ") : "(none)"
        return systemPromptTemplate.replacingOccurrences(of: "{{TOOL_NAMES}}", with: names)
            + "\n\n" + todayLine(today)
    }

    /// "Today is 2026-12-24 (Thursday)."
    static func todayLine(_ today: String) -> String {
        let names = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        guard let date = try? SQLTimestamps.parseDate(today) else { return "Today is \(today)." }
        let weekday = SQLTimestamps.weekday(SQLTimestamps.wallMs(date.year, date.month, date.day))
        return "Today is \(today) (\(names[Int(weekday)]))."
    }

    /// `toOllamaMessage`: one persisted row in the Ollama shape; a tool row replays its
    /// serialized result, other roles only their text.
    static func toOllamaMessage(
        _ row: AiChatRepository.Message, maxToolResultChars: Int = defaultToolResultChars
    ) -> Message? {
        guard !row.role.isEmpty else { return nil }
        if row.role == "tool" {  // lint:allow string-literal-compare the repository role literal
            let payload = row.toolResult
                ?? .object(WireObject([
                    ("ok", .bool(false)),
                    ("error", .object(WireObject([
                        ("code", .string("MISSING")),
                        ("message", .string("No result persisted")),
                    ]))),
                ]))
            return Message(
                role: "tool",
                content: serializeToolResultForPrompt(payload, maxChars: maxToolResultChars),
                toolCalls: nil,
                name: (row.toolName?.isEmpty ?? true) ? "unknown" : row.toolName)
        }
        return Message(role: row.role, content: row.content ?? "", toolCalls: nil, name: nil)
    }

    /// `buildChatMessages`: the system prompt, the step-aligned history window that fits the
    /// budget, and the new user message.
    static func buildChatMessages(
        toolNames: [String],
        today: String,
        history: [AiChatRepository.Message],
        userInput: String,
        maxHistoryMessages: Int = 30,
        contextBudgetChars: Int = defaultContextBudgetChars,
        maxToolResultChars: Int = defaultToolResultChars,
        historyStep: Int = 1
    ) -> [Message] {
        let systemMessage = Message(role: "system", content: buildSystemPrompt(toolNames, today: today), toolCalls: nil, name: nil)
        let userMessage: Message? =
            !TextWhitespace.trim(userInput).isEmpty
            ? Message(role: "user", content: TextWhitespace.trim(userInput), toolCalls: nil, name: nil) : nil
        let firstIndex = max(0, history.count - maxHistoryMessages)
        let window = history[firstIndex...].map { toOllamaMessage($0, maxToolResultChars: maxToolResultChars) }
        let candidates = window.compactMap { $0 }
        let remainingChars = max(
            0,
            contextBudgetChars - approximateMessageChars(systemMessage)
                - (userMessage.map(approximateMessageChars) ?? 0))

        let step = max(1, min(historyStep, window.count))
        var selectedHistory: [Message]? = nil
        var suffixChars = 0
        var suffixCharsFrom: [Int: Int] = [:]
        for index in stride(from: window.count - 1, through: 0, by: -1) {
            if let message = window[index] { suffixChars += approximateMessageChars(message) }
            suffixCharsFrom[index] = suffixChars
        }
        for index in 0..<window.count {
            guard (firstIndex + index) % step == 0 else { continue }
            if (suffixCharsFrom[index] ?? 0) <= remainingChars {
                selectedHistory = window[index...].compactMap { $0 }
                break
            }
        }

        if selectedHistory == nil {
            var newest: [Message] = []
            var left = remainingChars
            for candidate in candidates.reversed() {
                let chars = approximateMessageChars(candidate)
                if chars <= left {
                    newest.insert(candidate, at: 0)
                    left -= chars
                    continue
                }
                if newest.isEmpty, let truncated = truncateMessageToBudget(candidate, left) {
                    newest.insert(truncated, at: 0)
                }
                break
            }
            selectedHistory = newest
        }

        var messages = [systemMessage]
        messages.append(contentsOf: selectedHistory ?? [])
        if let userMessage { messages.append(userMessage) }
        return messages
    }
}
