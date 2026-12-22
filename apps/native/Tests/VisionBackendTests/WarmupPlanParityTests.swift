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
    static func evaluate(_ op: [WireValue]) throws -> WireValue {
        let name = op.first?.stringValue ?? ""
        func at(_ index: Int) -> WireValue? { op.count > index && op[index] != .null ? op[index] : nil }
        func input(_ index: Int) -> WireValue { at(index) ?? .null }
        let online = at(1) == .bool(true)
        let policy = at(2)?.objectValue ?? WireObject()
        switch name {
        case "liveConfig":
            return .bool(Warmup.hasLivePriceRefreshConfig(input(1).objectValue ?? WireObject()))
        case "storedPrice":
            return .bool(Warmup.isValidStoredPrice(at(1)))
        case "split":
            let rows = at(1)?.arrayValue ?? []
            let split = Warmup.splitStartupPriceRefresh(rows)
            func ids(_ rows: [WireValue?]) -> WireValue {
                .array(rows.map { row in
                    guard case .number(let id)? = row?.objectValue?["id"] else { return .null }
                    return .number(id)
                })
            }
            return object([("immediate", ids(split.immediate)), ("deferredKinesis", ids(split.deferredKinesis))])
        case "persist":
            var prices = WireObject()
            for entry in at(1)?.arrayValue ?? [] {
                guard case .array(let cells) = entry, let id = cells.first else { continue }
                prices[SQLArguments.wireText(id.wireNumber)] = cells.count > 1 ? cells[1] : .null
            }
            return .array(Warmup.selectPersistedPrices(prices).map { update in
                object([("investmentId", .number(Double(update.investmentId))), ("price", update.price)])
            })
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
