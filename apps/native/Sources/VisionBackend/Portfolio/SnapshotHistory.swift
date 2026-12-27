import Foundation
import VisionNativeCore

/// The stored portfolio history as a whole, `computeAndStoreSnapshots` of
/// `portfolioPerformanceSnapshotService.ts`: the daily snapshots, then today's value per broker
/// account (ADR-143).
extension SnapshotBuilder {
    /// The currencies the history is kept in: EUR, and the reporting currency of the settings,
    /// which the performance and net worth screens read it in.
    static func historyCurrencies(_ session: BackendSession) throws -> [String] {
        let reporting = try AiToolSupport.displayCurrency(nil, session)
        return reporting == "EUR" ? ["EUR"] : ["EUR", reporting]  // lint:allow string-literal-compare the currency the history is always kept in
    }

    /// Recomputes the daily snapshots and replaces today's broker split, in every history currency.
    /// Daily snapshots in another currency go: nothing would keep them up to date.
    static func refreshHistory(database: BackendDatabase) async throws {
        let currencies = try await database.run { session in
            let currencies = try historyCurrencies(session)
            _ = try session.write(
                "DELETE FROM portfolio_performance_snapshots WHERE currency NOT IN (SELECT value FROM json_each(?))",
                [.text(WireValue.array(currencies.map(WireValue.string)).jsonText)])
            return currencies
        }
        for currency in currencies { _ = try await computeAndStoreSnapshots(currency, database: database) }
        for currency in currencies {
            try await database.run { session in try storeBrokerSplit(currency, session) }
        }
    }

    /// After a settings save: computes the history when a new reporting currency was chosen, so
    /// the charts have their figures as soon as the choice is saved. A failure leaves it to the
    /// next run.
    static func refreshHistoryForNewCurrency(database: BackendDatabase) async {
        await DiagnosticLog.shared.attempt("history in a new currency") {
            let isMissing = try await database.run { session in
                try session.row(
                    "SELECT 1 AS found FROM portfolio_performance_snapshots WHERE currency = ? LIMIT 1",
                    [.text(AiToolSupport.displayCurrency(nil, session))]) == nil
            }
            if isMissing { try await refreshHistory(database: database) }
        }
    }

    /// `__storeCurrentBrokerSnapshot`: today's portfolio value per broker account. Only today's
    /// rows are replaced, so a later change of account or name never rewrites an earlier day.
    static func storeBrokerSplit(
        _ currency: String, _ session: BackendSession
    ) throws {
        let summary = try PortfolioSummaryResponse.build(session, target: currency, figuresOnly: true)
        // Both sides unrounded: rounded holdings and rounded accounts can differ by some cents.
        guard summary.exactAccountValue.minus(summary.exactValue).toDecimalPlaces(6).isZero else {
            throw SnapshotError(
                "Broker snapshot parity failed: partitions=\(summary.exactAccountValue.toFixed)"
                    + " total=\(summary.exactValue.toFixed)")
        }

        struct Part {
            let account: Int64?
            var value = PrecisionDecimal.zero
            var invested = PrecisionDecimal.zero
            var gainLoss = PrecisionDecimal.zero
        }
        // One row per account: a summary row is one (account, contribution kind) pair.
        var order: [String] = []
        var parts: [String: Part] = [:]
        for row in summary.byAccount {
            func money(_ field: String) -> PrecisionDecimal {
                decimal(row[field].flatMap(PortfolioSummaryResponse.numberOf) ?? 0)
            }
            let account = row["account_id"].flatMap(PortfolioSummaryResponse.numberOf).map { Int64($0) }
            let key = account.map { "account:\($0)" } ?? "unassigned"
            if parts[key] == nil { order.append(key) }
            var part = parts[key] ?? Part(account: account)
            part.value = part.value.plus(money("currentValue"))
            part.invested = part.invested.plus(money("totalInvested"))
            part.gainLoss = part.gainLoss.plus(money("gainLoss"))
            parts[key] = part
        }
        var names: [Int64: String] = [:]
        for row in try session.rows("SELECT id, COALESCE(NULLIF(display_name, ''), name) AS name FROM accounts") {
            names[try row.int64("id")] = try row.text("name")
        }

        let today = session.today()
        try session.transaction {
            _ = try session.write(
                "DELETE FROM portfolio_broker_snapshots WHERE snapshot_date = ? AND currency = ?",
                [.text(today), .text(currency)])
            for key in order {
                guard let part = parts[key] else { continue }
                let name = part.account.map { names[$0] ?? "Account \($0)" } ?? "Unassigned"
                _ = try session.write(
                    """
                    INSERT INTO portfolio_broker_snapshots \
                    (snapshot_date, currency, account_key, account_id, account_name, value, invested, \
                    gain_loss, computed_at) \
                    VALUES (?, ?, ?, ?, ?, vision_numeric(?, 18, 2), vision_numeric(?, 18, 2), \
                    vision_numeric(?, 18, 2), NOW())
                    """,
                    [
                        .text(today), .text(currency), .text(key), part.account.map(SQLValue.integer) ?? .null,
                        .text(name), .text(part.value.toFixed), .text(part.invested.toFixed),
                        .text(part.gainLoss.toFixed),
                    ])
            }
        }
    }
}

/// The recompute of the stored history after a portfolio write or import: one run once a burst of
/// writes settles. A failure leaves it to the next run.
final class SnapshotRefresher: Sendable {
    private let database: BackendDatabase
    private let debounce: TrailingDebounce

    init(database: BackendDatabase, quiet: Duration = .seconds(5), maxWait: Duration = .seconds(10)) {
        self.database = database
        self.debounce = TrailingDebounce(quiet: quiet, maxWait: maxWait)
    }

    func schedule() {
        debounce.schedule { [database] in
            // The charts on the screen were read before this.
            await DataChanges.$behindTheScreen.withValue(true) {
                await DiagnosticLog.shared.attempt("snapshot refresh") {
                    try await SnapshotBuilder.refreshHistory(database: database)
                }
            }
        }
    }
}
