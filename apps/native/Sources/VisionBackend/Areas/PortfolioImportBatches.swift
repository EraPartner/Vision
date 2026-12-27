import Foundation
import VisionNativeCore

/// `registerImportBatchRoutes` as `routes/portfolioImportRoutes.ts` wires it for the portfolio
/// pipeline (`repositories/portfolioImportBatchRepository.ts`): the batch history list, the
/// detail read, the review preview (its groups, match-source totals and account routing) and
/// the rollback delete. `PortfolioImportRollbackArea` restores what the adoption and
/// duplicate-repair receipts recorded.
enum PortfolioImportBatchesArea {
    /// `registerImportBatchRoutes`'s `inProgressStatuses` for the portfolio pipeline.
    static let inProgressStatuses = ["pending", "staging", "validating", "matching", "committing"]
    /// `BATCH_COLUMNS` of `portfolioImportBatchRepository.ts`, in its order.
    static let columns = """
        id, adapter_name, source_filename, source_size_bytes, default_asset_class, default_type, \
        status, account_id, rows_total, rows_imported, rows_duplicate, rows_error, error_summary, \
        started_at, completed_at
        """
    /// `PORTFOLIO_ACCOUNT_TYPES` of `portfolioImportAccountService.ts`.
    static let portfolioAccountTypes = ["brokerage", "crypto_exchange", "wallet"]

    // MARK: - Params

    /// `parseBatchIdParam`: `validateId(value, "id", MAX_SAFE_ID)`, one message.
    static func batchId(_ request: InProcessRequest) throws -> Int {
        let raw = request.pathParameters["id"] ?? ""
        let bytes = Array(raw.utf8)
        guard !bytes.isEmpty, bytes.allSatisfy({ (48...57).contains($0) }) else {
            throw BackendHTTPError.validation("Invalid batch id")
        }
        guard let id = Int(raw), id >= 1, Double(id) <= 9_007_199_254_740_991 else {
            throw BackendHTTPError.validation("Invalid batch id")
        }
        return id
    }

    /// `batchListQuery` → `parsePagination(query, { maxLimit: 200 })`.
    static func page(_ request: InProcessRequest) -> (limit: IntegralDouble, offset: IntegralDouble) {
        (
            limit: IntegralDouble.clamped(request.query("limit"), min: 1, max: 200, fallback: 50),
            offset: IntegralDouble.clamped(request.query("offset"), min: 0, fallback: 0)
        )
    }

    // MARK: - Rows

    /// `portfolioImportBatchSummaryRowSchema`: BIGINT ids travel as text, the row counters
    /// as numbers.
    static func batchJSON(_ row: SQLRow) throws -> [String: JSONValue] {
        var json: [String: JSONValue] = [
            "id": .string(String(try row.int64("id"))),
            "adapter_name": .string(try row.text("adapter_name")),
            "source_filename": try row.optionalText("source_filename").map(JSONValue.string) ?? .null,
            "source_size_bytes": try row.optionalInt64("source_size_bytes").map { .string(String($0)) }
                ?? .null,
            "default_asset_class": try row.optionalText("default_asset_class").map(JSONValue.string)
                ?? .null,
            "default_type": try row.optionalText("default_type").map(JSONValue.string) ?? .null,
            "status": .string(try row.text("status")),
            "account_id": try row.optionalInt64("account_id").flatMap { Int(exactly: $0) }
                .map { .int($0) } ?? .null,
            "rows_total": .int(Int(try row.int64("rows_total"))),
            "rows_imported": .int(Int(try row.int64("rows_imported"))),
            "rows_duplicate": .int(Int(try row.int64("rows_duplicate"))),
            "rows_error": .int(Int(try row.int64("rows_error"))),
            "error_summary": try row.optionalText("error_summary").map(JSONValue.string) ?? .null,
            "started_at": .string(try row.instant("started_at").text),
        ]
        if try row.optionalText("completed_at") != nil {
            json["completed_at"] = .string(try row.instant("completed_at").text)
        } else {
            json["completed_at"] = .null
        }
        return json
    }

