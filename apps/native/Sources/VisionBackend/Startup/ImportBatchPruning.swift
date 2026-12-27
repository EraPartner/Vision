import Foundation
import VisionNativeCore

/// `pruneOldImportBatches` of `startup/warmup.ts`: the startup retention sweep over terminal
/// import batches older than thirty days, staging rows cascading with their batch. The SQL is
/// the TypeScript's compiled Kysely statement, including the preserve predicates of
/// the portfolio sweep (the reconciliation journal's own link and its `sourceBindings`
/// containment, the income and repair journals, transfers, adjustments, adjustment sources,
/// Kinesis cash receipts, the native detail keys and the account-internal annotation route).
/// Swift only: a broker import whose rows are in the ledger is kept too.
/// A failed sweep of one table is swallowed, as the TypeScript logs it and keeps warming; the
/// caller owns when it runs (the warmup port ticks it once per boot).
enum ImportBatchPruning {
    /// `IMPORT_RETENTION_DAYS`, as the interval `sub_interval` subtracts.
    static let retentionInterval = "30 days"

    /// The terminal statuses, `status IN (...)`.
    static let terminalStatuses = "complete', 'complete_with_errors', 'failed', 'aborted"

    /// `jsonHasKeySql`: PostgreSQL's `value::jsonb ? key` over a JSON text column.
    private static func jsonHasKeySql(_ column: String, _ key: String) -> String {
        """
        EXISTS (SELECT 1 FROM json_each(\(column)) has_key
              WHERE CASE WHEN json_type(\(column)) = 'object' THEN has_key.key = '\(key)'
                         ELSE has_key.type = 'text' AND has_key.value = '\(key)' END)
        """
    }

    /// `preserveReconciliation`, inlined for the portfolio table.
    private static let preservePortfolioReconciliation = """
        AND NOT EXISTS (SELECT 1 FROM portfolio_import_reconciliation_journal journal WHERE journal.batch_id = portfolio_import_batches.id
             OR (json_extract(journal.after_data, '$.ledgerKind') = 'cash' AND
               json_contains(journal.after_data -> '$.proof.sourceBindings', json_array(json_object('batch_id', portfolio_import_batches.id)))))
           AND NOT EXISTS (SELECT 1 FROM portfolio_import_income_recognition_journal income
             JOIN portfolio_import_staging_rows unit_source ON unit_source.id=income.unit_staging_row_id
             WHERE income.batch_id=portfolio_import_batches.id OR unit_source.batch_id=portfolio_import_batches.id)
           AND NOT EXISTS (SELECT 1 FROM portfolio_import_duplicate_repair_journal repair WHERE repair.batch_id = portfolio_import_batches.id OR repair.original_import_batch_id = portfolio_import_batches.id)
           AND NOT EXISTS (SELECT 1 FROM portfolio_asset_transfers transfer WHERE transfer.import_batch_id = portfolio_import_batches.id)
           AND NOT EXISTS (SELECT 1 FROM portfolio_asset_adjustments adjustment WHERE adjustment.import_batch_id = portfolio_import_batches.id)
           AND NOT EXISTS (SELECT 1 FROM portfolio_asset_adjustment_sources evidence JOIN portfolio_import_staging_rows source ON source.id=evidence.staging_row_id WHERE source.batch_id=portfolio_import_batches.id)
           AND NOT EXISTS (SELECT 1 FROM portfolio_import_staging_rows cash_source WHERE cash_source.batch_id=portfolio_import_batches.id AND portfolio_cash_receipt(cash_source.raw_data) IS NOT NULL)
           AND NOT EXISTS (SELECT 1 FROM portfolio_import_staging_rows native_source WHERE native_source.batch_id=portfolio_import_batches.id AND (\(jsonHasKeySql("native_source.asset_transfer_details", "networkBinding")) OR \(jsonHasKeySql("native_source.asset_transfer_details", "nativeGiftGroupReceipt")) OR \(jsonHasKeySql("native_source.asset_adjustment_details", "networkReceipt"))))
           AND NOT EXISTS (SELECT 1 FROM portfolio_import_staging_rows annotation WHERE annotation.batch_id = portfolio_import_batches.id AND annotation.route = 'account_internal')
           AND NOT \(brokerImportInLedger)
        """

    /// A broker import that is not undone and has rows in the ledger. The broker cash fees of the
    /// portfolio, the pairing with another export of the same broker, the Nexo Pro check and the
    /// yield that a correction may take back all read those rows, however old the import is.
    private static let brokerImportInLedger = """
        (portfolio_import_batches.is_brokerage AND portfolio_import_batches.status <> 'aborted'
             AND EXISTS (SELECT 1 FROM portfolio_import_staging_rows booked WHERE booked.batch_id = portfolio_import_batches.id AND booked.status IN ('committed', 'duplicate')))
        """

    /// One table's `DELETE`, the compiled statement of the `sql` template.
    static func pruneSql(_ table: String) -> String {
        """
        DELETE FROM \(table)
            WHERE status IN ('\(terminalStatuses)')
              AND started_at < sub_interval(now(), ?)
            \(table == "portfolio_import_batches" ? preservePortfolioReconciliation : "")
        """
    }

    /// The sweep over both tables, `pruneOldImportBatches`'s body with each table's failure
    /// only logged.
    static func prune(_ session: BackendSession) {
        for table in ["import_batches", "portfolio_import_batches"] {
            DiagnosticLog.shared.attempt("import batch pruning") {
                try session.rows(pruneSql(table), [.text(retentionInterval)])
            }
        }
    }
}
