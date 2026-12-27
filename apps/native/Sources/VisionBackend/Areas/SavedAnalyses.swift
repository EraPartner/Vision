import Foundation
import VisionNativeCore

/// The saved-analysis persistence reads and the delete of `routes/analysis.ts`
/// (`listSavedAnalyses`, `getSavedAnalysis`, `listSavedAnalysisVersions`,
/// `deleteSavedAnalysis` of `services/savedAnalysisService.ts`): the current-version
/// join with the last successful run's result, the version history and the delete.
///
/// The create, update, restore and run routes stay on Bun until the definition
/// contract sub-phase of P23; they write the definition the reads here echo.
///
/// Bun keeps no in-memory cache over these tables (ADR-270 decision 4).
enum SavedAnalysesArea {
    /// `ANALYSIS_WORKSPACES` of `@vision/types/analysis`, the enum the list query and
    /// the table's CHECK share.
    static let workspaces: Set<String> = ["budgeting", "portfolio", "research", "cross-workspace"]

    /// The list query's only key.
    private static let workspaceKey = "workspace"

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.ListSavedAnalyses.self) { request in
            let workspace = try SavedAnalysesArea.listQuery(request)
            return try await database.run { session in
                try inputErrors { try SavedAnalysesArea.list(session, workspace: workspace) }
            }
        }
        backend.serve(OpenAPIOperations.GetSavedAnalysis.self) { request in
            let id = try SavedAnalysesArea.pathId(request)
            return try await database.run { session in
                try SavedAnalysesArea.detail(session, id: id)
            }
        }
        backend.serve(OpenAPIOperations.ListSavedAnalysisVersions.self) { request in
            let id = try SavedAnalysesArea.pathId(request)
            return try await database.run { session in
                try SavedAnalysesArea.versions(session, id: id)
            }
        }
        backend.serve(OpenAPIOperations.DeleteSavedAnalysis.self) { request in
            let id = try SavedAnalysesArea.pathId(request)
            return try await database.run { session in
                try SavedAnalysesArea.delete(session, id: id)
            }
        }
        backend.serve(OpenAPIOperations.CreateSavedAnalysis.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await database.run { session in
                try inputErrors { try SavedAnalysesArea.create(session, body: body) }
            }
        }
        backend.serve(OpenAPIOperations.UpdateSavedAnalysis.self) { request in
            let id = try SavedAnalysesArea.pathId(request)
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await database.run { session in
                try inputErrors { try SavedAnalysesArea.update(session, id: id, body: body) }
            }
        }
        backend.serve(OpenAPIOperations.RestoreSavedAnalysisVersion.self) { request in
            let id = try SavedAnalysesArea.pathId(request)
            let body = try RequestBody.parseWire(request.body) ?? .null
            return try await database.run { session in
                try inputErrors { try SavedAnalysesArea.restore(session, id: id, body: body) }
            }
        }
    }

    /// The routes' `catch (error) { inputError(res, error) }` around the service call.
    static func inputErrors<Result>(_ body: () throws -> Result) throws -> Result {
        do { return try body() } catch { throw AnalysisExecutionArea.inputError(error) }
    }

    // MARK: - The request inputs

    /// `savedIdParamsSchema`: a non-empty path segment (the template never captures an
    /// empty one), so the id passes as written.
    static func pathId(_ request: InProcessRequest) throws -> String {
        guard let id = request.pathParameters["id"], !id.isEmpty else {
            throw BackendHTTPError.validation("id must be a non-empty string")
        }
        return id
    }

    /// `savedListQuerySchema`: `workspace` absent, `""` or one of the workspaces; a
    /// repeated key is the array the union rejects, like any other value. The zod issue
    /// `parseInput` raises as `ValidationError`.
    static func listQuery(_ request: InProcessRequest) throws -> String? {
        let values = request.queryItems.filter { $0.name == workspaceKey }.map { $0.value ?? "" }
        if values.isEmpty { return nil }
        guard values.count == 1, values[0].isEmpty || workspaces.contains(values[0]) else {
            throw BackendHTTPError.validation("workspace: Invalid input")
        }
        return values[0].isEmpty ? nil : values[0]
    }

    // MARK: - The rows

    /// A stored jsonb document echoed as `JSON.parse` reads it; SQL NULL stays null.
    static func json(_ row: SQLRow, _ column: String) throws -> JSONValue {
        guard let text = try row.optionalText(column) else { return .null }
        guard let value = WireValue.parse(text) else {
            throw SQLRowDecodingError(column: column, problem: "not JSON")
        }
        return value.envelopeValue
    }

    /// A stored list. A JSON null in its place, as an AI proposal could store before, reads as the
    /// empty list: one such row must not hide the whole library.
    static func list(_ row: SQLRow, _ column: String) throws -> WireValue {
        let value = WireValue.parse(try row.optionalText(column) ?? "null") ?? .null
        return value == .null ? .array([]) : value
    }

    /// `mapSaved`: the joined row as the routes answer it.
    static func savedJSON(_ row: SQLRow) throws -> JSONValue {
        var fields: [String: JSONValue] = [
            "id": .string(try row.text("id")),
            "definitionId": .string(try row.text("definition_id")),
            "name": .string(try row.text("name")),
            "workspace": .string(try row.text("workspace")),
            "version": .int(Int(try row.int64("current_version"))),
            "refreshMode": .string(try row.text("refresh_mode")),
            "parameters": try json(row, "parameters_json"),
            "charts": try list(row, "charts_json").envelopeValue,
            "sourceReferences": try list(row, "source_references_json").envelopeValue,
            "refreshStatus": .string(try row.text("refresh_status")),
            "lastSuccessfulRunId": (try row.optionalText("last_successful_run_id")).map(JSONValue.string) ?? .null,
            "lastError": try json(row, "last_error_json"),
            "createdAt": .string(try row.instant("created_at").text),
            "updatedAt": .string(try row.instant("updated_at").text),
            "definition": try json(row, "definition_json"),
            "lastResult": try json(row, "result_json"),
        ]
        if fields["lastResult"] != .null {
            fields["lastResultCurrent"] = .bool(try row.optionalInt64("result_current") == 1)
        }
        return .object(fields)
    }

    /// One saved analysis as the write flows and the proposals read it: the stored jsonb
    /// documents as `JSON.parse` holds them.
    struct SavedJSON {
        let name: String
        let workspace: String
        let definitionId: String  // lint:allow raw-id the TypeScript contract's own saved-analysis, source and pointer spellings
        let version: Int
        let refreshMode: String
        let parameters: WireValue
        let charts: WireValue
        let sourceReferences: WireValue
        let definition: WireValue
    }

    /// The joined row as `SavedJSON`, or nil without one.
    static func savedRow(_ session: BackendSession, id: String) throws -> SavedJSON? {
        try session.row(
            "\(selectSaved) WHERE sa.id = ?",
            [.text(id)]
        ).map { row in
            SavedJSON(
                name: try row.text("name"), workspace: try row.text("workspace"),
                definitionId: try row.text("definition_id"),
                version: Int(try row.int64("current_version")),
                refreshMode: try row.text("refresh_mode"),
                parameters: WireValue.parse(try row.text("parameters_json")) ?? .null,
                charts: try list(row, "charts_json"),
                sourceReferences: try list(row, "source_references_json"),
                definition: WireValue.parse(try row.text("definition_json")) ?? .null)
        }
    }

    /// `selectSaved()`: the current definition version inner-joined, the last
    /// successful run's result left-joined. `result_current` tells whether that run asked what the
    /// current version asks: an edit or a restore keeps the older version's result, and only a new
    /// run answers the new question. A rename, another chart or other notes ask the same.
    static let selectSaved = """
        SELECT sa.id, sa.definition_id, sa.name, sa.workspace, sa.current_version, sa.refresh_mode,
          sa.parameters_json, sa.charts_json, sa.source_references_json, sa.refresh_status,
          sa.last_successful_run_id, sa.last_error_json, sa.created_at, sa.updated_at,
          versions.definition_json, runs.result_json,
          runs.definition_version = sa.current_version OR (
            json_remove(run_versions.definition_json -> 'source', '$.visualOrigin')
              IS json_remove(versions.definition_json -> 'source', '$.visualOrigin')
            AND run_versions.definition_json -> 'calculations' IS versions.definition_json -> 'calculations'
            AND \(["sqlValues", "financialPlan", "workbench", "scenarioModel", "formulaModel"].map {
                "runs.parameters_json -> '\($0)' IS sa.parameters_json -> '\($0)'"
            }.joined(separator: " AND "))
          ) AS result_current
        FROM saved_analyses AS sa
        INNER JOIN saved_analysis_definition_versions AS versions
          ON versions.saved_analysis_id = sa.id AND versions.version = sa.current_version
        LEFT JOIN saved_analysis_runs AS runs ON runs.id = sa.last_successful_run_id
        LEFT JOIN saved_analysis_definition_versions AS run_versions
          ON run_versions.saved_analysis_id = sa.id AND run_versions.version = runs.definition_version
        """

    /// One saved analysis by id, or nil without a current version row.
    static func read(_ session: BackendSession, id: String) throws -> JSONValue? {
        try session.row(
            "\(selectSaved) WHERE sa.id = ?",
            [.text(id)]
        ).map { try savedJSON($0) }
    }

    // MARK: - The routes

    /// `GET /saved`: `updated_at` descending, optionally one workspace.
    static func list(_ session: BackendSession, workspace: String?) throws -> HandlerResult {
        var sql = "\(selectSaved)"
        var arguments: [SQLValue] = []
        if let workspace {
            sql += " WHERE sa.workspace = ?"
            arguments = [.text(workspace)]
        }
        sql += " ORDER BY sa.updated_at DESC"
        let items = try session.rows(sql, arguments).map { try savedJSON($0) }
        return HandlerResult(data: .object(["items": .array(items), "total": .int(items.count)]))
    }

    /// `GET /saved/:id`: the joined row, or the 404 of a missing analysis.
    static func detail(_ session: BackendSession, id: String) throws -> HandlerResult {
        guard let saved = try read(session, id: id) else {
            throw BackendHTTPError.notFound("Saved analysis not found")
        }
        return HandlerResult(data: saved)
    }

    /// `GET /saved/:id/versions`: `version` descending; a missing analysis answers
    /// the empty list, and a legacy version's state stays null.
    static func versions(_ session: BackendSession, id: String) throws -> HandlerResult {
        let items = try session.rows(
            """
            SELECT version, definition_json AS definition, state_json AS state, created_at
            FROM saved_analysis_definition_versions
            WHERE saved_analysis_id = ? ORDER BY version DESC
            """,
            [.text(id)]
        ).map { row in
            JSONValue.object([
                "version": .int(Int(try row.int64("version"))),
                "definition": try json(row, "definition"),
                "state": try json(row, "state"),
                "createdAt": .string(try row.instant("created_at").text),
            ])
        }
        return HandlerResult(data: .object(["items": .array(items), "total": .int(items.count)]))
    }

    /// `DELETE /saved/:id`: 204 with the row gone, the 404 without one. The version
    /// and run rows go with the analysis (their foreign keys cascade).
    static func delete(_ session: BackendSession, id: String) throws -> HandlerResult {
        let deleted = try session.row(
            "DELETE FROM saved_analyses WHERE id = ? RETURNING id", [.text(id)])
        guard deleted != nil else { throw BackendHTTPError.notFound("Saved analysis not found") }
        return HandlerResult(status: 204, data: .null)
    }
}

