import CryptoKit
import Foundation
import VisionNativeCore

/// `checkAnalysisMonitor` and `checkDueAnalysisMonitors` of
/// `services/analysisMonitorService.ts`: the lease claim of a check, the two
/// inspections (the saved-analysis run through the ported executor with its
/// threshold classification, the research dossier's evidence hash), and the
/// observation the check persists — the baseline/unchanged/triggered/cooldown
/// state machine with its episodes, the notification a trigger writes, and the
/// monitor row the check leaves behind.
///
/// The scheduler's 60 s tick (`startup/analysisMonitorScheduler.ts`) is app-level
/// wiring that starts one catch-up then bounded local checks; the Swift backend
/// exposes `checkDue` for it, and the native app attaches the interval when the
/// startup loop sub-phase lands.
enum AnalysisMonitorChecks {
    /// `MonitorFinding`: what an inspection found.
    private struct Finding {
        var status: String
        var reasonCode: String?
        var reason: String?
        var value: String?
        var definitionVersion: Int?
        var evidenceHash: String?
        var evidenceVersion: Int?
        var runId: String?  // lint:allow raw-id the TypeScript monitor service's own field, run and request id names
        var runStatus: String?
        var runWindow: JSONValue?
    }

    /// One claimed monitor: the locked row and the lease token that holds it.
    private struct Claim {
        let row: SQLRow
        let token: String
    }

    private static let leaseMinutes = 3
    private static let maxDuePerTick = 4
    private static let coverage = "{\"status\":\"unknown\",\"reason\":\"The local result has no verified source-coverage proof.\"}"

    // MARK: - The claim

    /// `claimMonitor`: take the monitor's lease, or nil when another check holds it.
    /// Without a claim the route answers the disabled/missing distinction.
    private static func claim(_ session: BackendSession, id: String, dueOnly: Bool) throws -> Claim? {
        guard AnalysisMonitors.isUUID(id) else { throw AnalysisMonitors.failure(400) }
        let token = UUID().uuidString.lowercased()
        var sql = """
            UPDATE analysis_monitors SET lease_token = ?, lease_expires_at = add_interval(now(), '\(leaseMinutes) minutes')
            WHERE id = ? AND enabled = 1 AND (lease_token IS NULL OR lease_expires_at < now())
            """
        let arguments: [SQLValue] = [.text(token), .text(id)]
        if dueOnly {
            sql += " AND next_due_at <= now()"
        }
        sql += " RETURNING *"
        guard let row = try session.row(sql, arguments) else {
            if !dueOnly {
                let exists = try session.row("SELECT id FROM analysis_monitors WHERE id = ?", [.text(id)]) != nil
                throw AnalysisMonitors.failure(exists ? 409 : 404)
            }
            return nil
        }
        return Claim(row: row, token: token)
    }

    // MARK: - The inspections

