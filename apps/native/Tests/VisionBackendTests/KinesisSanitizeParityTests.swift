import Foundation
import Testing

@testable import VisionBackend

/// Replays `parity/plans/kinesis-sanitize.jsonl`: the startup Kinesis history sanitize sweep
/// (`sanitizePersistedKinesisHistory` of `services/prices/priceProviderRegistry.ts`), over a
/// scratch database the migrations built and the seed statements filled. The answer is the
/// sweep's counts and the persisted series after it — the points the detector moved, written
/// back through the change-only upsert with their source (the retired TypeScript plan recorder (frozen, ADR-280)
/// recorded what the TypeScript left).
@Suite struct KinesisSanitizeParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("kinesis-sanitize.jsonl")

    /// One recorded sweep, answered by the Swift counterpart of the sanitize sweep.
    static func evaluate(_ op: [WireValue]) async throws -> WireValue {
        let seed = (op[1].arrayValue ?? []).map { $0.stringValue ?? "" }
        let file = try ParityTests.migratedDatabase(seed: seed, foreignKeysWhileSeeding: false)
        defer { try? FileManager.default.removeItem(at: file) }
        let database = BackendDatabase(
            path: file.path, time: ParityTests.recorderTime,
            wall: { SQLTimestamps.Instant(ms: 1_780_000_000_000) })
        return try await database.run { session -> WireValue in
            let counts = try PriceProviders.sanitizePersistedKinesisHistory(session)
            let rows = try session.rows(
                """
                SELECT investment_id, price_date, close_price, source FROM asset_price_history \
                ORDER BY investment_id, price_date, id
                """
            )
            let stored = try rows.map { row -> WireValue in
                .array([
                    .int(Int(try row.optionalInt64("investment_id") ?? 0)),
                    .string(try row.text("price_date")),
                    .string(try row.text("close_price")),
                    .string(try row.text("source")),
                ])
            }
            return .object(WireObject([
                ("counts", .object(WireObject([
                    ("processed", .number(Double(counts.processed))),
                    ("updated", .number(Double(counts.updated))),
                    ("correctedPoints", .number(Double(counts.correctedPoints))),
                    ("failed", .number(Double(counts.failed))),
                ]))),
                ("rows", .array(stored)),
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
        #expect(lines.count > 10)
    }
}