// MARK: - The writes (create, update, restore)

/// The create, update and restore routes of `routes/analysis.ts` and the services they
/// call: `createSavedAnalysis`, `updateSavedAnalysis` and `restoreSavedAnalysisVersion`
/// of `services/savedAnalysisService.ts`, with `buildDefinition`
/// (`Analysis/DefinitionContract.swift`), the scenario model
/// (`Analysis/ScenarioModel.swift`) and the visual compiler.
///
/// The route zod shapes are transcribed for the fields the corpus exercises (the name,
/// the workspace enum, the querySpec discriminator); a malformed plan shape the corpus
/// does not exercise answers with the compiler's message where the zod shape would
/// answer first. `runSavedAnalysis` stays on Bun until the executor sub-phase.
extension SavedAnalysesArea {
    /// A service failure the routes map through `inputError`: the status and code of
    /// the decorated plain error, `INVALID_ANALYSIS_REQUEST` without one.
    static func analysisError(_ status: Int, code: String = "INVALID_ANALYSIS_REQUEST", _ message: String) -> any Error {
        BackendHTTPError(status: status, code: code, message: message)
    }

    /// `parseInput`'s route issue: `path: message` as a `ValidationError`.
    static func routeValidation(_ field: String, _ message: String) -> any Error {
        BackendHTTPError.validation("\(field): \(message)")
    }