    /// `inspectAnalysis`: run the saved analysis and classify its one-row result.
    private static func inspectAnalysis(_ session: BackendSession, _ row: SQLRow) throws -> Finding {
        guard let savedAnalysisId = try row.optionalText("saved_analysis_id") else {
            return Finding(
                status: "failed", reasonCode: "analysis-deleted",
                reason: "The saved analysis was deleted.", value: nil, definitionVersion: nil,
                evidenceHash: nil, evidenceVersion: nil, runId: nil, runStatus: nil, runWindow: nil)
        }
        guard let refreshMode = try session.row(
            "SELECT refresh_mode FROM saved_analyses WHERE id = ?", [.text(savedAnalysisId)]
        ) else {
            return Finding(
                status: "failed", reasonCode: "analysis-unavailable",
                reason: "The saved analysis is unavailable.", value: nil, definitionVersion: nil,
                evidenceHash: nil, evidenceVersion: nil, runId: nil, runStatus: nil, runWindow: nil)
        }
        if try refreshMode.text("refresh_mode") == "frozen" {  // lint:allow string-literal-compare the TypeScript monitor service's own kind, status and operator spellings
            return Finding(
                status: "stale", reasonCode: "analysis-frozen",
                reason: "Frozen analyses are not refreshed by monitors.", value: nil,
                definitionVersion: nil, evidenceHash: nil, evidenceVersion: nil, runId: nil,
                runStatus: nil, runWindow: nil)
        }
        let runId: String  // lint:allow raw-id the TypeScript monitor service's own field, run and request id names
        do {
            runId = try SavedAnalysisRuns.runWithId(session, id: savedAnalysisId).runId
        } catch {
            // The failure the run re-threw, tagged with the run it left behind.
            let tagged = error as? SavedAnalysisRuns.TaggedRunFailure
            let monitorRunId = tagged?.runId
            var runStatus: String?
            if let monitorRunId {
                runStatus = try session.row(
                    "SELECT status FROM saved_analysis_runs WHERE id = ?", [.text(monitorRunId)]
                )?.text("status")
            }
            return Finding(
                status: "failed", reasonCode: "analysis-execution-failed",
                reason: "Analysis failed: \(SavedAnalysisRuns.failureMessage(error))".prefix(1000).description,
                value: nil, definitionVersion: nil, evidenceHash: nil, evidenceVersion: nil,
                runId: monitorRunId, runStatus: runStatus, runWindow: nil)
        }
        guard let run = try session.row(
            """
            SELECT r.id, r.status, r.result_json, r.definition_version, a.current_version, v.definition_json
            FROM saved_analysis_runs AS r
            INNER JOIN saved_analyses AS a ON a.id = r.saved_analysis_id
            INNER JOIN saved_analysis_definition_versions AS v
              ON v.saved_analysis_id = a.id AND v.version = a.current_version
            WHERE r.id = ?
            """,
            [.text(runId)]
        ) else {
            return Finding(
                status: "failed", reasonCode: "analysis-run-missing",
                reason: "The completed analysis run cannot be found.", value: nil,
                definitionVersion: nil, evidenceHash: nil, evidenceVersion: nil, runId: runId,
                runStatus: nil, runWindow: nil)
        }
        let runStatus = try run.text("status")
        let resultJSON = (try? run.optionalText("result_json")).flatMap(WireValue.parse)
        let runWindow = resultJSON?.objectValue?["window"]?.envelopeValue ?? JSONValue.null
        var finding = classifyMonitorRun(
            status: runStatus, result: resultJSON?.objectValue,
            fieldId: try row.optionalText("field_id"),
            definitionVersion: Int(try run.int64("definition_version")))
        finding.runId = runId
        finding.runStatus = runStatus
        finding.runWindow = runWindow
        if try run.int64("definition_version") != run.int64("current_version") {
            return Finding(
                status: "stale", reasonCode: "analysis-definition-changed",
                reason: "The saved analysis definition changed during this check.", value: nil,
                definitionVersion: nil, evidenceHash: nil, evidenceVersion: nil, runId: runId,
                runStatus: runStatus, runWindow: runWindow)
        }
        if !declaresNumericColumn(
            (try? run.optionalText("definition_json")).flatMap(WireValue.parse)?.envelopeValue,
            try row.optionalText("field_id"))
        {
            return Finding(
                status: "stale", reasonCode: "analysis-field-changed",
                reason: "The monitored field is no longer a declared numeric column.", value: nil,
                definitionVersion: nil, evidenceHash: nil, evidenceVersion: nil, runId: runId,
                runStatus: runStatus, runWindow: runWindow)
        }
        return finding
    }

    /// `declaresNumericColumn`: the definition's declared numeric result column.
    private static func declaresNumericColumn(_ definition: JSONValue?, _ fieldId: String?) -> Bool {  // lint:allow raw-id the TypeScript monitor service's own field, run and request id names
        guard let fieldId,
            let columns = definition?["expectedResult"]?["columns"]?.arrayValue
        else { return false }
        return columns.contains { column in
            guard case .object(let entry) = column else { return false }
            return entry["id"]?.stringValue == fieldId
                && ["decimal", "number", "integer", "currency"].contains(entry["type"]?.stringValue ?? "")
        }
    }

