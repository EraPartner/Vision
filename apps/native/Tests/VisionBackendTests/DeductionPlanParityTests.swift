import Foundation
import Testing

@testable import VisionBackend

/// Replays `parity/plans/deductions.jsonl`: the name-token deduction classifier
/// (`services/tax/deductionClassifier.ts`) with what the TypeScript answered
/// (the retired TypeScript plan recorder (frozen, ADR-280)).
@Suite struct DeductionPlanParityTests {
    static let plans = PortfolioImportPlanParityTests.corpus.deletingLastPathComponent()

    private struct UnknownOperation: Error { let name: String }

    static func evaluate(_ op: [WireValue]) throws -> WireValue {
        let name = op.first?.stringValue ?? ""
        switch name {
        case "classify":
            let type = DeductionClassifier.classify(
                general: op[safe: 1]?.stringValue ?? "",
                detail: op[safe: 2]?.stringValue ?? "")
            return type.map(WireValue.string) ?? .null
        default:
            throw UnknownOperation(name: name)
        }
    }

    /// Each recorded answer must be reproduced, with the corpus holding the lines it must.
    @Test func everyRecordedAnswerIsReproduced() throws {
        let lines = try String(
            contentsOf: Self.plans.appendingPathComponent("deductions.jsonl"), encoding: .utf8
        ).split(separator: "\n")
        var failures: [String] = []
        var mismatches = 0
        for (index, line) in lines.enumerated() {
            let recorded = try PlanFixture.object(String(line))
            guard case .array(let op)? = recorded["op"] else { continue }
            let got = PlanFixture.canonical(try Self.evaluate(op))
            let want = PlanFixture.canonical(recorded["r"] ?? .null)
            if !got.utf8.elementsEqual(want.utf8) {
                mismatches += 1
                if failures.count < 12 {
                    failures.append(
                        "line \(index + 1) \(String(line.prefix(160)))\n  want \(want.prefix(700))\n  got  \(got.prefix(700))"
                    )
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(lines.count)\n\(failures.joined(separator: "\n"))")
        #expect(lines.count > 60)
    }
}
