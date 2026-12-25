import Foundation
import VisionNativeCore

/// The review endpoints of `routes/importRoutes.ts`: the staged-rows preview the review page
/// builds its groups from, and the recipient/category overrides a reviewed row carries.
/// `repositories/importBatchRepository.ts` owns the locking rule these writes share: the
/// batch must still be `awaiting_review`, or the override answers the reload conflict.
enum ImportReviewArea {
    // MARK: - Params

    /// `parseBatchRowIdParams`: both route params through `validateId` with the BIGSERIAL
    /// `MAX_SAFE_ID` bound, one shared message.
    static func batchRowIds(_ request: InProcessRequest) throws -> (batch: Int, row: Int) {
        try batchRowIds(batch: request.pathParameters["id"] ?? "", row: request.pathParameters["rowId"] ?? "")
    }

    /// The typed batch and row ids (ADR-276): the service's id strings become the route's
    /// int4 ids through the same coercion; the parity envelope keeps the path parse.
    static func batchRowIds(batch: String, row: String) throws -> (batch: Int, row: Int) {
        let found = coercedId(batch)
        let staged = coercedId(row)
        guard let found, let staged else {
            throw BackendHTTPError.validation("Invalid batch or row id")
        }
        return (batch: found, row: staged)
    }

    /// `coercedIdSchema`: `validateId(value, "id", MAX_SAFE_ID)` over one raw param.
    static func coercedId(_ raw: String) -> Int? {
        let bytes = Array(raw.utf8)
        guard !bytes.isEmpty, bytes.allSatisfy({ (48...57).contains($0) }) else { return nil }
        guard let id = Int(raw), id >= 1, Double(id) <= ImportBatchesArea.maxSafeId else { return nil }
        return id
    }

    /// `overrideIdField` + `parseInput`: the optional FK id an override body carries.
    /// Null and absent clear the override; anything else must be a real int4 id.
    static func overrideBody(_ request: InProcessRequest, field: String) throws -> Int? {
        guard let body = try RequestBody.parseWire(request.body) else { return nil }
        guard case .object(let object) = body else {
            throw BackendHTTPError.validation(
                "Invalid input: expected object, received \(body.validationTypeName)")
        }
        guard let value = object[field], value != .null else { return nil }
        guard let id = TransactionsArea.validId(value) else {
            throw BackendHTTPError.validation("\(field) must be a positive integer or null")
        }
        return id
    }

    // MARK: - Preview

