import Foundation
import Testing

@testable import VisionBackend

/// Replays `parity/plans/inflation.jsonl`: the parsing rules of
/// `services/belgianInflationService.ts` (month inputs, the month-name table, the Statbel
/// and Eurostat index payloads, the generic provider-row flattening, the database month key,
/// the truthiness rule and the range filter), with what the TypeScript answered
/// (the retired TypeScript plan recorder (frozen, ADR-280)).
@Suite struct InflationPlanParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("inflation.jsonl")

    private struct UnknownOperation: Error { let name: String }

    private static func object(_ entries: [(String, WireValue)]) -> WireValue {
        .object(WireObject(entries))
    }

    /// The wire shape of a rate, `BelgianInflationRate`.
    private static func rates(_ list: [BelgianInflation.Rate]) -> WireValue {
        .array(list.map { object([("month", .string($0.month)), ("monthly_rate", .number($0.monthlyRate))]) })
    }

    /// One recorded operation, answered by the Swift counterpart of the TypeScript rule.
    static func evaluate(_ op: [WireValue]) throws -> WireValue {
        let name = op.first?.stringValue ?? ""
        func at(_ index: Int) -> WireValue? { op.count > index && op[index] != .null ? op[index] : nil }
        func input(_ index: Int) -> WireValue { at(index) ?? .null }
        switch name {
        case "month":
            return BelgianInflation.normalizeMonthInput(input(1)).map(WireValue.string) ?? .null
        case "dbMonth":
            return BelgianInflation.monthKeyFromDatabaseValue(input(1)).map(WireValue.string) ?? .null
        case "statbelMonth":
            return BelgianInflation.parseStatbelMonthString(input(1)).map(WireValue.string) ?? .null
        case "truthy":
            return .bool(BelgianInflation.isTruthy(input(1)))
        case "normalize":
            return rates(BelgianInflation.normalizeRatesFromPayload(input(1)))
        case "statbel":
            return rates(BelgianInflation.normalizeRatesFromStatbelPayload(input(1)))
        case "eurostat":
            return rates(BelgianInflation.normalizeRatesFromEurostatIndexPayload(input(1)))
        case "filter":
            let list = (at(1)?.arrayValue ?? []).map {
                BelgianInflation.Rate(
                    month: $0.objectValue?["month"]?.stringValue ?? "",
                    monthlyRate: $0.objectValue?["monthly_rate"]?.wireNumber ?? 0)
            }
            return rates(BelgianInflation.filterRates(list, startMonth: at(2)?.stringValue, endMonth: at(3)?.stringValue))
        default:
            throw UnknownOperation(name: name)
        }
    }

    @Test func everyRecordedAnswerIsReproduced() throws {
        let lines = try String(contentsOf: Self.corpus, encoding: .utf8).split(separator: "\n")
        var failures: [String] = []
        var mismatches = 0
        for (index, line) in lines.enumerated() {
            let recorded = try PlanFixture.object(String(line))
            guard case .array(let op)? = recorded["op"] else { continue }
            let got = try Self.evaluate(op)
            let want = PlanFixture.canonical(recorded["r"] ?? .null)
            let gotText = PlanFixture.canonical(got)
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
        #expect(lines.count > 200)
    }
}
