import Foundation
import VisionNativeCore

/// The AI investigation persistence of `repositories/aiInvestigationRepository.ts`: the job
/// rows with their `scope_json` envelope, the plan, checkpoint and result jsonb columns,
/// and the step rows the service resets and retries. The jsonb columns are stored through
/// `vision_jsonb`, so their text keeps the canonical key order the corpus replays.
enum AiInvestigationRepository {
    /// `COLUMNS` (camelCase aliases), also the order `res.ok(job)` writes the row in.
    static let columns = """
        id, conversation_id AS conversationId, question, route, model, depth, language, state,
        scope_json AS scope, plan_json AS plan, checkpoint_json AS checkpoint,
        result_json AS result, error_json AS error,
        cancel_requested_at AS cancelRequestedAt, started_at AS startedAt,
        completed_at AS completedAt, created_at AS createdAt, updated_at AS updatedAt
        """

    /// One job row as the service reads it: the parsed jsonb columns, the state fields the
    /// runner branches on, and the wire shape the routes answer.
    struct Job: Sendable {
        var id: String
        var conversationId: String?  // lint:allow raw-id an investigation step or analysis id, not an entity identifier
        var question: String
        var route: String
        var model: String?
        var depth: String
        var language: String
        var state: String
        var scope: WireValue?
        var plan: WireValue?
        var checkpoint: WireValue?
        var result: WireValue?
        var error: WireValue?
        var cancelRequestedAt: String?
        var startedAt: String?
        var completedAt: String?
        var createdAt: String
        var updatedAt: String

        init(_ row: SQLRow) throws {
            id = try row.text("id")
            conversationId = try row.optionalText("conversationId")
            question = try row.text("question")
            route = try row.text("route")
            model = try row.optionalText("model")
            depth = try row.text("depth")
            language = try row.text("language")
            state = try row.text("state")
            scope = try row.optionalText("scope").flatMap(WireValue.parse)
            plan = try row.optionalText("plan").flatMap(WireValue.parse)
            checkpoint = try row.optionalText("checkpoint").flatMap(WireValue.parse)
            result = try row.optionalText("result").flatMap(WireValue.parse)
            error = try row.optionalText("error").flatMap(WireValue.parse)
            cancelRequestedAt = try? row.instant("cancelRequestedAt").text
            startedAt = try? row.instant("startedAt").text
            completedAt = try? row.instant("completedAt").text
            createdAt = try row.instant("createdAt").text
            updatedAt = try row.instant("updatedAt").text
        }

        /// Whether no run is left to change the job, unless someone resumes it.
        var hasEnded: Bool { ["completed", "partial", "failed", "cancelled"].contains(state) }
        /// Whether a resume makes the job run again.
        var isIdle: Bool { ["waiting", "partial", "failed"].contains(state) }

        /// The row as `res.ok(job)` writes it: the columns in `COLUMNS` order, the stored
        /// jsonb text's own key order, the timestamps as the recorder's ISO form.
        var json: JSONValue {
            func text(_ value: String?) -> JSONValue { value.map { JSONValue.string($0) } ?? .null }
            func stored(_ value: WireValue?) -> JSONValue { value?.envelopeValue ?? .null }
            var fields: [String: JSONValue] = [:]
            fields["id"] = .string(id)
            fields["conversationId"] = text(conversationId)
            fields["question"] = .string(question)
            fields["route"] = .string(route)
            fields["model"] = text(model)
            fields["depth"] = .string(depth)
            fields["language"] = .string(language)
            fields["state"] = .string(state)
            fields["scope"] = stored(scope)
            fields["plan"] = stored(plan)
            fields["checkpoint"] = stored(checkpoint)
            fields["result"] = stored(result)
            fields["error"] = stored(error)
            fields["cancelRequestedAt"] = text(cancelRequestedAt)
            fields["startedAt"] = text(startedAt)
            fields["completedAt"] = text(completedAt)
            fields["createdAt"] = .string(createdAt)
            fields["updatedAt"] = .string(updatedAt)
            return .object(fields)
        }
    }

