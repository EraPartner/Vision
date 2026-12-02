import Foundation
import VisionNativeCore

/// `previewAnalysisProposal` and `applyAnalysisProposal` of
/// `services/aiAnalysisProposalService.ts`: the RFC 6902-like edit a local model
/// proposes, previewed against the saved analysis's editable shape and applied through
/// the update the saved writes port serves. `generateAnalysisProposal` calls the P25
/// Ollama upstream and stays on Bun.
///
/// The proposal schema is `aiAnalysisEditProposalSchema` of `@vision/types/aiResearch`:
/// a strict object whose operations name `/name`, `/parameters`, `/charts` or
/// `/querySpec` paths. The pointer walk is the TypeScript one: every hop must exist
/// (own keys only), the forbidden prototype properties are refused, an array index must
/// be in range, `-` appends, and `replace` needs the key to exist.
enum AnalysisProposals {
    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.PreviewAnalysisProposal.self) { request in
            let body = try RequestBody.parseJavaScript(request.body) ?? .null
            return try await database.run { session in
                do { return try preview(session, body: body) } catch {
                    throw AnalysisExecutionArea.inputError(error)
                }
            }
        }
        backend.serve(OpenAPIOperations.ApplyAnalysisProposal.self) { request in
            let body = try RequestBody.parseJavaScript(request.body) ?? .null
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
        let value: JSValue?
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
    static func parse(_ body: JSValue) throws -> Proposal {
        guard case .object(let keys) = body else {
            throw SavedAnalysesArea.routeValidation(
                "body", "Invalid input: expected object, received \(body.zodTypeName)")
        }
        if keys["schemaVersion"] != .number(1) {
            throw SavedAnalysesArea.routeValidation("schemaVersion", "Invalid input: expected 1")
        }
        guard case .string(let savedAnalysisId)? = keys["savedAnalysisId"], !savedAnalysisId.isEmpty else {
            throw SavedAnalysesArea.routeValidation(
                "savedAnalysisId",
                "Invalid input: expected string, received \(keys["savedAnalysisId"]?.zodTypeName ?? "undefined")")
        }
        guard case .number(let baseVersion)? = keys["baseVersion"],
            baseVersion == baseVersion.rounded(), baseVersion > 0
        else {
            throw SavedAnalysesArea.routeValidation(
                "baseVersion",
                "Invalid input: expected number, received \(keys["baseVersion"]?.zodTypeName ?? "undefined")")
        }
        guard case .string(let rationale)? = keys["rationale"], (1...2000).contains(rationale.utf8.count) else {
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
            operations.append(Operation(name: name, path: path, value: entry["value"]))
        }
        return Proposal(
            savedAnalysisId: savedAnalysisId, baseVersion: Int(baseVersion), operations: operations,
            echo: body.envelopeValue)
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
    private static func visualPlan(from source: JSObject) -> JSValue {
        var plan = JSObject()
        plan["datasetId"] = source["datasetId"] ?? .null
        var fields: [JSValue] = []
        var measures: [JSValue] = []
        for entry in source["select"]?.arrayValue ?? [] {
            guard case .object(let select) = entry else { continue }
            switch select["source"] {
            case .object(let reference) where reference["kind"]?.stringValue == "field":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                fields.append(.string(select["id"]?.stringValue ?? ""))
            case .object(let reference) where reference["kind"]?.stringValue == "metric":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                measures.append(.string(select["id"]?.stringValue ?? ""))
            default: break
            }
        }
        plan["fields"] = .array(fields)
        plan["measures"] = .array(measures)
        plan["groups"] = source["groupBy"] ?? .array([])
        plan["joins"] = .array(
            (source["joins"]?.arrayValue ?? []).compactMap { join in
                join.objectValue?["pathId"] ?? .null
            })
        var filters: [JSValue] = []
        for filter in source["filters"]?.arrayValue ?? [] {
            guard case .object(let entry) = filter,
                case .object(let left)? = entry["left"]
            else { continue }
            var json = JSObject()
            let column = left["columnId"]?.stringValue ?? ""
            json["fieldId"] = .string(
                left["datasetId"]?.stringValue == "accounts" ? "account.\(column)" : column)  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
            json["operator"] = entry["operator"] ?? .null
            if case .object(let right)? = entry["right"], right["kind"]?.stringValue == "literal" {  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                json["value"] = right["value"] ?? .null
            }
            filters.append(.object(json))
        }
        plan["filters"] = .array(filters)
        plan["orderBy"] = .array(
            (source["orderBy"]?.arrayValue ?? []).map { sort in
                var json = JSObject()
                json["id"] = sort.objectValue?["outputId"] ?? .null
                json["direction"] = sort.objectValue?["direction"] ?? .null
                return .object(json)
            })
        plan["limit"] = source["limit"] ?? .null
        return .object(plan)
    }

    /// `querySpecFromDefinition`: the source back as the update's querySpec.
    private static func querySpec(from definition: JSValue) -> JSValue {
        guard case .object(let keys) = definition, let source = keys["source"]?.objectValue else {
            return .null
        }
        if source["kind"]?.stringValue == "custom-sql" {  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
            var spec = JSObject()
            spec["mode"] = .string("sql")
            spec["sql"] = source["text"] ?? .null
            spec["datasetIds"] = source["datasetIds"] ?? .array([])
            spec["columns"] = keys["expectedResult"].flatMap { $0["columns"] } ?? .array([])
            if let origin = source["visualOrigin"]?.objectValue {
                spec["visualOrigin"] = visualPlan(from: origin)
            }
            return .object(spec)
        }
        var spec = JSObject()
        spec["mode"] = .string("visual")
        spec["plan"] = visualPlan(from: source)
        return .object(spec)
    }

    /// `editable`: the saved analysis as the model edits it.
    private static func editable(_ saved: SavedAnalysesArea.SavedJSON) -> JSValue {
        var json = JSObject()
        json["name"] = .string(saved.name)
        json["workspace"] = .string(saved.workspace)
        json["querySpec"] = querySpec(from: saved.definition)
        json["parameters"] = saved.parameters
        json["charts"] = saved.charts
        json["refreshMode"] = .string(saved.refreshMode)
        json["sourceReferences"] = saved.sourceReferences
        return .object(json)
    }

    // MARK: - The pointer walk

    /// `applyOperations`: the cloned shape with every operation applied, or the
    /// service's plain error.
    static func apply(_ value: JSValue, _ operations: [Operation]) throws -> JSValue {
        var result = clone(value)
        for operation in operations {
            let parts = operation.path.dropFirst().split(separator: "/").map(String.init)
                .map { $0.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~") }
            if parts.contains(where: { ["__proto__", "prototype", "constructor"].contains($0) }) {
                throw VisualCompiler.Failure(message: "Proposal path contains a forbidden property")
            }
            result = try step(result, parts, operation)
        }
        return result
    }

    /// `structuredClone`: the JSON round trip of the value.
    private static func clone(_ value: JSValue) -> JSValue {
        JSValue.parse(value.jsonText) ?? .null
    }

    /// One operation at the end of `parts`, recursing through the containers.
    private static func step(_ container: JSValue, _ parts: [String], _ operation: Operation) throws -> JSValue {
        let path = operation.path
        let key = parts.last ?? ""
        if parts.count == 1 {
            if let items = container.arrayValue {
                var array = items
                if key == "-" {  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                    switch operation.name {
                    case "add":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                        array.append(operation.value ?? .null)
                    case "remove":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                        // `splice(Number("-") = NaN → 0)`: the first element goes.
                        if !array.isEmpty { array.remove(at: 0) }
                    default:
                        throw VisualCompiler.Failure(message: "Proposal path does not exist: \(path)")
                    }
                    return .array(array)
                }
                try checkArrayIndex(key, array.count, path)
                let index = Int(key) ?? 0
                switch operation.name {
                case "remove":  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis, source and pointer spellings
                    array.remove(at: index)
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
        default:
            throw VisualCompiler.Failure(message: "Proposal path does not exist: \(path)")
        }
    }

    /// An array index must be decimal text inside the array.
    private static func checkArrayIndex(_ key: String, _ count: Int, _ path: String) throws {
        guard !key.isEmpty, key.utf8.allSatisfy({ (48...57).contains($0) }),
            let index = Int(key), index < count
        else {
            throw VisualCompiler.Failure(message: "Proposal array index is invalid: \(path)")
        }
    }

    // MARK: - The routes

    /// `previewAnalysisProposal`: the saved analysis, the operations applied, and the
    /// definition the result builds (validated, not stored).
    static func preview(_ session: BackendSession, body: JSValue) throws -> HandlerResult {
        let proposal = try parse(body)
        let (saved, after) = try checked(session, proposal)
        guard case .object(let beforeKeys) = editable(saved) else {
            throw SavedAnalysesArea.analysisError(404, "Saved analysis not found")
        }
        return HandlerResult(
            data: .object([
                "proposal": proposal.echo,
                "before": JSValue.object(beforeKeys).envelopeValue,
                "after": after.envelopeValue,
                "baseVersion": .int(saved.version),
            ]))
    }

    /// The saved row, the editable shape and the applied operations, with the version and
    /// existence checks and the definition the result builds.
    private static func checked(
        _ session: BackendSession, _ proposal: Proposal
    ) throws -> (SavedAnalysesArea.SavedJSON, JSValue) {
        guard let saved = try SavedAnalysesArea.savedRow(session, id: proposal.savedAnalysisId) else {
            throw SavedAnalysesArea.analysisError(404, "Saved analysis not found")
        }
        guard saved.version == proposal.baseVersion else {
            throw BackendHTTPError(
                status: 409, code: "ANALYSIS_VERSION_CONFLICT",
                message: "Saved analysis changed since this proposal was created")
        }
        let before = editable(saved)
        let after = try apply(before, proposal.operations)
        guard case .object(let afterKeys) = after else {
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
        return (saved, after)
    }

    /// `applyAnalysisProposal`: the preview's `after` written through the update.
    static func applyProposal(_ session: BackendSession, body: JSValue) throws -> HandlerResult {
        let proposal = try parse(body)
        let (saved, after) = try checked(session, proposal)
        guard case .object(let afterKeys) = after else {
            throw VisualCompiler.Failure(
                message: "Proposal path does not exist: \(proposal.operations.first?.path ?? "")")
        }
        var update = JSObject()
        for (key, value) in afterKeys.entries { update[key] = value }
        update["expectedVersion"] = .number(Double(saved.version))
        return try SavedAnalysesArea.update(session, id: proposal.savedAnalysisId, body: .object(update))
    }
}