    /// The write body's shared fields, as the route's zod shape read them.
    private struct WriteBody {
        var name: String?
        var workspace: String?
        var querySpec: WireValue
        var parameters: WireValue?
        var charts: WireValue?
        var sourceReferences: WireValue?
        var refreshMode: String?
        var formulas: WireValue?
        var assumptions: WireValue?
        var assumptionValues: WireValue?
        var expectedVersion: WireValue?
    }

    /// The create body: `name` and `workspace` required, `querySpec` discriminated.
    private static func createBody(_ body: WireValue) throws -> WriteBody {
        guard case .object(let keys) = body else {
            throw routeValidation("body", "Invalid input: expected object, received \(body.validationTypeName)")
        }
        var fields = WriteBody(name: nil, workspace: nil, querySpec: .null, parameters: nil,
            charts: nil, sourceReferences: nil, refreshMode: nil, formulas: nil, assumptions: nil,
            assumptionValues: nil, expectedVersion: nil)
        guard case .string(let name)? = keys["name"] else {
            throw routeValidation("name", "Invalid input: expected string, received \(requiredType(keys["name"]))")
        }
        fields.name = name
        fields.workspace = try workspaceField(keys)
        fields.querySpec = try querySpecField(keys)
        try checkFieldKinds(keys)
        fields.parameters = withFinancialPlan(given(keys, "parameters"), fields.querySpec)
        fields.charts = given(keys, "charts")
        fields.sourceReferences = given(keys, "sourceReferences")
        fields.refreshMode = keys["refreshMode"]?.stringValue
        fields.formulas = given(keys, "formulas")
        fields.assumptions = given(keys, "assumptions")
        fields.assumptionValues = given(keys, "assumptionValues")
        return fields
    }