    /// `getBatch`: the summary row of one id.
    static func getBatch(_ session: BackendSession, _ id: Int) throws -> SQLRow? {
        try session.row("SELECT \(columns) FROM portfolio_import_batches WHERE id = ?", [
            .integer(Int64(id)),
        ])
    }

    /// The summary row as the import history holds it.
    static func screenBatch(_ row: SQLRow) throws -> PortfolioImportBatch {
        let status = try row.text("status")
        let known = OpenAPI.PortfolioImportBatch.Status(rawValue: status)
        if case .unknown = known { throw ScreenValue.refused(status) }
        return PortfolioImportBatch(
            id: PortfolioImportBatchNumericID(Int(try row.int64("id"))), adapterName: try row.text("adapter_name"),
            sourceFilename: try row.optionalText("source_filename"),
            accountId: try row.optionalInt64("account_id").map { AccountID(Int($0)) }, status: known,
            rowsTotal: Int(try row.int64("rows_total")), rowsError: Int(try row.int64("rows_error")),
            customConfig: nil)
    }

    // MARK: - Handlers

    /// `GET /batches` (`listBatches`): newest first, always paginated.
    static func list(
        _ session: BackendSession, limit: IntegralDouble, offset: IntegralDouble
    ) throws -> Answer<PortfolioImportBatchPage> {
        let rows = try session.rows(
            """
            SELECT \(columns) FROM portfolio_import_batches
            ORDER BY started_at DESC LIMIT ? OFFSET ?
            """,
            [limit.sqlValue, offset.sqlValue])
        let total = try session
            .row("SELECT COUNT(*) AS n FROM portfolio_import_batches")
            .flatMap { try? Int($0.int64("n")) } ?? 0
        return Answer(
            value: PortfolioImportBatchPage(
                items: try rows.map(screenBatch), total: total, limit: limit.intValue, offset: offset.intValue),
            data: .object([
                "items": .array(try rows.map { .object(try batchJSON($0)) }),
                "total": .int(total),
                "limit": limit.json,
                "offset": offset.json,
            ]))
    }

    /// `GET /batches/:id`: the summary row, the 404 of `registerImportBatchRoutes`.
    static func read(_ session: BackendSession, _ id: Int) throws -> Answer<PortfolioImportBatch> {
        guard let row = try getBatch(session, id) else {
            throw BackendHTTPError.notFound("Import batch \(id) not found")
        }
        return Answer(value: try screenBatch(row), data: .object(try batchJSON(row)))
    }

    /// `GET /batches/:id/preview`: the review groups, the match-source totals and the
    /// account routing of `buildPortfolioImportPreviewRouting`.
    static func preview(_ session: BackendSession, _ id: Int) throws -> Answer<PortfolioImportPreview> {
        guard let batch = try getBatch(session, id) else {
            throw BackendHTTPError.notFound("Import batch \(id) not found")
        }
        let rows = try previewRows(session, id)
        let accountId = try batch.optionalInt64("account_id").flatMap { Int(exactly: $0) }
        let account = try accountId.flatMap { id in
            try session.row("SELECT is_active, type, name, display_name FROM accounts WHERE id = ?", [
                .integer(Int64(id)),
            ])
        }
        return Answer(
            PortfolioImportPreview(
                batchId: PortfolioImportBatchNumericID(id), accountId: accountId.map { AccountID($0) },
                accountName: try account.map { try $0.optionalText("display_name") ?? $0.text("name") },
                accountValid: isValidAccount(account), groups: groups(rows), totals: totals(rows)))
    }

    /// `getPreviewRows`: the staging rows joined to their effective investment.
    static func previewRows(_ session: BackendSession, _ id: Int) throws -> [SQLRow] {
        try session.rows(
            """
            SELECT isr.id, isr.row_index, isr.status, isr.route, \
                   to_char(isr.tx_date, 'YYYY-MM-DD') AS tx_date, isr.type, isr.type_raw, \
                   isr.symbol_raw, isr.name_raw, isr.units, isr.price_per_unit, isr.amount, \
                   isr.fees, isr.taxes, isr.currency, isr.fx_rate_to_eur, isr.note, \
                   isr.match_source, isr.error_message, isr.resolved_investment_id, \
                   isr.user_override_investment_id, \
                   COALESCE(isr.user_override_investment_id, isr.resolved_investment_id) \
                     AS effective_investment_id, \
                   inv.name AS investment_name, inv.symbol AS investment_symbol, \
                   inv.asset_class AS investment_asset_class
              FROM portfolio_import_staging_rows isr
              LEFT JOIN investments inv \
                ON inv.id = COALESCE(isr.user_override_investment_id, isr.resolved_investment_id)
             WHERE isr.batch_id = ?
             ORDER BY isr.row_index ASC
            """,
            [.integer(Int64(id))])
    }

