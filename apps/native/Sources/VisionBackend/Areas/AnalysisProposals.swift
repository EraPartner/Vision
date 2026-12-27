import Foundation
import VisionNativeCore

/// `previewAnalysisProposal` and `applyAnalysisProposal` of
/// `services/aiAnalysisProposalService.ts`: the RFC 6902-like edit a local model
/// proposes, previewed against the saved analysis's editable shape and applied through
/// the update the saved writes port serves. `generateAnalysisProposal` asks the local model
/// for the proposal (`registerGenerate`, once the AI stack exists) and previews it.
///
/// The proposal schema is `aiAnalysisEditProposalSchema` of `@vision/types/aiResearch`:
/// a strict object whose operations name `/name`, `/parameters`, `/charts` or
/// `/querySpec` paths. The pointer walk is the TypeScript one: every hop must exist
/// (own keys only), the forbidden prototype properties are refused, an array index must
/// be in range, `-` appends, and `replace` needs the key to exist.
enum AnalysisProposals {
    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.PreviewAnalysisProposal.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await database.run { session in
                do { return try preview(session, body: body) } catch {
                    throw AnalysisExecutionArea.inputError(error)
                }
            }
        }
        backend.serve(OpenAPIOperations.ApplyAnalysisProposal.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await database.run { session in
                do { return try applyProposal(session, body: body) } catch {
                    throw AnalysisExecutionArea.inputError(error)
                }
            }
        }
    }

    /// A proposal's own operation.
    struct Operation {
        let name: String
        let path: String
        let value: WireValue?
    }

    /// The parsed proposal: the echoed body (the schema is strict, so the echo is the
    /// parse) with its own fields read out.
    struct Proposal {
        let savedAnalysisId: String  // lint:allow raw-id the TypeScript contract's own saved-analysis, source and pointer spellings
        let baseVersion: Int
        let operations: [Operation]
        let echo: JSONValue
    }

    /// `aiAnalysisEditProposalSchema`: the field issues `parseInput` raises, in the
    /// schema's declaration order.
    static func parse(_ body: WireValue) throws -> Proposal {
        guard case .object(let keys) = body else {
            throw SavedAnalysesArea.routeValidation(
                "body", "Invalid input: expected object, received \(body.validationTypeName)")
        }
        if keys["schemaVersion"] != .number(1) {
            throw SavedAnalysesArea.routeValidation("schemaVersion", "Invalid input: expected 1")
        }
        guard case .string(let savedAnalysisId)? = keys["savedAnalysisId"], !savedAnalysisId.isEmpty else {
            throw SavedAnalysesArea.routeValidation(
                "savedAnalysisId",
                "Invalid input: expected string, received \(keys["savedAnalysisId"]?.validationTypeName ?? "undefined")")
        }
        guard case .number(let baseVersion)? = keys["baseVersion"],
            baseVersion == baseVersion.rounded(), baseVersion > 0
        else {
            throw SavedAnalysesArea.routeValidation(
                "baseVersion",
                "Invalid input: expected number, received \(keys["baseVersion"]?.validationTypeName ?? "undefined")")
        }
        // Zod counts UTF-16 units: UTF-8 bytes refused a valid non-ASCII rationale (Astra
        // audit-102 #69).
        guard case .string(let rationale)? = keys["rationale"], (1...2000).contains(rationale.utf16.count) else {
            throw SavedAnalysesArea.routeValidation("rationale", "Invalid input: expected string")
        }
        guard case .array(let rawOperations)? = keys["operations"], (1...30).contains(rawOperations.count) else {
            throw SavedAnalysesArea.routeValidation(
                "operations", "Too small: expected array to have >=1 items")
        }
        var operations: [Operation] = []
        for (index, raw) in rawOperations.enumerated() {
            guard case .object(let entry) = raw,
                let name = entry["op"]?.stringValue, ["add", "replace", "remove"].contains(name)
            else {
                throw SavedAnalysesArea.routeValidation(
                    "operations.\(index).op",
                    "Invalid option: expected one of \"add\"|\"replace\"|\"remove\"")
            }
            guard case .string(let path)? = entry["path"], isAllowedPath(path) else {
                throw SavedAnalysesArea.routeValidation(
                    "operations.\(index).path",
                    "Invalid string: must match pattern /^\\/(name|parameters|charts|querySpec)(\\/.*)?$/")
            }
            guard hasItsValue(name, entry) else {
                throw SavedAnalysesArea.routeValidation(
                    "operations.\(index).value", "Invalid input: an add or replace operation needs a value")
            }
            operations.append(Operation(name: name, path: path, value: entry["value"]))
        }
        return Proposal(
            savedAnalysisId: savedAnalysisId, baseVersion: Int(baseVersion), operations: operations,
            echo: body.envelopeValue)
    }

    /// Only `remove` works without a value: read as null, a missing one emptied the field.
    private static func hasItsValue(_ name: String, _ operation: WireObject) -> Bool {
        operation["value"] != nil || name == "remove"  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
    }

    /// `/^\/(name|parameters|charts|querySpec)(\/.*)?$/`.
    private static func isAllowedPath(_ path: String) -> Bool {
        let roots = ["name", "parameters", "charts", "querySpec"]
        var text = Substring(path)
        guard text.hasPrefix("/") else { return false }
        text = text.dropFirst()
        let head = text.prefix { $0 != "/" }
        guard roots.contains(String(head)) else { return false }
        _ = text.dropFirst(head.count)
        return true
    }

    // MARK: - The editable shape

    /// `visualPlanFromSource`: the plan the definition's source compiles again.
    private static func visualPlan(from source: WireObject) -> WireValue {
        var plan = WireObject()
        plan["datasetId"] = source["datasetId"] ?? .null
        var fields: [WireValue] = []
        var measures: [WireValue] = []
        for entry in source["select"]?.arrayValue ?? [] {
            guard case .object(let select) = entry else { continue }
            switch select["source"] {
            case .object(let reference) where reference["kind"]?.stringValue == "field":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                fields.append(.string(select["id"]?.stringValue ?? ""))
            case .object(let reference) where reference["kind"]?.stringValue == "metric":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                measures.append(.string(select["id"]?.stringValue ?? ""))
            case nil, .null?, .bool?, .number?, .string?, .array?, .object?: break
            }
        }
        plan["fields"] = .array(fields)
        plan["measures"] = .array(measures)
        plan["groups"] = source["groupBy"] ?? .array([])
        plan["joins"] = .array(
            (source["joins"]?.arrayValue ?? []).compactMap { join in
                join.objectValue?["pathId"] ?? .null
            })
        var filters: [WireValue] = []
        for filter in source["filters"]?.arrayValue ?? [] {
            guard case .object(let entry) = filter,
                case .object(let left)? = entry["left"]
            else { continue }
            var json = WireObject()
            let column = left["columnId"]?.stringValue ?? ""
            json["fieldId"] = .string(
                // A joined account column only (Astra audit-102 #62).
                left["datasetId"]?.stringValue == "accounts" && source["datasetId"]?.stringValue != "accounts"  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                    ? "account.\(column)" : column)
            json["operator"] = entry["operator"] ?? .null
            if case .object(let right)? = entry["right"], right["kind"]?.stringValue == "literal" {  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                json["value"] = right["value"] ?? .null
            }
            filters.append(.object(json))
        }
        plan["filters"] = .array(filters)
        plan["orderBy"] = .array(
            (source["orderBy"]?.arrayValue ?? []).map { sort in
                var json = WireObject()
                json["id"] = sort.objectValue?["outputId"] ?? .null
                json["direction"] = sort.objectValue?["direction"] ?? .null
                return .object(json)
            })
        plan["limit"] = source["limit"] ?? .null
        return .object(plan)
    }

    /// `querySpecFromDefinition`: the source back as the update's querySpec. The plan of a financial
    /// report also names its stored period, currency and cost basis, as the app's own plan does.
    private static func querySpec(from definition: WireValue, financial: WireObject?) -> WireValue {
        guard case .object(let keys) = definition, let source = keys["source"]?.objectValue else {
            return .null
        }
        if source["kind"]?.stringValue == "custom-sql" {  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
            var spec = WireObject()
            spec["mode"] = .string("sql")
            spec["sql"] = source["text"] ?? .null
            spec["datasetIds"] = source["datasetIds"] ?? .array([])
            spec["columns"] = keys["expectedResult"].flatMap { $0["columns"] } ?? .array([])
            if let origin = source["visualOrigin"]?.objectValue {
                spec["visualOrigin"] = visualPlan(from: origin)
            }
            return .object(spec)
        }
        var spec = WireObject()
        spec["mode"] = .string("visual")
        var plan = visualPlan(from: source).objectValue ?? WireObject()
        if AnalysisFinancialDatasets.isFinancialDataset(plan["datasetId"]?.stringValue) {
            for key in SavedAnalysesArea.financialPlanKeys {
                if let value = financial?[key], value != .null { plan[key] = value }
            }
        }
        spec["plan"] = .object(plan)
        return .object(spec)
    }

    /// `editable`: the saved analysis as the model edits it.
    static func editable(_ saved: SavedAnalysesArea.SavedJSON) -> WireValue {
        var json = WireObject()
        json["name"] = .string(saved.name)
        json["workspace"] = .string(saved.workspace)
        json["querySpec"] = querySpec(
            from: saved.definition, financial: saved.parameters.objectValue?["financialPlan"]?.objectValue)
        json["parameters"] = saved.parameters
        json["charts"] = saved.charts
        json["refreshMode"] = .string(saved.refreshMode)
        json["sourceReferences"] = saved.sourceReferences
        return .object(json)
    }

    // MARK: - The pointer walk

    /// `applyOperations`: the cloned shape with every operation applied, or the
    /// service's plain error.
    static func apply(_ value: WireValue, _ operations: [Operation]) throws -> WireValue {
        var result = clone(value)
        for operation in operations {
            // Empty segments are keys too, as Bun's `split("/")` keeps them: dropping them
            // made `/a//b` name another object (Astra audit-102 #61).
            let parts = operation.path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
                .map(String.init)
                .map { $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~") }
            if parts.contains(where: { ["__proto__", "prototype", "constructor"].contains($0) }) {
                throw VisualCompiler.Failure(message: "Proposal path contains a forbidden property")
            }
            result = try step(result, parts, operation)
        }
        return result
    }

    /// `structuredClone`: the JSON round trip of the value.
    private static func clone(_ value: WireValue) -> WireValue {
        WireValue.parse(value.jsonText) ?? .null
    }

    /// One operation at the end of `parts`, recursing through the containers.
    private static func step(_ container: WireValue, _ parts: [String], _ operation: Operation) throws -> WireValue {
        let path = operation.path
        let key = parts.last ?? ""
        if parts.count == 1 {
            if let items = container.arrayValue {
                var array = items
                if key == "-" {  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                    switch operation.name {
                    case "add":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                        array.append(operation.value ?? .null)
                    default:
                        // `-` names the slot past the end: there is nothing to remove or replace
                        // there. The TypeScript `splice(NaN)` removed the first chart (Astra
                        // audit-102 #18). Swift only.
                        throw VisualCompiler.Failure(message: "Proposal path does not exist: \(path)")
                    }
                    return .array(array)
                }
                // `add` inserts before the named position, or after the last one, and replaces nothing
                // (RFC 6902). The TypeScript service overwrote the item there. Swift only.
                let inserts = operation.name == "add"  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                try checkArrayIndex(key, array.count + (inserts ? 1 : 0), path)
                let index = Int(key) ?? 0
                switch operation.name {
                case "remove":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                    array.remove(at: index)
                case "add":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                    array.insert(operation.value ?? .null, at: index)
                default:
                    array[index] = operation.value ?? .null
                }
                return .array(array)
            }
            guard case .object(var object) = container else {
                throw VisualCompiler.Failure(message: "Proposal path does not exist: \(path)")
            }
            switch operation.name {
            case "remove":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                guard object.has(key) else {
                    throw VisualCompiler.Failure(message: "Proposal path does not exist: \(path)")
                }
                object[key] = nil
            case "add":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                object[key] = operation.value ?? .null
            default:
                guard object.has(key) else {
                    throw VisualCompiler.Failure(message: "Proposal path does not exist: \(path)")
                }
                object[key] = operation.value ?? .null
            }
            return .object(object)
        }
        // A hop before the last: `isRecord(target) && Object.hasOwn(target, part)`, which an
        // array's in-range index also passes.
        let head = parts[0]
        let rest = Array(parts.dropFirst())
        switch container {
        case .object(var object) where object.has(head):
            object[head] = try step(object[head] ?? .null, rest, operation)
            return .object(object)
        case .array(var items):
            guard head.utf8.allSatisfy({ (48...57).contains($0) }), !head.isEmpty,
                head.utf8.count == 1 || head.utf8.first != UInt8(ascii: "0"),
                let index = Int(head), index < items.count
            else {
                throw VisualCompiler.Failure(message: "Proposal path does not exist: \(path)")
            }
            items[index] = try step(items[index], rest, operation)
            return .array(items)
        case .null, .bool, .number, .string, .object:
            throw VisualCompiler.Failure(message: "Proposal path does not exist: \(path)")
        }
    }

    /// An array index must be decimal text inside the array.
    private static func checkArrayIndex(_ key: String, _ count: Int, _ path: String) throws {
        // RFC 6901: no leading zero, so `/charts/01` is not the second chart (Astra audit-102 #17).
        guard !key.isEmpty, key.utf8.allSatisfy({ (48...57).contains($0) }),
            key.utf8.count == 1 || key.utf8.first != UInt8(ascii: "0"),
            let index = Int(key), index < count
        else {
            throw VisualCompiler.Failure(message: "Proposal array index is invalid: \(path)")
        }
    }

    // MARK: - The routes

    /// `previewAnalysisProposal`: the saved analysis, the operations applied, and the
    /// definition the result builds (validated, not stored).
    static func preview(_ session: BackendSession, body: WireValue) throws -> HandlerResult {
        try preview(session, try parse(body))
    }

    /// The preview of an already parsed proposal.
    static func preview(_ session: BackendSession, _ proposal: Proposal) throws -> HandlerResult {
        let (saved, after) = try checked(session, proposal)
        guard case .object(let beforeKeys) = editable(saved) else {
            throw SavedAnalysesArea.analysisError(404, "Saved analysis not found")
        }
        return HandlerResult(
            data: .object([
                "proposal": proposal.echo,
                "before": WireValue.object(beforeKeys).envelopeValue,
                "after": after.envelopeValue,
                "baseVersion": .int(saved.version),
            ]))
    }

    /// The saved row, the editable shape and the applied operations, with the version and
    /// existence checks and the definition the result builds.
    private static func checked(
        _ session: BackendSession, _ proposal: Proposal
    ) throws -> (SavedAnalysesArea.SavedJSON, WireValue) {
        guard let saved = try SavedAnalysesArea.savedRow(session, id: proposal.savedAnalysisId) else {
            throw SavedAnalysesArea.analysisError(404, "Saved analysis not found")
        }
        guard saved.version == proposal.baseVersion else {
            throw BackendHTTPError(
                status: 409, code: "ANALYSIS_VERSION_CONFLICT",
                message: "Saved analysis changed since this proposal was created")
        }
        let before = editable(saved)
        guard case .object(let afterKeys) = settled(try apply(before, proposal.operations), before) else {
            throw VisualCompiler.Failure(
                message: "Proposal path does not exist: \(proposal.operations.first?.path ?? "")")
        }
        let formulaModel = afterKeys["parameters"]?.objectValue?["formulaModel"]
        let definition = try DefinitionContract.build(
            DefinitionContract.Input(
                definitionId: saved.definitionId, version: saved.version + 1,
                name: afterKeys["name"]?.stringValue ?? saved.name,
                workspace: afterKeys["workspace"]?.stringValue ?? saved.workspace,
                querySpec: afterKeys["querySpec"] ?? .null, parameters: afterKeys["parameters"],
                formulas: formulaModel?.objectValue?["formulas"],
                assumptions: formulaModel?.objectValue?["assumptions"]),
            timezone: session.time.timeZone.identifier, today: session.today())
        if let message = DefinitionContract.validate(definition) {
            throw SavedAnalysesArea.analysisError(400, message)
        }
        return (saved, .object(afterKeys))
    }

    /// The edited shape as the update stores it, so that the preview shows what is applied.
    ///
    /// Charts and formulas the proposal sets to null or removes are empty ones. The update reads a
    /// null or missing field as "keep the current one", so they would stay after the user applied
    /// a preview without them.
    private static func settled(_ after: WireValue, _ before: WireValue) -> WireValue {
        guard case .object(var keys) = after else { return after }
        settleFinancialPlan(&keys, before)
        if (keys["charts"] ?? .null) == .null { keys["charts"] = .array([]) }
        if case .object(var parameters)? = keys["parameters"],
            before.objectValue?["parameters"]?.objectValue?["formulaModel"]?.objectValue != nil
        {
            var model = parameters["formulaModel"]?.objectValue ?? WireObject()
            for (key, empty) in [
                ("formulas", WireValue.array([])), ("assumptions", .array([])),
                ("assumptionValues", .object(WireObject())),
            ] where (model[key] ?? .null) == .null {
                model[key] = empty
            }
            parameters["formulaModel"] = .object(model)
            keys["parameters"] = .object(parameters)
        }
        return .object(keys)
    }

    /// The period, currency and cost basis of a financial report stand both in its plan and in the
    /// parameters its runs read. A proposal that changes them in the plan changes the runs too.
    private static func settleFinancialPlan(_ keys: inout WireObject, _ before: WireValue) {
        guard var spec = keys["querySpec"]?.objectValue, var plan = spec["plan"]?.objectValue,
            AnalysisFinancialDatasets.isFinancialDataset(plan["datasetId"]?.stringValue)
        else { return }
        let old = before.objectValue?["querySpec"]?.objectValue?["plan"]?.objectValue
        var parameters = keys["parameters"]?.objectValue ?? WireObject()
        var financial = parameters["financialPlan"]?.objectValue ?? WireObject()
        for key in SavedAnalysesArea.financialPlanKeys {
            let value = plan[key].flatMap { $0 == .null ? nil : $0 }
            if value != old?[key] { financial[key] = value }
            plan[key] = financial[key]
        }
        spec["plan"] = .object(plan)
        keys["querySpec"] = .object(spec)
        if financial.entries.isEmpty, !parameters.has("financialPlan") { return }
        parameters["financialPlan"] = .object(financial)
        keys["parameters"] = .object(parameters)
    }

    /// `applyAnalysisProposal`: the preview's `after` written through the update.
    static func applyProposal(_ session: BackendSession, body: WireValue) throws -> HandlerResult {
        let proposal = try parse(body)
        let (saved, after) = try checked(session, proposal)
        guard case .object(let afterKeys) = after else {
            throw VisualCompiler.Failure(
                message: "Proposal path does not exist: \(proposal.operations.first?.path ?? "")")
        }
        var update = WireObject()
        for (key, value) in afterKeys.entries { update[key] = value }
        update["expectedVersion"] = .number(Double(saved.version))
        return try SavedAnalysesArea.update(session, id: proposal.savedAnalysisId, body: .object(update))
    }
}