    /// The update body: `name` and `workspace` optional, `expectedVersion` a number or
    /// text, `querySpec` discriminated.
    private static func updateBody(_ body: WireValue) throws -> WriteBody {
        guard case .object(let keys) = body else {
            throw routeValidation("body", "Invalid input: expected object, received \(body.validationTypeName)")
        }
        var fields = WriteBody(name: nil, workspace: nil, querySpec: .null, parameters: nil,
            charts: nil, sourceReferences: nil, refreshMode: nil, formulas: nil, assumptions: nil,
            assumptionValues: nil, expectedVersion: nil)
        fields.name = keys["name"]?.stringValue
        if keys["name"] != nil, fields.name == nil {
            throw routeValidation("name", "Invalid input: expected string, received \(requiredType(keys["name"]))")
        }
        if keys["workspace"] != nil { fields.workspace = try workspaceField(keys) }
        fields.querySpec = try querySpecField(keys)
        try checkFieldKinds(keys)
        fields.parameters = withFinancialPlan(given(keys, "parameters"), fields.querySpec)
        fields.charts = given(keys, "charts")
        fields.sourceReferences = given(keys, "sourceReferences")
        fields.refreshMode = keys["refreshMode"]?.stringValue
        fields.formulas = given(keys, "formulas")
        fields.assumptions = given(keys, "assumptions")
        fields.assumptionValues = given(keys, "assumptionValues")
        fields.expectedVersion = keys["expectedVersion"]
        return fields
    }

    /// The keys of a financial report's plan that its definition does not keep.
    static let financialPlanKeys = ["reportingCurrency", "from", "to", "symbol", "range", "costBasisMethod"]

    /// The financial plan keys a visual `querySpec.plan` carries, copied into
    /// `parameters.financialPlan` (whose own keys win): the stored definition keeps only the
    /// compiled source, so a range written only in the plan was lost at the next run (Astra
    /// audit-102 #63). Swift only.
    static func withFinancialPlan(_ parameters: WireValue?, _ querySpec: WireValue) -> WireValue? {
        guard querySpec.objectValue?["mode"]?.stringValue == "visual",  // lint:allow string-literal-compare the TypeScript contract's own saved-analysis mode spelling
            let plan = querySpec.objectValue?["plan"]?.objectValue,
            AnalysisFinancialDatasets.isFinancialDataset(plan["datasetId"]?.stringValue)
        else { return parameters }
        var financial = WireObject()
        for key in financialPlanKeys {
            if let value = plan[key], value != .null { financial[key] = value }
        }
        guard !financial.entries.isEmpty else { return parameters }
        var object = parameters?.objectValue ?? WireObject()
        for (key, value) in object["financialPlan"]?.objectValue?.entries ?? [] { financial[key] = value }
        object["financialPlan"] = .object(financial)
        return .object(object)
    }

