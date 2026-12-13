import Foundation
import Synchronization

/// The tool registry, the arg validators and the dispatcher of `services/aiChat/tools`
/// (`_validate.ts` and `index.ts`): the single coercion point for model-emitted arguments,
/// with the error shapes the model can read and retry.
enum AiChatTools {
    /// `ToolValidationError`.
    struct ToolValidationError: Error, Sendable {
        let message: String
        let field: String?
    }

    /// The per-turn memoization of `toolCache.ts` (`memoizeAsync`): one value per key, the
    /// first fetch of the turn shared by every caller.
    /// Checked Sendable: the map lives behind a `Mutex` (ADR-274).
    final class ToolCache: Sendable {
        private let entries = Mutex<[String: any Sendable]>([:])

        /// `memoizeAsync`: the cached value when one exists, else the factory's.
        func memoize<T: Sendable>(
            _ key: String, _ factory: @Sendable (BackendSession) throws -> T, _ session: BackendSession
        ) rethrows -> T {
            if let value = entries.withLock({ $0[key] }) as? T { return value }
            let value = try factory(session)
            entries.withLock { $0[key] = value }
            return value
        }
    }

    /// `ToolContext`: the per-turn context the dispatcher threads through every tool; the
    /// tool's engines read the backend's session through `database.run`.
    struct Context: Sendable {
        var database: BackendDatabase
        var maxRows: Int = AiSettings.maxToolRows
        var cache: ToolCache?
        /// The Ollama client and tuner (`getOllamaClient` / `getContextTuner`).
        var stack: AiChatStack?
        /// The research aggregator, the research tools' provider chain.
        var research: ResearchStack?
        var allowExternalResearch = false
        var allowWebResearch = false
        var allowSavedAnalysis = false
        /// The research budget the web tools share, mutation through the reference.
        var researchBudget: Budget?
        var scope: Scope?
        /// The market quote service the watchlist tool merges live prices from; without one
        /// the prices degrade to null, the tool's own quote-failure path.
        var market: MarketLookupService?

        /// `{searches, pages}` of the ToolContext, mutated in place as the web tools spend it.
        /// Checked Sendable: the counter pair lives behind a `Mutex` (ADR-274).
        final class Budget: Sendable {
            private struct Counters: Sendable {
                var searches = 0
                var pages = 0
            }

            private let counters = Mutex<Counters>(Counters())

            var searches: Int { counters.withLock { $0.searches } }
            var pages: Int { counters.withLock { $0.pages } }

            func spendSearch() -> Int {
                counters.withLock {
                    let spent = $0.searches
                    $0.searches += 1
                    return spent
                }
            }

            func spendPage() -> Int {
                counters.withLock {
                    let spent = $0.pages
                    $0.pages += 1
                    return spent
                }
            }

            /// The budget an investigation resumes with: the web steps' prior attempts,
            /// `runInvestigationJob`'s `researchBudget` rebuild from the stored step rows.
            func restore(searches: Int, pages: Int) {
                counters.withLock {
                    $0.searches = searches
                    $0.pages = pages
                }
            }
        }

        struct Scope: Sendable {
            var accountIds: [Int] = []
            var investmentIds: [Int] = []
            var dateFrom: String?
            var dateTo: String?
            var currency: String?
        }
    }

    /// One registered tool: its schema for the model and its run.
    struct Tool: Sendable {
        let name: String
        let description: String
        /// The JSON-schema `parameters` object, as `JSON.stringify` writes it.
        let parameters: WireValue
        let run: @Sendable (WireObject, Context) async throws -> WireValue
    }

    /// The registry, in `TOOLS`' declaration order (the order the schemas and the system
    /// prompt's names go out in, and the `availableTools` of an unknown-name error).
    static let tools: [Tool] = AiToolRegistry.all

    /// `getToolNames`.
    static var names: [String] { tools.map(\.name) }

    /// `getToolSchemas`: the OpenAI/Ollama-compatible `tools` array.
    static var schemas: [WireValue] {
        tools.map { tool in
            .object(WireObject([
                ("type", .string("function")),
                ("function", .object(WireObject([
                    ("name", .string(tool.name)),
                    ("description", .string(tool.description)),
                    ("parameters", tool.parameters),
                ]))),
            ]))
        }
    }

    /// The schema of the tool `name`, or nil when no registered tool carries it.
    static func schema(named name: String) -> WireValue? {
        tools.first { $0.name == name }.map(\.parameters)
    }

    // MARK: - The arg validators of _validate.ts

    /// `argText`: a model-supplied scalar as text; falsy and non-scalars yield "".
    static func argText(_ value: WireValue?) -> String {
        guard let value else { return "" }
        switch value {
        case .null, .bool(false):
            return ""
        case .number(let number) where number == 0:
            return ""
        case .string(let text):
            return text
        case .number, .bool:
            return value.wireString
        case .array, .object:
            return ""
        }
    }

    /// `parseDate`: an ISO `YYYY-MM-DD` that round-trips.
    static func parseDate(_ value: WireValue?, _ field: String) throws -> String? {
        guard let value else { return nil }
        guard case .string(let text) = value, TransactionsArea.isYmdShape(text),
            let day = try? CalendarDays.epochDay(text),
            (try? CalendarDays.isoPrefix(dayNumber: day)) == text
        else {
            throw ToolValidationError(message: "\(field) must be an ISO date (YYYY-MM-DD)", field: field)
        }
        return text
    }

