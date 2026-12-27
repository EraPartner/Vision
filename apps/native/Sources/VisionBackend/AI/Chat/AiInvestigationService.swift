import Foundation
import Synchronization
import VisionNativeCore

/// The AI investigations of `services/aiInvestigationService.ts` and `@vision/types/aiResearch`:
/// the strict request schema, the bounded plan the service builds, the step execution over
/// the chat tool dispatcher, the evidence the steps collect, the model synthesis with its
/// fallback, and the resume/cancel state machine over `AiInvestigationRepository`.
struct AiInvestigationService {
    let database: BackendDatabase
    let stack: AiChatStack
    let research: ResearchStack?
    var market: MarketLookupService? = nil

    /// One of the plain `Error`s the service throws, which the error handler forwards as a
    /// masked 500 (or, for the two resume guards, as the reason-phrase 400/409 the corpus
    /// records through the middleware's forwarded-4xx rule).
    enum Failure: Error, Sendable {
        case clarificationRequired
        case comparisonScopeRequired
        case scopeChangeRequiresNewJob
        case jobNotFound
        case jobNoLongerWaiting
        case cancelled

        var message: String {
            switch self {
            case .clarificationRequired: return "A clarification is required"
            case .comparisonScopeRequired:
                return "A complete typed date range is required to resolve this comparison"
            case .scopeChangeRequiresNewJob: return "Changed scope requires a new investigation job"
            case .jobNotFound: return "Investigation job not found"
            case .jobNoLongerWaiting: return "Investigation job is no longer waiting"
            case .cancelled: return "Investigation was cancelled"
            }
        }

        /// The `Object.assign(new Error(...), { status, code })` the resume guards throw;
        /// the middleware forwards the status and answers the generic reason phrase with the
        /// vocabulary's code (`codeForForwardedStatus`).
        var forwarded: BackendHTTPError? {
            switch self {
            case .clarificationRequired, .comparisonScopeRequired:
                return BackendHTTPError(status: 400, code: "VALIDATION_ERROR", message: "Bad Request")
            case .scopeChangeRequiresNewJob:
                return BackendHTTPError(status: 409, code: "CONFLICT", message: "Conflict")
            case .jobNotFound, .jobNoLongerWaiting, .cancelled: return nil
            }
        }
    }

    // MARK: - The request schema

    /// `calendarDateSchema`: the `YYYY-MM-DD` pattern then the real-day refine.
    static let calendarDate = ValidationSchema.checked(
        .string,
        [
            .format("Invalid string: must match pattern /^\\d{4}-\\d{2}-\\d{2}$/") { text in
                let bytes = Array(text.utf8)
                guard bytes.count == 10 else { return false }
                let digitAt = [0, 1, 2, 3, 5, 6, 8, 9]
                return digitAt.allSatisfy { bytes[$0] >= 48 && bytes[$0] <= 57 } && bytes[4] == 45 && bytes[7] == 45
            },
            .refine("Date must be a real calendar date") { value in
                guard let text = value?.stringValue else { return false }
                return ValidationSchema.isISODate(text)
            },
        ])

    /// `aiInvestigationScopeSchema` (`strictObject`, with its defaults and superRefine).
    static let scopeSchema = ValidationSchema.strictObject([
        ("workspaces", ValidationSchema.array(.enumeration(["budgeting", "portfolio", "research", "cross-workspace"]), min: 1, max: 4)),
        // `z.number().int().positive()`: zod's exclusive `>0`, not `.min(1)`.
        ("accountIds", ValidationSchema.array(ValidationSchema.checked(.number, [.int, .positive]), max: 100).defaulted(.array([]))),
        ("investmentIds", ValidationSchema.array(ValidationSchema.checked(.number, [.int, .positive]), max: 100).defaulted(.array([]))),
        ("dateFrom", calendarDate.nullable.defaulted(.null)),
        ("dateTo", calendarDate.nullable.defaulted(.null)),
        (
            "currency",
            ValidationSchema.string.check(
                .format("Invalid string: must match pattern /^[A-Z]{3}$/") { text in
                    let bytes = Array(text.utf8)
                    return bytes.count == 3 && bytes.allSatisfy { $0 >= 65 && $0 <= 90 }
                }
            ).defaulted(.string("EUR"))
        ),
        ("constraints", ValidationSchema.array(ValidationSchema.string(min: 1, max: 500), max: 30).defaulted(.array([]))),
    ]).check(.superRefine { value in
        let scope = value?.objectValue ?? WireObject()
        // `scope.dateFrom && scope.dateTo`: an empty string is falsy and skips the order check.
        guard let from = scope["dateFrom"]?.stringValue, !from.isEmpty,
            let to = scope["dateTo"]?.stringValue, !to.isEmpty
        else { return [] }
        return from > to
            ? [ValidationIssue(path: [.key("dateTo")], message: "dateTo must not be before dateFrom")] : []
    })

