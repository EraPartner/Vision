import Foundation
import Testing

@testable import VisionBackend
import VisionNativeCore

/// Replays `parity/plans/warmup.jsonl`: the warmup scheduler's decision core
/// (`startup/warmupGates.ts`, extracted from `startup/warmup.ts`) — the per-investment
/// live-config rule, the stored-price gate, the launch split and the persist filter, and
/// every scheduled tick's policy gate — with what the TypeScript answered
/// (the retired TypeScript plan recorder (frozen, ADR-280)). Investment rows travel as the JSON the recorder saw;
/// policy sources decide through JavaScript truthiness, as `Boolean()` reads them.
@Suite struct WarmupPlanParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("warmup.jsonl")

    private struct UnknownOperation: Error { let name: String }

    private static func object(_ entries: [(String, WireValue)]) -> WireValue {
        .object(WireObject(entries))
    }

    /// One recorded operation, answered by the Swift counterpart of the TypeScript rule.
    /// A recorded holding as the row the app reads it from.
    private static func investment(_ recorded: WireValue) throws -> PricesArea.Investment {
        var row = recorded.objectValue ?? WireObject()
        for column in [
            "currency", "price_provider_latest_path", "price_provider_history_path", "price_provider_history_ts_path",
            "price_provider_history_price_path",
        ] { row[column] = .null }
        return try PricesArea.Investment(
            SQLRow(
                columns: SQLColumns(row.entries.map(\.0)),
                values: row.entries.map { column, value in
                    switch value {
                    case .string(let text): .text(text)
                    case .number(let number) where column == "id": .integer(Int64(number))
                    case .number(let number): .text(SQLArguments.wireText(number))
                    default: .null
                    }
                }))
    }

    static func evaluate(_ op: [WireValue]) throws -> WireValue {
        let name = op.first?.stringValue ?? ""
        func at(_ index: Int) -> WireValue? { op.count > index && op[index] != .null ? op[index] : nil }
        func input(_ index: Int) -> WireValue { at(index) ?? .null }
        let online = at(1) == .bool(true)
        let policy = at(2)?.objectValue ?? WireObject()
        switch name {
        case "liveConfig":
            return .bool(PricesArea.hasLivePriceRefreshConfig(try investment(input(1))))
        case "storedPrice":
            return .bool(Warmup.isValidStoredPrice(at(1)))
        case "split":
            let split = Warmup.splitStartupPriceRefresh(try (at(1)?.arrayValue ?? []).map(investment))
            func ids(_ investments: [PricesArea.Investment]) -> WireValue { .array(investments.map { .int($0.id) }) }
            return object([("immediate", ids(split.immediate)), ("deferredKinesis", ids(split.deferredKinesis))])
        case "gates":
            let gates = Warmup.startupDataGates(online, policy)
            let sources = policy["sources"]?.objectValue ?? WireObject()
            func jsAnd(_ left: WireValue, _ right: WireValue) -> WireValue {
                BelgianInflation.isTruthy(left) ? right : left
            }
            let rawFx = sources["exchangeRates"] ?? .null
            let rawMarket = sources["marketData"] ?? .null
            let notManual = WireValue.bool(policy["priceRefresh"]?.stringValue != "manual")
            return object([
                ("fxOnline", jsAnd(.bool(online), rawFx)),
                ("pricesOnline", jsAnd(jsAnd(.bool(online), rawMarket), notManual)),
                ("skipReason", gates.skipReason.map(WireValue.string) ?? .null),
            ])
        case "fxTick":
            return .array(Warmup.exchangeRateTickActions(online, policy).map(WireValue.string))
        case "quoteTick":
            return .string(Warmup.quotesTickAction(online, policy))
        case "dispatch":
            return Warmup.startupPriceDispatch(online, policy).map(WireValue.string) ?? .null
        case "dailyDue":
            let dailyPolicy = at(1)?.objectValue ?? WireObject()
            let dailySources = dailyPolicy["sources"]?.objectValue ?? WireObject()
            let isDaily = WireValue.bool(dailyPolicy["priceRefresh"]?.stringValue == "daily")
            return BelgianInflation.isTruthy(isDaily) ? (dailySources["marketData"] ?? .null) : isDaily
        case "gapsDue":
            let gapsPolicy = at(1)?.objectValue ?? WireObject()
            let gapsSources = gapsPolicy["sources"]?.objectValue ?? WireObject()
            let rawMarket = gapsSources["marketData"] ?? .null
            let notManual = WireValue.bool(gapsPolicy["priceRefresh"]?.stringValue != "manual")
            return BelgianInflation.isTruthy(rawMarket) ? notManual : rawMarket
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
                        "line \(index + 1) \(String(line.prefix(300)))\n  want \(want.prefix(400))\n  got  \(gotText.prefix(400))"
                    )
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(lines.count)\n\(failures.joined(separator: "\n"))")
        #expect(lines.count > 300)
    }
}