    /// `field(value, key)`: `value?.[key]` for a stored JSON value of unknown shape — a
    /// primitive has no properties, as optional chaining on a boxed primitive reads none.
    static func field(_ value: WireValue?, _ key: String) -> WireValue? {
        guard let value, value != .null else { return nil }
        return value.objectValue?[key]
    }

    /// One `getSteps` row, the runner's `AiInvestigationStepRow`.
    struct Step: Sendable {
        var stepId: String  // lint:allow raw-id an investigation step or analysis id, not an entity identifier
        var state: String
        var attempt: Int
        var result: WireValue?
        var error: WireValue?

        init(_ row: SQLRow) throws {
            stepId = try row.text("stepId")
            state = try row.text("state")
            attempt = Int(try row.int64("attempt"))
            result = try row.optionalText("result").flatMap(WireValue.parse)
            error = try row.optionalText("error").flatMap(WireValue.parse)
        }

        /// The row's own columns as the `steps` array of a GET answer writes them
        /// (`aiInvestigationStepRowSchema`), without the timestamps `stepsJSON` appends.
        var json: JSONValue {
            .object([
                "stepId": .string(stepId),
                "state": .string(state),
                "attempt": .int(attempt),
                "result": result.map { $0.envelopeValue } ?? .null,
                "error": error.map { $0.envelopeValue } ?? .null,
                "startedAt": .null,
                "completedAt": .null,
            ])
        }
    }

    /// `getSteps`: the step rows by `step_id`, with their timestamps as the answer writes them.
    static func getSteps(_ session: BackendSession, id: String) throws -> [(step: Step, startedAt: String?, completedAt: String?)] {
        try session.rows(
            """
            SELECT step_id AS stepId, state, attempt, result_json AS result, error_json AS error,
              started_at AS startedAt, completed_at AS completedAt
            FROM ai_investigation_steps WHERE job_id = ? ORDER BY step_id
            """,
            [.text(id)]).map { row in
                // The recorder's ISO form (millisecond `Z`), as the job row's own timestamps.
                (try Step(row), (try? row.instant("startedAt").text), (try? row.instant("completedAt").text))
            }
    }

    /// The `steps` array of a GET answer: each row with its own timestamps in place.
    static func stepsJSON(_ rows: [(step: Step, startedAt: String?, completedAt: String?)]) -> JSONValue {
        .array(
            rows.map { entry in
                var fields = WireObject()
                fields["stepId"] = .string(entry.step.stepId)
                fields["state"] = .string(entry.step.state)
                fields["attempt"] = .int(entry.step.attempt)
                fields["result"] = entry.step.result ?? .null
                fields["error"] = entry.step.error ?? .null
                fields["startedAt"] = entry.startedAt.map(WireValue.string) ?? .null
                fields["completedAt"] = entry.completedAt.map(WireValue.string) ?? .null
                return WireValue.object(fields).envelopeValue
            })
    }

    /// `createJob`: the queued row with the scope envelope.
    static func createJob(
        _ session: BackendSession, request: AiInvestigationService.Request
    ) throws -> Job {
        guard
            let row = try session.row(
                """
                INSERT INTO ai_investigation_jobs
                  (conversation_id, question, route, model, depth, language, state, scope_json)
                VALUES (?, ?, ?, ?, ?, ?, 'queued', vision_jsonb(?))
                RETURNING \(columns)
                """,
                [
                    .null, .text(request.question), .text(request.route),
                    request.model.map(SQLValue.text) ?? .null,
                    .text(request.depth), .text(request.language),
                    .text(request.wire.jsonText),
                ])
        else {
            throw SQLRowDecodingError(column: "ai_investigation_jobs", problem: "the insert returned no row")
        }
        return try Job(row)
    }

    /// `getJob`.
    /// `listRecoverableJobs`: the ids of queued or running jobs no cancel was requested for,
    /// oldest first.
    static func listRecoverableJobIds(_ session: BackendSession) throws -> [String] {
        try session.rows(
            """
            SELECT id FROM ai_investigation_jobs
             WHERE state IN ('queued', 'running') AND cancel_requested_at IS NULL
             ORDER BY created_at ASC
            """
        ).map { try $0.text("id") }
    }

