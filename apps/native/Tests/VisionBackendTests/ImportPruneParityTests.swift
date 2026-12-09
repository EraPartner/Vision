import Foundation
import Testing

@testable import VisionBackend

/// Replays `parity/plans/import-prune.jsonl`: the startup import-batch retention sweep of
/// `startup/warmup.ts` (`pruneOldImportBatches`), over a scratch database the migrations
/// built and the seed statements filled, at the instant each line recorded. The answer is
/// the surviving batch rows of both tables; the comparison runs after the Swift sweep of the
/// same database (the retired TypeScript plan recorder (frozen, ADR-280) recorded what the TypeScript left).
@Suite struct ImportPruneParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("import-prune.jsonl")

    /// One recorded sweep, answered by the Swift counterpart of `pruneOldImportBatches`.
    static func evaluate(_ op: [WireValue]) async throws -> WireValue {
        let baseMs = Int64(op[1].wireNumber)
        let seed = (op[2].arrayValue ?? []).map { $0.stringValue ?? "" }
        let file = try ParityTests.migratedDatabase(seed: seed, foreignKeysWhileSeeding: false)
        defer { try? FileManager.default.removeItem(at: file) }
        let database = BackendDatabase(
            path: file.path, time: ParityTests.recorderTime,
            wall: { SQLTimestamps.Instant(ms: baseMs) })
        return try await database.run { session -> WireValue in
            ImportBatchPruning.prune(session)
            func survivors(_ table: String) throws -> WireValue {
                .array(try session.rows("SELECT id, status FROM \(table) ORDER BY id").map {
                    .array([.int(Int(try $0.optionalInt64("id") ?? 0)), .string(try $0.text("status"))])
                })
            }
            return .object(WireObject([
                ("import_batches", try survivors("import_batches")),
                ("portfolio_import_batches", try survivors("portfolio_import_batches")),
            ]))
        }
    }

    @Test func everyRecordedSweepIsReproduced() async throws {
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
                if failures.count < 12 {
                    failures.append(
                        "line \(index + 1) \(String(line.prefix(400)))\n  want \(want.prefix(500))\n  got  \(gotText.prefix(500))"
                    )
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(lines.count)\n\(failures.joined(separator: "\n"))")
        #expect(lines.count > 40)
    }
}