    /// `buildPortfolioImportBatchPreview`'s groups: by effective investment (cash its own),
    /// insertion order.
    static func groups(_ rows: [SQLRow]) -> [PortfolioImportPreviewGroup] {
        struct Group {
            /// The group's first row, which names the group.
            var first: SQLRow
            var isCash: Bool
            var investmentId: InvestmentID?
            var rows: [PortfolioImportPreviewRow] = []
        }
        var byKey: [String: Group] = [:]
        var order: [String] = []
        for row in rows {
            let route = (try? row.optionalText("route")) ?? nil
            let effective = (try? row.optionalInt64("effective_investment_id"))
                .flatMap { Int(exactly: $0) }
            let symbol = (try? row.optionalText("symbol_raw")) ?? nil
            let name = (try? row.optionalText("name_raw")) ?? nil
            let isCash = route == "cash"  // lint:allow string-literal-compare the staging-row route values
            let key: String
            if isCash {
                key = "cash"
            } else if let effective {
                key = "inv:\(effective)"
            } else {
                // `symbol_raw || name_raw || "?"`: an empty text falls through too.
                var fallback = "?"
                if let symbol, !symbol.isEmpty {
                    fallback = symbol
                } else if let name, !name.isEmpty {
                    fallback = name
                }
                key = "raw:\(fallback.lowercased())"
            }
            // Append in place: copying the group out of the dictionary before the append
            // would copy its growing row array on every row (Astra consolidated C14).
            if byKey[key] == nil {
                order.append(key)
                byKey[key] = Group(first: row, isCash: isCash, investmentId: effective.map { InvestmentID($0) })
            }
            byKey[key]?.rows.append(previewRow(row))
        }
        return order.compactMap { key in
            byKey[key].map { group in
                func text(_ column: String) -> String? { (try? group.first.optionalText(column)) ?? nil }
                return PortfolioImportPreviewGroup(
                    isCash: group.isCash, investmentId: group.investmentId,
                    investmentName: text("investment_name"), investmentSymbol: text("investment_symbol"),
                    investmentAssetClass: text("investment_asset_class").map { OpenAPI.AssetClass(rawValue: $0) },
                    rawSymbol: group.isCash ? nil : text("symbol_raw"),
                    rawName: group.isCash ? nil : text("name_raw"), rowCount: group.rows.count, rows: group.rows)
            }
        }
    }

    /// One preview row, `buildPortfolioImportBatchPreview`'s projection of a joined row.
    static func previewRow(_ row: SQLRow) -> PortfolioImportPreviewRow {
        func text(_ column: String) -> String? { (try? row.optionalText(column)) ?? nil }
        return PortfolioImportPreviewRow(
            id: String((try? row.int64("id")) ?? 0), rowIndex: Int((try? row.int64("row_index")) ?? 0),
            status: (try? row.text("status")) ?? "", route: text("route"), txDate: text("tx_date"),
            type: text("type").map { OpenAPI.PortfolioTxnType(rawValue: $0) }, typeRaw: text("type_raw"),
            symbolRaw: text("symbol_raw"), nameRaw: text("name_raw"), units: text("units"),
            pricePerUnit: text("price_per_unit"), amount: text("amount"), fees: text("fees"), taxes: text("taxes"),
            currency: text("currency"), fxRateToEur: text("fx_rate_to_eur"), note: text("note"),
            matchSource: text("match_source"), errorMessage: text("error_message"),
            userOverrideInvestmentId: ((try? row.optionalInt64("user_override_investment_id")) ?? nil)
                .flatMap { Int(exactly: $0) }.map { InvestmentID($0) })
    }