    static func getJob(_ session: BackendSession, id: String) throws -> Job? {
        try session.row("SELECT \(columns) FROM ai_investigation_jobs WHERE id = ?", [.text(id)]).map(Job.init)
    }

    /// `setPlan`: the plan lands, the job is running; a cancel requested first returns null.
    static func setPlan(_ session: BackendSession, id: String, plan: WireValue?) throws -> Job? {
        try session.row(
            """
            UPDATE ai_investigation_jobs
            SET plan_json = vision_jsonb(?), state = 'running',
              started_at = COALESCE(started_at, now()), updated_at = now()
            WHERE id = ? AND cancel_requested_at IS NULL
            RETURNING \(columns)
            """,
            [plan.map { SQLValue.text($0.jsonText) } ?? .null, .text(id)]).map(Job.init)
    }

    /// Puts a resumed job back in line for its next run. Its last answer stays until the run ends.
    static func requeue(_ session: BackendSession, id: String) throws -> Job? {
        try session.row(
            """
            UPDATE ai_investigation_jobs
            SET state = 'queued', error_json = NULL, completed_at = NULL, updated_at = now()
            WHERE id = ? AND state IN ('queued', 'partial', 'failed') AND cancel_requested_at IS NULL
            RETURNING \(columns)
            """,
            [.text(id)]).map(Job.init)
    }

    /// `setWaiting`: the ambiguous job parked with its baseline plan.
    static func setWaiting(_ session: BackendSession, id: String, plan: WireValue?) throws -> Job? {
        try session.row(
            """
            UPDATE ai_investigation_jobs
            SET plan_json = vision_jsonb(?), state = 'waiting', updated_at = now()
            WHERE id = ? AND cancel_requested_at IS NULL
            RETURNING \(columns)
            """,
            [plan.map { SQLValue.text($0.jsonText) } ?? .null, .text(id)]).map(Job.init)
    }

    /// `resolveWaiting`: the clarification and the resolved scope land in the envelope, the
    /// plan clears and the job queues again.
    static func resolveWaiting(
        _ session: BackendSession, id: String, clarification: String, scope: WireValue
    ) throws -> Job? {
        try session.row(
            """
            UPDATE ai_investigation_jobs
            SET scope_json = vision_jsonb(
                  json_set(scope_json, '$.clarification', ?, '$.scope', json(?))),
              plan_json = NULL, state = 'queued', updated_at = now()
            WHERE id = ? AND state = 'waiting' AND cancel_requested_at IS NULL
            RETURNING \(columns)
            """,
            [.text(clarification), .text(scope.jsonText), .text(id)]).map(Job.init)
    }

    /// `seedSteps`: one pending row per plan step, an existing row kept.
    static func seedSteps(_ session: BackendSession, id: String, stepIds: [String]) throws {
        for stepId in stepIds {
            _ = try session.write(
                """
                INSERT INTO ai_investigation_steps (job_id, step_id, state)
                VALUES (?, ?, 'pending') ON CONFLICT DO NOTHING
                """,
                [.text(id), .text(stepId)])
        }
    }

    /// `startStep`.
    static func startStep(_ session: BackendSession, id: String, stepId: String) throws {  // lint:allow raw-id an investigation step or analysis id, not an entity identifier
        _ = try session.write(
            """
            UPDATE ai_investigation_steps
            SET state = 'running', attempt = attempt + 1, started_at = now(), updated_at = now()
            WHERE job_id = ? AND step_id = ? AND state <> 'completed'
            """,
            [.text(id), .text(stepId)])
    }

    /// `finishStep`: the state flips on the error, the jsonb columns land canonically.
    static func finishStep(
        _ session: BackendSession, id: String, stepId: String, result: WireValue?, error: WireValue?  // lint:allow raw-id an investigation step or analysis id, not an entity identifier
    ) throws {
        _ = try session.write(
            """
            UPDATE ai_investigation_steps
            SET state = ?, result_json = vision_jsonb(?), error_json = vision_jsonb(?),
              completed_at = now(), updated_at = now()
            WHERE job_id = ? AND step_id = ?
            """,
            [
                .text(error == nil ? "completed" : "failed"),
                result.map { SQLValue.text($0.jsonText) } ?? .null,
                error.map { SQLValue.text($0.jsonText) } ?? .null,
                .text(id), .text(stepId),
            ])
    }

