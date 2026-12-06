import Foundation
import VisionNativeCore

/// `runSavedAnalysis` of `services/savedAnalysisService.ts`: the run row the execution
/// bookkeeps, `runtimeRequest` (the saved definition as the request the executor or the
/// canonical financial service takes), `finalizeSavedAnalysisResult` (the scenario-model
/// and workbench pipeline, then the formula model over its rows) and the two write
/// transactions a run's success or failure leaves behind.
///
/// A scenario model with joined inputs needs the attachment pipeline (P26); the Swift
/// run refuses those joins until it is ported, the one deliberate gap beside the
/// benchmark fetch (P24).
enum SavedAnalysisRuns {
    /// A plain service Error: the run route maps it to `INVALID_ANALYSIS_REQUEST`.
    struct Failure: Error {
        let message: String
        var code: String?
    }

    /// An execution failure `runSavedAnalysis` re-threw, tagged with its run id
    /// (`tagWithMonitor`); the production handler answers the cause generically, the
    /// monitor check reads the run it left behind.
    struct TaggedRunFailure: Error {
        let cause: any Error
        let runId: String  // lint:allow raw-id the saved analysis run id the monitor check reads
    }

    /// `runSavedAnalysis(id)`: execute the saved definition, store the run, answer the
    /// updated saved analysis.
    static func run(_ session: BackendSession, id: String) throws -> JSONValue {
        try runWithId(session, id: id).saved
    }

    /// `runSavedAnalysis(id, { includeRunId: true })`: the updated saved analysis and
    /// the id of the run that just executed.
    static func runWithId(_ session: BackendSession, id: String) throws -> (saved: JSONValue, runId: String) {  // lint:allow raw-id the saved analysis run id the monitor check reads
        guard let saved = try SavedAnalysesArea.savedRow(session, id: id) else {
            throw BackendHTTPError(
                status: 404, code: "INVALID_ANALYSIS_REQUEST", message: "Saved analysis not found")
        }
        let parameters = saved.parameters.objectValue ?? JSObject()
        let definition = saved.definition.objectValue ?? JSObject()
        let runId = UUID().uuidString.lowercased()
        try session.transaction {
            try session.write(
                """
                INSERT INTO saved_analysis_runs (id, saved_analysis_id, definition_version, status, parameters_json, started_at)
                VALUES (?, ?, ?, 'running', vision_jsonb(?), now())
                """,
                [.text(runId), .text(id), .integer(Int64(saved.version)), .text(parameters.jsonText)])
            try session.write(
                "UPDATE saved_analyses SET refresh_status = 'running', last_error_json = NULL, updated_at = now() WHERE id = ?",
                [.text(id)])
        }
        do {
            let request = try runtimeRequest(definition, parameters)
            let raw: JSObject
            if let plan = request.financialPlan {
                raw = try AnalysisFinancialDatasets.execute(session, plan: plan, requestId: runId, offset: nil, limit: nil)
            } else {
                var execute = AnalysisExecutor.Request(
                    requestId: runId, sql: request.sql, values: request.values,
                    datasetIds: request.datasetIds)
                execute.limit = request.limit.map(Double.init)
                raw = try AnalysisExecutor.execute(session, execute)
            }
            var result = raw
            if let declared = raw["declaredColumns"] {
                result["declaredColumns"] = declared
            } else {
                result["declaredColumns"] = .array(request.declaredColumns.map(JSValue.object))
            }
            let (finalized, complete) = try finalize(result, parameters)
            let window = finalized["window"]?.objectValue
            let hasMore =
                window?["hasMore"] == .bool(true) || window?["kind"]?.stringValue == "truncated"  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
            let status = hasMore || !complete ? "partial" : "completed"
            try session.transaction {
                try session.write(
                    "UPDATE saved_analysis_runs SET status = ?, result_json = vision_jsonb(?), completed_at = now() WHERE id = ?",
                    [.text(status), .text(finalized.jsonText), .text(runId)])
                try session.write(
                    "UPDATE saved_analyses SET refresh_status = 'succeeded', last_successful_run_id = ?, last_error_json = NULL, updated_at = now() WHERE id = ?",
                    [.text(runId), .text(id)])
            }
        } catch {
            let cancelled = (error as? AnalysisExecutor.Failure)?.code == "57014"  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
            let message = failureMessage(error)
            let errorJson = JSObject([
                ("code", .string(cancelled ? "cancelled" : "execution-failed")),
                ("message", .string(message)),
            ])
            try session.transaction {
                try session.write(
                    "UPDATE saved_analysis_runs SET status = ?, error_json = vision_jsonb(?), completed_at = now() WHERE id = ?",
                    [
                        .text(cancelled ? "cancelled" : "failed"),
                        .text(JSValue.object(errorJson).jsonText), .text(runId),
                    ])
                try session.write(
                    "UPDATE saved_analyses SET refresh_status = 'failed', last_error_json = vision_jsonb(?), updated_at = now() WHERE id = ?",
                    [.text(JSValue.object(errorJson).jsonText), .text(id)])
            }
            throw TaggedRunFailure(cause: error, runId: runId)
        }
        guard let updated = try SavedAnalysesArea.read(session, id: id) else {
            throw BackendHTTPError(
                status: 404, code: "INVALID_ANALYSIS_REQUEST", message: "Saved analysis not found")
        }
        return (updated, runId)
    }

