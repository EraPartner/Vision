import Foundation
import VisionNativeCore

/// `registerImportBatchRoutes` as `routes/importRoutes.ts` wires it for the transaction
/// pipeline (`repositories/importBatchRepository.ts`): the batch history list and the
/// rollback delete. Uploads (`importCsv*`) and the review operations stay on Bun until
/// their slices.
enum ImportBatchesArea {
    /// The pipeline statuses `deleteImportBatch` refuses to roll back.
    static let inProgressStatuses = ["staging", "validating", "matching", "committing"]
    /// The statuses of a batch whose staged rows can still reach the ledger, as an SQL list.
    static let unfinishedStatuses = "'awaiting_review', 'staging', 'validating', 'matching', 'committing'"
    /// The status whose second delete answers "Batch is already aborted".
    static let abortStatuses = ["aborted"]
    /// `MAX_SAFE_ID` of `lib/validation.ts`: `import_batches.id` is BIGSERIAL.
    static let maxSafeId: Double = 9_007_199_254_740_991

    /// `BATCH_LIST_COLUMNS` + the LEFT JOIN's remaining count.
    static let columns = """
        b.id, b.adapter_name, b.source_filename, b.source_size_bytes, b.status, b.rows_total, \
        b.rows_imported, b.rows_duplicate, b.rows_error, b.error_summary, b.started_at, b.completed_at
        """

    // MARK: - Params

    /// `parseBatchIdParam`: `validateId(value, "id", MAX_SAFE_ID)`, one message.
    static func batchId(_ request: InProcessRequest) throws -> Int {
        try batchInt(request.pathParameters["id"] ?? "")
    }

    /// The typed batch id (ADR-276): the service's id string becomes the route's int4 id
    /// through the same digits-only validation; the parity envelope keeps the path parse.
    static func batchInt(_ raw: String) throws -> Int {
        let bytes = Array(raw.utf8)
        guard !bytes.isEmpty, bytes.allSatisfy({ (48...57).contains($0) }) else {
            throw BackendHTTPError.validation("Invalid batch id")
        }
        guard let id = Int(raw), id >= 1, Double(id) <= maxSafeId else {
            throw BackendHTTPError.validation("Invalid batch id")
        }
        return id
    }

    // MARK: - Rows

    /// A batch as the list row schema shapes it: BIGINT columns travel as text.
    static func batchJSON(_ row: SQLRow) throws -> [String: JSONValue] {
        var json: [String: JSONValue] = [
            "id": .string(String(try row.int64("id"))),
            "adapter_name": .string(try row.text("adapter_name")),
            "source_filename": try row.optionalText("source_filename").map(JSONValue.string) ?? .null,
            "source_size_bytes": try row.optionalInt64("source_size_bytes").map { .string(String($0)) } ?? .null,
            "status": .string(try row.text("status")),
            "rows_total": .int(Int(try row.int64("rows_total"))),
            "rows_imported": .int(Int(try row.int64("rows_imported"))),
            "rows_duplicate": .int(Int(try row.int64("rows_duplicate"))),
            "rows_error": .int(Int(try row.int64("rows_error"))),
            "error_summary": try row.optionalText("error_summary").map(JSONValue.string) ?? .null,
            "started_at": .string(try row.instant("started_at").text),
            "transactions_remaining": .int(Int(try row.int64("transactions_remaining"))),
        ]
        if try row.optionalText("completed_at") != nil {
            json["completed_at"] = .string(try row.instant("completed_at").text)
        } else {
            json["completed_at"] = .null
        }
        return json
    }

    /// The batch's status, for the delete's advisory read.
    static func status(_ session: BackendSession, id: Int) throws -> String? {
        try session.row("SELECT status FROM import_batches WHERE id = ?", [.integer(Int64(id))])
            .flatMap { try? $0.text("status") }
    }

    // MARK: - Handlers