// MARK: - POST /saved/:id/ai-proposal

extension AnalysisProposals {
    /// `generateAnalysisProposal` behind `POST /api/analysis/saved/:id/ai-proposal`: the
    /// route's body schema, the saved analysis, the local model's JSON answer held to the
    /// strict edit contract, then the preview. The local model is an upstream: a failed call
    /// or an answer outside the contract is the 502 the production handler masks.
    static func registerGenerate(
        _ backend: inout InProcessBackend, database: BackendDatabase, stack: AiChatStack
    ) {
        backend.serve(OpenAPIOperations.GenerateAnalysisProposal.self) { request in
            let id = request.pathParameters["id"] ?? ""
            let (instruction, model) = try generateBody(try RequestBody.parseWire(request.body))
            do {
                let current = try await database.run { session -> EditableSnapshot in
                    guard let saved = try SavedAnalysesArea.savedRow(session, id: id) else {
                        throw SavedAnalysesArea.analysisError(404, "Saved analysis not found")
                    }
                    return EditableSnapshot(version: saved.version, editable: editable(saved))
                }
                let content = try await askModel(
                    stack, instruction: instruction, current: current.editable, model: model)
                let proposal = try contractProposal(content, savedAnalysisId: id, baseVersion: current.version)
                return try await database.run { session in try preview(session, proposal) }
            } catch {
                throw AnalysisExecutionArea.inputError(error)
            }
        }
    }