    /// A body field, nil when it is absent or null: a null charts list is never stored.
    private static func given(_ keys: WireObject, _ key: String) -> WireValue? {
        keys[key].flatMap { $0 == .null ? nil : $0 }
    }

    /// `savedAnalysisFieldsShape`'s kinds: a wrongly typed chart list, reference list,
    /// parameter object or formula field is refused instead of saved (Astra audit-102 #66).
    /// Null stays absent (`given`).
    private static func checkFieldKinds(_ keys: WireObject) throws {
        func check(_ key: String, _ expected: String, _ matches: (WireValue) -> Bool) throws {
            guard let value = keys[key], value != .null, !matches(value) else { return }
            throw routeValidation(key, "Invalid input: expected \(expected), received \(value.validationTypeName)")
        }
        try check("parameters", "record") { $0.objectValue != nil }
        try check("charts", "array") { $0.arrayValue != nil }
        try check("sourceReferences", "array") { $0.arrayValue != nil }
        try check("formulas", "array") { $0.arrayValue != nil }
        try check("assumptions", "array") { $0.arrayValue != nil }
        try check("assumptionValues", "record") { $0.objectValue != nil }
        if let mode = keys["refreshMode"], mode != .null, mode != .string("live"), mode != .string("frozen") {
            throw routeValidation("refreshMode", "Invalid option: expected one of \"live\"|\"frozen\"")
        }
    }

    /// The zod type name of a missing or wrongly typed required field.
    private static func requiredType(_ value: WireValue?) -> String {
        value?.validationTypeName ?? "undefined"
    }

    /// `workspace: z.enum(ANALYSIS_WORKSPACES)`.
    private static func workspaceField(_ keys: WireObject) throws -> String {
        guard case .string(let workspace)? = keys["workspace"] else {
            throw routeValidation("workspace", "Invalid input: expected string, received \(requiredType(keys["workspace"]))")
        }
        guard workspaces.contains(workspace) else {
            throw routeValidation(
                "workspace",
                "Invalid option: expected one of \"budgeting\"|\"portfolio\"|\"research\"|\"cross-workspace\"")
        }
        return workspace
    }

    /// `querySpec: z.discriminatedUnion("mode", [...])`.
    private static func querySpecField(_ keys: WireObject) throws -> WireValue {
        guard case .object(let spec)? = keys["querySpec"] else {
            throw routeValidation(
                "querySpec", "Invalid input: expected object, received \(requiredType(keys["querySpec"]))")
        }
        let mode = spec["mode"]?.stringValue
        if mode != "visual" && mode != "sql" {
            throw routeValidation(
                "querySpec.mode", "Invalid discriminator value. Expected 'visual' | 'sql'")
        }
        return .object(spec)
    }

    /// `Number(expectedVersion)`: a positive int or its text, else NaN.
    private static func expectedVersionNumber(_ value: WireValue?) -> Double? {
        guard let value, value != .null else { return nil }
        if case .number(let number) = value { return number }
        if case .string(let text) = value { return NumberText.fromString(text) }
        return Double.nan
    }

    /// A stored jsonb document read back as a JS value.
    private static func document(_ row: SQLRow, _ column: String) throws -> WireValue {
        guard let text = try row.optionalText(column) else { return .null }
        return WireValue.parse(text) ?? .null
    }

    /// `{ ...base, ...overrides }` for the parameters the rows store.
    private static func merging(_ base: WireValue?, with overrides: [(String, WireValue)]) -> WireValue {
        var object = WireObject()
        if case .object(let keys)? = base {
            for (key, value) in keys.entries { object[key] = value }
        }
        for (key, value) in overrides { object[key] = value }
        return .object(object)
    }

    /// One row of `saved_analyses` as the update and restore flows read it.
    private struct CurrentRow {
        let name: String
        let workspace: String
        let definitionId: String  // lint:allow raw-id the TypeScript contract's own identifier, dataset, field and value-type spellings
        let currentVersion: Int
        let refreshMode: String
        let parameters: WireValue
        let charts: WireValue
        let sourceReferences: WireValue
    }