    /// `GET /batches` (`listBatches`): the batches newest first, always paginated.
    static func list(_ session: BackendSession, limit: Double, offset: Double) throws -> HandlerResult {
        let page = PageParams(
            limit: IntegralDouble(value: limit),
            offset: IntegralDouble(value: offset))
        let rows = try session.rows(
            """
            SELECT \(columns), COUNT(t.id) AS transactions_remaining
              FROM import_batches b
              LEFT JOIN transactions t
                ON t.import_batch_id = b.id AND t.is_active = 1
             GROUP BY b.id
             ORDER BY b.started_at DESC
             LIMIT ? OFFSET ?
            """,
            [page.limit.sqlValue, page.offset.sqlValue])
            .map { row -> JSONValue in .object(try batchJSON(row)) }
        let count = try session.row("SELECT COUNT(*) AS n FROM import_batches")
        let total = (try count.map { Int(try $0.int64("n")) }) ?? 0
        return HandlerResult(data: .object(listBody(rows, total: total, page: page)))
    }

    /// `DELETE /batches/:id`: the rollback and what follows it.
    static func rollback(_ session: BackendSession, id: Int, root: String?) throws -> HandlerResult {
        let result = try delete(session, id: id, root: root)
        LedgerFollowUps.afterImportRollback(
            session,
            changed: TransactionBulkArea.count(result, "deleted") > 0
                || TransactionBulkArea.count(result, "recipientsRemoved") > 0)
        return result
    }

    /// `rollbackBatch`: delete the batch's transactions, drop
    /// the orphaned auto-created recipients, abort the batch. `root` is the attachments folder:
    /// the files attached to the deleted transactions go too, as in the other deletes.
    static func delete(_ session: BackendSession, id: Int, root: String?) throws -> HandlerResult {
        guard let advisory = try status(session, id: id) else {
            throw BackendHTTPError.notFound("Import batch \(id) not found")
        }
        try assertRollbackable(advisory)
        var attached: [String] = []
        let result = try session.transaction { () throws -> HandlerResult in
            // The route's earlier read is advisory; the write transaction re-reads.
            guard let batchStatus = try status(session, id: id) else {
                throw BackendHTTPError.notFound("Import batch \(id) not found")
            }
            try assertRollbackable(batchStatus)
            let targets = try session.rows(
                "SELECT id FROM transactions WHERE import_batch_id = ? ORDER BY id", [.integer(Int64(id))]
            ).map { try $0.integerId("id") }
            try TransactionBulkArea.lockAccounts(session, targets)
            try protectPlannedExecutions(session, targets)
            attached = try session.rows(
                "SELECT stored_path FROM attachments WHERE transaction_id IN (SELECT value FROM json_each(?))",
                [.text(WireValue.array(targets.map { .int($0) }).jsonText)]
            ).compactMap { try $0.optionalText("stored_path") }
            let deleted = try session.rows(
                """
                DELETE FROM transactions
                 WHERE import_batch_id = ? AND id IN (SELECT value FROM json_each(?)) RETURNING id
                """,
                [.integer(Int64(id)), .text(WireValue.array(targets.map { .int($0) }).jsonText)]).count

            // Auto-created recipients the batch no longer needs: referenced by its staging
            // rows, born during the import window, referenced by nothing else.
            // Swift only: a payee that a split, a match rule, a saved chart, a dismissed insight
            // or another import under review still uses stays, and so does one the user gave a
            // default category or a note, or merged. Deleting it took those along by cascade.
            // A payee two parked imports shared was born in the first one's window, so the
            // windows of the discarded batches that staged it count too.
            let orphans = try session.rows(
                """
                SELECT r.id FROM recipients r
                 WHERE r.id IN (
                       SELECT resolved_recipient_id FROM import_staging_rows
                        WHERE batch_id = ? AND resolved_recipient_id IS NOT NULL
                       UNION
                       SELECT user_override_recipient_id FROM import_staging_rows
                        WHERE batch_id = ? AND user_override_recipient_id IS NOT NULL
                   )
                   AND r.created_at >= COALESCE(
                       (SELECT MIN(b.started_at) FROM import_batches b
                         WHERE b.id = ? OR (b.status = 'aborted' AND b.id IN (
                               SELECT s.batch_id FROM import_staging_rows s WHERE s.resolved_recipient_id = r.id
                               UNION ALL
                               SELECT s.batch_id FROM import_staging_rows s WHERE s.user_override_recipient_id = r.id))),
                       '1970-01-01T00:00:00.000000Z')
                   AND r.default_category_id IS NULL AND COALESCE(r.notes, '') = '' AND r.primary_recipient_id IS NULL
                   AND NOT EXISTS (SELECT 1 FROM transactions t WHERE t.recipient_id = r.id)
                   AND NOT EXISTS (SELECT 1 FROM planned_transactions pt WHERE pt.recipient_id = r.id)
                   AND NOT EXISTS (SELECT 1 FROM recipients r2 WHERE r2.primary_recipient_id = r.id)
                   AND NOT EXISTS (SELECT 1 FROM transaction_splits ts WHERE ts.recipient_id = r.id)
                   AND NOT EXISTS (SELECT 1 FROM recipient_match_patterns mp WHERE mp.recipient_id = r.id)
                   AND NOT EXISTS (SELECT 1 FROM saved_chart_recipients sc WHERE sc.recipient_id = r.id)
                   AND NOT EXISTS (SELECT 1 FROM insight_dismissals d WHERE d.recipient_id = r.id)
                   AND r.id NOT IN (
                       SELECT u.id FROM (
                           SELECT s.batch_id, s.status, s.resolved_recipient_id AS id FROM import_staging_rows s
                            WHERE s.resolved_recipient_id IS NOT NULL
                           UNION ALL
                           SELECT s.batch_id, s.status, s.user_override_recipient_id FROM import_staging_rows s
                            WHERE s.user_override_recipient_id IS NOT NULL) u
                         JOIN import_batches b ON b.id = u.batch_id
                        WHERE u.batch_id <> ? AND u.status = 'matched'
                          AND b.status IN (\(unfinishedStatuses)))
                """,
                [.integer(Int64(id)), .integer(Int64(id)), .integer(Int64(id)), .integer(Int64(id))]
            ).map { Int(try $0.int64("id")) }
            var recipientsRemoved = 0
            if !orphans.isEmpty {
                let anyOrphan = WireValue.array(orphans.map { .int($0) }).jsonText
                _ = try session.rows(
                    "DELETE FROM recipient_bank_accounts WHERE recipient_id IN (SELECT value FROM json_each(?)) RETURNING recipient_id",
                    [.text(anyOrphan)])
                recipientsRemoved = try session.rows(
                    "DELETE FROM recipients WHERE id IN (SELECT value FROM json_each(?)) RETURNING id",
                    [.text(anyOrphan)]).count
            }
            _ = try session.row(
                """
                UPDATE import_batches
                   SET status = 'aborted', completed_at = NOW(), rows_imported = 0
                 WHERE id = ? RETURNING id
                """,
                [.integer(Int64(id))])
            return HandlerResult(
                data: .object([
                    "deleted": .int(deleted),
                    "recipientsRemoved": .int(recipientsRemoved),
                ]))
        }
        AttachmentsArea.removeStoredFiles(attached, root: root)
        return result
    }

