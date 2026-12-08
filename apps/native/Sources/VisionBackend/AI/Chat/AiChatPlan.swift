import Foundation

/// The per-turn tool selection of `toolSelection.ts` and the request plan of `requestPlan.ts`:
/// which schemas the model sees, the history budget the window leaves, and the options and
/// keep_alive of one model call.
enum AiChatPlan {
    /// `MAX_MATCHED_TOOLS`.
    private static let maxMatchedTools = 10

    /// `ALWAYS_SENT`.
    private static let alwaysSent = ["getCategories"]

    /// `SMALL_AREAS`: sent whole once one of their tools matches.
    private static let smallAreas: [[String]] = [
        [
            "getPortfolioHoldings", "getReturnsForRange", "getDividendIncome", "getAssetAllocation",
            "getUnrealizedGains", "getBestWorstPerformers",
        ],
        [
            "getUpcomingPlanned", "getSubscriptionTotal", "getLoanSchedule", "getProjectedBalance",
            "getRecurringDetected",
        ],
        ["getTaxableIncomeSummary", "getCapitalGainsForYear", "getDeductibles"],
    ]

    /// `STOP_WORDS`.
    private static let stopWords: Set<String> = [
        "about", "date", "does", "from", "have", "how", "into", "last", "lately", "many", "month",
        "much", "next", "range", "show", "that", "their", "them", "there", "this", "use", "user",
        "what", "when", "where", "which", "with", "would", "year", "years", "your",
    ]

    /// `stems`: split camelCase, lowercase, split on non-alphanumerics, keep 4+ letter words
    /// that are not stop words, take the first five characters.
    static func stems(_ text: String) -> [String] {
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
            .filter { $0.count >= 4 && !stopWords.contains($0) }
            .map { String($0.prefix(5)) }
    }

    /// `isAppleModel` of requestPlan.ts.
    static func isAppleModel(_ model: String) -> Bool {
        model == AppleFoundationModel.name
    }

    /// `toolsForTurn`: the Apple helper picks its own tools; every other model selects.
    static func toolsForTurn(
        _ model: String, schemas: [WireValue], question: String, previousQuestion: String?,
        usedTools: [String], required: [String]
    ) -> [WireValue] {
        guard !isAppleModel(model) else { return schemas }
        return selectToolSchemas(
            schemas: schemas, question: question, previousQuestion: previousQuestion,
            usedTools: usedTools, required: required)
    }

    /// The names of the schemas the turn sends, in registry order.
    static func selectedToolNames(_ schemas: [WireValue], _ selection: [WireValue]) -> [String] {
        let sent = Set(selection.map { name($0) })
        return schemas.map(name).filter(sent.contains)
    }

    /// `selectToolSchemas`: the matched tools, their small areas, the used and the required
    /// ones; every schema when nothing matches.
    static func selectToolSchemas(
        schemas: [WireValue], question: String, previousQuestion: String?, usedTools: [String],
        required: [String]
    ) -> [WireValue] {
        let asked = Set(stems("\(question) \(previousQuestion ?? "")"))
        let scored = schemas
            .map { schema -> (name: String, score: Int) in
                let names = stems("\(name(schema)) \(description(schema))")
                return (name(schema), names.filter { asked.contains($0) }.count)
            }
            .filter { $0.score > 0 }
            .sorted { $0.score > $1.score }
            .prefix(maxMatchedTools)
        if scored.isEmpty { return schemas }

        let matched = Set(scored.map(\.name))
        var chosen: Set<String> = Set(alwaysSent)
        chosen.formUnion(matched)
        for area in smallAreas where area.contains(where: matched.contains) {
            chosen.formUnion(area)
        }
        chosen.formUnion(usedTools)
        chosen.formUnion(required)
        return schemas.filter { chosen.contains(name($0)) }
    }

    /// `withCalledTools`: add the schemas of registered tools the model called unseen.
    static func withCalledTools(_ sent: [WireValue], all: [WireValue], calledNames: [String]) -> [WireValue] {
        var names = Set(sent.map(name))
        var added = false
        for called in calledNames {
            guard !names.contains(called) else { continue }
            guard all.contains(where: { name($0) == called }) else { continue }
            names.insert(called)
            added = true
        }
        guard added else { return sent }
        return all.filter { names.contains(name($0)) }
    }

    /// `historyBudgetChars`: what the largest allowed window leaves after the tools, one
    /// tool result and the answer, never above the configured budget nor below a third.
    static func historyBudgetChars(
        _ model: String, tools: [WireValue], tuner: ContextTuner
    ) async -> Int {
        let configured = AiSettings.contextBudgetChars
        if isAppleModel(model) { return configured }
        let ceiling = await tuner.ceilingFor(model)
        let fitting =
            ContextTuner.charsForTokens(ceiling - ContextTuner.answerReserveTokens)
            - WireValue.array(tools).jsonText.count
            - AiSettings.maxToolResultChars
        return min(configured, max(configured / 3, fitting))
    }

    /// `historyStepFor`.
    static func historyStepFor(_ model: String) -> Int {
        isAppleModel(model) ? 1 : AiChatPrompts.historyReplayStep
    }

    /// `planModelCall`'s plan.
    struct ModelCallPlan: Sendable {
        var options: WireObject
        var keepAlive: OllamaClient.KeepAlive?
        var context: ContextTuner.ContextChoice
    }

    /// `planModelCall`: the options and keep_alive for one model call.
    static func planModelCall(
        _ model: String, messages: [WireValue], tools: [WireValue], tuner: ContextTuner
    ) async throws -> ModelCallPlan {
        let context = await tuner.choose(model, .array(messages), tools.isEmpty ? nil : .array(tools))
        var options = WireObject()
        if isAppleModel(model) {
            options["num_ctx"] = .int(context.numCtx)
            return ModelCallPlan(options: options, keepAlive: nil, context: context)
        }
        options["num_ctx"] = .int(context.numCtx)
        options["num_predict"] = .int(ContextTuner.answerReserveTokens)
        let residency = await tuner.residencyFor(model)
        return ModelCallPlan(options: options, keepAlive: residency.active, context: context)
    }

    // MARK: - The schema readers

    /// The schema's `function.name`.
    static func name(_ schema: WireValue) -> String {
        schema.objectValue?["function"]?.objectValue?["name"]?.stringValue ?? ""
    }

    /// The schema's `function.description`.
    static func description(_ schema: WireValue) -> String {
        schema.objectValue?["function"]?.objectValue?["description"]?.stringValue ?? ""
    }
}
