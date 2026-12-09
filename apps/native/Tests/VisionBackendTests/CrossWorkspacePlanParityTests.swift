import Foundation
import Testing

@testable import VisionBackend

/// Replays `parity/plans/cross-workspace.jsonl`: the pure cross-workspace helpers
/// (`services/crossWorkspaceAnalytics.ts`, `services/commitmentAwareCash.ts` and the
/// rebalance half of `services/portfolio/allocationAnalytics.ts`) with what the
/// TypeScript answered (the retired TypeScript plan recorder (frozen, ADR-280)). A `RangeError` the projection
/// throws is recorded as its message.
@Suite struct CrossWorkspacePlanParityTests {
    static let plans = PortfolioImportPlanParityTests.corpus.deletingLastPathComponent()

    private struct UnknownOperation: Error { let name: String }

    private static func failure(_ error: any Error) -> WireValue {
        if let thrown = error as? CashEstimateUnavailable { return .string(thrown.message) }
        return .string("\(error)")
    }

    private static func weights(_ value: WireValue?) -> [(String, Double)] {
        (value?.objectValue ?? WireObject()).entries.map { ($0.0, $0.1.wireNumber) }
    }

    private static func weightsObject(_ entries: [(String, Double)]) -> WireValue {
        .object(WireObject(entries.map { ($0.0, .number($0.1)) }))
    }

    static func evaluate(_ op: [WireValue]) throws -> WireValue {
        let name = op.first?.stringValue ?? ""
        func text(_ index: Int) -> String { op[safe: index]?.wireString ?? "" }
        func number(_ index: Int) -> Double { op[safe: index]?.wireNumber ?? 0 }
        func optionalNumber(_ index: Int) -> Double? {
            guard let value = op[safe: index], value != .null else { return nil }
            return value.wireNumber
        }
        do {
            switch name {
            case "deployableCash":
                return .number(
                    try CrossWorkspaceAnalytics.resolveDeployableCash(
                        availableCash: number(1), cap: optionalNumber(2)))
            case "deployment":
                return weightsObject(
                    try CrossWorkspaceAnalytics.rebalanceDeployment(
                        actualValues: weights(op[safe: 1]), targetWeights: weights(op[safe: 2]),
                        availableCash: number(3)))
            case "project":
                let occurrences = (op[safe: 5]?.arrayValue ?? []).map { occurrence -> (date: String, amount: Double) in
                    (
                        occurrence.objectValue?["date"]?.wireString ?? "",
                        occurrence.objectValue?["amount"]?.wireNumber ?? 0
                    )
                }
                let projection = try CommitmentAwareCashCore.project(
                    currentCash: number(1), reserveFloor: number(2),
                    today: text(3), horizonEnd: text(4), occurrences: occurrences)
                return .object(WireObject([
                    ("currentCash", .number(projection.currentCash)),
                    ("reserveFloor", .number(projection.reserveFloor)),
                    ("minimumProjectedBalance", .number(projection.minimumProjectedBalance)),
                    ("minimumDate", .string(projection.minimumDate)),
                    ("candidateCashCap", .number(projection.candidateCashCap)),
                    ("occurrenceCount", .number(Double(projection.occurrenceCount))),
                ]))
            case "fold":
                return weightsObject(AllocationAnalytics.foldTargetSleeves(weights(op[safe: 1])))
            case "normalize":
                return weightsObject(AllocationAnalytics.normalizeWeights(weights(op[safe: 1])))
            case "model":
                return AllocationAnalytics.modelWeights(text(1)).map(weightsObject) ?? .null
            case "precedes":
                return .bool(CommitmentAwareCashCore.precedes(text(1), text(2)))
            default:
                throw UnknownOperation(name: name)
            }
        } catch {
            return failure(error)
        }
    }

    /// Each recorded answer must be reproduced, with the corpus holding the lines it must.
    @Test func everyRecordedAnswerIsReproduced() throws {
        let lines = try String(
            contentsOf: Self.plans.appendingPathComponent("cross-workspace.jsonl"), encoding: .utf8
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
        #expect(lines.count > 200)
    }
}