    /// `errorMessage(caught)`: the message of an execution failure, the cause of a
    /// tagged one included.
    static func failureMessage(_ error: any Error) -> String {
        if let tagged = error as? TaggedRunFailure { return failureMessage(tagged.cause) }
        return (error as? Failure)?.message
            ?? (error as? AnalysisExecutor.Failure)?.message
            ?? (error as? AnalysisFinancialDatasets.Failure)?.message
            ?? (error as? AnalysisSQLRules.Violation)?.message
            ?? (error as? VisualCompiler.Failure)?.message
            ?? (error as? BackendHTTPError)?.message
            ?? String(describing: error)
    }

    // MARK: - runtimeRequest

    /// The request the saved definition compiles to, for either execution path.
    struct RuntimeRequest {
        var financialPlan: JSObject?
        var declaredColumns: [JSObject]
        var sql: String
        var values: [JSValue]
        var datasetIds: [String]
        var limit: Int?
    }

    /// `runtimeRequest(saved)`: the definition's source as the executor's SQL or the
    /// financial service's plan, with the declared columns its compiled spec names.
    static func runtimeRequest(_ definition: JSObject, _ parameters: JSObject) throws -> RuntimeRequest {
        let source = definition["source"]?.objectValue ?? JSObject()
        if source["kind"]?.stringValue == "custom-sql" {  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
            let calculations = definition["calculations"]?.arrayValue?.compactMap(\.objectValue) ?? []
            let columns = (definition["expectedResult"]?.objectValue?["columns"]?.arrayValue ?? [])
                .compactMap(\.objectValue)
            return RuntimeRequest(
                financialPlan: nil,
                declaredColumns: columns.filter { column in
                    let id = column["id"]?.stringValue ?? ""
                    return !calculations.contains {
                        $0["kind"]?.stringValue == "formula" && $0["id"]?.stringValue == id  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
                    }
                },
                sql: source["text"]?.stringValue ?? "",
                values: parameters["sqlValues"]?.arrayValue ?? [],
                datasetIds: (source["datasetIds"]?.arrayValue ?? []).compactMap(\.stringValue),
                limit: nil)
        }
        let select = source["select"]?.arrayValue?.compactMap(\.objectValue) ?? []
        var fields: [String] = []
        var measures: [String] = []
        for entry in select {
            let id = entry["id"]?.stringValue ?? ""
            if entry["source"]?.objectValue?["kind"]?.stringValue == "field" {  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
                if !fields.contains(id) { fields.append(id) }
            } else {
                if !measures.contains(id) { measures.append(id) }
            }
        }
        var plan = JSObject()
        plan["datasetId"] = source["datasetId"] ?? .null
        plan["fields"] = .array(fields.map(JSValue.string))
        plan["measures"] = .array(measures.map(JSValue.string))
        plan["groups"] = source["groupBy"] ?? .array([])
        let joins = (source["joins"]?.arrayValue ?? []).compactMap { $0.objectValue?["pathId"]?.stringValue }
        plan["joins"] = .array(joins.map(JSValue.string))
        var filters: [JSValue] = []
        for filter in source["filters"]?.arrayValue ?? [] {
            guard let entry = filter.objectValue, let left = entry["left"]?.objectValue else { continue }
            var converted = JSObject()
            let columnId = left["columnId"]?.stringValue ?? ""
            converted["fieldId"] = .string(
                left["datasetId"]?.stringValue == "accounts" ? "account.\(columnId)" : columnId)  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
            converted["operator"] = entry["operator"] ?? .null
            if entry["right"]?.objectValue?["kind"]?.stringValue == "literal" {  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
                converted["value"] = entry["right"]?.objectValue?["value"] ?? .null
            }
            filters.append(.object(converted))
        }
        plan["filters"] = .array(filters)
        var orderBy: [JSValue] = []
        for order in source["orderBy"]?.arrayValue ?? [] {
            guard let entry = order.objectValue else { continue }
            var converted = JSObject()
            converted["id"] = entry["outputId"] ?? .null
            converted["direction"] = entry["direction"] ?? .null
            orderBy.append(.object(converted))
        }
        plan["orderBy"] = .array(orderBy)
        plan["limit"] = source["limit"] ?? .null
        if let financialPlan = parameters["financialPlan"]?.objectValue {
            for key in ["reportingCurrency", "from", "to", "symbol", "range", "costBasisMethod"]
            where financialPlan[key] != nil {
                plan[key] = financialPlan[key]
            }
        }
        let compiled = try VisualCompiler.compile(.object(plan))
        let financial = AnalysisFinancialDatasets.isFinancialDataset(plan["datasetId"]?.stringValue)
            ? plan : nil
        return RuntimeRequest(
            financialPlan: financial,
            declaredColumns: compiledColumns(compiled.columns),
            sql: compiled.sql,
            values: compiled.values,
            datasetIds: compiled.datasetIds,
            limit: planNumber(compiled.visualPlan["limit"] ?? .null))
    }