    /// `requireDate`.
    static func requireDate(_ value: WireValue?, _ field: String) throws -> String {
        guard let parsed = try parseDate(value, field) else {
            throw ToolValidationError(message: "\(field) is required", field: field)
        }
        return parsed
    }

    /// `validateId`'s shape: a plain base-10 digit string or an integer number.
    private static func validatedId(_ value: WireValue?) -> Int? {
        switch value {
        case .string(let text):
            let trimmed = TextWhitespace.trim(text)
            guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            return Int(trimmed)
        case .number(let number):
            // `Int(exactly:)`: 1e20 is out of every caller's bounds, and `Int(1e20)` would trap
            // and end the app (Astra report 10 #5).
            guard number.isFinite, number == number.rounded() else { return nil }
            return Int(exactly: number)
        default:
            return nil
        }
    }

    /// `parsePositiveInt`: `validateId`'s shape with the caller's bounds; nil when absent.
    static func parsePositiveInt(
        _ value: WireValue?, _ field: String, min: Int = 1, max: Int = 1000, defaultValue: Int? = nil
    ) throws -> Int? {
        guard let value, value != .null else { return defaultValue }
        guard let id = validatedId(value), id >= min, id <= max else {
            throw ToolValidationError(
                message: "\(field) must be an integer between \(min) and \(max) — received \(receivedText(value))",
                field: field)
        }
        return id
    }

    /// `requirePositiveInt`.
    static func requirePositiveInt(
        _ value: WireValue?, _ field: String, min: Int = 1, max: Int = 1000
    ) throws -> Int {
        guard let parsed = try parsePositiveInt(value, field, min: min, max: max) else {
            throw ToolValidationError(message: "\(field) is required", field: field)
        }
        return parsed
    }

    /// The received value the message echoes, as `JSON.stringify` writes it (capped at 60).
    private static func receivedText(_ value: WireValue) -> String {
        let text = value.jsonText
        return String(text.prefix(60))
    }

    /// `parseEnum`.
    static func parseEnum(
        _ value: WireValue?, _ field: String, _ allowed: [String], defaultValue: String? = nil, required: Bool = false
    ) throws -> String? {
        guard let value, value != .null else {
            if required {
                throw ToolValidationError(message: "\(field) is required", field: field)
            }
            return defaultValue
        }
        guard case .string(let text) = value, allowed.contains(text) else {
            throw ToolValidationError(
                message: "\(field) must be one of: \(allowed.joined(separator: ", "))", field: field)
        }
        return text
    }

    /// `assertDateOrder`.
    static func assertDateOrder(_ from: String?, _ to: String?) throws {
        if let from, let to, from > to {
            throw ToolValidationError(message: "`from` must be on or before `to`", field: "from")
        }
    }

    // MARK: - The dispatcher of index.ts

    /// `coerceArguments`: a record passes, a JSON string parses to one, anything else is the
    /// model's own retryable error.
    static func coerceArguments(_ raw: WireValue?) throws -> WireObject {
        guard let raw else { return WireObject() }
        switch raw {
        case .object(let object):
            return object
        case .string(let text):
            let trimmed = TextWhitespace.trim(text)
            guard !trimmed.isEmpty else { return WireObject() }
            guard let parsed = WireValue.parse(trimmed) else {
                throw ToolValidationError(
                    message: "arguments is not valid JSON: Unexpected token in JSON", field: nil)
            }
            guard let object = parsed.objectValue else {
                throw ToolValidationError(message: "arguments must be a JSON object", field: nil)
            }
            return object
        default:
            throw ToolValidationError(message: "arguments must be an object or JSON string", field: nil)
        }
    }

    /// `formatError`: the envelope a tool failure becomes, the shape the model retries with.
    static func formatError(_ error: any Error) -> WireValue {
        if let validation = error as? ToolValidationError {
            return .object(WireObject([
                ("ok", .bool(false)),
                ("error", .object(WireObject([
                    ("code", .string("VALIDATION_ERROR")),
                    ("field", validation.field.map(WireValue.string) ?? .null),
                    ("message", .string(validation.message)),
                ]))),
            ]))
        }
        let message = (error as? ToolValidationError)?.message
            ?? (error as? any ProviderFailure).map { $0.failureMessage }
            ?? (error as? OllamaError).map { $0.message }
            ?? (error as? BackendHTTPError).map { $0.message }
            ?? (error as any CustomStringConvertible).description
        return .object(WireObject([
            ("ok", .bool(false)),
            ("error", .object(WireObject([
                ("code", .string("TOOL_ERROR")),
                ("message", .string(message)),
            ]))),
        ]))
    }

    /// `dispatchTool`: the tool by name with the raw model arguments; `args` is what the
    /// tool actually saw (the raw value when it never ran), `result` never throws.
    static func dispatch(
        _ name: String, _ rawArgs: WireValue?, _ context: Context
    ) async -> (args: WireValue?, result: WireValue) {
        guard let tool = tools.first(where: { $0.name == name }) else {
            return (rawArgs, .object(WireObject([
                ("ok", .bool(false)),
                ("error", .object(WireObject([
                    ("code", .string("UNKNOWN_TOOL")),
                    ("message", .string("Unknown tool: \(name)")),
                    ("availableTools", .array(names.map(WireValue.string))),
                ]))),
            ])))
        }
        let args: WireObject
        do {
            args = try coerceArguments(rawArgs)
        } catch {
            return (rawArgs, formatError(error))
        }
        do {
            return (.object(args), try await tool.run(args, context))
        } catch {
            return (.object(args), formatError(error))
        }
    }
}