    /// The match-source totals: `symbol`, `name_exact`, `unresolved`, `error`, then any
    /// other source the rows carry.
    static func totals(_ rows: [SQLRow]) -> [String: Int] {
        var counts: [String: Int] = ["symbol": 0, "name_exact": 0, "unresolved": 0, "error": 0]
        for row in rows {
            let status = (try? row.text("status")) ?? ""
            if status == "error" {  // lint:allow string-literal-compare the staging-row status values
                counts["error"] = (counts["error"] ?? 0) + 1
                continue
            }
            let source = ((try? row.optionalText("match_source")) ?? nil) ?? "unresolved"
            counts[source] = (counts[source] ?? 0) + 1
        }
        return counts
    }

    /// `isValidPortfolioImportAccount`: an active account of a portfolio type.
    static func isValidAccount(_ account: SQLRow?) -> Bool {
        guard let account else { return false }
        let active = ((try? account.optionalBool("is_active")) ?? nil) == true
        let type = (try? account.optionalText("type")) ?? ""
        return active && portfolioAccountTypes.contains(type)
    }

    // MARK: - Rollback

    /// `DELETE /batches/:id`: the guards of `registerImportBatchRoutes`, then `rollbackBatch`.
    static func delete(
        _ session: BackendSession, _ id: Int, followUps: LedgerFollowUps? = nil
    ) throws -> HandlerResult {
        HandlerResult(data: .object(["deleted": .int(try deleteBatch(session, id, followUps: followUps).deleted)]))
    }

    static func deleteBatch(
        _ session: BackendSession, _ id: Int, followUps: LedgerFollowUps? = nil
    ) throws -> RollbackOutcome {
        guard let advisory = try getBatch(session, id) else {
            throw BackendHTTPError.notFound("Import batch \(id) not found")
        }
        let status = try advisory.text("status")
        if status == "aborted" {  // lint:allow string-literal-compare the batch status values
            throw BackendHTTPError.validation("Batch is already aborted")
        }
        if inProgressStatuses.contains(status) {
            throw BackendHTTPError.validation("Cannot rollback a batch that is still in progress")
        }
        let outcome = try rollbackOutcome(session, id)
        // The same tail as a bank import's rollback. Swift only for removed cash: a broker cash row
        // can be one leg of a transfer, and its bank row is a payment again once it is gone.
        if followUps != nil {
            LedgerFollowUps.afterImportRollback(session, changed: outcome.deletedCash > 0 || outcome.cashScope)
        }
        return outcome
    }

    /// What a rollback removed, for the route's follow-up work.
    struct RollbackOutcome: Sendable {
        var deleted: Int
        var deletedCash: Int
        /// The batch held an active IBKR cash-correction receipt (`cashScope` in TypeScript).
        var cashScope: Bool
    }

    /// `rollbackBatch`'s sequence. The PostgreSQL locks became the single SQLite writer
    /// (ADR-263), so only the reads and writes with an answer remain; the adoption and
    /// duplicate-repair receipts validate and restore through `PortfolioImportRollbackArea`.
    static func rollback(_ session: BackendSession, _ id: Int) throws -> Int {
        try rollbackOutcome(session, id).deleted
    }