    /// `aiInvestigationRequestSchema` (`strictObject`, with its defaults and superRefine).
    static let requestSchema = ValidationSchema.strictObject([
        ("question", ValidationSchema.string(min: 1, max: 8000)),
        ("route", ValidationSchema.literal(.string("local")).defaulted(.string("local"))),
        (
            "researchMode",
            ValidationSchema.enumeration(["local-only", "public-providers", "public-web"]).defaulted(.string("local-only"))
        ),
        ("publicWebQuery", ValidationSchema.string(min: 1, max: 300).nullable.defaulted(.null)),
        (
            "publicSymbols",
            ValidationSchema.array(
                ValidationSchema.string.check(
                    .format("Invalid string: must match pattern /^[A-Za-z0-9][A-Za-z0-9._:-]{0,19}$/") { text in
                        let bytes = Array(text.utf8)
                        guard bytes.count >= 1, bytes.count <= 20 else { return false }
                        let head = bytes[0]
                        guard (48...57).contains(head) || (65...90).contains(head) || (97...122).contains(head) else {
                            return false
                        }
                        return bytes.dropFirst().allSatisfy { byte in
                            (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                                || byte == 46 || byte == 95 || byte == 58 || byte == 45
                        }
                    }
                ), max: 3
            ).defaulted(.array([]))
        ),
        ("publicMacroQueries", ValidationSchema.array(ValidationSchema.string(min: 1, max: 120), max: 3).defaulted(.array([]))),
        ("clarification", ValidationSchema.string(min: 1, max: 1000).nullable.defaulted(.null)),
        ("model", ValidationSchema.string(min: 1, max: 200).nullable.defaulted(.null)),
        ("depth", ValidationSchema.enumeration(["quick", "detailed"]).defaulted(.string("quick"))),
        ("language", ValidationSchema.enumeration(["en", "nl"]).defaulted(.string("en"))),
        ("scope", scopeSchema),
        ("savedAnalysisId", ValidationSchema.string(max: 100).nullable.defaulted(.null)),
    ]).check(.superRefine { value in
        let object = value?.objectValue ?? WireObject()
        var issues: [ValidationIssue] = []
        if object["researchMode"]?.stringValue == "public-web",  // lint:allow string-literal-compare the TS literals, compared as recorded
            object["publicWebQuery"] == nil || object["publicWebQuery"] == .null
                || object["publicWebQuery"] == .string("")  // `!request.publicWebQuery`: "" is falsy too
        {
            issues.append(
                ValidationIssue(
                    path: [.key("publicWebQuery")],
                    message: "Public web research requires a separately authored public query"))
        }
        if object["researchMode"]?.stringValue == "public-providers" {  // lint:allow string-literal-compare the TS literals, compared as recorded
            let symbols = object["publicSymbols"]?.arrayValue?.count ?? 0
            let queries = object["publicMacroQueries"]?.arrayValue?.count ?? 0
            if symbols == 0 && queries == 0 {
                issues.append(
                    ValidationIssue(
                        path: [.key("publicSymbols")],
                        message: "Public provider research requires an explicit public symbol or macro query"))
            }
        }
        return issues
    })

    /// `resumeInvestigationSchema` (`strictObject`).
    static let resumeSchema = ValidationSchema.strictObject([
        ("clarification", ValidationSchema.string(min: 1, max: 1000).optional),
        ("scope", scopeSchema.optional),
    ])

    /// The parsed `aiInvestigationRequestSchema` output: the typed fields plus the scope the
    /// envelope stores, with the defaults applied where the input omitted them.
    struct Request: Sendable {
        var question: String
        var route: String
        var researchMode: String
        var publicWebQuery: String?
        var publicSymbols: [String]
        var publicMacroQueries: [String]
        var clarification: String?
        var model: String?
        var depth: String
        var language: String
        var scope: WireValue
        var savedAnalysisId: String?  // lint:allow raw-id an investigation step or analysis id, not an entity identifier

        /// The scope envelope `createJob` writes to `scope_json`.
        var wire: WireValue {
            .object(WireObject([
                ("scope", scope),
                ("researchMode", .string(researchMode)),
                ("publicWebQuery", publicWebQuery.map(WireValue.string) ?? .null),
                ("publicSymbols", .array(publicSymbols.map(WireValue.string))),
                ("publicMacroQueries", .array(publicMacroQueries.map(WireValue.string))),
                ("clarification", clarification.map(WireValue.string) ?? .null),
                ("savedAnalysisId", savedAnalysisId.map(WireValue.string) ?? .null),
            ]))
        }

        /// The scope's typed reads, the plan's filters.
        var workspaces: [String] {
            scope.objectValue?["workspaces"]?.arrayValue?.compactMap(\.stringValue) ?? []
        }
        var dateFrom: String? { scope.objectValue?["dateFrom"]?.stringValue }
        var dateTo: String? { scope.objectValue?["dateTo"]?.stringValue }
        var accountIds: [Int] {
            (scope.objectValue?["accountIds"]?.arrayValue ?? []).compactMap { value -> Int? in
                if case .number(let number) = value { return Int(exactly: number) }
                return nil
            }
        }

        init(parsed: WireValue) throws {
            guard let object = parsed.objectValue else { throw Failure.jobNotFound }
            guard let question = object["question"]?.stringValue,
                let route = object["route"]?.stringValue,
                let researchMode = object["researchMode"]?.stringValue,
                let depth = object["depth"]?.stringValue,
                let language = object["language"]?.stringValue,
                let scope = object["scope"]
            else {
                throw Failure.jobNotFound
            }
            self.question = question
            self.route = route
            self.researchMode = researchMode
            self.depth = depth
            self.language = language
            self.scope = scope
            publicWebQuery = object["publicWebQuery"]?.stringValue
            clarification = object["clarification"]?.stringValue
            model = object["model"]?.stringValue
            savedAnalysisId = object["savedAnalysisId"]?.stringValue
            publicSymbols = (object["publicSymbols"]?.arrayValue ?? []).compactMap(\.stringValue)
            publicMacroQueries = (object["publicMacroQueries"]?.arrayValue ?? []).compactMap(\.stringValue)
        }

        /// The stored scope envelope `runInvestigationJob` rebuilds the request from: the
        /// narrow of the legacy shapes, then the same schema parse with the envelope's own
        /// values in place of the body's.
        static func fromJob(_ job: AiInvestigationRepository.Job) throws -> Request {
            let legacy = AiInvestigationRepository.field(job.scope, "scope") == nil
            let envelope: WireValue
            if legacy {
                envelope = .object(WireObject([
                    ("scope", job.scope ?? .object(WireObject())),
                    ("researchMode", .string("local-only")),
                    ("publicWebQuery", .null),
                    ("publicSymbols", .array([])),
                    ("publicMacroQueries", .array([])),
                    ("clarification", .null),
                    ("savedAnalysisId", .null),
                ]))
            } else {
                envelope = job.scope ?? .object(WireObject())
            }
            let stored = envelope.objectValue ?? WireObject()
            func optional(_ key: String) -> WireValue? {
                let value = stored[key]
                return value == .null ? nil : value
            }
            let body = WireObject([
                ("question", .string(job.question)),
                ("model", job.model.map(WireValue.string) ?? .null),
                ("depth", .string(job.depth)),
                ("language", .string(job.language)),
                ("scope", stored["scope"] ?? .object(WireObject())),
                ("researchMode", optional("researchMode") ?? .string("local-only")),
                ("publicWebQuery", optional("publicWebQuery") ?? .null),
                ("publicSymbols", optional("publicSymbols") ?? .array([])),
                ("publicMacroQueries", optional("publicMacroQueries") ?? .array([])),
                ("clarification", optional("clarification") ?? .null),
                ("savedAnalysisId", optional("savedAnalysisId") ?? .null),
            ])
            return try parse(.object(body))
        }

        /// `parseInput(aiInvestigationRequestSchema, body)`: the parsed request, or the 400
        /// `parseInput` throws with the joined zod issues.
        static func parse(_ body: WireValue?) throws -> Request {
            switch requestSchema.parse(body) {
            case .failure(let failure):
                throw BackendHTTPError.validation(failure.message)
            case .success(let parsed):
                return try Request(parsed: parsed ?? .object(WireObject()))
            }
        }
    }

    // MARK: - generateLocal

    /// `generateLocal`: every investigation model pass runs on the configured Ollama
    /// endpoint, the context window the tuner picks, and the residency the chat model keeps.
    func generate(
        _ request: Request, _ messages: [WireValue], format: WireValue? = nil
    ) async throws -> (text: String, provider: String) {
        let model = request.model ?? AiSettings.defaultModel
        let choice = await stack.tuner.choose(model, .array(messages), nil)
        let keepAlive = model == AppleFoundationModel.name
            ? nil
            : (await stack.tuner.residencyFor(model)).active
        let options = WireObject([("num_ctx", .int(choice.numCtx))])
        let response = try await stack.client.chat(
            model: model, messages: messages, tools: nil, options: options, keepAlive: keepAlive,
            format: format)
        return (TextWhitespace.trim(response.content), "ollama")
    }

    // MARK: - The plan

    /// `planInvestigation`: the bounded candidate plan the question and the scope build.
    static func planInvestigation(_ request: Request) -> WireValue {
        var steps: [WireValue] = []
        func step(
            _ id: String, _ tool: String, _ args: WireObject, _ purpose: String,
            dependsOn: [WireValue] = [], parallel: Bool
        ) {
            steps.append(.object(WireObject([
                ("id", .string(id)),
                ("tool", .string(tool)),
                ("args", .object(args)),
                ("purpose", .string(purpose)),
                ("dependsOn", .array(dependsOn)),
                ("canRunInParallel", .bool(parallel)),
            ])))
        }
        if let analysisId = request.savedAnalysisId {
            step(
                savedAnalysisStep, "getSavedAnalysisContext", WireObject([("id", .string(analysisId))]),
                "Preserve the current saved analysis scope and version", parallel: false)
        }
        func includes(_ workspace: String) -> Bool { request.workspaces.contains(workspace) }
        let includesBudgeting = includes("budgeting") || includes("cross-workspace")
        let includesPortfolio = includes("portfolio") || includes("cross-workspace")
        if includesBudgeting, let from = request.dateFrom, let to = request.dateTo {
            step(
                "cashflow-range", "getNetCashflow",
                WireObject([("from", .string(from)), ("to", .string(to))]),
                "Calculate canonical cash flow for the selected date range", parallel: true)
        } else if includesBudgeting {
            step(
                "balances", "getBankBalances", WireObject(),
                "Establish current account balances", parallel: true)
        }
        if includesPortfolio {
            step(
                "holdings", "getPortfolioHoldings", WireObject(),
                "Establish current portfolio holdings", parallel: true)
        }
        if includesPortfolio, let from = request.dateFrom, let to = request.dateTo {
            step(
                "portfolio-income-range", "getReturnsForRange",
                WireObject([("from", .string(from)), ("to", .string(to))]),
                "Retrieve canonical portfolio income for the selected date range", parallel: true)
        }
        if includes("research") || includes("cross-workspace") {
            step(
                documentsStep, "searchLocalResearchDocuments",
                WireObject([
                    ("query", .string(request.question)),
                    ("mode", .string("hybrid")),
                    ("limit", .int(request.depth == "detailed" ? 12 : 6)),  // lint:allow string-literal-compare the TS literals, compared as recorded
                ]),
                "Retrieve cited local research passages", parallel: true)
        }
        if request.researchMode == "public-web" {  // lint:allow string-literal-compare the TS literals, compared as recorded
            step(
                "web", "searchPublicResearchWeb",
                WireObject([
                    ("query", .string(request.publicWebQuery ?? "")),
                    ("count", .int(request.depth == "detailed" ? 5 : 3)),  // lint:allow string-literal-compare the TS literals, compared as recorded
                ]),
                "Find current public sources", parallel: true)
            let pageCount = request.depth == "detailed" ? 2 : 1  // lint:allow string-literal-compare the TS literals, compared as recorded
            for index in 0..<pageCount {
                step(
                    "web-page-\(index + 1)", "fetchPublicResearchPage",
                    WireObject([("urlFromStep", .string("web")), ("resultIndex", .int(index))]),
                    "Retrieve bounded text from a selected public search result",
                    dependsOn: [.string("web")], parallel: false)
            }
        }
        if request.researchMode == "public-providers" {  // lint:allow string-literal-compare the TS literals, compared as recorded
            var symbols: [(symbol: String, slug: String)] = []
            for symbol in request.publicSymbols.map({ $0.uppercased() })
            where !symbols.contains(where: { $0.symbol == symbol }) {
                let slug = String(symbol.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" })
                // BRK.B and BRK-B read the same here, and each needs its own steps (A13-28).
                let taken = symbols.contains { $0.slug == slug }
                symbols.append((symbol, taken ? "\(slug)_\(symbols.count + 1)" : slug))
            }
            for (symbol, slug) in symbols {
                for (suffix, tool, purpose) in [
                    ("quote", "getResearchQuote", "Retrieve a dated public market quote"),
                    ("fundamentals", "getResearchFundamentals", "Retrieve bounded public fundamentals"),
                    ("news", "getResearchNews", "Retrieve bounded public market news"),
                ] {
                    step(
                        "\(suffix)-\(slug)", tool, WireObject([("symbol", .string(symbol))]), purpose, parallel: true)
                }
            }
            for (index, query) in request.publicMacroQueries.enumerated() {
                step(
                    "macro-search-\(index + 1)", "searchMacroResearch",
                    WireObject([("query", .string(query))]),
                    "Search the bounded public macroeconomic catalog", parallel: true)
            }
        }
        if steps.isEmpty {
            step(
                "context", "getCategories", WireObject(),
                "Establish the available analysis context", parallel: true)
        }
        let needsComparisonPeriod =
            request.question.range(
                of: "\\b(compare|comparison|versus|vs\\.?|vergelijk)\\b",
                options: [.regularExpression, .caseInsensitive]) != nil
            && request.dateFrom == nil && request.dateTo == nil && request.clarification == nil
        var assumptions: [WireValue] = []
        if request.accountIds.isEmpty {
            assumptions.append(.string("All accounts in the selected workspaces are in scope."))
        }
        if let clarification = request.clarification {
            assumptions.append(.string("User clarification: \(clarification)"))
        }
        return .object(WireObject([
            ("schemaVersion", .int(1)),
            ("resolvedScope", request.scope),
            ("assumptions", .array(assumptions)),
            (
                "ambiguity",
                .object(WireObject([
                    ("material", .bool(needsComparisonPeriod)),
                    (
                        "question",
                        needsComparisonPeriod
                            ? .string("Which comparison periods should Vision use?") : .null),
                ]))
            ),
            ("steps", .array(steps)),
            ("answerDepth", .string(request.depth)),
            ("language", .string(request.language)),
        ]))
    }

    /// `parseStepIds`: the `stepIds` array of the JSON object embedded in a model reply, or
    /// nil when absent or the text is not the JSON it looks like.
    static func parseStepIds(_ text: String) -> [WireValue]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start <= end,
            let parsed = WireValue.parse(String(text[start...end]))
        else { return nil }
        guard let object = parsed.objectValue else { return nil }
        guard case .array(let stepIds)? = object["stepIds"] else { return nil }
        return stepIds
    }

    /// `applyPlannerOrdering`: the model's step priorities reorder the baseline, its unknown
    /// or duplicate ids dropped, the unselected candidates appended, the plan's own
    /// assumption line added.
    static func applyPlannerOrdering(_ text: String, _ baseline: WireValue, _ provider: String) -> WireValue {
        guard let stepIds = parseStepIds(text),
            let baselineObject = baseline.objectValue,
            let baselineSteps = baselineObject["steps"]?.arrayValue
        else { return baseline }
        var byId: [String: WireValue] = [:]
        for step in baselineSteps {
            if let id = step.objectValue?["id"]?.stringValue { byId[id] = step }
        }
        var selected: [WireValue] = []
        var seen: Set<String> = []
        for id in stepIds {
            guard let name = id.stringValue, !seen.contains(name) else { continue }
            guard let step = byId[name] else { continue }
            selected.append(step)
            seen.insert(name)
        }
        for step in baselineSteps {
            if let id = step.objectValue?["id"]?.stringValue, !seen.contains(id) { selected.append(step) }
        }
        var assumptions = baselineObject["assumptions"]?.arrayValue ?? []
        assumptions.append(
            .string("Step priority was proposed by \(provider) and constrained to the locally generated candidate plan."))
        var object = baselineObject
        object["assumptions"] = .array(assumptions)
        object["steps"] = .array(Array(selected.prefix(24)))
        return .object(object)
    }

    private static let documentsStep = "documents"
    private static let savedAnalysisStep = "saved-analysis"

    /// `LOCALLY_RETRYABLE_TOOLS`.
    static let locallyRetryableTools: Set<String> = [
        "getSavedAnalysisContext", "getBankBalances", "getPortfolioHoldings", "getNetCashflow",
        "getReturnsForRange", "searchLocalResearchDocuments", "getCategories",
    ]

    /// `NON_REPLAYABLE_EXTERNAL_TOOLS`.
    static let nonReplayableExternalTools: Set<String> = [
        "searchPublicResearchWeb", "fetchPublicResearchPage", "getResearchQuote", "getResearchFundamentals",
        "getResearchNews", "searchMacroResearch",
    ]

    /// `shouldReuseStep`.
    static func shouldReuseStep(
        _ existing: AiInvestigationRepository.Step?, _ tool: String, _ skipAttemptedExternal: Bool
    ) -> Bool {
        if existing?.state == "completed" { return true }  // lint:allow string-literal-compare the TS literals, compared as recorded
        guard skipAttemptedExternal, (existing?.attempt ?? 0) > 0,
            nonReplayableExternalTools.contains(tool)
        else { return false }
        return true
    }

    /// `buildRetryPlan`: the failed, locally retryable steps the inspection selected, as
    /// bounded retry steps appended to the plan.
    static func buildRetryPlan(
        _ plan: WireValue, _ stepRows: [AiInvestigationRepository.Step], _ selectedStepIds: [String]
    ) -> WireValue {
        let failed = Set(stepRows.filter { $0.state == "failed" }.map(\.stepId))  // lint:allow string-literal-compare the TS literals, compared as recorded
        var byId: [String: WireValue] = [:]
        for step in plan.objectValue?["steps"]?.arrayValue ?? [] {
            if let id = step.objectValue?["id"]?.stringValue { byId[id] = step }
        }
        var retries: [WireValue] = []
        var seen: Set<String> = []
        for id in selectedStepIds {
            guard retries.count < 3, failed.contains(id), !seen.contains(id),
                let original = byId[id],
                let tool = original.objectValue?["tool"]?.stringValue,
                locallyRetryableTools.contains(tool)
            else { continue }
            seen.insert(id)
            var retry = original.objectValue ?? WireObject()
            retry["id"] = .string(retryId(id))
            var purpose = "Retry after inspecting the partial result: \(retry["purpose"]?.stringValue ?? "")"
            if purpose.count > 500 { purpose = String(purpose.prefix(500)) }
            retry["purpose"] = .string(purpose)
            retry["dependsOn"] = .array([.string(id)])
            retry["canRunInParallel"] = .bool(false)
            retries.append(.object(retry))
        }
        let planSteps = plan.objectValue?["steps"]?.arrayValue ?? []
        guard !retries.isEmpty, planSteps.count + retries.count <= 24 else { return plan }
        var object = plan.objectValue ?? WireObject()
        var assumptions = object["assumptions"]?.arrayValue ?? []
        assumptions.append(
            .string("Detailed mode inspected failed local steps and scheduled one bounded retry pass."))
        object["assumptions"] = .array(assumptions)
        object["steps"] = .array(planSteps + retries)
        return .object(object)
    }

    /// The id of the step that tries `stepId` once more.
    static func retryId(_ stepId: String) -> String { String("retry-\(stepId)".prefix(64)) }  // lint:allow raw-id the step ids of a stored plan are text

    /// The steps that have no result: a failed step whose retry succeeded is not one (A13-21).
    static func failures(_ rows: [AiInvestigationRepository.Step]) -> [AiInvestigationRepository.Step] {
        let completed = Set(rows.filter { $0.state == "completed" }.map(\.stepId))  // lint:allow string-literal-compare the TS literals, compared as recorded
        return rows.filter { $0.state == "failed" && !completed.contains(retryId($0.stepId)) }  // lint:allow string-literal-compare the TS literals, compared as recorded
    }

    /// `selectedStepIds`.
    static func selectedStepIds(_ text: String) -> [String] {
        (parseStepIds(text) ?? []).compactMap(\.stringValue)
    }

    // MARK: - The step execution

    /// `errorProperty(error, "code" | "message")` of a caught value.
    static func errorProperty(_ error: (any Error)?, _ key: String) -> WireValue? {
        guard let error else { return nil }
        if let failure = error as? OllamaError {
            if key == "code" { return failure.code.map { WireValue.string($0) } }  // lint:allow string-literal-compare the TS literals, compared as recorded
            return .string(failure.message)
        }
        if let failure = error as? BackendHTTPError {
            return key == "code" ? .string(failure.code) : .string(failure.message)  // lint:allow string-literal-compare the TS literals, compared as recorded
        }
        if let failure = error as? Failure {
            return key == "code" ? .string("STEP_FAILED") : .string(failure.message)  // lint:allow string-literal-compare the TS literals, compared as recorded
        }
        return nil
    }

    /// `executeSteps`: every plan step through the dispatcher, with the per-run reuse and
    /// the cancel check before each one.
    func executeSteps(
        id: String, steps: [WireValue], request: Request, budget: AiChatTools.Context.Budget,
        skipAttemptedExternal: Bool
    ) async throws -> AiInvestigationRepository.Job? {
        for step in steps {
            guard let object = step.objectValue,
                let stepId = object["id"]?.stringValue,
                let tool = object["tool"]?.stringValue
            else { continue }
            guard let currentJob = try await self.job(id) else { throw Failure.jobNotFound }
            if currentJob.cancelRequestedAt != nil {
                return try await database.run { session in
                    try AiInvestigationRepository.finishJob(
                        session, id: id, state: "cancelled", result: nil,
                        error: WireValue.object(WireObject([("code", .string("CANCELLED"))])))
                }
            }
            let existing = try await self.steps(of: id).first { $0.stepId == stepId }
            if Self.shouldReuseStep(existing, tool, skipAttemptedExternal) { continue }
            try await database.run { session in
                try AiInvestigationRepository.startStep(session, id: id, stepId: stepId)
            }
            var args = object["args"]
            if tool == "fetchPublicResearchPage" {  // lint:allow string-literal-compare the TS literals, compared as recorded
                let index = Int(object["args"]?.objectValue?["resultIndex"]?.numberValue ?? 0)
                let urlFromStep = object["args"]?.objectValue?["urlFromStep"]?.stringValue
                let dependency = try await self.steps(of: id).first { $0.stepId == urlFromStep }
                let url = AiInvestigationRepository.field(
                    AiInvestigationRepository.field(
                        AiInvestigationRepository.field(dependency?.result, "data"), String(index)),
                    "url")
                args = .object(WireObject([("url", url ?? .null)]))
            }
            let dispatched = await AiChatTools.dispatch(
                tool,
                args,
                AiChatTools.Context(
                    database: database, maxRows: 500, cache: AiChatTools.ToolCache(), stack: stack,
                    research: research,
                    allowExternalResearch: request.researchMode != "local-only",
                    allowWebResearch: request.researchMode == "public-web",  // lint:allow string-literal-compare the TS literals, compared as recorded
                    allowSavedAnalysis: true,
                    researchBudget: budget,
                    scope: AiChatTools.Context.Scope(
                        accountIds: request.accountIds,
                        investmentIds: (request.scope.objectValue?["investmentIds"]?.arrayValue ?? []).compactMap {
                            value -> Int? in
                            if case .number(let number) = value { return Int(exactly: number) }
                            return nil
                        },
                        dateFrom: request.dateFrom,
                        dateTo: request.dateTo,
                        currency: request.scope.objectValue?["currency"]?.stringValue),
                    market: market)
                )
            let ok = dispatched.result.objectValue?["ok"] == WireValue.bool(true)
            let error: WireValue? = ok ? nil : dispatched.result.objectValue?["error"]
            try await database.run { session in
                try AiInvestigationRepository.finishStep(
                    session, id: id, stepId: stepId, result: dispatched.result, error: error)
            }
        }
        return nil
    }

    // MARK: - Evidence and the answer

    /// `String(value).slice(0, bound)`: the first `bound` UTF-16 units of the text.
    static func slice(_ text: String, _ bound: Int) -> String {
        let units = Array(text.utf16)
        guard units.count > bound else { return text }
        return String(decoding: units[0..<bound], as: UTF16.self)
    }

    /// `evidenceFromSteps`: the evidence references the completed steps collect.
    static func evidenceFromSteps(_ rows: [AiInvestigationRepository.Step]) -> [WireValue] {
        rows.flatMap { step -> [WireValue] in
            guard step.state == "completed" else { return [] }  // lint:allow string-literal-compare the TS literals, compared as recorded
            let result = step.result
            let data = AiInvestigationRepository.field(result, "data")
            if [documentsStep, retryId(documentsStep)].contains(step.stepId), case .array(let citations)? = data {
                return citations.map { passage in
                    let object = passage.objectValue ?? WireObject()
                    var locator: [String] = []
                    locator.append(MacroCatalog.valueText(object["sourceName"]))
                    if let number = object["pageNumber"]?.numberValue, number != 0 {
                        locator.append("page \(MacroCatalog.valueText(object["pageNumber"]))")
                    }
                    if let section = object["section"]?.stringValue, !section.isEmpty {
                        locator.append("section \(section)")
                    }
                    locator.append("passage \(MacroCatalog.valueText(object["passageOrdinal"]))")
                    return .object(WireObject([
                        ("id", .string(MacroCatalog.valueText(object["id"]))),
                        ("kind", .string("document")),
                        (
                            "label",
                            .string(
                                slice(
                                    MacroCatalog.valueText(object["title"]) + " (version "
                                        + MacroCatalog.valueText(object["documentVersion"]) + ")", 300))
                        ),
                        ("sourceDate", .null),
                        (
                            "locator",
                            .string(slice(locator.filter { !$0.isEmpty }.joined(separator: " · "), 1000))
                        ),
                        ("excerpt", .string(slice(MacroCatalog.valueText(object["text"]), 2000))),
                        ("available", .bool(true)),
                    ]))
                }
            }
            if step.stepId == "web", case .array(let results)? = data {  // lint:allow string-literal-compare the TS literals, compared as recorded
                return results.enumerated().map { index, item in
                    let object = item.objectValue ?? WireObject()
                    let publishedAt = object["publishedAt"] == .null ? nil : object["publishedAt"]
                    let fetchedAt = AiInvestigationRepository.field(
                        AiInvestigationRepository.field(result, "meta"), "fetchedAt")
                    let sourceDate = MacroCatalog.valueText(publishedAt ?? fetchedAt)
                    return .object(WireObject([
                        ("id", .string(slice("web:\(index):\(MacroCatalog.valueText(object["url"]))", 160))),
                        ("kind", .string("web")),
                        ("label", .string(slice(MacroCatalog.valueText(object["title"]), 300))),
                        (
                            "sourceDate",
                            sourceDate.isEmpty ? .null : .string(slice(sourceDate, 40))
                        ),
                        ("locator", .string(slice(MacroCatalog.valueText(object["url"]), 1000))),
                        ("excerpt", object["snippet"] ?? .null),
                        ("available", .bool(true)),
                    ]))
                }
            }
            if step.stepId.hasPrefix("web-page-"), let data, data != .null {
                let object = data.objectValue ?? WireObject()
                let fetchedAt = object["fetchedAt"] == .null ? nil : object["fetchedAt"]
                return [
                    .object(WireObject([
                        ("id", .string(slice("page:" + MacroCatalog.valueText(object["url"]), 160))),
                        ("kind", .string("web")),
                        ("label", .string(slice(MacroCatalog.valueText(object["title"]), 300))),
                        (
                            "sourceDate",
                            fetchedAt.map { .string(slice(MacroCatalog.valueText($0), 40)) } ?? .null
                        ),
                        ("locator", .string(slice(MacroCatalog.valueText(object["url"]), 1000))),
                        ("excerpt", .string(slice(MacroCatalog.valueText(object["text"]), 2000))),
                        ("available", .bool(true)),
                    ]))
                ]
            }
            if [savedAnalysisStep, retryId(savedAnalysisStep)].contains(step.stepId), let data, data != .null {
                let object = data.objectValue ?? WireObject()
                return [
                    .object(WireObject([
                        (
                            "id",
                            .string(
                                "analysis:\(MacroCatalog.valueText(object["id"])):v"
                                    + MacroCatalog.valueText(object["version"]))
                        ),
                        ("kind", .string("analysis")),
                        (
                            "label",
                            .string(
                                MacroCatalog.valueText(object["name"]) + " (version "
                                    + MacroCatalog.valueText(object["version"]) + ")")
                        ),
                        ("sourceDate", .null),
                        (
                            "locator",
                            .string("/analysis?savedAnalysis=\(MacroCatalog.valueText(object["id"]))")
                        ),
                        ("excerpt", .string(slice(WireValue.object(object).jsonText, 2000))),
                        ("available", .bool(true)),
                    ]))
                ]
            }
            let fetchedAt = AiInvestigationRepository.field(
                AiInvestigationRepository.field(result, "meta"), "fetchedAt")
            return [
                .object(WireObject([
                    ("id", .string("tool:\(step.stepId)")),
                    ("kind", .string("research-service")),
                    ("label", .string(step.stepId)),
                    ("sourceDate", fetchedAt.map { .string(slice(MacroCatalog.valueText($0), 40)) } ?? .null),
                    ("locator", .string("investigation-step:\(step.stepId)")),
                    ("excerpt", .string(slice(result?.jsonText ?? "null", 2000))),
                    ("available", .bool(true)),
                ]))
            ]
        }
    }

    /// The evidence as the model reads it: the tool results themselves, with their totals first and
    /// a mark where they are cut, instead of the short excerpt the answer shows (A13-14). The
    /// `room` in characters goes to the short items first, and the long ones share the rest.
    static func evidenceForModel(_ rows: [AiInvestigationRepository.Step], room: Int) -> [WireValue] {
        let results = Dictionary(
            rows.compactMap { row in row.result.map { ("tool:\(row.stepId)", $0) } }, uniquingKeysWith: { $1 })
        var items = evidenceFromSteps(rows).map { item -> (fields: WireObject, result: WireValue?, size: Int) in
            let fields = item.objectValue ?? WireObject()
            let result = fields["id"]?.stringValue.flatMap { results[$0] }
            return (fields, result, result?.jsonText.count ?? fields["excerpt"]?.stringValue?.count ?? 0)
        }
        // What one item needs around its text: the id, the label and the locator.
        var left = room - items.count * 250
        for (done, index) in items.indices.sorted(by: { items[$0].size < items[$1].size }).enumerated() {
            let share = min(AiSettings.maxToolResultChars, max(200, left / (items.count - done)))
            left -= min(items[index].size, share)
            if let result = items[index].result {
                let text = AiChatPrompts.serializeToolResultForPrompt(result, maxChars: share)
                items[index].fields["excerpt"] = nil
                items[index].fields["result"] = WireValue.parse(text) ?? .string(text)
            } else if let text = items[index].fields["excerpt"]?.stringValue, text.count > share {
                items[index].fields["excerpt"] = .string(text.prefix(share) + "…")
            }
        }
        return items.map { .object($0.fields) }
    }

    /// The characters of evidence that fit the model's window next to the question and the rest.
    private func evidenceRoom(_ request: Request) async -> Int {
        let model = request.model ?? AiSettings.defaultModel
        if AiChatPlan.isAppleModel(model) {
            return AppleFoundationModel.maxConversationChars - request.question.count - 200
        }
        let window = await stack.tuner.ceilingFor(model)
        return ContextTuner.charsForTokens(window - ContextTuner.answerReserveTokens) - request.question.count - 2500
    }

    /// The JSON schema of what the model has to write; Vision adds the evidence and the rest of the
    /// answer itself (A13-16). `evidenceIds` limits the citations to the supplied ids, for the
    /// `format` that Ollama enforces.
    static func answerSchema(evidenceIds: [String]?) -> WireValue {
        func schema(_ type: String, _ fields: [(String, WireValue)] = []) -> WireValue {
            .object(WireObject([("type", .string(type))] + fields))
        }
        func object(_ fields: [(String, WireValue)]) -> WireValue {
            schema("object", [
                ("properties", .object(WireObject(fields))),
                ("required", .array(fields.map { .string($0.0) })),
                ("additionalProperties", .bool(false)),
            ])
        }
        let id = schema(
            "string", evidenceIds.map { $0.isEmpty ? [] : [("enum", .array($0.map(WireValue.string)))] } ?? [])
        func ids(_ minimum: Int) -> (String, WireValue) {
            ("evidenceIds", schema("array", [("items", id), ("minItems", .int(minimum))]))
        }
        // Without evidence there is nothing to cite, so nothing to state either.
        let bound: [(String, WireValue)] = evidenceIds?.isEmpty == true ? [("maxItems", .int(0))] : []
        let statements = schema("array", [("items", object([("text", schema("string")), ids(1)]))] + bound)
        let texts = schema("array", [("items", schema("string"))])
        return object([
            ("status", schema("string", [("enum", .array(answerStates.map(WireValue.string)))])),
            ("summary", schema("string")),
            ("facts", statements), ("calculations", statements), ("interpretations", statements),
            ("assumptions", texts), ("missingInformation", texts),
            ("conflicts", schema("array", [("items", object([("description", schema("string")), ids(2)]))] + bound)),
        ])
    }

    private static let answerStates = ["complete", "qualified", "abstained", "partial"]

    /// The system instruction of the synthesis.
    static let synthesisInstruction = """
        Answer the question from the supplied evidence only, in the requested language (en is English, nl is Dutch). \
        Return only one JSON object that matches this JSON schema: \(answerSchema(evidenceIds: nil).jsonText) \
        Every item of facts, calculations, interpretations and conflicts cites ids of the supplied evidence. \
        Say in missingInformation what the evidence does not show, and name cut or failed evidence there. \
        The status is complete, qualified (with reservations), abstained (the evidence cannot answer) or partial.
        """

    /// `analysisReferenceFromSteps`.
    static func analysisReferenceFromSteps(_ rows: [AiInvestigationRepository.Step]) -> WireValue? {
        let completed = rows.first { [savedAnalysisStep, retryId(savedAnalysisStep)].contains($0.stepId) && $0.state == "completed" }  // lint:allow string-literal-compare the TS literals, compared as recorded
        guard let data = AiInvestigationRepository.field(completed?.result, "data") else { return nil }
        let object = data.objectValue ?? WireObject()
        guard let id = object["id"] else { return nil }
        let version = object["version"]?.numberValue ?? 0
        return .object(WireObject([
            ("id", .string(MacroCatalog.valueText(id))),
            ("version", .number(version)),
        ]))
    }

    /// `fallbackAnswer`: the abstained or partial answer without a model synthesis.
    static func fallbackAnswer(
        depth: String, language: String, rows: [AiInvestigationRepository.Step], error: (any Error)?
    ) -> WireValue {
        let evidence = evidenceFromSteps(rows)
        let dutch = language == "nl"  // lint:allow string-literal-compare the TS literals, compared as recorded
        let missing =
            errorProperty(error, "message")?.stringValue
            ?? (dutch
                ? "Een geldig gestructureerd modelantwoord is niet beschikbaar."
                : "A valid structured model response is unavailable.")
        return .object(WireObject([
            ("schemaVersion", .int(1)),
            ("status", .string(evidence.isEmpty ? "abstained" : "partial")),
            ("depth", .string(depth)),
            ("language", .string(language)),
            (
                "summary",
                .string(
                    evidence.isEmpty
                        ? (dutch
                            ? "Er is onvoldoende geverifieerd bewijs om deze vraag te beantwoorden."
                            : "There is not enough verified evidence to answer this question.")
                        : (dutch
                            ? "Er is bewijs verzameld, maar het gekozen model gaf geen geldige gestructureerde synthese terug."
                            : "Evidence was collected, but the selected model did not return a valid structured synthesis."))
            ),
            ("facts", .array([])),
            ("calculations", .array([])),
            ("interpretations", .array([])),
            ("assumptions", .array([])),
            ("missingInformation", .array([.string(missing)])),
            ("conflicts", .array([])),
            ("evidence", .array(evidence)),
            ("analysisReference", analysisReferenceFromSteps(rows) ?? .null),
        ]))
    }

    /// `aiAnswerSchema.parse`: the strict answer schema with its defaults applied, the
    /// evidence ids cross-checked; nil when the value fails any check. The defaults are the
    /// parsed output's own (`sourceDate`, `excerpt`, `available` present as zod writes them).
    static func parseAnswer(_ value: WireValue) -> WireValue? {
        guard let object = value.objectValue else { return nil }
        guard Set(object.keys) == Set([
            "schemaVersion", "status", "depth", "language", "summary", "facts", "calculations",
            "interpretations", "assumptions", "missingInformation", "conflicts", "evidence",
            "analysisReference",
        ]) else { return nil }
        guard object["schemaVersion"] == .int(1),
            answerStates.contains(object["status"]?.stringValue ?? ""),
            ["quick", "detailed"].contains(object["depth"]?.stringValue ?? ""),
            ["en", "nl"].contains(object["language"]?.stringValue ?? "")
        else { return nil }
        guard let summary = object["summary"]?.stringValue,
            !summary.isEmpty, summary.utf16.count <= 12000
        else { return nil }
        func evidenceIds(_ entry: WireValue, minimum: Int) -> [String]? {
            guard let fields = entry.objectValue, let text = fields["text"]?.stringValue,
                !text.isEmpty, text.utf16.count <= 2000,
                case .array(let ids)? = fields["evidenceIds"],
                ids.count >= minimum, ids.count <= 20,
                ids.allSatisfy({ $0.stringValue != nil })
            else { return nil }
            return ids.compactMap(\.stringValue)
        }
        func sections(_ key: String) -> [[String]]? {
            guard case .array(let entries)? = object[key], entries.count <= 100 else { return nil }
            var out: [[String]] = []
            for entry in entries {
                guard let ids = evidenceIds(entry, minimum: 1) else { return nil }
                out.append(ids)
            }
            return out
        }
        guard let facts = sections("facts"), let calculations = sections("calculations"),
            let interpretations = sections("interpretations")
        else { return nil }
        guard case .array(let assumptions)? = object["assumptions"], assumptions.count <= 50,
            assumptions.allSatisfy({ value in
                guard let text = value.stringValue, !text.isEmpty, text.utf16.count <= 1000 else { return false }
                return true
            })
        else { return nil }
        guard case .array(let missing)? = object["missingInformation"], missing.count <= 50,
            missing.allSatisfy({ value in
                guard let text = value.stringValue, !text.isEmpty, text.utf16.count <= 1000 else { return false }
                return true
            })
        else { return nil }
        guard case .array(let conflicts)? = object["conflicts"], conflicts.count <= 50 else { return nil }
        var conflictIds: [String] = []
        for conflict in conflicts {
            guard let fields = conflict.objectValue,
                let description = fields["description"]?.stringValue,
                !description.isEmpty, description.utf16.count <= 2000,
                case .array(let ids)? = fields["evidenceIds"],
                ids.count >= 2, ids.count <= 20,
                ids.allSatisfy({ $0.stringValue != nil })
            else { return nil }
            conflictIds.append(contentsOf: ids.compactMap(\.stringValue))
        }
        guard case .array(let evidence)? = object["evidence"], evidence.count <= 200 else { return nil }
        var known: Set<String> = []
        for entry in evidence {
            guard let fields = entry.objectValue,
                Set(fields.keys) == Set([
                    "id", "kind", "label", "sourceDate", "locator", "excerpt", "available",
                ]),
                let id = fields["id"]?.stringValue, !id.isEmpty, id.utf16.count <= 160,
                [
                    "calculation", "analysis", "document", "web", "research-service",
                ].contains(fields["kind"]?.stringValue ?? ""),
                let label = fields["label"]?.stringValue, !label.isEmpty, label.utf16.count <= 300,
                let locator = fields["locator"]?.stringValue, !locator.isEmpty, locator.utf16.count <= 1000
            else { return nil }
            if let sourceDate = fields["sourceDate"], sourceDate != .null {
                guard let text = sourceDate.stringValue, text.utf16.count <= 40 else { return nil }
            }
            if let excerpt = fields["excerpt"], excerpt != .null {
                guard let text = excerpt.stringValue, text.utf16.count <= 2000 else { return nil }
            }
            guard case .bool? = fields["available"] else { return nil }
            known.insert(id)
        }
        let referenced = (facts + calculations + interpretations).flatMap { $0 } + conflictIds
        guard referenced.allSatisfy({ known.contains($0) }) else { return nil }
        guard let analysisReference = object["analysisReference"] else { return nil }
        if analysisReference != .null {
            guard let reference = analysisReference.objectValue,
                reference["id"]?.stringValue != nil,
                let version = reference["version"]?.numberValue, version > 0, version.rounded() == version
            else { return nil }
        }
        return .object(object)
    }

    /// `parseModelAnswer`: what the model wrote, with the evidence and the fields Vision knows
    /// itself, or the fallback answer when the text has no usable answer. A list the model left out
    /// is an empty one.
    static func parseModelAnswer(
        _ text: String, depth: String, language: String, rows: [AiInvestigationRepository.Step]
    ) -> WireValue {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start <= end,
            let parsed = WireValue.parse(String(text[start...end]))
        else {
            return fallbackAnswer(depth: depth, language: language, rows: rows, error: nil)
        }
        if let input = parsed.objectValue {
            var object = WireObject([
                ("schemaVersion", .int(1)), ("status", input["status"] ?? .null),
                ("depth", .string(depth)), ("language", .string(language)),
                ("summary", input["summary"] ?? .null),
            ])
            for key in ["facts", "calculations", "interpretations", "assumptions", "missingInformation", "conflicts"] {
                let list = input[key]
                object[key] = list == nil || list == .null ? .array([]) : list
            }
            object["evidence"] = .array(evidenceFromSteps(rows))
            object["analysisReference"] = analysisReferenceFromSteps(rows) ?? .null
            if let answer = parseAnswer(.object(object)) {
                return answer
            }
        }
        return fallbackAnswer(depth: depth, language: language, rows: rows, error: nil)
    }

    /// `resolveProviderAnswer`: the checkpointed answer when one exists, else the synthesis
    /// generation, its parse and its checkpoint write.
    func resolveProviderAnswer(
        job: AiInvestigationRepository.Job?, request: Request, rows: [AiInvestigationRepository.Step],
        messages: [WireValue]
    ) async throws -> WireValue {
        if let stored = AiInvestigationRepository.field(job?.checkpoint, "providerResult") {
            guard let answer = Self.parseAnswer(stored) else { throw Failure.jobNotFound }
            return answer
        }
        let evidenceIds = Self.evidenceFromSteps(rows).compactMap { $0.objectValue?["id"]?.stringValue }
        let response = try await generate(request, messages, format: Self.answerSchema(evidenceIds: evidenceIds))
        let answer = Self.parseModelAnswer(
            response.text, depth: request.depth, language: request.language, rows: rows)
        guard let job else { throw Failure.jobNotFound }
        let stored = try await database.run { session in
            try AiInvestigationRepository.setProviderResult(session, id: job.id, result: answer)
        }
        guard stored else { throw Failure.cancelled }
        return answer
    }

    // MARK: - The job runner

    func job(_ id: String) async throws -> AiInvestigationRepository.Job? {
        try await database.run { session in try AiInvestigationRepository.getJob(session, id: id) }
    }

    private func steps(of id: String) async throws -> [AiInvestigationRepository.Step] {
        try await database.run { session in
            try AiInvestigationRepository.getSteps(session, id: id).map(\.step)
        }
    }

    /// The messages of one model pass: the system instruction and the user JSON payload.
    private static func messages(_ system: String, _ payload: WireObject) -> [WireValue] {
        [
            .object(WireObject([("role", .string("system")), ("content", .string(system))])),
            .object(WireObject([("role", .string("user")), ("content", .string(WireValue.object(payload).jsonText))])),
        ]
    }

    /// The runs of this process, by database and job id. A second start of a running job waits for
    /// the first instead of starting duplicate model work that could also write the final state
    /// (Astra report 10 #8), and a cancel stops the model call it waits for.
    private static let runs = Mutex<[String: (token: UUID, task: Task<Void, Never>)]>([:])

    private var runPrefix: String { "\(ObjectIdentifier(database).hashValue)|" }

    /// `runInvestigationJob` beside its caller, as the Bun backend's background task: the routes
    /// answer at once, and the screen follows and cancels the job while it runs (A13-7). The run
    /// belongs to the database file it started on (ADR-286).
    func start(id: String, skipAttemptedExternal: Bool = false) async {
        await database.epoch.pin {
            let key = runPrefix + id
            let token = UUID()
            Self.runs.withLock { runs in
                let earlier = runs[key]?.task
                let task = Task(priority: .utility) {
                    await earlier?.value
                    do {
                        try await run(id: id, skipAttemptedExternal: skipAttemptedExternal)
                    } catch {
                        await fail(id: id, error)
                    }
                    Self.runs.withLock { if $0[key]?.token == token { $0[key] = nil } }
                }
                runs[key] = (token, task)
            }
        }
    }

    /// Ends the job of a run that threw, so that nobody waits for it. A run of a replaced database,
    /// or of a job that was deleted, has nothing to end.
    private func fail(id: String, _ error: any Error) async {
        DiagnosticLog.shared.failure("investigation run", error)
        let failure = WireObject([
            ("code", .string("INVESTIGATION_FAILED")), ("message", .string(failureText(error))),
        ])
        await DiagnosticLog.shared.attempt("end the failed investigation") {
            try await database.run {
                try AiInvestigationRepository.finishJob(
                    $0, id: id, state: "failed", result: nil, error: .object(failure))
            }
        }
    }

    /// Waits for the runs on this database, for a caller that reads the finished jobs.
    func finishRuns() async {
        for run in Self.runs.withLock({ runs in runs.filter { $0.key.hasPrefix(runPrefix) }.map(\.value.task) }) {
            await run.value
        }
    }

    /// `runInvestigationJob`: the plan, the steps, the retries and the synthesis, until the
    /// job lands in a terminal state.
    @discardableResult
    private func run(
        id: String, skipAttemptedExternal: Bool
    ) async throws -> AiInvestigationRepository.Job? {
        guard var job = try await self.job(id) else { throw Failure.jobNotFound }
        // A resume queues the job again, so a job in any other state has nothing left to run.
        guard ["queued", "running"].contains(job.state) else { return job }
        let request: Request
        do {
            request = try await withWholePeriod(try Request.fromJob(job))
        } catch let failure as BackendHTTPError {
            throw failure
        }
        var plan: WireValue
        if let stored = job.plan {
            plan = stored
        } else {
            let baseline = Self.planInvestigation(request)
            if baseline.objectValue?["ambiguity"]?.objectValue?["material"] == .bool(true) {
                return try await database.run { session in
                    try AiInvestigationRepository.setWaiting(session, id: id, plan: baseline)
                }
            }
            if request.depth == "quick" {  // lint:allow string-literal-compare the TS literals, compared as recorded
                var object = baseline.objectValue ?? WireObject()
                var assumptions = object["assumptions"]?.arrayValue ?? []
                assumptions.append(
                    .string("Quick mode used the deterministic bounded plan to avoid an extra local model pass."))
                object["assumptions"] = .array(assumptions)
                plan = .object(object)
            } else {
                do {
                    let candidates = WireObject([
                        ("question", .string(request.question)),
                        (
                            "candidates",
                            .array(
                                (baseline.objectValue?["steps"]?.arrayValue ?? []).map { step in
                                    .object(WireObject([
                                        ("id", step.objectValue?["id"] ?? .null),
                                        ("purpose", step.objectValue?["purpose"] ?? .null),
                                        ("dependsOn", step.objectValue?["dependsOn"] ?? .null),
                                    ]))
                                })
                        ),
                    ])
                    let planning = try await generate(
                        request,
                        Self.messages(
                            "Return JSON only as {stepIds:string[]}. Prioritize supplied candidate step ids. Do not answer the question, emit SQL, or invent tools.",
                            candidates))
                    plan = Self.applyPlannerOrdering(planning.text, baseline, planning.provider)
                } catch {
                    let code = Self.errorProperty(error, "code")?.stringValue ?? "PLANNER_FAILED"
                    var object = baseline.objectValue ?? WireObject()
                    var assumptions = object["assumptions"]?.arrayValue ?? []
                    assumptions.append(
                        .string(
                            "Model planning was unavailable (\(code)); Vision used the inspectable bounded plan."))
                    object["assumptions"] = .array(assumptions)
                    plan = .object(object)
                }
            }
        }
        let chosenPlan = plan
        guard let running = try await database.run({ session in
            try AiInvestigationRepository.setPlan(session, id: id, plan: chosenPlan)
        }) else {
            return try await self.job(id)
        }
        job = running
        let planSteps = plan.objectValue?["steps"]?.arrayValue ?? []
        try await database.run { session in
            try AiInvestigationRepository.seedSteps(
                session, id: id, stepIds: planSteps.compactMap { $0.objectValue?["id"]?.stringValue })
        }
        let priorRows = try await steps(of: id)
        let budget = AiChatTools.Context.Budget()
        budget.restore(
            searches: priorRows.filter { $0.stepId == "web" }.reduce(0) { $0 + $1.attempt },  // lint:allow string-literal-compare the TS literals, compared as recorded
            pages: priorRows.filter { $0.stepId.hasPrefix("web-page-") }.reduce(0) { $0 + $1.attempt })
        if let cancelled = try await executeSteps(
            id: id, steps: planSteps, request: request, budget: budget,
            skipAttemptedExternal: skipAttemptedExternal)
        {
            return cancelled
        }
        var stepRows = try await steps(of: id)
        let hasRetrySteps = planSteps.contains {
            $0.objectValue?["id"]?.stringValue?.hasPrefix("retry-") == true
        }
        if request.depth == "detailed", stepRows.contains(where: { $0.state == "failed" }), !hasRetrySteps {  // lint:allow string-literal-compare the TS literals, compared as recorded
            do {
                let candidates = stepRows.filter { $0.state == "failed" }.map { step in  // lint:allow string-literal-compare the TS literals, compared as recorded
                    WireValue.object(WireObject([
                        ("id", .string(step.stepId)),
                        ("error", step.error ?? .null),
                    ]))
                }
                if !candidates.isEmpty {
                    let inspection = try await generate(
                        request,
                        Self.messages(
                            "Inspect the failed local evidence steps. Return JSON only as {stepIds:string[]} with at most three candidate ids worth retrying once. Do not answer the question and do not select external or web steps.",
                            WireObject([
                                ("question", .string(request.question)),
                                ("candidates", .array(candidates)),
                                (
                                    "collectedEvidence",
                                    .array(
                                        Self.evidenceFromSteps(stepRows).map { item in
                                            .object(WireObject([
                                                ("id", item.objectValue?["id"] ?? .null),
                                                ("label", item.objectValue?["label"] ?? .null),
                                            ]))
                                        })),
                            ])))
                    let revised = Self.buildRetryPlan(plan, stepRows, Self.selectedStepIds(inspection.text))
                    let revisedSteps = revised.objectValue?["steps"]?.arrayValue ?? []
                    if revisedSteps.count > planSteps.count {
                        let retrySteps = Array(revisedSteps.dropFirst(planSteps.count))
                        plan = revised
                        // Together, so a resumed run never finds steps its stored plan does not have.
                        try await database.run { session in
                            try session.transaction {
                                _ = try AiInvestigationRepository.setPlan(session, id: id, plan: revised)
                                try AiInvestigationRepository.seedSteps(
                                    session, id: id, stepIds: retrySteps.compactMap {
                                        $0.objectValue?["id"]?.stringValue
                                    })
                            }
                        }
                        if let cancelled = try await executeSteps(
                            id: id, steps: retrySteps, request: request, budget: budget,
                            skipAttemptedExternal: skipAttemptedExternal)
                        {
                            return cancelled
                        }
                        stepRows = try await steps(of: id)
                    }
                }
            } catch {
                // A failed inspection pass does not discard already collected evidence.
            }
        }
        let rows = stepRows
        do {
            let evidence = Self.evidenceForModel(stepRows, room: await evidenceRoom(request))
            let synthesis = WireObject([
                ("question", .string(request.question)),
                ("depth", .string(request.depth)),
                ("language", .string(request.language)),
                ("evidence", .array(evidence)),
                (
                    "failedSteps",
                    .array(
                        Self.failures(stepRows).map { step in
                            .object(WireObject([
                                ("id", .string(step.stepId)),
                                ("error", step.error ?? .null),
                            ]))
                        })),
            ])
            let answer = try await resolveProviderAnswer(
                job: try await self.job(id), request: request, rows: stepRows,
                messages: Self.messages(Self.synthesisInstruction, synthesis))
            let state = !Self.failures(stepRows).isEmpty
                || answer.objectValue?["status"]?.stringValue == "partial"  // lint:allow string-literal-compare the TS literals, compared as recorded
                ? "partial" : "completed"
            return try await database.run { session in
                try AiInvestigationRepository.finishJob(
                    session, id: id, state: state, result: try Self.noted(session, answer, request, rows),
                    error: nil)
            }
        } catch {
            if let current = try await self.job(id), current.cancelRequestedAt != nil {
                return try await database.run { session in
                    try AiInvestigationRepository.finishJob(
                        session, id: id, state: "cancelled", result: nil,
                        error: WireValue.object(WireObject([("code", .string("CANCELLED"))])))
                }
            }
            let caught = error
            let failure = WireValue.object(WireObject([
                ("code", Self.errorProperty(caught, "code") ?? .string("SYNTHESIS_FAILED")),
                ("message", Self.errorProperty(caught, "message") ?? .null),
            ]))
            let fallback = Self.fallbackAnswer(
                depth: request.depth, language: request.language, rows: stepRows, error: caught)
            let state = stepRows.contains(where: { $0.state == "completed" }) ? "partial" : "failed"  // lint:allow string-literal-compare the TS literals, compared as recorded
            return try await database.run { session in
                try AiInvestigationRepository.finishJob(
                    session, id: id, state: state, result: try Self.noted(session, fallback, request, rows),
                    error: failure)
            }
        }
    }

    /// The answer with what Vision itself knows to be missing: documents that hold none of the
    /// question's words (A13-4), and the web search of a job from before it was withdrawn (A13-9).
    private static func noted(
        _ session: BackendSession, _ answer: WireValue, _ request: Request, _ rows: [AiInvestigationRepository.Step]
    ) throws -> WireValue {
        let dutch = request.language == "nl"  // lint:allow string-literal-compare the TS literals, compared as recorded
        var notes: [String] = []
        let searched = rows.last {
            [documentsStep, retryId(documentsStep)].contains($0.stepId) && $0.state == "completed"  // lint:allow string-literal-compare the TS literals, compared as recorded
        }
        if AiInvestigationRepository.field(searched?.result, "data")?.arrayValue?.isEmpty == true,
            try session.row("SELECT 1 AS found FROM ai_research_documents WHERE extraction_status = 'ready' LIMIT 1") != nil
        {
            notes.append(
                dutch
                    ? "Geen passage in je documenten past bij deze vraag."
                    : "No passage in your documents matches this question.")
        }
        if request.researchMode == "public-web" {  // lint:allow string-literal-compare the TS literals, compared as recorded
            notes.append(
                dutch
                    ? "Openbaar zoeken op het web is niet beschikbaar in Vision."
                    : "Public web search is not available in Vision.")
        }
        guard !notes.isEmpty, var object = answer.objectValue else { return answer }
        let missing = object["missingInformation"]?.arrayValue ?? []
        object["missingInformation"] = .array(Array((notes.map(WireValue.string) + missing).prefix(50)))
        return .object(object)
    }

    /// The request with both ends of its period. With one of the two dates the plan would leave the
    /// period out and answer about today (A13-20): the end is today, the start the first day with data.
    private func withWholePeriod(_ request: Request) async throws -> Request {
        guard (request.dateFrom == nil) != (request.dateTo == nil), var scope = request.scope.objectValue else {
            return request
        }
        if let from = request.dateFrom {
            let today = try await database.run { $0.today() }
            scope["dateTo"] = .string(max(from, today))
        } else if let to = request.dateTo {
            let first = try await database.run { session in
                try session.row(
                    """
                    SELECT MIN(day) AS "day::date" FROM (
                      SELECT MIN(date) AS day FROM transactions WHERE is_active = 1
                      UNION ALL SELECT MIN(date) FROM portfolio_transactions
                    ) days
                    """)?.optionalText("day::date")
            }
            scope["dateFrom"] = .string(min(first ?? to, to))
        }
        var whole = request
        whole.scope = .object(scope)
        return whole
    }

    // MARK: - The route services

    /// `createInvestigation`: the queued row; the route starts the run beside it.
    func create(_ request: Request) async throws -> AiInvestigationRepository.Job {
        try await database.run { session in
            try AiInvestigationRepository.createJob(session, request: request)
        }
    }

    /// `getInvestigation`: the job with its steps.
    func get(id: String) async throws -> (job: AiInvestigationRepository.Job, steps: JSONValue)? {
        try await database.run { session -> (job: AiInvestigationRepository.Job, steps: JSONValue)? in
            guard let job = try AiInvestigationRepository.getJob(session, id: id) else { return nil }
            return (
                job,
                AiInvestigationRepository.stepsJSON(
                    try AiInvestigationRepository.getSteps(session, id: id))
            )
        }
    }

    /// `cancelInvestigation`: a run in progress stops at its model call and ends as cancelled.
    func cancel(id: String) async throws -> AiInvestigationRepository.Job? {
        let job = try await database.run { session in
            try AiInvestigationRepository.requestCancel(session, id: id)
        }
        if let run = Self.runs.withLock({ $0[runPrefix + id] }) {
            run.task.cancel()
        } else if job?.state == "running" {  // lint:allow string-literal-compare the TS literals, compared as recorded
            // The app quit during this run, so nothing is left to notice the request.
            return try await database.run { session in
                try AiInvestigationRepository.finishJob(
                    session, id: id, state: "cancelled", result: nil, error: nil)
            }
        }
        return job
    }

    /// `deleteInvestigation`.
    func delete(id: String) async throws -> Bool {
        let deleted = try await database.run { session in
            try AiInvestigationRepository.deleteJob(session, id: id)
        }
        if deleted { Self.runs.withLock { $0[runPrefix + id] }?.task.cancel() }
        return deleted
    }

    /// `resumeInvestigation`: the waiting guards, the scope-change guard, the retryable-step
    /// reset. Returns the row as it waits for the run.
    func resume(
        id: String, clarification: String?, scope: WireValue?
    ) async throws -> AiInvestigationRepository.Job? {
        guard var job = try await self.job(id) else { return nil }
        if job.state == "waiting" {  // lint:allow string-literal-compare the TS literals, compared as recorded
            guard let clarification else { throw Failure.clarificationRequired }
            let storedScope =
                scope ?? AiInvestigationRepository.field(job.scope, "scope") ?? job.scope ?? .object(WireObject())
            let resolved = try Self.parseScope(storedScope)
            guard resolved.objectValue?["dateFrom"]?.stringValue != nil,
                resolved.objectValue?["dateTo"]?.stringValue != nil
            else { throw Failure.comparisonScopeRequired }
            guard
                let waiting = try await database.run({ session in
                    try AiInvestigationRepository.resolveWaiting(
                        session, id: id, clarification: clarification, scope: resolved)
                })
            else {
                throw Failure.jobNoLongerWaiting
            }
            job = waiting
        } else if let scope {
            let supplied = try Self.parseScope(scope)
            let stored = try Self.parseScope(
                AiInvestigationRepository.field(job.scope, "scope") ?? job.scope ?? .object(WireObject()))
            if supplied.jsonText != stored.jsonText { throw Failure.scopeChangeRequiresNewJob }
        }
        if ["partial", "failed"].contains(job.state) {
            let refreshIds = (job.plan?.objectValue?["steps"]?.arrayValue ?? [])
                .compactMap { step -> String? in
                    guard let tool = step.objectValue?["tool"]?.stringValue,
                        Self.locallyRetryableTools.contains(tool),
                        let id = step.objectValue?["id"]?.stringValue
                    else { return nil }
                    return id
                }
            let requeued = try await database.run { session in
                try session.transaction {
                    _ = try AiInvestigationRepository.resetSteps(session, id: id, stepIds: refreshIds)
                    return try AiInvestigationRepository.requeue(session, id: id)
                }
            }
            if let requeued { job = requeued }
        }
        return job
    }

    /// `aiInvestigationScopeSchema.parse`: the parsed scope, or the same 400 a route parse
    /// throws (the resume of a malformed scope is the zod parse the service runs).
    private static func parseScope(_ value: WireValue) throws -> WireValue {
        switch scopeSchema.parse(value) {
        case .failure(let failure):
            throw BackendHTTPError.validation(failure.message)
        case .success(let parsed):
            return parsed ?? .object(WireObject())
        }
    }
}