    /// The compiled spec's `visualPlan.limit`, a positive integer or nil.
    private static func planNumber(_ value: JSONValue) -> Int? {
        if case .int(let number) = value { return number }
        if case .double(let number) = value { return number == number.rounded(.towardZero) ? Int(number) : nil }
        return nil
    }

    /// A compiled spec's columns as the route's JSON carries them.
    private static func compiledColumns(_ columns: [JSONValue]) -> [JSObject] {
        columns.map { column in
            guard let object = jsValue(column).objectValue else { return JSObject() }
            return object
        }
    }

    private static func jsValue(_ value: JSONValue) -> JSValue {
        switch value {
        case .null: return .null
        case .bool(let flag): return .bool(flag)
        case .int(let number): return .number(Double(number))
        case .double(let number): return .number(number)
        case .string(let text): return .string(text)
        case .array(let items): return .array(items.map(jsValue))
        case .object(let object):
            var out = JSObject()
            for (key, item) in object { out[key] = jsValue(item) }
            return .object(out)
        }
    }

    // MARK: - finalizeSavedAnalysisResult

    /// `finalizeSavedAnalysisResult`: the scenario-model and workbench pipeline, then the
    /// formula model over its rows; the stored result and its completeness.
    static func finalize(_ result: JSObject, _ parameters: JSObject) throws -> (JSObject, Bool) {
        var prepared = result
        let scenarioModel = parameters["scenarioModel"]?.objectValue
        if let joins = scenarioModel?["joins"]?.arrayValue, !joins.isEmpty {
            throw Failure(
                message: "Scenario model inputs are not available in the Swift backend yet")
        }
        var workbenchInput = AnalysisWorkbenchResult(
            rows: result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? [],
            columns: result["columns"]?.arrayValue?.compactMap(\.objectValue) ?? [],
            declaredColumns: result["declaredColumns"]?.arrayValue?.compactMap(\.objectValue),
            window: result["window"]?.objectValue ?? JSObject(),
            coverage: result["coverage"]?.objectValue,
            complete: nil)
        workbenchInput = try AnalysisWorkbench.apply(
            workbenchInput, parameters["workbench"]?.objectValue ?? JSObject())
        var complete = workbenchInput.isComplete
        prepared["rows"] = .array(workbenchInput.rows.map(JSValue.object))
        prepared["columns"] = .array(workbenchInput.columns.map(JSValue.object))
        prepared["declaredColumns"] = .array((workbenchInput.declaredColumns ?? []).map(JSValue.object))
        prepared["window"] = .object(workbenchInput.window)
        prepared["coverage"] = .object(workbenchInput.coverage ?? JSObject())
        prepared["complete"] = .bool(complete)
        prepared["transformationErrors"] = .array(workbenchInput.transformationErrors)
        prepared["transformationCoverage"] = .array(workbenchInput.transformationCoverage)
        prepared["preparationLineage"] = .array(workbenchInput.preparationLineage)
        let formulaModel = parameters["formulaModel"]?.objectValue ?? JSObject()
        let formulas = formulaModel["formulas"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let assumptionList = formulaModel["assumptions"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let assumptionValues = formulaModel["assumptionValues"]?.objectValue ?? JSObject()
        var assumptions = JSObject()
        var assumptionUnits = JSObject()
        for item in assumptionList {
            guard let id = item["id"]?.stringValue else { continue }
            assumptions[id] = assumptionValues[id] ?? item["defaultValue"] ?? .null
            if let unit = item["unit"], unit != .null { assumptionUnits[id] = unit }
        }
        var engineRequest = AnalysisFormulaRequest(rows: workbenchInput.rows)
        engineRequest.formulas = formulas
        engineRequest.columns = workbenchInput.declaredColumns ?? workbenchInput.columns
        engineRequest.assumptions = assumptions
        engineRequest.assumptionUnits = assumptionUnits
        engineRequest.inputComplete = complete
        let formulaResult = try AnalysisFormulaEngine.evaluate(engineRequest)
        var formulaColumns: [JSObject] = []
        for formula in formulas where formula["scope"]?.stringValue == "row" {  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
            var column = JSObject()
            let id = formula["id"]?.stringValue ?? ""
            column["id"] = .string(id)
            column["label"] = formula["label"].flatMap { $0 == .null ? nil : $0 } ?? formula["id"] ?? .null
            column["type"] = formula["resultType"].flatMap { $0 == .null ? nil : $0 } ?? .string("decimal")
            column["nullable"] = .bool(true)
            column["calculationId"] = formula["id"] ?? .null
            column["calculationVersion"] = .string(AnalysisFormulaEvaluation.languageVersion)
            let unit = formulaResult.formulaUnits.first { $0.name == id && !$0.unit.isFunction }?.unit
            if unit != nil || formula["unit"] != nil {
                if let fields = unit?.fields {
                    column["unit"] = .object(fields)
                } else if let unitValue = formula["unit"] {
                    column["unit"] = unitValue
                }
            }
            formulaColumns.append(column)
        }
        let formulaIds = Set(formulaColumns.compactMap { $0["id"]?.stringValue })
        func appended(_ columns: [JSObject]) -> [JSObject] {
            columns.filter { !formulaIds.contains($0["id"]?.stringValue ?? "") } + formulaColumns
        }
        complete = formulaResult.complete && workbenchInput.isComplete
        var coverage = workbenchInput.coverage ?? JSObject()
        coverage["complete"] = .bool(complete)
        coverage["status"] = .string(complete ? "complete" : "partial")
        var final = prepared
        final["complete"] = .bool(complete)
        final["coverage"] = .object(coverage)
        if !formulas.isEmpty {
            final["sourceResult"] = result["sourceResult"] ?? .object(prepared)
        }
        final["rows"] = .array(formulaResult.rows.map(JSValue.object))
        final["columns"] = .array(appended(workbenchInput.columns).map(JSValue.object))
        if let declared = workbenchInput.declaredColumns, !declared.isEmpty {
            final["declaredColumns"] = .array(appended(declared).map(JSValue.object))
        }
        final["formulaSummaries"] = .object(formulaResult.summaries)
        final["formulaErrors"] = .array(formulaResult.errors.map(\.jsonValue))
        final["formulaLanguageVersion"] = .string(AnalysisFormulaEvaluation.languageVersion)
        return (final, complete)
    }
}