    /// `lockSaved`: the row an update or restore builds on.
    private static func lock(_ session: BackendSession, id: String) throws -> CurrentRow? {
        try session.row(
            """
            SELECT definition_id, name, workspace, current_version, refresh_mode, parameters_json,
              charts_json, source_references_json
            FROM saved_analyses WHERE id = ?
            """,
            [.text(id)]
        ).map { row in
            CurrentRow(
                name: try row.text("name"), workspace: try row.text("workspace"),
                definitionId: try row.text("definition_id"),
                currentVersion: Int(try row.int64("current_version")),
                refreshMode: try row.text("refresh_mode"),
                parameters: try document(row, "parameters_json"),
                charts: try list(row, "charts_json"),
                sourceReferences: try list(row, "source_references_json"))
        }
    }

    /// `versionState`: the state the version row records.
    private static func versionState(
        parameters: WireValue?, formulaModel: WireValue, charts: WireValue?, sourceReferences: WireValue?,
        refreshMode: String?
    ) -> WireValue {
        .object(WireObject([
            ("parameters", merging(parameters, with: [("formulaModel", formulaModel)])),
            ("charts", charts ?? .array([])),
            ("sourceReferences", sourceReferences ?? .array([])),
            ("refreshMode", .string(refreshMode ?? "live")),
        ]))
    }

    /// `resolveFormulaModel`: the body's formulas, the nested model, then the current.
    private static func resolveFormulaModel(_ input: WriteBody, _ current: WireValue) -> WireValue {
        var empty = WireObject()
        empty["formulas"] = .array([])
        empty["assumptions"] = .array([])
        empty["assumptionValues"] = .object(WireObject())
        let currentModel = current.objectValue?["formulaModel"] ?? .object(empty)
        let nested = input.parameters?.objectValue?["formulaModel"]
        func entry(_ key: String, top: WireValue?, nested: WireValue?) -> WireValue {
            top ?? nested ?? currentModel.objectValue?[key] ?? .array([])
        }
        return merging(
            nil,
            with: [
                ("formulas", entry("formulas", top: input.formulas, nested: nested?.objectValue?["formulas"])),
                (
                    "assumptions",
                    entry("assumptions", top: input.assumptions, nested: nested?.objectValue?["assumptions"])
                ),
                (
                    "assumptionValues",
                    input.assumptionValues ?? nested?.objectValue?["assumptionValues"]
                        ?? currentModel.objectValue?["assumptionValues"] ?? .object(WireObject())
                ),
            ])
    }

    /// The definition and the state a write builds, or the service's own error.
    private static func builtDefinition(
        _ input: WriteBody, definitionId: String, version: Int, name: String, workspace: String,  // lint:allow raw-id the TypeScript contract's own identifier, dataset, field and value-type spellings
        formulaModel: WireValue, scenarioSource: WireValue, session: BackendSession
    ) throws -> (definition: JSONValue, columns: [(id: String, type: String)]) {
        let definition = try DefinitionContract.build(
            DefinitionContract.Input(
                definitionId: definitionId, version: version, name: name, workspace: workspace,
                querySpec: input.querySpec, parameters: input.parameters,
                formulas: formulaModel.objectValue?["formulas"],
                assumptions: formulaModel.objectValue?["assumptions"]),
            timezone: session.time.timeZone.identifier, today: session.today())
        if let message = DefinitionContract.validate(definition) {
            throw analysisError(400, message)
        }
        var columns: [(id: String, type: String)] = []
        if case .object(let expected)? = definition["expectedResult"],
            case .array(let list)? = expected["columns"]
        {
            columns = list.compactMap { column in
                guard case .object(let keys) = column,
                    let id = keys["id"]?.stringValue,
                    let type = keys["type"]?.stringValue,
                    keys["calculationVersion"]?.stringValue != "vision-formula-v1"
                else { return nil }
                return (id, type)
            }
        }
        _ = try ScenarioModel.validate(scenarioSource, resultColumns: columns)
        return (definition, columns)
    }