    /// `resetSteps`: the completed retryable steps go back to pending.
    static func resetSteps(_ session: BackendSession, id: String, stepIds: [String]) throws -> Int {
        guard !stepIds.isEmpty else { return 0 }
        return try session.write(
            """
            UPDATE ai_investigation_steps
            SET state = 'pending', result_json = NULL, error_json = NULL,
              started_at = NULL, completed_at = NULL, updated_at = now()
            WHERE job_id = ? AND step_id IN (SELECT value FROM json_each(?)) AND state = 'completed'
            """,
            [.text(id), .text(WireValue.array(stepIds.map(WireValue.string)).jsonText)])
    }

    /// `finishJob`: the state, the result and the error, all overruled by a cancel request.
    static func finishJob(
        _ session: BackendSession, id: String, state: String, result: WireValue?, error: WireValue?
    ) throws -> Job? {
        try session.row(
            """
            UPDATE ai_investigation_jobs
            SET state = CASE WHEN cancel_requested_at IS NOT NULL THEN 'cancelled' ELSE ? END,
              result_json = CASE WHEN cancel_requested_at IS NOT NULL THEN NULL ELSE vision_jsonb(?) END,
              error_json = CASE WHEN cancel_requested_at IS NOT NULL
                THEN vision_jsonb('{"code":"CANCELLED"}') ELSE vision_jsonb(?) END,
              completed_at = CASE WHEN cancel_requested_at IS NOT NULL OR ? IN ('completed','failed','cancelled')
                THEN now() ELSE NULL END,
              updated_at = now()
            WHERE id = ?
            RETURNING \(columns)
            """,
            [
                .text(state),
                result.map { SQLValue.text($0.jsonText) } ?? .null,
                error.map { SQLValue.text($0.jsonText) } ?? .null,
                .text(state), .text(id),
            ]).map(Job.init)
    }

    /// `setProviderResult`: the synthesized answer checkpoints into the job; a cancelled
    /// job loses the write.
    static func setProviderResult(_ session: BackendSession, id: String, result: WireValue) throws -> Bool {
        try session.row(
            """
            UPDATE ai_investigation_jobs
            SET checkpoint_json = vision_jsonb(json_set(checkpoint_json, '$.providerResult', json(?))),
              updated_at = now()
            WHERE id = ? AND cancel_requested_at IS NULL
            RETURNING id
            """,
            [.text(result.jsonText), .text(id)]) != nil
    }

    /// `clearProviderResult`.
    static func clearProviderResult(_ session: BackendSession, id: String) throws {
        _ = try session.write(
            """
            UPDATE ai_investigation_jobs
            SET checkpoint_json = vision_jsonb(json_remove(checkpoint_json, '$.providerResult')),
              updated_at = now()
            WHERE id = ?
            """,
            [.text(id)])
    }

    /// `requestCancel`: a queued job flips to cancelled, the checkpoint loses its result.
    static func requestCancel(_ session: BackendSession, id: String) throws -> Job? {
        try session.row(
            """
            UPDATE ai_investigation_jobs
            SET cancel_requested_at = now(),
              state = CASE WHEN state = 'queued' THEN 'cancelled' ELSE state END,
              checkpoint_json = vision_jsonb(json_remove(checkpoint_json, '$.providerResult')),
              updated_at = now()
            WHERE id = ? AND state NOT IN ('completed','failed','cancelled')
            RETURNING \(columns)
            """,
            [.text(id)]).map(Job.init)
    }

    /// `deleteJob`.
    static func deleteJob(_ session: BackendSession, id: String) throws -> Bool {
        try session.row("DELETE FROM ai_investigation_jobs WHERE id = ? RETURNING id", [.text(id)]) != nil
    }
}