    /// `classifyMonitorRun`: a completed one-row numeric result is the only proof.
    private static func classifyMonitorRun(
        status: String, result: WireObject?, fieldId: String?, definitionVersion: Int  // lint:allow raw-id the TypeScript monitor service's own field, run and request id names
    ) -> Finding {
        func partial(_ code: String, _ reason: String) -> Finding {
            Finding(
                status: "partial", reasonCode: code, reason: reason, value: nil,
                definitionVersion: nil, evidenceHash: nil, evidenceVersion: nil, runId: nil,
                runStatus: nil, runWindow: nil)
        }
        if status != "completed" {
            return partial(
                "analysis-run-incomplete",
                "Analysis run status is \(status); it cannot prove the condition.")
        }
        let window = result?["window"]?.objectValue
        let rows = result?["rows"]?.arrayValue
        if window?["kind"]?.stringValue != "page"
            || (window?["offset"]?.wireNumber ?? 0) != 0
            || window?["hasMore"] != .bool(false)
            || (window?["returnedRows"]?.wireNumber ?? -1) != 1
            || (rows?.count ?? 0) != 1
        {
            return partial(
                "analysis-window-incomplete",
                "Analysis result is truncated, incomplete, or not exactly one row.")
        }
        if let errors = result?["formulaErrors"]?.arrayValue, !errors.isEmpty {
            return partial("analysis-formula-incomplete", "Analysis formulas are incomplete.")
        }
        let value = finiteResultValue(rows?.first?.objectValue?[fieldId ?? "null"] ?? .null)
        guard let value else {
            return partial(
                "analysis-nonnumeric", "Field \(fieldId ?? "null") is not a finite numeric result.")
        }
        let finding = Finding(
            status: "valid", reasonCode: nil, reason: nil, value: value,
            definitionVersion: definitionVersion, evidenceHash: nil, evidenceVersion: nil,
            runId: nil, runStatus: nil, runWindow: nil)
        return finding
    }

    /// `finiteResultValue`: a string or number the decimal pattern reads, finite.
    private static func finiteResultValue(_ value: WireValue) -> String? {
        let text: String
        switch value {
        case .string(let string): text = string
        case .number(let number): text = SQLArguments.wireText(number)
        default: return nil
        }
        guard text.range(of: "^-?(?:0|[1-9]\\d*)(?:\\.\\d+)?$", options: .regularExpression) != nil else {
            return nil
        }
        guard let decimal = try? PrecisionDecimal.from(text) else { return nil }
        return decimal.description
    }

    /// `evaluateThreshold`: the boundary condition, and whether it crossed it.
    private static func evaluateThreshold(
        previousValue: String?, currentValue: String, op: String, threshold: String
    ) -> (met: Bool, crossed: Bool) {
        let current = (try? PrecisionDecimal.from(currentValue)) ?? PrecisionDecimal.zero
        let boundary = (try? PrecisionDecimal.from(threshold)) ?? PrecisionDecimal.zero
        let met = op == "above" ? current.gt(boundary) : current.lt(boundary)  // lint:allow string-literal-compare the TypeScript monitor service's own kind, status and operator spellings
        let previousMet: Bool?
        if let previousValue {
            let previous = (try? PrecisionDecimal.from(previousValue)) ?? PrecisionDecimal.zero
            previousMet = op == "above" ? previous.gt(boundary) : previous.lt(boundary)  // lint:allow string-literal-compare the TypeScript monitor service's own kind, status and operator spellings
        } else {
            previousMet = nil
        }
        return (met, previousMet == false && met)
    }

    /// `inspectDossier`: the dossier's evidence set, as a hash and a version.
    private static func inspectDossier(_ session: BackendSession, _ row: SQLRow) throws -> Finding {
        func finding(_ status: String, _ code: String, _ reason: String) -> Finding {
            Finding(
                status: status, reasonCode: code, reason: reason, value: nil,
                definitionVersion: nil, evidenceHash: nil, evidenceVersion: nil, runId: nil,
                runStatus: nil, runWindow: nil)
        }
        guard let dossierId = try row.optionalText("dossier_id") else {
            return finding("failed", "dossier-deleted", "The research dossier was deleted.")
        }
        guard let dossier = try session.row(
            "SELECT version, content_json FROM research_dossiers WHERE id = ?", [.text(dossierId)]
        ) else {
            return finding("failed", "dossier-unavailable", "The research dossier is unavailable.")
        }
        // `dossier.content_json.evidence`.
        let content = (try? dossier.optionalText("content_json")).flatMap { text in WireValue.parse(text) }
        let evidence = content?.objectValue?["evidence"]?.arrayValue
        guard let evidence else {
            return finding("partial", "dossier-evidence-invalid", "Dossier evidence is not a valid list.")
        }
        return Finding(
            status: "valid", reasonCode: nil, reason: nil, value: nil, definitionVersion: nil,
            evidenceHash: evidenceHash(evidence), evidenceVersion: Int(try dossier.int64("version")),
            runId: nil, runStatus: nil, runWindow: nil)
    }