    static func rollbackOutcome(_ session: BackendSession, _ id: Int) throws -> RollbackOutcome {
        try session.transaction {
            // `lockBatchForUpdate`, then the same lifecycle check inside the writer.
            let locked = try session.row(
                """
                SELECT status, is_brokerage, adapter_name, custom_config, account_id \
                FROM portfolio_import_batches WHERE id = ?
                """,
                [.integer(Int64(id))])
            guard let locked else {
                throw BackendHTTPError.notFound("Import batch \(id) not found")
            }
            let lockedStatus = try locked.text("status")
            if lockedStatus == "aborted"  // lint:allow string-literal-compare the batch status values
                || inProgressStatuses.contains(lockedStatus)
            {
                throw BackendHTTPError.validation(
                    "Batch \(id) cannot be rolled back from status \(lockedStatus)")
            }
            // The receipts and the correction ownership are read inside the writer, so no
            // other write can land between these checks and the deletes (Astra consolidated C12).
            let repairReceipts = try PortfolioImportRollbackArea.activeDuplicateRepairReceipts(session, id)
            let adoptionReceipts = try PortfolioImportRollbackArea.activeAdoptionReceipts(session, id)
            let cashScope = adoptionReceipts.contains { PortfolioImportRollbackArea.isIbkrCashReceipt($0) }
            // `guardOriginalIbkrCashRollback`: a later IBKR funding correction owns the cash.
            let ownedElsewhere = try session.rows(
                """
                SELECT 1 FROM portfolio_import_reconciliation_journal a
                 WHERE a.action = 'adopt' AND a.after_data ->> 'ledgerKind' = 'cash'
                   AND (CAST(a.after_data ->> '$.proof.original.batchId' AS INTEGER) = ?
                        OR CAST(a.after_data ->> '$.proof.primaryReference.batchId' AS INTEGER) = ?)
                   AND NOT EXISTS (SELECT 1 FROM portfolio_import_reconciliation_journal r
                                    WHERE r.previous_entry_id = a.id)
                 LIMIT 1
                """,
                [.integer(Int64(id)), .integer(Int64(id))])
            guard ownedElsewhere.isEmpty else {
                throw BackendHTTPError.conflict(
                    "A later IBKR funding correction still owns this cash. Undo that correction first.")
            }
            let isBrokerage = (try locked.optionalBool("is_brokerage")) == true

            // Committed rows: `getCommittedRows` (the ledger's cash ids and the portfolio's
            // trade ids the batch stamped).
            let committed = try session.rows(
                """
                SELECT isr.committed_txn_id AS id, isr.route, pt.investment_id
                  FROM portfolio_import_staging_rows isr
                  LEFT JOIN portfolio_transactions pt ON pt.id = isr.committed_txn_id
                 WHERE isr.batch_id = ? AND isr.committed_txn_id IS NOT NULL
                """,
                [.integer(Int64(id))])

            // `validatePortfolioImportAdoptionRollback`: every receipt the batch
            // owns is approved before any row is deleted. `portfolioRows` names
            // the trade ids the route deletes (cash rows only on a non-brokerage batch).
            let portfolioRows = try committed
                .filter { !isBrokerage || ((try? $0.optionalText("route")) ?? "") != "cash" }
                .map { row -> (id: Int, investmentID: Int?) in  // lint:allow raw-id business table ids of the TypeScript route and repository reads
                    (Int(try row.int64("id")),
                     (try row.optionalInt64("investment_id")).flatMap { Int(exactly: $0) })
                }
            // A batch that moved or removed units needs the same check: `validateImportBatchRemoval`
            // below sees the history only after its transfers and adjustments are gone.
            let ownsCustody = try session.row(
                """
                SELECT 1 FROM portfolio_asset_transfers WHERE import_batch_id = ?
                UNION ALL SELECT 1 FROM portfolio_asset_adjustments WHERE import_batch_id = ? LIMIT 1
                """,
                [.integer(Int64(id)), .integer(Int64(id))]) != nil
            let validatedAdoptions = adoptionReceipts.isEmpty && !(ownsCustody && repairReceipts.isEmpty)
                ? []
                : try PortfolioImportRollbackArea.validateAdoptionRollback(session, id, portfolioRows)
            if !repairReceipts.isEmpty {
                try PortfolioImportRollbackArea.validateDuplicateRepairRollback(session, repairReceipts)
            }

            // `restorePairedPortfolioIncomeForBatch` closes the paired income receipts
            // before the rows they name are removed.
            try PortfolioImportRollbackArea.restorePairedPortfolioIncome(session, id)

            // The batch's custody events: transfer and adjustment rollbacks count first.
            let deletedTransfers = try session.rows(
                "DELETE FROM portfolio_asset_transfers WHERE import_batch_id = ? RETURNING id",
                [.integer(Int64(id))]).count
            let deletedAdjustments = try session.rows(
                "DELETE FROM portfolio_asset_adjustments WHERE import_batch_id = ? RETURNING id",
                [.integer(Int64(id))]).count
            // `validateImportBatchRemoval`: the history left after the batch's units go must not
            // become oversold, e.g. a later sale whose purchase this batch holds (Astra
            // consolidated C6). Receipt restores validate their own projection above.
            if adoptionReceipts.isEmpty && repairReceipts.isEmpty {
                try validateImportBatchRemoval(session, id, portfolioRows)
            }

            // `hardDeleteByImportBatch`'s stamped trades, then the unstamped remainder.
            let bulkDeleted = try session.rows(
                "DELETE FROM portfolio_transactions WHERE import_batch_id = ? RETURNING id",
                [.integer(Int64(id))])
            let bulkDeletedIds = Set(try bulkDeleted.map { String(try $0.int64("id")) })
            var deleted = bulkDeleted.count + deletedTransfers + deletedAdjustments

            // Cash rows route at the ledger, never the portfolio table (brokerage only);
            // `readOwnedKinesisCashFeeIds` adds the fee components a cash-only commit owns.
            var cashIds: [Int64] = isBrokerage
                ? committed.filter { (try? $0.optionalText("route")) ?? "" == "cash" }  // lint:allow string-literal-compare the staging-row route values
                    .compactMap { try? $0.int64("id") } : []
            if isBrokerage {
                cashIds.append(contentsOf: try PortfolioImportRollbackArea.ownedKinesisCashFeeIds(session, id)
                    .map(Int64.init))
            }
            let uniqueCashIds = Array(Set(cashIds)).sorted()
            var deletedCash = 0
            if !uniqueCashIds.isEmpty {
                // `lockAccountsForLedgerMutation` and `protectPlannedExecutions`: no closed
                // account's balance moves and no planned-payment execution is erased by the
                // FK cascade (Astra consolidated C7, C8).
                let targets = uniqueCashIds.map { Int($0) }
                try TransactionBulkArea.lockAccounts(session, targets)
                try ImportBatchesArea.protectPlannedExecutions(session, targets)
                let idsJSON = "[\(uniqueCashIds.map(String.init).joined(separator: ","))]"
                let ledger = try session.rows(
                    """
                    DELETE FROM transactions WHERE id IN (SELECT value FROM json_each(?)) RETURNING id
                    """,
                    [.text(idsJSON)])
                deleted += ledger.count
                deletedCash = ledger.count
            }
            for row in portfolioRows where !bulkDeletedIds.contains(String(row.id)) {
                if try session.row(
                    "DELETE FROM portfolio_transactions WHERE id = ? RETURNING id",
                    [.integer(Int64(row.id))]) != nil
                {
                    deleted += 1
                }
            }

            try PortfolioImportRollbackArea.restorePortfolioImportAdoptions(session, validatedAdoptions)
            if !repairReceipts.isEmpty {
                try PortfolioImportRollbackArea.restoreDuplicatePortfolioRepairs(session, repairReceipts)
            }

            try session.rows(
                """
                UPDATE portfolio_import_staging_rows SET status = 'matched', committed_txn_id = NULL
                 WHERE batch_id = ? AND status = 'committed'
                """,
                [.integer(Int64(id))])
            try session.rows(
                "UPDATE portfolio_import_batches SET status = 'aborted' WHERE id = ?",
                [.integer(Int64(id))])
            try removeCreatedInvestments(session, id)
            return RollbackOutcome(deleted: deleted, deletedCash: deletedCash, cashScope: cashScope)
        }
    }

