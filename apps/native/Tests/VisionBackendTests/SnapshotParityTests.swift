import Foundation
import Testing

@testable import VisionBackend

/// Replays `parity/plans/snapshots.jsonl`: the portfolio performance snapshots of
/// `services/portfolio/snapshotBuilder.ts` (`computeDailySnapshots` +
/// `computeAndStoreSnapshots`, `SnapshotBuilder` here) over a scratch database the
/// migrations built and the seed statements filled, with the wall clock each recorded
/// scenario fixes (the day walk starts from `firstDataDate` relative to the app-zone
/// today). The answer is the computed rows and the persisted
/// `portfolio_performance_snapshots` table — what the retired TypeScript plan recorder (frozen, ADR-280) recorded
/// from the TypeScript.
@Suite struct SnapshotParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("snapshots.jsonl")

    /// One recorded scenario, answered by the Swift counterpart of the snapshot builder.
    static func evaluate(_ op: [WireValue]) async throws -> WireValue {
        let baseMs = op[1].wireNumber
        let seed = (op[2].arrayValue ?? []).map { $0.stringValue ?? "" }
        let targetCurrency = op[3].stringValue ?? "EUR"
        let file = try ParityTests.migratedDatabase(seed: seed, foreignKeysWhileSeeding: false)
        defer { try? FileManager.default.removeItem(at: file) }
        let database = BackendDatabase(
            path: file.path, time: ParityTests.recorderTime,
            wall: { SQLTimestamps.Instant(ms: Int64(baseMs)) })
        do {
            let stored = try await SnapshotBuilder.computeAndStoreSnapshots(
                targetCurrency, database: database)
            return .object(
                WireObject([
                    ("stored", .array(stored.map { row in .object(rowObject(row)) })),
                    ("table", try await tableRows(database)),
                ]))
        } catch let error as SnapshotBuilder.SnapshotError {
            return .object(WireObject([("error", .string(error.message))]))
        } catch let error as PortfolioCore.Failure {
            // A custody rule the replay enforces (a transfer past the source holdings), the
            // error message the recorder answers.
            return .object(WireObject([("error", .string(error.message))]))
        }
    }

    /// One computed row, in the recorder's `SnapshotRow` wire shape.
    static func rowObject(_ row: SnapshotBuilder.Row) -> WireObject {
        WireObject([
            ("snapshot_date", .string(row.snapshotDate)),
            ("invested", .number(row.invested)),
            ("value", .number(row.value)),
            ("value_fx_neutral", .number(row.valueFxNeutral)),
            ("stocks_etfs_value", .number(row.stocksEtfsValue)),
            ("crypto_value", .number(row.cryptoValue)),
            ("metals_value", .number(row.metalsValue)),
            ("cash_value", .number(row.cashValue)),
            ("stocks_etfs_invested", .number(row.stocksEtfsInvested)),
            ("crypto_invested", .number(row.cryptoInvested)),
            ("metals_invested", .number(row.metalsInvested)),
            ("cumulative_inflation", .number(row.cumulativeInflation)),
            ("inflation_adjusted_value", .number(row.inflationAdjustedValue)),
            ("gain_loss", .number(row.gainLoss)),
            ("return_pct", .number(row.returnPct)),
        ])
    }

    /// One persisted cell as the recorder's driver hands it back: text, or null.
    static func cell(_ row: SQLRow, _ column: String) throws -> WireValue {
        guard let text = try row.optionalText(column) else { return .null }
        return .string(text)
    }

    /// The persisted `portfolio_performance_snapshots` rows, as the recorder reads them
    /// back: the DECIMAL_TEXT cells as their stored text, a missing one as null.
    static func tableRows(_ database: BackendDatabase) async throws -> WireValue {
        try await database.run { session in
            .array(
                try session
                    .rows(
                        "SELECT snapshot_date, invested, value, value_fx_neutral, stocks_etfs_value, crypto_value, metals_value, cash_value, gain_loss, return_pct, inflation_adjusted_value, stocks_etfs_invested, crypto_invested, metals_invested, currency FROM portfolio_performance_snapshots ORDER BY snapshot_date, currency"
                    )
                    .map { row in
                        .array([
                            .string(try row.text("snapshot_date")),
                            try Self.cell(row, "invested"),
                            try Self.cell(row, "value"),
                            try Self.cell(row, "value_fx_neutral"),
                            try Self.cell(row, "stocks_etfs_value"),
                            try Self.cell(row, "crypto_value"),
                            try Self.cell(row, "metals_value"),
                            try Self.cell(row, "cash_value"),
                            try Self.cell(row, "gain_loss"),
                            try Self.cell(row, "return_pct"),
                            try Self.cell(row, "inflation_adjusted_value"),
                            try Self.cell(row, "stocks_etfs_invested"),
                            try Self.cell(row, "crypto_invested"),
                            try Self.cell(row, "metals_invested"),
                            .string(try row.text("currency")),
                        ])
                    })
        }
    }

    @Test func everyRecordedScenarioIsReproduced() async throws {
        let lines = try String(contentsOf: Self.corpus, encoding: .utf8).split(separator: "\n")
        var failures: [String] = []
        var mismatches = 0
        for (index, line) in lines.enumerated() {
            let recorded = try PlanFixture.object(String(line))
            guard case .array(let op)? = recorded["op"] else { continue }
            let gotText = PlanFixture.canonical(try await Self.evaluate(op))
            let want = PlanFixture.canonical(recorded["r"] ?? .null)
            if !gotText.utf8.elementsEqual(want.utf8) {
                mismatches += 1
                if failures.count < 8 {
                    failures.append(
                        "line \(index + 1) \(String(line.prefix(200)))\n  want \(want.prefix(500))\n  got  \(gotText.prefix(500))"
                    )
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(lines.count)\n\(failures.joined(separator: "\n"))")
        #expect(lines.count > 14)
    }
}
