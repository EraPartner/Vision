import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Reviewed portfolio imports with asset withdrawals and yield corrections (bug sweep, area A07):
/// account 1 is Kinesis, account 2 the wallet its metal is withdrawn to, holding 1 is worth 10 a unit.
@Suite struct BugSweepPortfolioImportTests {
    typealias Seed = BugSweepSnapshotsTests

    /// A 64-digit source identity.
    static func identity(_ number: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: 64 - digits.count) + digits
    }

    /// A Kinesis export waiting for review.
    static func batch(_ id: Int) -> String {
        "INSERT INTO portfolio_import_batches (id, adapter_name, status, account_id, is_brokerage, custom_config) VALUES"
            + " (\(id), 'kinesis_transaction_history', 'awaiting_review', 1, 1, vision_jsonb('{\"format\":"
            + "\"kinesis_transaction_history\",\"transfer_destination_account_id\":2,\"yield_basis_policy\":\"zero\"}'))"
    }

    /// One matched row of an export: a trade, a withdrawal to the wallet or a yield correction.
    /// `source` is the line of the file, so the same line in a later file has the same number.
    static func row(
        _ id: Int, batch: Int, source: Int, _ type: String?, _ date: String, units: String, price: String? = nil,
        amount: String = "0", route: String = "portfolio", transfer: String? = nil, adjustment: String? = nil
    ) -> String {
        func text(_ value: String?) -> String { value.map { "'\($0)'" } ?? "NULL" }
        return "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type, type_raw,"
            + " symbol_raw, units, price_per_unit, amount, fees, taxes, currency, resolved_investment_id, route,"
            + " source_transaction_id, source_record_hash, dedup_fingerprint, dedup_fingerprint_version,"
            + " dedup_occurrence, asset_transfer_details, asset_adjustment_details) VALUES (\(id), \(batch), \(id),"
            + " 'matched', '\(date)', \(text(type)), 'raw', 'KAU', vision_numeric('\(units)', 18, 8),"
            + " \(price.map { "vision_numeric('\($0)', 18, 6)" } ?? "NULL"),"
            + " vision_numeric('\(amount)', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 1,"
            + " '\(route)', 'KINESIS-\(source)', '\(identity(source))', '\(identity(source))', 1, 1,"
            + " \(text(transfer)), \(text(adjustment)))"
    }

    static func buy(_ id: Int, batch: Int, source: Int, _ date: String, units: String, amount: String) -> String {
        row(id, batch: batch, source: source, "buy", date, units: units, price: "9", amount: amount)
    }

    static func withdrawal(_ id: Int, batch: Int, source: Int, _ date: String, units: String) -> String {
        row(
            id, batch: batch, source: source, nil, date, units: units, route: "asset_transfer",
            transfer: #"{"direction":"out","basisStatus":"carried","feeUnits":0}"#)
    }

    static func database(_ rows: [String]) throws -> BackendDatabase {
        try Seed.database([
            Seed.account(1, "Kinesis"), Seed.account(2, "Vault"), Seed.investment(1, "metals", price: "10"),
        ] + rows)
    }

    static func scope(_ batches: Int...) -> PortfolioImportReconciliationArea.Scope {
        (batchIds: batches, adoptPolicy: nil, batchPolicies: [], rowChoices: [])
    }

    static func isReady(_ session: BackendSession, _ batch: Int) throws -> Bool {
        try PortfolioImportReconciliationArea.preview(session, scope(batch)).data.objectValue?["ready"] == .bool(true)
    }

    /// What the holding is worth at 10 a unit.
    static func value(_ session: BackendSession) throws -> Double {
        try #require(try PortfolioSummaryResponse.build(session).summaries.first).currentValue
    }

    static func count(_ session: BackendSession, _ table: String) throws -> Int64? {
        try session.row("SELECT count(*) AS n FROM \(table)")?.int64("n")
    }

    // MARK: - Importing after a withdrawal (A07-1)

    /// The export of the next month holds a new purchase and, as Kinesis exports the whole period,
    /// also the withdrawal and the purchase of the month before.
    @Test func aLaterExportImportsAfterAWithdrawal() async throws {
        let database = try Self.database([
            Self.batch(1), Self.buy(1, batch: 1, source: 1, "2025-10-02", units: "10", amount: "90"),
            Self.withdrawal(2, batch: 1, source: 2, "2025-10-20", units: "4"),
            Self.batch(2), Self.buy(3, batch: 2, source: 3, "2025-11-05", units: "1", amount: "9"),
            Self.batch(3), Self.buy(4, batch: 3, source: 1, "2025-10-02", units: "10", amount: "90"),
            Self.withdrawal(5, batch: 3, source: 2, "2025-10-20", units: "4"),
            Self.buy(6, batch: 3, source: 4, "2025-12-05", units: "2", amount: "18"),
        ])
        try await database.run { session throws in
            #expect(try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(1)).imported == 2)
            #expect(try Self.value(session) == 100)
            #expect(try Self.isReady(session, 2))
            #expect(try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(2)).imported == 1)
            #expect(try Self.value(session) == 110)
            #expect(try Self.isReady(session, 3))
            let overlap = try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(3))
            #expect(overlap.imported == 1 && overlap.duplicates == 2)
            #expect(try Self.value(session) == 130)
        }
    }

    // MARK: - A yield correction (A07-2)

    /// A distribution adjustment takes back part of a yield that was received for nothing, in the
    /// same file or in a later one, and the holding can be imported again afterwards.
    @Test func aYieldCorrectionIsImported() async throws {
        let yield = #"{"kind":"yield_acquisition","basisPolicy":"zero"}"#
        let reversal = #"{"kind":"yield_reversal","basisPolicy":"zero_yield_only"}"#
        let database = try Self.database([
            Self.batch(1), Self.buy(1, batch: 1, source: 1, "2025-10-02", units: "10", amount: "90"),
            Self.row(2, batch: 1, source: 2, "gift", "2025-10-05", units: "0.5", price: "0", adjustment: yield),
            Self.row(3, batch: 1, source: 3, nil, "2025-10-20", units: "0.1", route: "asset_adjustment", adjustment: reversal),
            Self.batch(2),
            Self.row(4, batch: 2, source: 4, nil, "2025-11-20", units: "0.2", route: "asset_adjustment", adjustment: reversal),
            Self.batch(3),
            Self.row(5, batch: 3, source: 5, nil, "2025-12-20", units: "0.3", route: "asset_adjustment", adjustment: reversal),
        ])
        try await database.run { session throws in
            #expect(try Self.isReady(session, 1))
            #expect(try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(1)).imported == 3)
            #expect(try Self.count(session, "portfolio_asset_adjustments") == 1)
            #expect(abs(try Self.value(session) - 104) < 0.001)
            #expect(try Self.isReady(session, 2))
            #expect(try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(2)).imported == 1)
            #expect(abs(try Self.value(session) - 102) < 0.001)
            // Only 0.2 of the yield is left: a purchase is never taken back.
            #expect(try !Self.isReady(session, 3))
        }
    }

    // MARK: - Undoing an import with a withdrawal (A07-3)

    /// A sale at the wallet needs the withdrawal: neither the import that brought it nor the one
    /// that bought the units can be undone, and nothing changes. Without the sale both can.
    @Test func undoingAWithdrawalKeepsALaterSaleCovered() async throws {
        let sale = "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, currency, account_id)"
            + " VALUES (900, 1, 'sell', '2025-12-01', vision_numeric('40', 18, 4), vision_numeric('4', 18, 8), 'EUR', 2)"
        for together in [true, false] {
            let database = try Self.database([
                Self.batch(1), Self.buy(1, batch: 1, source: 1, "2025-10-02", units: "10", amount: "90"),
                Self.batch(2), Self.withdrawal(2, batch: together ? 1 : 2, source: 2, "2025-10-20", units: "10"),
            ])
            try await database.run { session throws in
                _ = try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(1))
                if !together {
                    _ = try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(2))
                }
                let withdrawal = together ? 1 : 2
                _ = try session.rows(sale)
                #expect(AstraReportBackendTests.status {
                    _ = try PortfolioImportBatchesArea.rollback(session, withdrawal)
                } == 409)
                #expect(try Self.value(session) == 60)
                #expect(try Self.count(session, "portfolio_asset_transfers") == 1)
                _ = try session.rows("DELETE FROM portfolio_transactions WHERE id = 900")
                #expect(try PortfolioImportBatchesArea.rollback(session, withdrawal) == (together ? 2 : 1))
                #expect(try Self.count(session, "portfolio_asset_transfers") == 0)
                #expect(try Self.count(session, "portfolio_transactions") == (together ? 0 : 1))
            }
        }
    }
}