    /// Removes the holdings that the review of this import made and that nothing uses any more: no
    /// trade, transfer, adjustment, research or fund document, no other import, and nothing the
    /// user filled in on it. A holding from before ADR-301 has no import noted and stays. Swift only.
    static func removeCreatedInvestments(_ session: BackendSession, _ id: Int) throws {
        try session.write(
            """
            DELETE FROM investments
             WHERE created_by_import_batch_id = ?1
               AND notes IS NULL AND interest_rate IS NULL AND maturity_date IS NULL
               AND location IS NULL AND municipality IS NULL AND cadastral_income IS NULL
               AND NOT EXISTS (SELECT 1 FROM portfolio_transactions x WHERE x.investment_id = investments.id)
               AND NOT EXISTS (SELECT 1 FROM portfolio_asset_transfers x WHERE x.investment_id = investments.id)
               AND NOT EXISTS (SELECT 1 FROM portfolio_asset_adjustments x WHERE x.investment_id = investments.id)
               AND NOT EXISTS (SELECT 1 FROM portfolio_exposure_classifications x WHERE x.investment_id = investments.id)
               AND NOT EXISTS (SELECT 1 FROM portfolio_fund_holdings_documents x WHERE x.investment_id = investments.id)
               AND NOT EXISTS (SELECT 1 FROM research_dossier_links x WHERE x.investment_id = investments.id)
               AND NOT EXISTS (
                   SELECT 1 FROM portfolio_import_staging_rows x
                     JOIN portfolio_import_batches b ON b.id = x.batch_id
                    WHERE x.batch_id <> ?1 AND b.status <> 'aborted'
                      AND investments.id IN (x.resolved_investment_id, x.user_override_investment_id))
            """,
            [.integer(Int64(id))])
    }

