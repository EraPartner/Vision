import Foundation
import VisionNativeCore

/// The execution routes of `routes/analysis.ts`: `/execute` (the SQL and visual modes
/// with the scenario-model, workbench and formula-model pipeline over the result),
/// `/cancel/:requestId`, `/drill` (the rebuilt plan of a result row), `/pivot`, and
/// `/saved/:id/run`, with the error mapping the analysis routes share.
enum AnalysisExecutionArea {
    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, research: ResearchStack
    ) {
        backend.serve(OpenAPIOperations.ExecuteAnalysis.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await AnalysisFinancialDatasets.withBenchmarks([benchmarkPlan(body)], research: research) {
                try await database.run { session in
                    HandlerResult(data: try execute(session, body).envelopeValue)
                }
            }
        }
        backend.serve(OpenAPIOperations.CancelAnalysis.self) { request in
            let requestId = try cancelRequestId(request)
            return HandlerResult(data: cancel(requestId).envelopeValue)
        }
        backend.serve(OpenAPIOperations.DrillAnalysis.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await AnalysisFinancialDatasets.withBenchmarks([benchmarkPlan(body)], research: research) {
                try await database.run { session in
                    HandlerResult(data: try drill(session, body).envelopeValue)
                }
            }
        }
        backend.serve(OpenAPIOperations.ExecuteAnalysisPivot.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await AnalysisFinancialDatasets.withBenchmarks([benchmarkPlan(body)], research: research) {
                try await database.run { session in
                    HandlerResult(data: try pivot(session, body).envelopeValue)
                }
            }
        }
        backend.serve(OpenAPIOperations.RunSavedAnalysis.self) { request in
            let id = try SavedAnalysesArea.pathId(request)
            let plan = try await database.run { session in SavedAnalysisRuns.financialPlan(session, id: id) }
            return try await AnalysisFinancialDatasets.withBenchmarks([plan], research: research) {
                try await database.run { session in
                    // The route's `inputError` catch: a failed run answers its cause, not a bare
                    // server error (Astra audit-102 #64).
                    do {
                        return HandlerResult(data: try SavedAnalysisRuns.run(session, id: id))
                    } catch {
                        throw inputError(error)
                    }
                }
            }
        }
    }

    /// The visual plan of an execute, drill or pivot body, whose benchmark chart (if any)
    /// is fetched before the database session opens (Astra audit-102 #51). A SQL-mode body
    /// has none.
    static func benchmarkPlan(_ body: WireValue) -> WireObject? {
        guard let object = body.objectValue, object["mode"]?.stringValue != "sql" else { return nil }
        return object["plan"]?.objectValue
    }

    // MARK: - Error mapping

    /// `analysisFailure`: the message, status, code and position a service error carries.
    private struct AnalysisFailure {
        var message: String
        var status: Int?
        var code: String?
        var position: String?
    }

    private static func failure(_ error: any Error) -> AnalysisFailure {
        if let failure = error as? AnalysisExecutor.Failure {
            return AnalysisFailure(message: failure.message, status: nil, code: failure.code, position: failure.position)
        }
        if let failure = error as? AnalysisFinancialDatasets.Failure {
            return AnalysisFailure(message: failure.message, status: nil, code: nil, position: nil)
        }
        if let failure = error as? AnalysisPivot.Failure {
            return AnalysisFailure(message: failure.message, status: nil, code: nil, position: nil)
        }
        if let failure = error as? SavedAnalysisRuns.Failure {
            return AnalysisFailure(message: failure.message, status: nil, code: failure.code, position: nil)
        }
        if let violation = error as? AnalysisSQLRules.Violation {
            return AnalysisFailure(message: violation.message, status: nil, code: nil, position: nil)
        }
        if let failure = error as? VisualCompiler.Failure {
            return AnalysisFailure(message: failure.message, status: nil, code: nil, position: nil)
        }
        if let failure = error as? AnalysisExtensionFailure {
            return AnalysisFailure(
                message: failure.message, status: nil, code: failure.code, position: nil)
        }
        if let failure = error as? AnalysisFormulaError {
            return AnalysisFailure(message: failure.message, status: nil, code: failure.code.rawValue, position: nil)
        }
        let failure = AnalysisFailure(message: String(describing: error), status: nil, code: nil, position: nil)
        return failure
    }

    /// The SQLSTATE classes of a server fault, and the network error codes, the routes
    /// rethrow instead of answering a rejected analysis.
    private static func isServerFault(_ failure: AnalysisFailure) -> Bool {
        guard failure.status == nil, let code = failure.code else { return false }
        let network = ["ECONNREFUSED", "ECONNRESET", "ETIMEDOUT", "EPIPE", "EHOSTUNREACH", "ENETUNREACH", "ENOTFOUND", "EAI_AGAIN"]
        if network.contains(code) { return true }
        return code.count == 5
            && ["08", "53", "57P", "58", "XX"].contains(String(code.prefix(2)))
    }

    /// The execute route's catch: a cancel or timeout answers 408, anything else the
    /// route did not reject itself is a rejected analysis.
    private static func executionRejected(_ error: any Error) -> any Error {
        let failure = failure(error)
        if isServerFault(failure) { return error }
        let status = failure.code == "57014" ? 408 : 400  // lint:allow string-literal-compare the TypeScript analysis routes' own mode, status and scope spellings
        let location = failure.position != nil && failure.position != ""
            ? " (SQL character \(failure.position!))" : ""
        return BackendHTTPError(
            status: status,
            code: failure.code == "57014" ? "ANALYSIS_CANCELLED_OR_TIMED_OUT" : "ANALYSIS_EXECUTION_REJECTED",  // lint:allow string-literal-compare the TypeScript analysis routes' own mode, status and scope spellings
            message: "\(failure.message)\(location)")
    }

    /// `inputError`: a service error the route answers as an invalid analysis request.
    /// An error that already carries its HTTP status and code (an `AppError`) keeps them.
    static func inputError(_ error: any Error) -> any Error {
        if let tagged = error as? SavedAnalysisRuns.TaggedRunFailure { return inputError(tagged.cause) }
        if error is BackendHTTPError { return error }
        let failure = failure(error)
        if isServerFault(failure) { return error }
        if let status = failure.status, status != 0, status != 400 {
            return BackendHTTPError(
                status: status, code: failure.code ?? "INVALID_ANALYSIS_REQUEST", message: failure.message)
        }
        return BackendHTTPError(
            status: 400, code: failure.code ?? "INVALID_ANALYSIS_REQUEST", message: failure.message)
    }

    // MARK: - /execute

    /// `POST /execute`: compile the plan or take the SQL, run it, then the pipeline.
    static func execute(_ session: BackendSession, _ body: WireValue) throws -> WireObject {
        try prepareExecute(session, body)()
    }

    /// `execute` up to where the database is no longer needed.
    static func prepareExecute(_ session: BackendSession, _ body: WireValue) throws -> AnalysisExecutor.Prepared {
        guard let object = body.objectValue else {
            throw BackendHTTPError.validation("body: Invalid input: expected object, received \(body.validationTypeName)")
        }
        let mode = object["mode"]?.stringValue ?? "sql"
        let requestId = optionalString(object, "requestId")
        let limit = try optionalNumber(object, "limit")
        let offset = try optionalNumber(object, "offset")
        let workbench = optionalLooseObject(object, "workbench")
        let scenarioModel = optionalLooseObject(object, "scenarioModel")
        let formulaModel = optionalLooseObject(object, "formulaModel")
        var sqlColumns: [WireObject] = []
        if mode == "sql" {  // lint:allow string-literal-compare the TypeScript analysis routes' own mode, status and scope spellings
            sqlColumns = try columnList(object["columns"], "columns") ?? []
        } else if mode != "visual" {
            throw BackendHTTPError.validation(
                "mode: Invalid option: expected \"visual\" | \"sql\", received \"\(mode)\"")
        }
        do {
            let financialPlan: WireObject?
            let compiled: VisualCompiler.Compiled?
            let sql: String
            var values: [WireValue] = []
            var datasetIds: [String] = []
            var fallbackColumns: [WireValue] = []
            if mode == "visual" {  // lint:allow string-literal-compare the TypeScript analysis routes' own mode, status and scope spellings
                guard let plan = optionalPlan(object["plan"]) else {
                    throw BackendHTTPError.validation(
                        "plan: Invalid input: expected object, received \(object["plan"]?.validationTypeName ?? "undefined")")
                }
                compiled = try VisualCompiler.compile(.object(plan))
                financialPlan = AnalysisFinancialDatasets.isFinancialDataset(plan["datasetId"]?.stringValue)
                    ? plan : nil
                sql = compiled?.sql ?? ""
                values = compiled?.values ?? []
                datasetIds = compiled?.datasetIds ?? []
                fallbackColumns = toWireColumns(compiled?.columns ?? [])
            } else {
                guard let text = object["sql"]?.stringValue else {
                    throw BackendHTTPError.validation(
                        "sql: Invalid input: expected string, received \(object["sql"]?.validationTypeName ?? "undefined")")
                }
                compiled = nil
                financialPlan = nil
                sql = text
                values = try scalarList(object["values"], "values")
                datasetIds = try stringList(object["datasetIds"], "datasetIds") ?? []
                fallbackColumns = sqlColumns.map(WireValue.object)
            }
            let run: AnalysisExecutor.Prepared
            if let plan = financialPlan {
                let raw = try AnalysisFinancialDatasets.execute(
                    session, plan: plan, requestId: requestId, offset: offset, limit: limit)
                run = { raw }
            } else {
                var request = AnalysisExecutor.Request(
                    requestId: requestId, sql: sql, values: values, datasetIds: datasetIds)
                if let limit {
                    request.limit = limit
                } else if mode == "visual", let planLimit = visualPlanLimit(compiled) {  // lint:allow string-literal-compare the TypeScript analysis routes' own mode, status and scope spellings
                    request.limit = planLimit
                }
                request.offset = offset
                run = try AnalysisExecutor.prepare(session, request)
            }
            let isCompiled = compiled != nil
            return { [values, fallbackColumns] in
                do {
                    var result = try run()
                    if result["declaredColumns"] == nil { result["declaredColumns"] = .array(fallbackColumns) }
                    result["generatedSql"] = .string(sql)
                    // The values of its `$1`, `$2`: the SQL alone would compare with nothing. Swift only.
                    if isCompiled, !values.isEmpty { result["generatedSqlValues"] = .array(values) }
                    result = try ScenarioModel.apply(result, scenarioModel)
                    result = try workbenchApplied(result, workbench)
                    if let formulaModel { result = try formulaModelApplied(result, formulaModel) }
                    return result
                } catch let invalid as BackendHTTPError where invalid.code == "VALIDATION_ERROR" {  // lint:allow string-literal-compare the envelope's validation code
                    throw invalid
                } catch {
                    throw executionRejected(error)
                }
            }
        } catch let invalid as BackendHTTPError where invalid.code == "VALIDATION_ERROR" {  // lint:allow string-literal-compare the envelope's validation code
            // The body's zod issues (`parseInput` runs before the route's try).
            throw invalid
        } catch {
            throw executionRejected(error)
        }
    }

    /// The compiled plan's own `visualPlan.limit`, the executor's default page size.
    private static func visualPlanLimit(_ compiled: VisualCompiler.Compiled?) -> Double? {
        guard let limit = compiled?.visualPlan.objectValue?["limit"] else { return nil }
        if case .int(let number) = limit { return Double(number) }
        if case .double(let number) = limit { return number }
        if case .string(let text) = limit { return Double(text) }
        return nil
    }

    /// `applyAnalysisWorkbench` merged over a result object: the pipeline's rows,
    /// columns, window, coverage and completeness, the byte length of its rows, and
    /// `sourceResult` when a transformation ran.
    private static func workbenchApplied(_ result: WireObject, _ workbench: WireObject?) throws -> WireObject {
        var input = AnalysisWorkbenchResult(
            rows: result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? [],
            columns: result["columns"]?.arrayValue?.compactMap(\.objectValue) ?? [],
            declaredColumns: result["declaredColumns"]?.arrayValue?.compactMap(\.objectValue),
            window: result["window"]?.objectValue ?? WireObject(),
            coverage: result["coverage"]?.objectValue,
            complete: nil)
        let steps = workbench?["steps"]?.arrayValue ?? []
        let time = workbench?["time"]?.objectValue
        let transformed = !steps.isEmpty
            || (time?["dateColumn"]?.stringValue != nil && (time?["valueColumns"]?.arrayValue ?? []).isEmpty == false)
        input = try AnalysisWorkbench.apply(input, workbench ?? WireObject())
        var out = result
        if transformed { out["sourceResult"] = .object(result) }
        out["rows"] = .array(input.rows.map(WireValue.object))
        out["columns"] = .array(input.columns.map(WireValue.object))
        out["declaredColumns"] = .array((input.declaredColumns ?? input.columns).map(WireValue.object))
        out["window"] = .object(input.window)
        out["complete"] = .bool(input.complete ?? false)
        var coverage = input.coverage ?? WireObject()
        coverage["complete"] = .bool(input.isComplete)
        coverage["status"] = .string(input.isComplete ? "complete" : "partial")
        out["coverage"] = .object(coverage)
        out["byteLength"] = .int(WireValue.jsonByteCount(of: input.rows))
        out["transformationErrors"] = .array(input.transformationErrors)
        out["preparationLineage"] = .array(input.preparationLineage)
        out["transformationCoverage"] = .array(input.transformationCoverage)
        return out
    }

    /// `applyAnalysisFormulaModel`: the row formulas over the result, with their columns
    /// and the completeness their evaluation gives.
    private static func formulaModelApplied(_ result: WireObject, _ model: WireObject) throws -> WireObject {
        let assumptions = try assumptionValues(model)
        var request = AnalysisFormulaRequest(rows: result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? [])
        request.formulas = model["formulas"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let columns = (result["declaredColumns"]?.arrayValue?.compactMap(\.objectValue) ?? [])
        let working = columns.isEmpty
            ? (result["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []) : columns
        request.columns = working
        request.assumptions = assumptions.values
        request.assumptionUnits = assumptions.units
        request.inputComplete = isComplete(result)
        let evaluated: AnalysisFormulaEvaluation
        do {
            evaluated = try AnalysisFormulaEngine.evaluate(request)
        } catch let error as AnalysisFormulaError {
            throw error
        }
        var formulaColumns: [WireObject] = []
        for formula in request.formulas where formula["scope"]?.stringValue == "row" {  // lint:allow string-literal-compare the TypeScript analysis routes' own mode, status and scope spellings
            var column = WireObject()
            column["id"] = formula["id"] ?? .null
            column["label"] = formula["label"].flatMap { $0 == .null ? nil : $0 } ?? formula["id"] ?? .null
            column["type"] = formula["resultType"].flatMap { $0 == .null ? nil : $0 } ?? .string("decimal")
            column["nullable"] = .bool(true)
            if let unit = evaluated.formulaUnits.first(where: { $0.name == formula["id"]?.stringValue && !$0.unit.isFunction })?.unit {
                column["unit"] = .object(unit.fields)
            }
            formulaColumns.append(column)
        }
        let ids = Set(formulaColumns.compactMap { $0["id"]?.stringValue })
        func appended(_ columns: [WireObject]) -> [WireObject] {
            columns.filter { !ids.contains($0["id"]?.stringValue ?? "") } + formulaColumns
        }
        let complete = isComplete(result) && evaluated.complete
        var out = result
        if !request.formulas.isEmpty { out["sourceResult"] = result["sourceResult"] ?? .object(result) }
        out["rows"] = .array(evaluated.rows.map(WireValue.object))
        out["complete"] = .bool(complete)
        var coverage = result["coverage"]?.objectValue ?? WireObject()
        coverage["complete"] = .bool(complete)
        coverage["status"] = .string(complete ? "complete" : "partial")
        out["coverage"] = .object(coverage)
        out["columns"] = .array(appended(working).map(WireValue.object))
        out["declaredColumns"] = .array(appended(working).map(WireValue.object))
        out["formulaSummaries"] = .object(evaluated.summaries)
        out["formulaErrors"] = .array(evaluated.errors.map(\.jsonValue))
        out["formulaLanguageVersion"] = .string(AnalysisFormulaEvaluation.languageVersion)
        return out
    }

    /// The assumption values and units a formula model carries.
    private static func assumptionValues(_ model: WireObject) throws -> (values: WireObject, units: WireObject) {
        var values = WireObject()
        var units = WireObject()
        let assumptionValues = model["assumptionValues"]?.objectValue ?? WireObject()
        for item in model["assumptions"]?.arrayValue?.compactMap(\.objectValue) ?? [] {
            guard let id = item["id"]?.stringValue else { continue }
            values[id] = assumptionValues[id] ?? item["defaultValue"] ?? .null
            if let unit = item["unit"], unit != .null { units[id] = unit }
        }
        return (values, units)
    }

    /// `isCompleteAnalysisResult` over a result object.
    private static func isComplete(_ result: WireObject) -> Bool {
        AnalysisWorkbenchResult(
            rows: result["rows"]?.arrayValue?.compactMap(\.objectValue) ?? [],
            columns: result["columns"]?.arrayValue?.compactMap(\.objectValue) ?? [],
            declaredColumns: result["declaredColumns"]?.arrayValue?.compactMap(\.objectValue),
            window: result["window"]?.objectValue ?? WireObject(),
            coverage: result["coverage"]?.objectValue,
            complete: result["complete"]?.boolValue).isComplete
    }

    // MARK: - /cancel/:requestId

    /// `cancelParamsSchema`: the request id the registry is keyed by.
    static func cancelRequestId(_ request: InProcessRequest) throws -> String {
        try cancelRequestId(request.pathParameters["requestId"])
    }

    /// The typed request id (ADR-276): the native service passes its correlation token
    /// directly; the parity envelope keeps the path parse above.
    static func cancelRequestId(_ raw: String?) throws -> String {
        guard let requestId = raw, !requestId.isEmpty else {
            throw BackendHTTPError.validation("requestId must be a non-empty string")
        }
        guard AnalysisFinancialDatasets.matchesRequestId(requestId) else {
            throw BackendHTTPError.validation(
                "requestId: Invalid string: must match pattern /^[A-Za-z0-9_-]{8,128}$/")
        }
        return requestId
    }

    /// `cancelAnalysisQuery` shaped for the route.
    static func cancel(_ requestId: String) -> WireObject {  // lint:allow raw-id the analysis request id the registry keys by
        let cancelled = AnalysisExecutor.cancel(requestId)
        var out = WireObject()
        out["cancelled"] = .bool(cancelled.cancelled)
        if let reason = cancelled.reason { out["reason"] = .string(reason) }
        return out
    }

    // MARK: - /drill

    /// `POST /drill`: the rebuilt plan of a result row, at most eight of the dataset's
    /// fields, ordered by its primary key.
    static func drill(_ session: BackendSession, _ body: WireValue) throws -> WireObject {
        try prepareDrill(session, body)()
    }

    /// `drill` up to where the database is no longer needed.
    static func prepareDrill(_ session: BackendSession, _ body: WireValue) throws -> AnalysisExecutor.Prepared {
        guard let object = body.objectValue else {
            throw BackendHTTPError.validation("body: Invalid input: expected object, received \(body.validationTypeName)")
        }
        let plan = try drillPlan(object)
        let row = object["row"]?.objectValue
        let requestId = optionalString(object, "requestId")
        let datasetId = plan["datasetId"]?.stringValue ?? ""
        let dataset = try datasetById(datasetId)
        let primaryKey = primaryKeyOf(datasetId, dataset)
        if primaryKey.isEmpty {
            throw BackendHTTPError.validation("Drill-through dataset has no fields")
        }
        // A malformed group or filter is refused: dropping it broadened the drill-through
        // (Astra audit-102 #59).
        let groups = try stringList(plan["groups"], "plan.groups") ?? []
        let planFilters = plan["filters"]?.arrayValue ?? []
        for (index, item) in planFilters.enumerated() where item.objectValue == nil {
            throw BackendHTTPError.validation(
                "plan.filters.\(index): Invalid input: expected object, received \(item.validationTypeName)")
        }
        var filters = planFilters.compactMap(\.objectValue)
        for fieldId in groups {
            var filter = WireObject()
            filter["fieldId"] = .string(fieldId)
            let value = row?[fieldId]
            if value == nil || value == .null {
                filter["operator"] = .string("is-null")
            } else {
                filter["operator"] = .string("eq")
                filter["value"] = value
            }
            filters.append(filter)
        }
        let fieldIds = datasetFieldIds(datasetId, dataset)
        var fields: [String] = [primaryKey]
        for id in fieldIds where id != primaryKey {
            if fields.count >= 8 { break }
            if !fields.contains(id) { fields.append(id) }
        }
        var drillPlan = plan
        drillPlan["fields"] = .array(fields.map(WireValue.string))
        drillPlan["filters"] = .array(filters.map(WireValue.object))
        drillPlan["groups"] = .array([])
        drillPlan["measures"] = .array([])
        drillPlan["orderBy"] = .array([.object(WireObject([("id", .string(primaryKey)), ("direction", .string("asc"))]))])
        drillPlan["limit"] = .int(100)
        // A field the catalog no longer has answers as the request's error, not a 500
        // (Astra audit-102 #60).
        let compiled: VisualCompiler.Compiled
        do {
            compiled = try VisualCompiler.compile(.object(drillPlan))
        } catch {
            throw inputError(error)
        }
        let run: AnalysisExecutor.Prepared
        if AnalysisFinancialDatasets.isFinancialDataset(datasetId) {
            let result = try inputErrorCaught {
                try AnalysisFinancialDatasets.execute(
                    session, plan: drillPlan, requestId: requestId, offset: nil, limit: 100)
            }
            run = { result }
        } else {
            run = try inputErrorCaught {
                var request = AnalysisExecutor.Request(
                    requestId: requestId, sql: compiled.sql, values: compiled.values,
                    datasetIds: compiled.datasetIds)
                request.limit = 100
                request.offset = 0
                return try AnalysisExecutor.prepare(session, request)
            }
        }
        let (sql, columns) = (compiled.sql, toWireColumns(compiled.columns))
        return {
            var out = try inputErrorCaught(run)
            out["generatedSql"] = .string(sql)
            if out["declaredColumns"] == nil { out["declaredColumns"] = .array(columns) }
            return out
        }
    }

    /// The drill plan the route drills through.
    private static func drillPlan(_ object: WireObject) throws -> WireObject {
        guard let plan = optionalPlan(object["plan"]) else {
            throw BackendHTTPError.validation(
                "plan: Invalid input: expected object, received \(object["plan"]?.validationTypeName ?? "undefined")")
        }
        return plan
    }

    /// One dataset the catalog serves, its drill rejections mirroring the route's.
    private static func datasetById(_ id: String) throws -> AnalysisCatalogArea.CatalogDataset? {
        if let dataset = AnalysisCatalogArea.datasets.first(where: { $0.id == id })?.dataset {
            return dataset
        }
        if AnalysisCatalogArea.financialDatasetIds.contains(id) { return nil }
        throw BackendHTTPError.validation("Unknown drill-through dataset")
    }

    /// The dataset's primary key: the fixed map's, else its first field.
    private static func primaryKeyOf(_ id: String, _ dataset: AnalysisCatalogArea.CatalogDataset?) -> String {
        let fixed = ["transactions": "transaction_id", "accounts": "account_id", "holdings": "event_id", "cash-flows": "cash_flow_id"]
        if let key = fixed[id] { return key }
        if let dataset { return dataset.fields.first?.0 ?? "" }
        return AnalysisCatalogArea.financialDatasetColumns[id]?.fields.first?.id ?? ""
    }

    /// The dataset's field ids, the fixed slice of seven the drill selects from.
    private static func datasetFieldIds(_ id: String, _ dataset: AnalysisCatalogArea.CatalogDataset?) -> [String] {
        if let dataset { return dataset.fields.map(\.0) }
        return AnalysisCatalogArea.financialDatasetColumns[id]?.fields.map(\.id) ?? []
    }

    /// A compiled spec's columns as the result's `declaredColumns` fallback.
    private static func toWireColumns(_ columns: [JSONValue]) -> [WireValue] {
        columns.map { WireValue($0) }
    }

    /// The route's `inputError` over a service call's thrown error.
    private static func inputErrorCaught<Value>(_ body: () throws -> Value) throws -> Value {
        do {
            return try body()
        } catch {
            throw inputError(error)
        }
    }

    // MARK: - /pivot

    /// `POST /pivot`: the complete-source pivot levels.
    static func pivot(_ session: BackendSession, _ body: WireValue) throws -> WireObject {
        try preparePivot(session, body)()
    }

    /// `pivot` up to where the database is no longer needed.
    static func preparePivot(_ session: BackendSession, _ body: WireValue) throws -> AnalysisExecutor.Prepared {
        guard let object = body.objectValue else {
            throw BackendHTTPError.validation("body: Invalid input: expected object, received \(body.validationTypeName)")
        }
        guard let plan = optionalPlan(object["plan"]) else {
            throw BackendHTTPError.validation(
                "plan: Invalid input: expected object, received \(object["plan"]?.validationTypeName ?? "undefined")")
        }
        let datasetId = plan["datasetId"]?.stringValue ?? ""
        guard AnalysisCatalogArea.datasets.contains(where: { $0.id == datasetId })
            || AnalysisCatalogArea.financialDatasetIds.contains(datasetId)
        else {
            // A plain `Error` inside the route's try: `inputError` answers it.
            throw SavedAnalysesArea.analysisError(400, "Unsupported pivot dataset")
        }
        let config = optionalLooseObject(object, "config")
        // The schema's string lists: a malformed axis is refused, not read as no grouping
        // (Astra audit-102 #58).
        for key in ["rows", "columns", "values"] {
            _ = try stringList(config?[key], "config.\(key)")
        }
        let requestId = optionalString(object, "requestId")
        let run = try inputErrorCaught {
            try AnalysisPivot.prepare(session, plan: plan, config: config, requestId: requestId)
        }
        return { try inputErrorCaught(run) }
    }

    // MARK: - The request shapes

    /// A string the plan and options read; `null` counts as absent.
    private static func optionalString(_ object: WireObject, _ key: String) -> String? {
        guard let value = object[key], value != .null else { return nil }
        return value.stringValue
    }

    /// A number the options read; `null` counts as absent.
    /// `z.number().optional()`: another kind is refused, not read as absent, so a string
    /// limit no longer became the 500-row default (Astra audit-102 #57).
    private static func optionalNumber(_ object: WireObject, _ key: String) throws -> Double? {
        guard let value = object[key], value != .null else { return nil }
        if case .number(let number) = value { return number }
        throw BackendHTTPError.validation(
            "\(key): Invalid input: expected number, received \(value.validationTypeName)")
    }

    /// A loose object the pipeline reads: any value passes, only the kind is checked.
    private static func optionalLooseObject(_ object: WireObject, _ key: String) -> WireObject? {
        guard let value = object[key], value != .null else { return nil }
        return value.objectValue
    }

    /// `visualPlanSchema` as the execution routes parse it: a loose object whose known
    /// keys carry their checked types.
    private static func optionalPlan(_ value: WireValue?) -> WireObject? {
        guard let plan = value?.objectValue else { return nil }
        return plan
    }

    /// A string list the request carries.
    private static func stringList(_ value: WireValue?, _ field: String) throws -> [String]? {
        guard let value, value != .null else { return nil }
        guard let list = value.arrayValue else {
            throw BackendHTTPError.validation("\(field): Invalid input")
        }
        for (index, item) in list.enumerated() where item.stringValue == nil {
            throw BackendHTTPError.validation("\(field).\(index): Invalid input: expected string, received \(item.validationTypeName)")
        }
        return list.compactMap(\.stringValue)
    }

    /// `values`: the scalar parameters a SQL request binds.
    private static func scalarList(_ value: WireValue?, _ field: String) throws -> [WireValue] {
        guard let value, value != .null else { return [] }
        guard let list = value.arrayValue else {
            throw BackendHTTPError.validation("\(field): Invalid input")
        }
        for (index, item) in list.enumerated() {
            switch item {
            case .string, .number, .bool, .null: continue
            case .array, .object:
                throw BackendHTTPError.validation("\(field).\(index): Invalid input")
            }
        }
        return list
    }

    /// `columns`: the declared columns a SQL request carries.
    private static func columnList(_ value: WireValue?, _ field: String) throws -> [WireObject]? {
        guard let value, value != .null else { return nil }
        guard let list = value.arrayValue else {
            throw BackendHTTPError.validation("\(field): Invalid input")
        }
        var out: [WireObject] = []
        for (index, item) in list.enumerated() {
            guard let entry = item.objectValue else {
                throw BackendHTTPError.validation(
                    "\(field).\(index): Invalid input: expected object, received \(item.validationTypeName)")
            }
            guard entry["id"]?.stringValue != nil else {
                throw BackendHTTPError.validation(
                    "\(field).\(index).id: Invalid input: expected string, received \(entry["id"]?.validationTypeName ?? "undefined")")
            }
            out.append(entry)
        }
        return out
    }
}
