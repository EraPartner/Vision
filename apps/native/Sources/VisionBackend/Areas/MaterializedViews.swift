import Foundation
import VisionNativeCore

/// `services/materializedViewService.ts`'s `scheduleRefresh` for the writes the Swift backend
/// serves: a trailing debounce (5 s, flushed within 10 s of the first call of a burst) that
/// refills `mv_monthly_summary` and `mv_category_totals` in one write transaction, so readers
/// see the old or the new contents and never an empty table.
///
/// Bun keeps its own debounce for its own writes. Refreshes here run on the database actor one
/// after another, which stands in for Bun's in-flight coalescing. A failed refill rolls back
/// and keeps the previous contents, as Bun's only logs it.
final class MaterializedViewRefresher: Sendable {
    struct Timing: Sendable {
        var debounce: Duration
        var maxWait: Duration

        /// `REFRESH_DEBOUNCE_MS` and `REFRESH_MAX_WAIT_MS`.
        static let standard = Timing(debounce: .milliseconds(5000), maxWait: .milliseconds(10000))
    }

    private let database: BackendDatabase
    private let debounce: TrailingDebounce
    /// What `completeRates` reads the ECB feeds with; nil where imports fetch no rates.
    private let rates: FxBackfill.Deps?

    init(database: BackendDatabase, timing: Timing = .standard, rates: FxBackfill.Deps? = nil) {
        self.database = database
        self.rates = rates
        self.debounce = TrailingDebounce(quiet: timing.debounce, maxWait: timing.maxWait)
    }

    /// `scheduleRefresh`: restart the debounce, never past the burst's deadline.
    func schedule() {
        debounce.schedule { [weak self] in
            await DiagnosticLog.shared.attempt("materialized view refresh") { try await self?.refresh() }
        }
    }

    /// After an import: a currency or an earlier day that is new to the ledger gets its ECB rates
    /// at once instead of at the next start (A02-1), then the tables are refreshed again.
    func completeRates() {
        guard let rates else { return }
        // lint:allow fire-and-forget-task the import answers without waiting for the network
        _ = Task<Void, Never> { [weak self] in
            let feeds = FxHistoricalCache()
            let changed = await DiagnosticLog.shared.attempt("rates after an import") {
                try await FxBackfill.completeLedgerRates(state: feeds, deps: rates, onlyNew: true)
            }
            feeds.clearFetchCaches()
            if changed ?? 0 > 0 { self?.schedule() }
        }
    }

    /// `refreshMaterializedViews`: both tables in one transaction.
    func refresh() async throws {
        try await database.run { session in
            try session.connection.rebuildingDerivedTables {
                try session.transaction {
                    for fill in Self.fills {
                        _ = try session.rows("DELETE FROM \(fill.table)")
                        _ = try session.rows(fill.sql)
                    }
                }
            }
        }
    }

    /// The `INSERT ... SELECT` of each table, as `materializedViewService.ts` writes them.
    static let fills: [(table: String, sql: String)] = [
        (
            "mv_monthly_summary",
            """
            INSERT INTO mv_monthly_summary (
              month_start, month, year, currency, transaction_count,
              total_income, total_spending, net_amount,
              category_id, category_id_key, category_name
            )
            SELECT
              date_trunc('month', t.date) AS month_start,
              date_part('month', t.date) AS month,
              date_part('year', t.date) AS year,
              t.currency,
              count(*) AS transaction_count,
              dec_sum(CASE WHEN dec_sign(t.amount) >= 0 THEN t.amount ELSE 0 END) AS total_income,
              dec_sum(CASE WHEN dec_sign(t.amount) < 0 THEN t.amount ELSE 0 END) AS total_spending,
              dec_sum(t.amount) AS net_amount,
              c.id AS category_id,
              COALESCE(c.id, -1) AS category_id_key,
              COALESCE(c.path_name, 'UNCATEGORISED') AS category_name
            FROM transactions t
            LEFT JOIN recipients r ON t.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            LEFT JOIN categories c ON COALESCE(t.category_id, r.default_category_id, pr.default_category_id) = c.id
            WHERE t.is_active = 1 AND t.is_transfer = 0
              AND t.date >= add_months(date_trunc('month', today()), -12)
            GROUP BY date_trunc('month', t.date), date_part('month', t.date), date_part('year', t.date),
                     t.currency, c.id, COALESCE(c.path_name, 'UNCATEGORISED')
            ORDER BY month_start
            """
        ),
        (
            "mv_category_totals",
            """
            INSERT INTO mv_category_totals (category_id, name, count, total, currency)
            SELECT
              COALESCE(c.id, -1) AS category_id,
              COALESCE(c.path_name, 'UNCATEGORISED') AS name,
              count(*) AS count,
              dec_sum(t.amount) AS total,
              t.currency
            FROM transactions t
            LEFT JOIN recipients r ON t.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            LEFT JOIN categories c ON COALESCE(t.category_id, r.default_category_id, pr.default_category_id) = c.id
            WHERE t.is_active = 1 AND t.is_transfer = 0
            GROUP BY
              COALESCE(c.id, -1),
              COALESCE(c.path_name, 'UNCATEGORISED'),
              t.currency
            ORDER BY count(*) DESC
            """
        ),
    ]
}
