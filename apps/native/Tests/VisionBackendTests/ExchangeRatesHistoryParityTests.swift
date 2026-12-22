import Foundation
import Testing

@testable import VisionBackend
import VisionNativeCore

/// Replays `parity/plans/exchange-rates-history.jsonl`: the rate fetcher's historical half
/// (`services/currency/rateFetcher.ts`) — the ECB history-document splitter, the date-input
/// normalisation, the on-or-before map walk with its lookback, the stored-row index
/// builder and its binary-search lookup — with what the TypeScript answered
/// (the retired TypeScript plan recorder (frozen, ADR-280)). Maps travel as `[key, value]` arrays; the malformed-date
/// walk's and the unparseable rate's thrown messages are recorded answers.
@Suite struct ExchangeRatesHistoryParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("exchange-rates-history.jsonl")

    private struct UnknownOperation: Error { let name: String }

    private static func object(_ entries: [(String, WireValue)]) -> WireValue {
        .object(WireObject(entries))
    }

    /// One recorded day entry of a by-date map.
    private static func days(_ value: WireValue?) -> WireObject {
        guard let value, case .array(let items) = value else { return WireObject() }
        var byDate = WireObject()
        for item in items {
            guard case .array(let cells) = item, let date = cells.first?.stringValue,
                let rates = cells.count > 1 ? cells[1].objectValue : nil
            else { continue }
            byDate[date] = .object(rates)
        }
        return byDate
    }

    /// One recorded operation, answered by the Swift counterpart of the TypeScript rule.
    static func evaluate(_ op: [WireValue]) throws -> WireValue {
        let name = op.first?.stringValue ?? ""
        func at(_ index: Int) -> WireValue? { op.count > index && op[index] != .null ? op[index] : nil }
        func input(_ index: Int) -> WireValue { at(index) ?? .null }
        do {
            switch name {
            case "parseHistorical":
                let byDate = ExchangeRatesArea.parseEcbHistoricalXml(input(1).stringValue ?? "")
                return .array(byDate.entries.map { (date, rates) -> WireValue in
                    .array([.string(date), .array((rates.objectValue ?? WireObject()).entries.map { .array([.string($0.0), $0.1]) })])
                })
            case "normalizeDate":
                return ExchangeRatesArea.normalizeDateInput(input(1)).map(WireValue.string) ?? .null
            case "onOrBefore":
                let lookback = at(4).map { Int($0.wireNumber) } ?? 7
                return try ExchangeRatesArea.rateOnOrBefore(
                    days(at(1)), currency: input(2).stringValue ?? "", date: input(3).stringValue ?? "",
                    maxLookbackDays: lookback
                ).map { .number($0) } ?? .null
            case "buildIndex":
                let rows = (at(1)?.arrayValue ?? []).compactMap(\.objectValue)
                return .array(try ExchangeRatesArea.buildHistoricalRateIndex(rows).map { (currency, entries) in
                    .array([
                        .string(currency),
                        .array(entries.map { .array([.string($0.date), .number($0.rate)]) }),
                    ])
                })
            case "findOnOrBefore":
                var index: ExchangeRatesArea.HistoricalRateIndex = []
                for item in at(1)?.arrayValue ?? [] {
                    guard case .array(let cells) = item, let currency = cells.first?.stringValue,
                        let points = cells.count > 1 ? cells[1].arrayValue : nil
                    else { continue }
                    index.append((currency, points.compactMap { point in
                        guard case .array(let pair) = point, let date = pair.first?.stringValue,
                            let rate = pair.count > 1 ? pair[1].wireNumber : nil
                        else { return nil }
                        return ExchangeRatesArea.HistoricalRatePoint(date: date, rate: rate)
                    }))
                }
                return ExchangeRatesArea.findRateOnOrBefore(
                    index, currency: input(2).stringValue ?? "", date: input(3).stringValue ?? ""
                ).map { .number($0) } ?? .null
            default:
                throw UnknownOperation(name: name)
            }
        } catch let error as RateHistoryError {
            return object([("error", .string(error.message))])
        } catch let error as PrecisionDecimalError {
            return object([("error", .string("[DecimalError] Invalid argument: \(error.input)"))])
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
                        "line \(index + 1) \(String(line.prefix(300)))\n  want \(want.prefix(400))\n  got  \(gotText.prefix(400))"
                    )
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(lines.count)\n\(failures.joined(separator: "\n"))")
        #expect(lines.count > 150)
    }
}