    /// `POST /saved`: the definition built, the row and its first version written.
    static func create(_ session: BackendSession, body: WireValue) throws -> HandlerResult {
        let input = try createBody(body)
        let id = UUID().uuidString.lowercased()
        let definitionId = "analysis:\(UUID().uuidString.lowercased())"
        let formulaModel = merging(
            nil,
            with: [
                ("formulas", input.formulas ?? .array([])),
                ("assumptions", input.assumptions ?? .array([])),
                ("assumptionValues", input.assumptionValues ?? .object(WireObject())),
            ])
        let scenarioModel = try ScenarioModel.parse(input.parameters?.objectValue?["scenarioModel"])
        let (definition, _) = try builtDefinition(
            input, definitionId: definitionId, version: 1, name: input.name ?? "",
            workspace: input.workspace ?? "", formulaModel: formulaModel, scenarioSource: scenarioModel,
            session: session)
        let refreshMode = input.refreshMode ?? "live"
        let parameters = merging(
            input.parameters, with: [("formulaModel", formulaModel), ("scenarioModel", scenarioModel)])
        let state = versionState(
            parameters: merging(input.parameters, with: [("scenarioModel", scenarioModel)]),
            formulaModel: formulaModel, charts: input.charts, sourceReferences: input.sourceReferences,
            refreshMode: refreshMode)
        let charts = input.charts ?? .array([])
        let sourceReferences = input.sourceReferences ?? .array([])
        try session.transaction {
            try session.write(
                """
                INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version, refresh_mode,
                  parameters_json, charts_json, source_references_json)
                VALUES (?, ?, ?, ?, 1, ?, vision_jsonb(?), vision_jsonb(?), vision_jsonb(?))
                """,
                [
                    .text(id), .text(definitionId), .text(input.name ?? ""), .text(input.workspace ?? ""),
                    .text(refreshMode), .text(parameters.jsonText), .text(charts.jsonText),
                    .text(sourceReferences.jsonText),
                ])
            try session.write(
                """
                INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, state_json)
                VALUES (?, 1, vision_jsonb(?), vision_jsonb(?))
                """,
                [.text(id), .text(compactText(definition)), .text(state.jsonText)])
        }
        guard let saved = try read(session, id: id) else {
            throw analysisError(404, "Saved analysis not found")
        }
        return HandlerResult(status: 201, data: saved)
    }

    /// `PUT /saved/:id`: the next version of the definition, with the row's
    /// optimistic-concurrency check.
    static func update(_ session: BackendSession, id: String, body: WireValue) throws -> HandlerResult {
        let input = try updateBody(body)
        let updated: HandlerResult = try session.transaction {
            guard let current = try lock(session, id: id) else {
                throw analysisError(404, "Saved analysis not found")
            }
            if let expected = expectedVersionNumber(input.expectedVersion),
                expected != Double(current.currentVersion)
            {
                throw BackendHTTPError(
                    status: 409, code: "ANALYSIS_VERSION_CONFLICT",
                    message: "Saved analysis changed since this edit was prepared")
            }
            let version = current.currentVersion + 1
            let formulaModel = resolveFormulaModel(input, current.parameters)
            let scenarioModel = try ScenarioModel.parse(
                input.parameters?.objectValue?["scenarioModel"]
                    ?? current.parameters.objectValue?["scenarioModel"])
            let (definition, _) = try builtDefinition(
                input, definitionId: current.definitionId, version: version,
                name: input.name ?? current.name, workspace: input.workspace ?? current.workspace,
                formulaModel: formulaModel, scenarioSource: scenarioModel, session: session)
            let refreshMode = input.refreshMode ?? current.refreshMode
            let parameters = merging(
                input.parameters ?? current.parameters,
                with: [("formulaModel", formulaModel), ("scenarioModel", scenarioModel)])
            let charts = input.charts ?? current.charts
            let sourceReferences = input.sourceReferences ?? current.sourceReferences
            let state = versionState(
                parameters: merging(
                    input.parameters ?? current.parameters, with: [("scenarioModel", scenarioModel)]),
                formulaModel: formulaModel, charts: charts, sourceReferences: sourceReferences,
                refreshMode: refreshMode)
            try session.write(
                """
                INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, state_json)
                VALUES (?, ?, vision_jsonb(?), vision_jsonb(?))
                """,
                [.text(id), .integer(Int64(version)), .text(compactText(definition)), .text(state.jsonText)])
            try session.write(
                """
                UPDATE saved_analyses SET name = ?, workspace = ?, current_version = ?, refresh_mode = ?,
                  parameters_json = vision_jsonb(?), charts_json = vision_jsonb(?),
                  source_references_json = vision_jsonb(?), updated_at = now()
                WHERE id = ?
                """,
                [
                    .text(input.name ?? current.name), .text(input.workspace ?? current.workspace),
                    .integer(Int64(version)), .text(refreshMode), .text(parameters.jsonText),
                    .text(charts.jsonText), .text(sourceReferences.jsonText), .text(id),
                ])
            guard let saved = try read(session, id: id) else {
                throw analysisError(404, "Saved analysis not found")
            }
            return HandlerResult(data: saved)
        }
        return updated
    }