    /// `evidenceHash`: sha256 of the canonically keyed, id-sorted evidence.
    private static func evidenceHash(_ evidence: [WireValue]) -> String {
        let sorted = evidence.sorted { left, right in
            utf16Less(evidenceId(left), evidenceId(right))
        }
        return SHA256.hash(data: Data(canonical(.array(sorted)).jsonText.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    /// The cooldown the monitor's last notification leaves, `now.getTime() - new
    /// Date(lastNotifiedAt).getTime() < cooldown_minutes * 60_000`.
    private static func cooldownActive(_ lastNotifiedAt: Int64?, _ nowMs: Int64, _ row: SQLRow) throws -> Bool {
        guard let lastNotifiedAt else { return false }
        let cooldown = try row.int64("cooldown_minutes") * 60_000
        return nowMs - lastNotifiedAt < cooldown
    }

    /// `String(evidence?.id)` for an untyped evidence entry.
    private static func evidenceId(_ entry: WireValue) -> String {
        AnalysisExtensions.valueText(entry.objectValue?["id"] ?? .null)
    }

    /// `JSON.stringify` of a value with every object's keys sorted, as
    /// `evidenceHash` canonicalizes.
    private static func canonical(_ value: WireValue) -> WireValue {
        switch value {
        case .array(let items): return .array(items.map(canonical))
        case .object(let object):
            var sorted = WireObject()
            for (key, item) in object.entries.sorted(by: { utf16Less($0.0, $1.0) }) {
                sorted[key] = canonical(item)
            }
            return .object(sorted)
        default: return value
        }
    }

    /// `localeCompare` on the ASCII ids the corpus's evidence carries: the UTF-16
    /// code-unit order.
    private static func utf16Less(_ left: String, _ right: String) -> Bool {
        let lhs = Array(left.utf16)
        let rhs = Array(right.utf16)
        for index in 0..<min(lhs.count, rhs.count) where lhs[index] != rhs[index] {
            return lhs[index] < rhs[index]
        }
        return lhs.count < rhs.count
    }

    // MARK: - The observation

    /// `finalizeObservation`: the observation the finding persists, or nil when the
    /// claim no longer holds.
    private static func finalize(_ session: BackendSession, _ claim: Claim, _ finding: Finding) throws -> JSONValue? {
        let row = claim.row
        let monitorId = try row.text("id")
        return try session.transaction {
            guard let locked = try session.row(
                "SELECT * FROM analysis_monitors WHERE id = ?", [.text(monitorId)])
            else { return nil }
            if try locked.optionalText("lease_token") != claim.token { return nil }
            let conditionRevision = try locked.int64("condition_revision")
            if try conditionRevision != row.int64("condition_revision") {
                try session.write(
                    """
                    UPDATE analysis_monitors SET lease_token = NULL, lease_expires_at = NULL, next_due_at = now()
                    WHERE id = ?
                    """,
                    [.text(monitorId)])
                return nil
            }
            let prior = try session.row(
                """
                SELECT * FROM analysis_monitor_observations WHERE monitor_id = ? AND condition_revision = ?
                  AND status IN ('baseline', 'unchanged', 'triggered', 'cooldown-pending')
                ORDER BY checked_at DESC, id DESC LIMIT 1
                """,
                [.text(monitorId), .integer(conditionRevision)])
            let nowMs = session.currentInstant().ms
            func instantMs(_ column: String) throws -> Int64? {
                guard let text = try locked.optionalText(column) else { return nil }
                return try? session.time.parseInstant(text).ms
            }
            var status = finding.status
            var reasonCode = finding.reasonCode ?? "monitor-check-failed"
            var reason = finding.reason
            var previousValue = (try? prior?.optionalText("current_value")) ?? nil
            let currentValue = finding.value
            var previousEvidenceVersion = (try? prior?.optionalInt64("current_evidence_version")) ?? nil
            let currentEvidenceVersion = finding.evidenceVersion.map(Int64.init)
            let hash = finding.evidenceHash
            var episodeKey = try locked.optionalText("active_episode_key")
            var pendingSignature = try locked.optionalText("pending_signature")
            var pendingSince = try instantMs("pending_since")
            var lastNotifiedAt = try instantMs("last_notified_at")
            var notify = false
            if finding.status == "valid" {  // lint:allow string-literal-compare the TypeScript monitor service's own kind, status and operator spellings
                let isThreshold = try row.text("kind") == "analysis-threshold"  // lint:allow string-literal-compare the TypeScript monitor service's own kind, status and operator spellings
                if prior == nil
                    || (isThreshold
                        && ((try? prior?.optionalInt64("analysis_definition_version")) ?? nil)
                            != finding.definitionVersion.map(Int64.init))
                {
                    status = "baseline"
                    reasonCode = "baseline"
                    reason = "First complete local observation; future changes can be compared."
                    previousValue = nil
                    previousEvidenceVersion = nil
                    episodeKey = nil
                    pendingSignature = nil
                    pendingSince = nil
                } else if isThreshold {
                    guard let validValue = currentValue else {
                        throw Failure("A valid analysis finding is missing its value")
                    }
                    let evaluation = evaluateThreshold(
                        previousValue: previousValue, currentValue: validValue,
                        op: try row.optionalText("operator") ?? "",
                        threshold: try row.text("threshold"))
                    if !evaluation.met {
                        status = "unchanged"
                        reasonCode = "threshold-not-met"
                        reason = "The threshold condition is not met."
                        episodeKey = nil
                        pendingSignature = nil
                        pendingSince = nil
                    } else if evaluation.crossed || pendingSignature == "met" {  // lint:allow string-literal-compare the TypeScript monitor service's own kind, status and operator spellings
                        if evaluation.crossed { episodeKey = UUID().uuidString.lowercased() }
                        pendingSignature = "met"
                        if pendingSince == nil { pendingSince = nowMs }
                        let cool = try cooldownActive(lastNotifiedAt, nowMs, row)
                        status = cool ? "cooldown-pending" : "triggered"
                        reasonCode = cool ? "threshold-cooldown" : "threshold-crossed"
                        reason = cool
                            ? "Threshold crossed; notification pending cooldown."
                            : "Threshold crossed the explicit boundary."
                        notify = !cool
                    } else {
                        status = "unchanged"
                        reasonCode = "threshold-already-met"
                        reason = "The threshold remains met; its episode was already handled."
                    }
                } else if hash != (try? prior?.optionalText("evidence_hash")) || pendingSignature == hash {
                    if hash != (try? prior?.optionalText("evidence_hash")) {
                        episodeKey = UUID().uuidString.lowercased()
                    }
                    pendingSignature = hash
                    if pendingSince == nil { pendingSince = nowMs }
                    let cool = try cooldownActive(lastNotifiedAt, nowMs, row)
                    status = cool ? "cooldown-pending" : "triggered"
                    reasonCode = cool ? "evidence-cooldown" : "evidence-changed"
                    reason = cool
                        ? "Dossier evidence changed; notification pending cooldown."
                        : "The dossier evidence set changed."
                    notify = !cool
                } else {
                    status = "unchanged"
                    reasonCode = "evidence-unchanged"
                    reason = "The dossier evidence set has not changed."
                }
                if notify {
                    pendingSignature = nil
                    pendingSince = nil
                    lastNotifiedAt = nowMs
                }
            }
            guard let reason else { throw Failure("A monitor finding is missing its reason") }
            let id = UUID().uuidString.lowercased()
            guard let observation = try session.row(
                """
                INSERT INTO analysis_monitor_observations (id, monitor_id, status, previous_value,
                  current_value, previous_evidence_version, current_evidence_version, evidence_hash,
                  condition_revision, analysis_definition_version, analysis_run_id,
                  historical_analysis_run_id, analysis_run_status, analysis_window_json, coverage_json,
                  reason_code, reason)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, vision_jsonb(?), vision_jsonb(?), ?, ?)
                RETURNING *
                """,
                [
                    .text(id), .text(monitorId), .text(status),
                    previousValue.map(SQLValue.text) ?? .null,
                    currentValue.map(SQLValue.text) ?? .null,
                    previousEvidenceVersion.map(SQLValue.integer) ?? .null,
                    currentEvidenceVersion.map(SQLValue.integer) ?? .null,
                    hash.map(SQLValue.text) ?? .null,
                    .integer(conditionRevision),
                    finding.definitionVersion.map { SQLValue.integer(Int64($0)) } ?? .null,
                    finding.runId.map(SQLValue.text) ?? .null,
                    finding.runId.map(SQLValue.text) ?? .null,
                    finding.runStatus.map(SQLValue.text) ?? .null,
                    finding.runWindow.flatMap { $0 == JSONValue.null ? nil : canonicalJSON($0) }
                        .map(SQLValue.text) ?? .null,
                    .text(coverage),
                    .text(reasonCode),
                    .text(String(reason.prefix(1000))),
                ])
            else {
                throw Failure("analysis_monitor_observations insert returned no row")
            }
            if notify {
                try session.write(
                    """
                    INSERT INTO analysis_monitor_notifications (monitor_id, observation_id, kind, title,
                      reason_code, reason, previous_value, current_value, episode_key)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (monitor_id, episode_key) DO NOTHING
                    """,
                    [
                        .text(monitorId), .text(id), .text(try row.text("kind")),
                        .text(try row.text("title")), .text(reasonCode),
                        .text(String(reason.prefix(1000))),
                        previousValue.map(SQLValue.text) ?? .null,
                        currentValue.map(SQLValue.text) ?? .null,
                        episodeKey.map(SQLValue.text) ?? .null,
                    ])
            }
            try session.write(
                """
                UPDATE analysis_monitors SET last_checked_at = now(), last_status = ?,
                  next_due_at = add_interval(now(), ?), active_episode_key = ?, pending_signature = ?,
                  pending_since = ?, last_notified_at = ?, lease_token = NULL, lease_expires_at = NULL,
                  updated_at = now()
                WHERE id = ?
                """,
                [
                    .text(status),
                    .text("\(String(try row.int64("interval_minutes"))) minutes"),
                    episodeKey.map(SQLValue.text) ?? .null,
                    pendingSignature.map(SQLValue.text) ?? .null,
                    try pendingSince.map { SQLValue.text(try SQLTimestamps.formatInstant(SQLTimestamps.Instant(ms: $0))) }
                        ?? .null,
                    try lastNotifiedAt.map { SQLValue.text(try SQLTimestamps.formatInstant(SQLTimestamps.Instant(ms: $0))) }
                        ?? .null,
                    .text(monitorId),
                ])
            return try AnalysisMonitors.observation(observation)
        }
    }

    /// The JSON text a stored jsonb document carries.
    private static func canonicalJSON(_ value: JSONValue) -> String {
        toWireValue(value).jsonText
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

    /// A plain invariant break, the 500 the production handler answers generically.
    private struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    // MARK: - The check

    /// `checkAnalysisMonitor`: claim, inspect, and persist the observation. Nil only
    /// for a due-only tick whose claim was superseded.
    static func check(_ session: BackendSession, id: String, dueOnly: Bool = false) throws -> JSONValue? {
        guard let claim = try claim(session, id: id, dueOnly: dueOnly) else { return nil }
        let finding: Finding
        do {
            finding =
                try claim.row.text("kind") == "analysis-threshold"  // lint:allow string-literal-compare the TypeScript monitor service's own kind, status and operator spellings
                ? try inspectAnalysis(session, claim.row)
                : try inspectDossier(session, claim.row)
        } catch {
            finding = Finding(
                status: "failed", reasonCode: nil,
                reason: "Monitor check failed: \(SavedAnalysisRuns.failureMessage(error))".prefix(1000).description,
                value: nil, definitionVersion: nil, evidenceHash: nil, evidenceVersion: nil,
                runId: nil, runStatus: nil, runWindow: nil)
        }
        guard let observation = try finalize(session, claim, finding) else {
            if !dueOnly { throw AnalysisMonitors.failure(409) }
            return nil
        }
        return observation
    }

    /// The financial plans the saved analyses of `monitorIds` run, read before a check so
    /// their benchmark charts can be fetched outside the database session (Astra audit-102 #51).
    static func financialPlans(_ session: BackendSession, monitorIds: [String]) -> [WireObject?] {
        monitorIds.map { id in
            let savedAnalysisId = DiagnosticLog.shared.attempt("monitor benchmark") {
                try session.row("SELECT saved_analysis_id FROM analysis_monitors WHERE id = ?", [.text(id)])?
                    .optionalText("saved_analysis_id")
            } ?? nil
            guard let savedAnalysisId else { return nil }
            return SavedAnalysisRuns.financialPlan(session, id: savedAnalysisId)
        }
    }

    /// The monitors the next `checkDue` tick claims.
    static func dueIds(_ session: BackendSession) throws -> [String] {
        try session.rows(
            """
            SELECT id FROM analysis_monitors WHERE enabled = 1 AND next_due_at <= now()
              AND (lease_token IS NULL OR lease_expires_at < now())
            ORDER BY next_due_at, id LIMIT \(maxDuePerTick)
            """
        ).compactMap { (try? $0.text("id")) ?? nil }
    }

    /// `checkDueAnalysisMonitors`: each tick claims at most four overdue local rules,
    /// sequentially. The scheduler's interval is app-level startup wiring.
    @discardableResult
    static func checkDue(_ session: BackendSession) throws -> Int {
        let ids = try dueIds(session)
        for id in ids { _ = try check(session, id: id, dueOnly: true) }
        return ids.count
    }
}
