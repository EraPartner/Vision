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
                try SavedAnalysesArea.list(session, workspace: workspace)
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
        guard let value = JSValue.parse(text) else {
            throw SQLRowDecodingError(column: column, problem: "not JSON")
        }
        return value.envelopeValue
    }

    /// `mapSaved`: the joined row as the routes answer it.
    static func savedJSON(_ row: SQLRow) throws -> JSONValue {
        .object([
            "id": .string(try row.text("id")),
            "definitionId": .string(try row.text("definition_id")),
            "name": .string(try row.text("name")),
            "workspace": .string(try row.text("workspace")),
            "version": .int(Int(try row.int64("current_version"))),
            "refreshMode": .string(try row.text("refresh_mode")),
            "parameters": try json(row, "parameters_json"),
            "charts": try json(row, "charts_json"),
            "sourceReferences": try json(row, "source_references_json"),
            "refreshStatus": .string(try row.text("refresh_status")),
            "lastSuccessfulRunId": (try row.optionalText("last_successful_run_id")).map(JSONValue.string) ?? .null,
            "lastError": try json(row, "last_error_json"),
            "createdAt": .string(try row.instant("created_at").text),
            "updatedAt": .string(try row.instant("updated_at").text),
            "definition": try json(row, "definition_json"),
            "lastResult": try json(row, "result_json"),
        ])
    }

    /// `selectSaved()`: the current definition version inner-joined, the last
    /// successful run's result left-joined.
    static let selectSaved = """
        SELECT sa.id, sa.definition_id, sa.name, sa.workspace, sa.current_version, sa.refresh_mode,
          sa.parameters_json, sa.charts_json, sa.source_references_json, sa.refresh_status,
          sa.last_successful_run_id, sa.last_error_json, sa.created_at, sa.updated_at,
          versions.definition_json, runs.result_json
        FROM saved_analyses AS sa
        INNER JOIN saved_analysis_definition_versions AS versions
          ON versions.saved_analysis_id = sa.id AND versions.version = sa.current_version
        LEFT JOIN saved_analysis_runs AS runs ON runs.id = sa.last_successful_run_id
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
            SELECT version, definition_json AS definition, state_json AS state,
              created_at AS "createdAt"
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