    /// `POST /saved/:id/restore`: the recorded version's definition and state as a new
    /// version.
    static func restore(_ session: BackendSession, id: String, body: WireValue) throws -> HandlerResult {
        guard case .object(let keys) = body else {
            throw routeValidation("body", "Invalid input: expected object, received \(body.validationTypeName)")
        }
        let version = try positiveInt(keys["version"], "version")
        let expectedVersion = try positiveInt(keys["expectedVersion"], "expectedVersion")
        return try session.transaction {
            guard let current = try lock(session, id: id) else {
                throw analysisError(404, "Saved analysis not found")
            }
            if Double(expectedVersion) != Double(current.currentVersion) {
                throw BackendHTTPError(
                    status: 409, code: "ANALYSIS_VERSION_CONFLICT",
                    message: "Saved analysis changed since this restore was prepared")
            }
            let source = try session.row(
                "SELECT definition_json, state_json FROM saved_analysis_definition_versions"
                    + " WHERE saved_analysis_id = ? AND version = ?",
                [.text(id), .integer(Int64(version))])
            guard let source else { throw analysisError(404, "Saved analysis version not found") }
            let state = try document(source, "state_json")
            guard state != .null else {
                throw BackendHTTPError(
                    status: 409, code: "ANALYSIS_LEGACY_VERSION_STATE_UNAVAILABLE",
                    message: "This legacy version does not contain enough state for a safe restore")
            }
            let next = current.currentVersion + 1
            var restored = WireObject()
            if let definitionText = try source.optionalText("definition_json"),
                let definition = WireValue.parse(definitionText)
            {
                for (key, value) in (definition.objectValue?.entries ?? []) { restored[key] = value }
            }
            restored["definitionVersion"] = .int(next)
            var stateObject = WireObject()
            for (key, value) in (state.objectValue?.entries ?? []) { stateObject[key] = value }
            // `state.charts ?? current.charts`: an explicit null is absent too, so restoring a
            // version that recorded null keeps the current charts (Astra audit-102 #67).
            func recorded(_ key: String) -> WireValue? {
                stateObject[key].flatMap { $0 == .null ? nil : $0 }
            }
            let stateParameters = recorded("parameters") ?? current.parameters
            let stateCharts = recorded("charts") ?? current.charts
            let stateReferences = recorded("sourceReferences") ?? current.sourceReferences
            let stateRefreshMode = stateObject["refreshMode"]?.stringValue ?? current.refreshMode
            try session.write(
                """
                INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, state_json)
                VALUES (?, ?, vision_jsonb(?), vision_jsonb(?))
                """,
                [
                    .text(id), .integer(Int64(next)), .text(WireValue.object(restored).jsonText),
                    .text(state.jsonText),
                ])
            try session.write(
                """
                UPDATE saved_analyses SET current_version = ?, name = ?, workspace = ?,
                  parameters_json = vision_jsonb(?), charts_json = vision_jsonb(?),
                  source_references_json = vision_jsonb(?), refresh_mode = ?, updated_at = now()
                WHERE id = ?
                """,
                [
                    .integer(Int64(next)), .text(restored["name"]?.stringValue ?? current.name),
                    .text(restored["workspace"]?.stringValue ?? current.workspace),
                    .text(stateParameters.jsonText), .text(stateCharts.jsonText),
                    .text(stateReferences.jsonText), .text(stateRefreshMode), .text(id),
                ])
            guard let saved = try read(session, id: id) else {
                throw analysisError(404, "Saved analysis not found")
            }
            return HandlerResult(data: saved)
        }
    }

    /// A JSONValue as compact JSON text, for the jsonb the writes store
    /// (`vision_jsonb` canonicalizes it on the way in).
    static func compactText(_ value: JSONValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? encoder.encode(value)) ?? Data("null".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// `z.int().positive()` of the restore body.
    private static func positiveInt(_ value: WireValue?, _ field: String) throws -> Int {
        guard case .number(let number)? = value, number == number.rounded(), number > 0 else {
            throw routeValidation(
                field, "Invalid input: expected number, received \(value?.validationTypeName ?? "undefined")")
        }
        guard let exact = Int(exactly: number) else {
            throw routeValidation(field, "Too big: expected int to be <=9007199254740991")
        }
        return exact
    }
}