    /// `formatCategoryLabel`: `[general, detail].filter(Boolean).join(": ")`.
    static func categoryLabel(_ general: String?, _ detail: String?) -> String? {
        let parts = [general, detail].compactMap { value -> String? in
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return parts.isEmpty ? nil : parts.joined(separator: ": ")
    }

    /// `buildImportBatchPreview`'s group map: one group per effective recipient in
    /// insertion order, each group's identity fields taken from its first row.
    static func preview(_ session: BackendSession, batch: Int) throws -> Answer<ImportPreview> {
        let rows = try session.rows(
            """
            SELECT
                isr.id,
                isr.row_index,
                isr.recipient_raw,
                isr.amount,
                COALESCE(
                    NULLIF(btrim(isr.currency), ''),
                    (SELECT NULLIF(a.currency, 'EUR') FROM accounts a
                      WHERE lower(btrim(a.name)) = lower(btrim(isr.bank_account))),
                    isr.currency) AS currency,
                to_char(isr.tx_date, 'YYYY-MM-DD') AS tx_date,
                isr.memo,
                isr.bank_account,
                isr.match_source,
                isr.match_similarity,
                isr.matched_pattern_id,
                isr.resolved_recipient_id,
                isr.user_override_recipient_id,
                isr.override_category_id,
                r.id AS effective_recipient_id,
                r.name AS recipient_name,
                r.default_category_id AS recipient_default_category_id,
                rdc.general AS recipient_default_category_general,
                rdc.detail AS recipient_default_category_detail,
                CASE WHEN rdc.legacy_compatible
                            AND rdc.path_name = rdc.general || ':' || rdc.detail
                     THEN NULL ELSE rdc.path_name END AS recipient_default_category_path,
                oc.general AS override_category_general,
                oc.detail AS override_category_detail,
                CASE WHEN oc.legacy_compatible
                            AND oc.path_name = oc.general || ':' || oc.detail
                     THEN NULL ELSE oc.path_name END AS override_category_path,
                rmp.pattern AS matched_pattern_text,
                rmp.pattern_kind AS matched_pattern_kind,
                EXISTS (
                  SELECT 1 FROM transactions t
                   WHERE t.dedup_fingerprint = isr.dedup_fingerprint
                     AND t.dedup_fingerprint_version = isr.dedup_fingerprint_version
                ) AS "already_imported::bool"
               FROM import_staging_rows isr
              \(ImportCommitArea.effectiveRecipientJoins)
               LEFT JOIN categories rdc ON rdc.id = r.default_category_id
               LEFT JOIN categories oc ON oc.id = isr.override_category_id
               LEFT JOIN recipient_match_patterns rmp ON rmp.id = isr.matched_pattern_id
              WHERE isr.batch_id = ?
                AND isr.status = 'matched'
              ORDER BY isr.row_index ASC
            """,
            [.integer(Int64(batch))])
        let inLedger = try ImportIdentity.importedUnderEitherForm(
            session, ImportIdentity.earlierFingerprints(session, batchId: batch))
        let isImported: (SQLRow) throws -> Bool = { row in
            if try row.bool("already_imported::bool") { return true }
            return inLedger.contains(try row.int64("id"))
        }

        let optionalId: (SQLRow, String) throws -> Int? = { row, column in
            try row.optionalInt64(column).map { Int($0) }
        }

        // Each group's first staged row, whose joined columns describe the group.
        var groups: [(first: SQLRow, rows: [ImportStagingRow])] = []
        // The group of each effective recipient (nil: unresolved), as the TypeScript `groupMap`
        // keeps it, so grouping stays linear in the staged rows.
        var groupIndex: [Int?: Int] = [:]
        var totals: [String: Int] = [:]
        var alreadyImported = 0
        for row in rows {
            let imported = try isImported(row)
            let stagingRow = ImportStagingRow(
                id: ImportStagingRowID(rawValue: String(try row.int64("id"))),
                rowIndex: Int(try row.int64("row_index")), recipientRaw: try row.optionalText("recipient_raw"),
                amount: try row.optionalText("amount"),
                currency: try ScreenValue.currency(ifPresent: try row.optionalText("currency")),
                txDate: try row.optionalText("tx_date"), memo: try row.optionalText("memo"),
                bankAccount: try row.optionalText("bank_account"), matchSource: try row.optionalText("match_source"),
                matchSimilarity: try row.optionalDouble("match_similarity"),
                matchedPatternId: try optionalId(row, "matched_pattern_id").map(RecipientPatternID.init(rawValue:)),
                userOverrideRecipientId: try optionalId(row, "user_override_recipient_id")
                    .map(RecipientID.init(rawValue:)),
                overrideCategoryId: try optionalId(row, "override_category_id").map(CategoryID.init(rawValue:)),
                alreadyImported: imported)
            let effective = try optionalId(row, "effective_recipient_id")
            if let index = groupIndex[effective] {
                groups[index].rows.append(stagingRow)
            } else {
                groupIndex[effective] = groups.count
                groups.append((first: row, rows: [stagingRow]))
            }
            let source = try row.optionalText("match_source") ?? "unresolved"
            totals[source, default: 0] += 1
            if imported { alreadyImported += 1 }
        }

        let shownTotals = ["exact", "fuzzy", "pattern", "new", "unresolved"].map { ($0, totals[$0] ?? 0) }
        // Labels of merged or renamed accounts, which commit books on the account they became
        // (ADR-288): the review must not announce a new account for them. Swift only.
        let known = try Set(rows.compactMap { try $0.optionalText("bank_account") }).sorted()
            .filter { try AccountImportLabels.accountName(session, forLabel: $0) != nil }
        let preview = ImportPreview(
            batchId: ImportBatchNumericID(rawValue: batch),
            groups: try groups.map { try previewGroup($0.first, rows: $0.rows) },
            totals: Dictionary(uniqueKeysWithValues: shownTotals), alreadyImported: alreadyImported,
            knownAccountLabels: known.isEmpty ? nil : known)
        return Answer(preview, omitting: ["known_account_labels"])
    }

    /// One group of the preview: the effective recipient and the category it is filed under.
    private static func previewGroup(_ row: SQLRow, rows: [ImportStagingRow]) throws -> ImportPreviewGroup {
        func id(_ column: String) throws -> Int? { try row.optionalInt64(column).map { Int($0) } }
        let defaultLabel =
            try row.optionalText("recipient_default_category_path")
            ?? categoryLabel(
                try row.optionalText("recipient_default_category_general"),
                try row.optionalText("recipient_default_category_detail"))
        let overrideLabel =
            try row.optionalText("override_category_path")
            ?? categoryLabel(
                try row.optionalText("override_category_general"), try row.optionalText("override_category_detail"))
        let overrideCategory = try id("override_category_id").map(CategoryID.init(rawValue:))
        let defaultCategory = try id("recipient_default_category_id").map(CategoryID.init(rawValue:))
        return ImportPreviewGroup(
            recipientId: try id("effective_recipient_id").map(RecipientID.init(rawValue:)),
            recipientName: try row.optionalText("recipient_name"), recipientDefaultCategoryId: defaultCategory,
            recipientDefaultCategoryLabel: defaultLabel, overrideCategoryId: overrideCategory,
            currentCategoryId: overrideCategory ?? defaultCategory, currentCategoryLabel: overrideLabel ?? defaultLabel,
            matchedPatternId: try id("matched_pattern_id").map(RecipientPatternID.init(rawValue:)),
            matchedPatternText: try row.optionalText("matched_pattern_text"),
            matchedPatternKind: try row.optionalText("matched_pattern_kind"), rowCount: rows.count, rows: rows)
    }

    // MARK: - Overrides

    /// `lockBatchUnderReview` inside the override's transaction: a batch no longer
    /// awaiting review refuses the write.
    static func lockBatchUnderReview(_ session: BackendSession, batch: Int) throws {
        let locked = try session.row(
            "SELECT id FROM import_batches WHERE id = ? AND status = 'awaiting_review'",
            [.integer(Int64(batch))])
        if locked == nil {
            throw BackendHTTPError.conflict(
                "Import review has ended; reload the batch before making changes")
        }
    }

    /// `overrideRecipient`/`overrideCategory`: lock, update the matched staging row, and
    /// answer the row the user named. An UPDATE that matched no row means the row id did
    /// not exist in the batch or the row was not in `matched` status.
    static func override(
        _ session: BackendSession, batch: Int, row: Int, column: String, value: Int?
    ) throws -> HandlerResult {
        return try session.transaction {
            try lockBatchUnderReview(session, batch: batch)
            let written = try session.rows(
                """
                UPDATE import_staging_rows
                   SET \(column) = ?
                 WHERE id = ? AND batch_id = ? AND status = 'matched'
                RETURNING id
                """,
                [
                    value.map { SQLValue.integer(Int64($0)) } ?? .null, .integer(Int64(row)),
                    .integer(Int64(batch)),
                ])
            guard !written.isEmpty else {
                throw BackendHTTPError.notFound(
                    "Row \(row) not found in batch \(batch) or not in matched status")
            }
            return HandlerResult.noContent
        }
    }

    // MARK: - Registration

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.PreviewImportBatch.self) { request in
            let batchId = try ImportBatchesArea.batchId(request)
            return try await database.run { session in
                guard (try session.row("SELECT id FROM import_batches WHERE id = ?",
                    [.integer(Int64(batchId))])) != nil
                else { throw BackendHTTPError.notFound("Import batch \(batchId) not found") }
                return try ImportReviewArea.preview(session, batch: batchId)
            }
        }
        backend.serve(OpenAPIOperations.OverrideImportRow.self) { request in
            let ids = try ImportReviewArea.batchRowIds(request)
            let recipientId = try ImportReviewArea.overrideBody(request, field: "recipient_id")
            return try await database.run { session in
                _ = try ImportReviewArea.override(
                    session, batch: ids.batch, row: ids.row,
                    column: "user_override_recipient_id", value: recipientId)
                return HandlerResult(
                    data: .object([
                        "row_id": .int(ids.row),
                        "user_override_recipient_id": recipientId.map { JSONValue.int($0) } ?? .null,
                    ]))
            }
        }
        backend.serve(OpenAPIOperations.OverrideImportRowCategory.self) { request in
            let ids = try ImportReviewArea.batchRowIds(request)
            let categoryId = try ImportReviewArea.overrideBody(request, field: "category_id")
            return try await database.run { session in
                if let categoryId {
                    guard (try session.row(
                        "SELECT id FROM categories WHERE id = ?", [.integer(Int64(categoryId))])) != nil
                    else { throw BackendHTTPError.validation("Category \(categoryId) not found") }
                }
                _ = try ImportReviewArea.override(
                    session, batch: ids.batch, row: ids.row,
                    column: "override_category_id", value: categoryId)
                return HandlerResult(
                    data: .object([
                        "row_id": .int(ids.row),
                        "override_category_id": categoryId.map { JSONValue.int($0) } ?? .null,
                    ]))
            }
        }
    }
}