    /// `validateImportBatchRemoval`: per investment, the unit history without the batch's stamped
    /// unit events and its legacy rows, checked as a projected-history mutation.
    static func validateImportBatchRemoval(
        _ session: BackendSession, _ id: Int,
        _ legacyRows: [(id: Int, investmentID: Int?)]  // lint:allow raw-id business table ids of the TypeScript route and repository reads
    ) throws {
        let stamped = try session.rows(
            """
            SELECT id, investment_id FROM portfolio_transactions
             WHERE import_batch_id = ? AND type IN ('buy', 'gift', 'sell', 'split')
             ORDER BY investment_id, id
            """,
            [.integer(Int64(id))])
        var order: [Int] = []
        var idsByInvestment: [Int: [Int]] = [:]
        func add(_ investment: Int?, _ txn: Int) {
            guard let investment else { return }
            if idsByInvestment[investment] == nil { order.append(investment) }
            idsByInvestment[investment, default: []].append(txn)
        }
        for row in stamped {
            add((try row.optionalInt64("investment_id")).flatMap { Int(exactly: $0) }, Int(try row.int64("id")))
        }
        for row in legacyRows { add(row.investmentID, row.id) }
        for investment in order {
            let assetClass = try session.row(
                "SELECT asset_class FROM investments WHERE id = ?", [.integer(Int64(investment))]
            ).flatMap { try $0.optionalText("asset_class") }
            var mutation = PortfolioTransactionsArea.UnitMutation(
                investmentId: investment, assetClass: assetClass, type: "")
            mutation.excludeTransactionIds = idsByInvestment[investment] ?? []
            mutation.omitCandidate = true
            mutation.checkProjectedHistory = true
            try PortfolioTransactionsArea.validateUnitMutation(session, mutation)
        }
    }

    // MARK: - Registration

    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, followUps: LedgerFollowUps? = nil
    ) {
        backend.serve(OpenAPIOperations.GetPortfolioImportBatches.self) { request in
            let page = PortfolioImportBatchesArea.page(request)
            return try await database.run { session in
                try PortfolioImportBatchesArea.list(session, limit: page.limit, offset: page.offset)
            }
        }
        backend.serve(OpenAPIOperations.GetPortfolioImportBatch.self) { request in
            let id = try PortfolioImportBatchesArea.batchId(request)
            return try await database.run { session in
                try PortfolioImportBatchesArea.read(session, id)
            }
        }
        backend.serve(OpenAPIOperations.PreviewPortfolioImportBatch.self) { request in
            let id = try PortfolioImportBatchesArea.batchId(request)
            return try await database.run { session in
                try PortfolioImportBatchesArea.preview(session, id)
            }
        }
        let snapshots = SnapshotRefresher(database: database)
        backend.serve(OpenAPIOperations.DeletePortfolioImportBatch.self) { request in
            let id = try PortfolioImportBatchesArea.batchId(request)
            defer { snapshots.schedule() }
            return try await database.run { session in
                try PortfolioImportBatchesArea.delete(session, id, followUps: followUps)
            }
        }
    }
}