    /// The saved analysis as the model is shown it, and the version the proposal is based on.
    struct EditableSnapshot: Sendable {
        let version: Int
        let editable: WireValue
    }

    /// `aiProposalBodySchema`: the trimmed 1–2000 character instruction and the nullish
    /// model, every issue joined as `parseInput` joins them.
    static func generateBody(_ body: WireValue?) throws -> (instruction: String, model: String?) {
        guard case .object(let fields)? = body else {
            throw BackendHTTPError.validation(
                "Invalid input: expected object, received \(body?.validationTypeName ?? "undefined")")
        }
        var issues: [String] = []
        var instruction = ""
        if case .string(let text)? = fields["instruction"] {
            instruction = TextWhitespace.trim(text)
            if !(1...2000).contains(instruction.utf16.count) {
                issues.append("instruction: AI edit instruction must contain 1 to 2000 characters")
            }
        } else {
            issues.append(
                "instruction: Invalid input: expected string, received "
                    + (fields["instruction"]?.validationTypeName ?? "undefined"))
        }
        var model: String?
        switch fields["model"] {
        case nil, .null?: model = nil
        case .string(let text)?: model = text
        case let other?: issues.append("model: Invalid input: expected string, received \(other.validationTypeName)")
        }
        if !issues.isEmpty { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return (instruction, model)
    }

    /// The masked 502 of an `UpstreamError` under the production error handler.
    static let upstreamFailure = BackendHTTPError(
        status: 502, code: "BAD_GATEWAY", message: "An internal server error occurred. Please try again later.")

    /// The fixed system prompt of `generateAnalysisProposal`.
    static let proposalSystemPrompt =
        "Return only JSON with rationale and operations. Operations are RFC 6902-like add, replace, or remove "
        + "edits. Allowed paths start with /name, /parameters, /charts, or /querySpec. Preserve fields not named "
        + "by the user. Never calculate financial values; edit formulas or query scope for Vision to execute."

    /// The model call: `model || defaultModel`, the tuner's window, the chat model's
    /// residency (none for the Apple model) and `format: "json"`; any failure is the 502.
    static func askModel(
        _ stack: AiChatStack, instruction: String, current: WireValue, model: String?
    ) async throws -> String {
        let messages: [WireValue] = [
            .object(WireObject([("role", .string("system")), ("content", .string(proposalSystemPrompt))])),
            .object(WireObject([
                ("role", .string("user")),
                ("content", .string(WireValue.object(WireObject([
                    ("instruction", .string(instruction)), ("current", current),
                ])).jsonText)),
            ])),
        ]
        let activeModel = model.flatMap { $0.isEmpty ? nil : $0 } ?? AiSettings.defaultModel
        let choice = await stack.tuner.choose(activeModel, .array(messages), nil)
        let keepAlive = activeModel == AppleFoundationModel.name
            ? nil
            : (await stack.tuner.residencyFor(activeModel)).active
        do {
            let response = try await stack.client.chat(
                model: activeModel, messages: messages, tools: nil,
                options: WireObject([("num_ctx", .int(choice.numCtx))]), keepAlive: keepAlive, format: .string("json"))
            return response.content
        } catch {
            throw upstreamFailure
        }
    }

    /// `JSON.parse(content)` and `aiAnalysisEditProposalSchema.safeParse` of the proposal
    /// the service assembles from it (`candidate?.rationale`, `candidate?.operations`): the
    /// parsed proposal in the schema's key order, or the 502.
    static func contractProposal(
        _ content: String,
        savedAnalysisId: String,  // lint:allow raw-id the TypeScript contract's own saved-analysis id spelling
        baseVersion: Int
    ) throws -> Proposal {
        guard let candidate = WireValue.parse(content) else { throw upstreamFailure }
        let fields = candidate.objectValue
        guard baseVersion > 0, !savedAnalysisId.isEmpty,
            case .string(let rationale)? = fields?["rationale"], (1...2000).contains(rationale.utf16.count),
            case .array(let rawOperations)? = fields?["operations"], (1...30).contains(rawOperations.count)
        else { throw upstreamFailure }
        var operations: [Operation] = []
        var echoed: [WireValue] = []
        for raw in rawOperations {
            guard case .object(let entry) = raw,
                entry.keys.allSatisfy({ ["op", "path", "value"].contains($0) }),
                case .string(let name)? = entry["op"], ["add", "replace", "remove"].contains(name),
                case .string(let path)? = entry["path"], isContractPath(path), hasItsValue(name, entry)
            else { throw upstreamFailure }
            operations.append(Operation(name: name, path: path, value: entry["value"]))
            var echo = WireObject([("op", .string(name)), ("path", .string(path))])
            if let value = entry["value"] { echo["value"] = value }
            echoed.append(.object(echo))
        }
        let proposal = WireValue.object(WireObject([
            ("schemaVersion", .number(1)), ("savedAnalysisId", .string(savedAnalysisId)),
            ("baseVersion", .number(Double(baseVersion))), ("rationale", .string(rationale)),
            ("operations", .array(echoed)),
        ]))
        return Proposal(
            savedAnalysisId: savedAnalysisId, baseVersion: baseVersion, operations: operations,
            echo: proposal.envelopeValue)
    }

    /// `/^\/(name|parameters|charts|querySpec)(\/.*)?$/` exactly: a root alone, or a root,
    /// a slash and a tail without a line terminator (`.` matches none of them).
    static func isContractPath(_ path: String) -> Bool {
        for root in ["name", "parameters", "charts", "querySpec"] {
            if path == "/" + root { return true }  // lint:allow string-literal-compare the contract regex's root alternatives
            let head = "/" + root + "/"
            if path.hasPrefix(head) {
                return !path.unicodeScalars.contains { ["\n", "\r", "\u{2028}", "\u{2029}"].contains($0) }
            }
        }
        return false
    }
}