    /// The route's status guards, in their order.
    static func assertRollbackable(_ status: String) throws {
        if abortStatuses.contains(status) {
            throw BackendHTTPError.validation("Batch is already aborted")
        }
        if inProgressStatuses.contains(status) {
            throw BackendHTTPError.validation("Cannot rollback a batch that is still in progress")
        }
    }

    /// `protectPlannedExecutions`: a transaction a planned execution links cannot go.
    static func protectPlannedExecutions(_ session: BackendSession, _ targets: [Int]) throws {
        guard !targets.isEmpty else { return }
        let linked = try session.row(
            """
            SELECT 1 AS linked FROM planned_transaction_executions
             WHERE executed_transaction_id IN (SELECT value FROM json_each(?)) LIMIT 1
            """,
            [.text(WireValue.array(targets.map { .int($0) }).jsonText)])
        if linked != nil {
            throw BackendHTTPError.conflict(
                "A selected transaction is linked to a planned payment. Remove that planned payment explicitly before deleting the transaction")
        }
    }

    // MARK: - Registration

    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase
    ) {
        backend.serve(OpenAPIOperations.GetImportBatches.self) { request in
            try await database.run { session in
                try ImportBatchesArea.list(
                    session,
                    limit: IntegralDouble.clamped(request.query("limit"), min: 1, max: 200, fallback: 50).value,
                    offset: IntegralDouble.clamped(request.query("offset"), min: 0, fallback: 0).value)
            }
        }
        backend.serve(OpenAPIOperations.DeleteImportBatch.self) { request in
            let id = try ImportBatchesArea.batchId(request)
            let root = await database.attachmentsDirectory
            return try await database.run { session in
                try ImportBatchesArea.rollback(session, id: id, root: root)
            }
        }
    }
}
