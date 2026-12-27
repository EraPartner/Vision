import Foundation
import VisionNativeCore

/// `runSavedAnalysis` of `services/savedAnalysisService.ts`: the run row the execution
/// bookkeeps, `runtimeRequest` (the saved definition as the request the executor or the
/// canonical financial service takes), `finalizeSavedAnalysisResult` (the scenario-model
/// and workbench pipeline, then the formula model over its rows) and the two write
/// transactions a run's success or failure leaves behind.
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
        let parameters = saved.parameters.objectValue ?? WireObject()
        let definition = saved.definition.objectValue ?? WireObject()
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
            let raw: WireObject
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
                result["declaredColumns"] = .array(request.declaredColumns.map(WireValue.object))
            }
            // As a direct run answers it. Swift only.
            result["generatedSql"] = .string(request.sql)
            if request.financialPlan == nil, request.isVisual, !request.values.isEmpty {
                result["generatedSqlValues"] = .array(request.values)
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
            let errorJson = WireObject([
                ("code", .string(cancelled ? "cancelled" : "execution-failed")),
                ("message", .string(message)),
            ])
            try session.transaction {
                try session.write(
                    "UPDATE saved_analysis_runs SET status = ?, error_json = vision_jsonb(?), completed_at = now() WHERE id = ?",
                    [
                        .text(cancelled ? "cancelled" : "failed"),
                        .text(WireValue.object(errorJson).jsonText), .text(runId),
                    ])
                try session.write(
                    "UPDATE saved_analyses SET refresh_status = 'failed', last_error_json = vision_jsonb(?), updated_at = now() WHERE id = ?",
                    [.text(WireValue.object(errorJson).jsonText), .text(id)])
            }
            throw TaggedRunFailure(cause: error, runId: runId)
        }
        guard let updated = try SavedAnalysesArea.read(session, id: id) else {
            throw BackendHTTPError(
                status: 404, code: "INVALID_ANALYSIS_REQUEST", message: "Saved analysis not found")
        }
        return (updated, runId)
    }

    static let interruptedMessage = "Vision closed while this analysis was running. Run it again."

    /// Runs a crash or a force quit cut off, settled once per start. A run is one unit of work on the
    /// database actor, so a running status that another unit of work can read belongs to a run that
    /// never came back. Swift only: such an analysis said "Running" until someone refreshed it.
    static func settleInterrupted(_ session: BackendSession) {
        let error = WireValue.object(WireObject([
            ("code", .string("execution-failed")), ("message", .string(interruptedMessage)),
        ])).jsonText
        do {
            try session.transaction {
                try session.write(
                    "UPDATE saved_analysis_runs SET status = 'failed', error_json = vision_jsonb(?), completed_at = now() WHERE status = 'running'",
                    [.text(error)])
                try session.write(
                    "UPDATE saved_analyses SET refresh_status = 'failed', last_error_json = vision_jsonb(?) WHERE refresh_status = 'running'",
                    [.text(error)])
            }
        } catch {
            DiagnosticLog.shared.failure("interrupted analyses", error)
        }
    }

    /// The financial plan a saved analysis runs, read before the run so its benchmark chart
    /// can be fetched outside the database session (Astra audit-102 #51).
    static func financialPlan(_ session: BackendSession, id: String) -> WireObject? {
        guard let saved = try? SavedAnalysesArea.savedRow(session, id: id) else { return nil }
        return try? runtimeRequest(
            saved.definition.objectValue ?? WireObject(), saved.parameters.objectValue ?? WireObject()
        ).financialPlan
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
        var financialPlan: WireObject?
        var declaredColumns: [WireObject]
        var sql: String
        var values: [WireValue]
        var datasetIds: [String]
        var limit: Int?
        /// Compiled from a visual plan, not the user's own SQL.
        var isVisual = true
    }

    /// `runtimeRequest(saved)`: the definition's source as the executor's SQL or the
    /// financial service's plan, with the declared columns its compiled spec names.
    static func runtimeRequest(_ definition: WireObject, _ parameters: WireObject) throws -> RuntimeRequest {
        let source = definition["source"]?.objectValue ?? WireObject()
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
                limit: nil, isVisual: false)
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
        var plan = WireObject()
        plan["datasetId"] = source["datasetId"] ?? .null
        plan["fields"] = .array(fields.map(WireValue.string))
        plan["measures"] = .array(measures.map(WireValue.string))
        plan["groups"] = source["groupBy"] ?? .array([])
        let joins = (source["joins"]?.arrayValue ?? []).compactMap { $0.objectValue?["pathId"]?.stringValue }
        plan["joins"] = .array(joins.map(WireValue.string))
        var filters: [WireValue] = []
        for filter in source["filters"]?.arrayValue ?? [] {
            guard let entry = filter.objectValue, let left = entry["left"]?.objectValue else { continue }
            var converted = WireObject()
            let columnId = left["columnId"]?.stringValue ?? ""
            converted["fieldId"] = .string(
                // Only a joined account column carries the `account.` prefix: on the accounts
                // dataset itself `currency` stays `currency` (Astra audit-102 #62). Swift only.
                left["datasetId"]?.stringValue == "accounts" && source["datasetId"]?.stringValue != "accounts"  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
                    ? "account.\(columnId)" : columnId)
            converted["operator"] = entry["operator"] ?? .null
            if entry["right"]?.objectValue?["kind"]?.stringValue == "literal" {  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
                converted["value"] = entry["right"]?.objectValue?["value"] ?? .null
            }
            filters.append(.object(converted))
        }
        plan["filters"] = .array(filters)
        var orderBy: [WireValue] = []
        for order in source["orderBy"]?.arrayValue ?? [] {
            guard let entry = order.objectValue else { continue }
            var converted = WireObject()
            converted["id"] = entry["outputId"] ?? .null
            converted["direction"] = entry["direction"] ?? .null
            orderBy.append(.object(converted))
        }
        plan["orderBy"] = .array(orderBy)
        plan["limit"] = source["limit"] ?? .null
        if let financialPlan = parameters["financialPlan"]?.objectValue {
            for key in SavedAnalysesArea.financialPlanKeys where financialPlan[key] != nil {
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
        if case .double(let number) = value { return number == number.rounded(.towardZero) ? Int(exactly: number) : nil }
        return nil
    }

    /// A compiled spec's columns as the route's JSON carries them.
    private static func compiledColumns(_ columns: [JSONValue]) -> [WireObject] {
        columns.map { column in
            guard let object = toWireValue(column).objectValue else { return WireObject() }
            return object
        }
    }

    private static func toWireValue(_ value: JSONValue) -> WireValue {
        switch value {
        case .null: return .null
        case .bool(let flag): return .bool(flag)
        case .int(let number): return .number(Double(number))
        case .double(let number): return .number(number)
        case .string(let text): return .string(text)
        case .array(let items): return .array(items.map(toWireValue))
        case .object(let object):
            var out = WireObject()
            for (key, item) in object { out[key] = toWireValue(item) }
            return .object(out)
        }
    }

    // MARK: - finalizeSavedAnalysisResult

    /// `finalizeSavedAnalysisResult`: the scenario-model and workbench pipeline, then the
    /// formula model over its rows; the stored result and its completeness.
    static func finalize(_ result: WireObject, _ parameters: WireObject) throws -> (WireObject, Bool) {
        // `applyAnalysisScenarioModel` before the workbench (Astra audit-102 #55).
        var prepared = try ScenarioModel.apply(result, parameters["scenarioModel"]?.objectValue)
        var workbenchInput = AnalysisWorkbenchResult(
            rows: prepared["rows"]?.arrayValue?.compactMap(\.objectValue) ?? [],
            columns: prepared["columns"]?.arrayValue?.compactMap(\.objectValue) ?? [],
            declaredColumns: prepared["declaredColumns"]?.arrayValue?.compactMap(\.objectValue),
            window: prepared["window"]?.objectValue ?? WireObject(),
            coverage: prepared["coverage"]?.objectValue,
            complete: nil)
        workbenchInput = try AnalysisWorkbench.apply(
            workbenchInput, parameters["workbench"]?.objectValue ?? WireObject())
        var complete = workbenchInput.isComplete
        prepared["rows"] = .array(workbenchInput.rows.map(WireValue.object))
        prepared["columns"] = .array(workbenchInput.columns.map(WireValue.object))
        prepared["declaredColumns"] = .array((workbenchInput.declaredColumns ?? []).map(WireValue.object))
        prepared["window"] = .object(workbenchInput.window)
        prepared["coverage"] = .object(workbenchInput.coverage ?? WireObject())
        prepared["complete"] = .bool(complete)
        prepared["transformationErrors"] = .array(workbenchInput.transformationErrors)
        prepared["transformationCoverage"] = .array(workbenchInput.transformationCoverage)
        prepared["preparationLineage"] = .array(workbenchInput.preparationLineage)
        let formulaModel = parameters["formulaModel"]?.objectValue ?? WireObject()
        let formulas = formulaModel["formulas"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let assumptionList = formulaModel["assumptions"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let assumptionValues = formulaModel["assumptionValues"]?.objectValue ?? WireObject()
        var assumptions = WireObject()
        var assumptionUnits = WireObject()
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
        var formulaColumns: [WireObject] = []
        for formula in formulas where formula["scope"]?.stringValue == "row" {  // lint:allow string-literal-compare the TypeScript saved-analysis contract's own kind, status and scope spellings
            var column = WireObject()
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
        func appended(_ columns: [WireObject]) -> [WireObject] {
            columns.filter { !formulaIds.contains($0["id"]?.stringValue ?? "") } + formulaColumns
        }
        complete = formulaResult.complete && workbenchInput.isComplete
        var coverage = workbenchInput.coverage ?? WireObject()
        coverage["complete"] = .bool(complete)
        coverage["status"] = .string(complete ? "complete" : "partial")
        var final = prepared
        final["complete"] = .bool(complete)
        final["coverage"] = .object(coverage)
        if !formulas.isEmpty {
            final["sourceResult"] = result["sourceResult"] ?? .object(prepared)
        }
        final["rows"] = .array(formulaResult.rows.map(WireValue.object))
        final["columns"] = .array(appended(workbenchInput.columns).map(WireValue.object))
        if let declared = workbenchInput.declaredColumns, !declared.isEmpty {
            final["declaredColumns"] = .array(appended(declared).map(WireValue.object))
        }
        final["formulaSummaries"] = .object(formulaResult.summaries)
        final["formulaErrors"] = .array(formulaResult.errors.map(\.jsonValue))
        final["formulaLanguageVersion"] = .string(AnalysisFormulaEvaluation.languageVersion)
        return (final, complete)
    }
}
