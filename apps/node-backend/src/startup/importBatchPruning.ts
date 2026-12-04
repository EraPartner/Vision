/**
 * Best-effort retention sweep of terminal import batches (the warmup item of
 * `startup/warmup.ts`): drop finished import batches (and their staging rows)
 * older than IMPORT_RETENTION_DAYS so raw CSV staging data isn't retained
 * forever. Staging rows are removed automatically — both *_staging_rows tables
 * FK the batch with ON DELETE CASCADE. Age is measured from started_at (always
 * NOT NULL; completed_at can be null for aborted/failed batches). Failures are
 * logged and swallowed so warmup is never blocked.
 *
 * `executor` defaults to the `db` singleton; the Swift parity recorder passes a
 * Kysely executor bound to a scratch database instead (the sweep's only
 * dependency on the singleton). `Areas/.../ImportBatchPruning.swift`? — see
 * `Startup/ImportBatchPruning.swift` of the native backend.
 */
import { sql } from "kysely";
import type { Kysely } from "kysely";
import { db } from "../database/db.ts";
import type { DB } from "../database/schema.generated.ts";
import { logger } from "../config/logger.ts";

// Terminal import-batch states safe to prune (no in-flight staging work).
const IMPORT_RETENTION_DAYS = 30;

function errorMessage(err: unknown): string | undefined {
  return err instanceof Error ? err.message : undefined;
}

/**
 * PostgreSQL's `value::jsonb ? key` as SQLite SQL over a JSON text column:
 * true when `key` is a top-level key of an object, a string element of an
 * array, or the string scalar itself; false (never NULL) for SQL NULL, which
 * the NOT EXISTS predicates treat the same. `column` and `key` are constants.
 */
function jsonHasKeySql(column: string, key: string): string {
  return `EXISTS (SELECT 1 FROM json_each(${column}) has_key
      WHERE CASE WHEN json_type(${column}) = 'object' THEN has_key.key = '${key}'
                 ELSE has_key.type = 'text' AND has_key.value = '${key}' END)`;
}

export async function pruneOldImportBatches(
  executor: Kysely<DB> = db,
): Promise<void> {
  const tables = ["import_batches", "portfolio_import_batches"];
  for (const table of tables) {
    try {
      // Adoption receipts retain source provenance and rollback snapshots.
      // The jsonb predicates of the PostgreSQL version, ported (ADR-263):
      //   after_data -> 'proof' -> 'sourceBindings' @> [{"batch_id": id}]
      //     becomes json_contains() on the same path (jsonb containment rules;
      //     `->` keeps a string scalar quoted, so it stays valid JSON);
      //   details::jsonb ? 'key' becomes jsonHasKeySql() below.
      const preserveReconciliation =
        table === "portfolio_import_batches"
          ? `AND NOT EXISTS (SELECT 1 FROM portfolio_import_reconciliation_journal journal WHERE journal.batch_id = ${table}.id
               OR (json_extract(journal.after_data, '$.ledgerKind') = 'cash' AND
                 json_contains(journal.after_data -> '$.proof.sourceBindings', json_array(json_object('batch_id', ${table}.id)))))
             AND NOT EXISTS (SELECT 1 FROM portfolio_import_income_recognition_journal income
               JOIN portfolio_import_staging_rows unit_source ON unit_source.id=income.unit_staging_row_id
               WHERE income.batch_id=${table}.id OR unit_source.batch_id=${table}.id)
             AND NOT EXISTS (SELECT 1 FROM portfolio_import_duplicate_repair_journal repair WHERE repair.batch_id = ${table}.id OR repair.original_import_batch_id = ${table}.id)
             AND NOT EXISTS (SELECT 1 FROM portfolio_asset_transfers transfer WHERE transfer.import_batch_id = ${table}.id)
             AND NOT EXISTS (SELECT 1 FROM portfolio_asset_adjustments adjustment WHERE adjustment.import_batch_id = ${table}.id)
             AND NOT EXISTS (SELECT 1 FROM portfolio_asset_adjustment_sources evidence JOIN portfolio_import_staging_rows source ON source.id=evidence.staging_row_id WHERE source.batch_id=${table}.id)
             AND NOT EXISTS (SELECT 1 FROM portfolio_import_staging_rows cash_source WHERE cash_source.batch_id=${table}.id AND portfolio_cash_receipt(cash_source.raw_data) IS NOT NULL)
             AND NOT EXISTS (SELECT 1 FROM portfolio_import_staging_rows native_source WHERE native_source.batch_id=${table}.id AND (${jsonHasKeySql("native_source.asset_transfer_details", "networkBinding")} OR ${jsonHasKeySql("native_source.asset_transfer_details", "nativeGiftGroupReceipt")} OR ${jsonHasKeySql("native_source.asset_adjustment_details", "networkReceipt")}))
             AND NOT EXISTS (SELECT 1 FROM portfolio_import_staging_rows annotation WHERE annotation.batch_id = ${table}.id AND annotation.route = 'account_internal')`
          : "";
      // `preserveReconciliation` is built only from the constant table list.
      // started_at is a timestamp; the cutoff is the same instant PostgreSQL's
      // `now() - interval 'N days'` named (calendar days in the local zone).
      const result = await sql`DELETE FROM ${sql.table(table)}
          WHERE status IN ('complete', 'complete_with_errors', 'failed', 'aborted')
            AND started_at < sub_interval(now(), ${`${IMPORT_RETENTION_DAYS} days`})
            ${sql.raw(preserveReconciliation)}`.execute(executor);
      const pruned = result.numAffectedRows ?? 0n;
      if (pruned > 0n) {
        logger.info(
          `Pruned ${pruned} old ${table} row(s) (> ${IMPORT_RETENTION_DAYS}d, staging rows cascade)`,
        );
      }
    } catch (err) {
      logger.error(`Failed to prune old ${table} on startup`, {
        error: errorMessage(err),
      });
    }
  }
}

export { pruneOldImportBatches as __pruneOldImportBatches };
