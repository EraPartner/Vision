import Foundation
import Synchronization
import Testing

@testable import VisionBackend
import VisionNativeCore

/// Replays `parity/plans/startup.jsonl`: the background-startup helpers of
/// `startup/dailyJobs.ts` and `startup/prepareViews.ts`, with the event trace the TypeScript
/// produced over its fake settings store and clock (the retired TypeScript plan recorder (frozen, ADR-280)). The Swift
/// side drives its own fixture store, clock and run closures the same scripted way.
@Suite struct StartupPlanParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("startup.jsonl")

    private struct UnknownOperation: Error { let name: String }
    private struct FixtureFailure: Error { let message: String }

    /// A one-shot gate between the test and a fixture closure, standing in for the promise
    /// the TypeScript tests hand to the gated run.
    private final actor Signal {
        private var opened = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func open() {
            opened = true
            waiting.forEach { $0.resume() }
            waiting = []
        }

        func wait() async {
            if opened { return }
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    /// `String(number)` of a checkpoint write, as the recorder prints it.
    private static func numberText(_ value: Double) -> String {
        value == value.rounded() && value.magnitude < 1e21
            ? String(Int64(value)) : SQLArguments.wireText(value)
    }

    private static func object(_ entries: [(String, WireValue)]) -> WireValue {
        .object(WireObject(entries))
    }

    /// One recorded scenario, answered by the Swift counterparts of the two helpers.
    private static func evaluate(_ op: [WireValue]) async throws -> WireValue {
        let name = op.first?.stringValue ?? ""
        if name == "daily" || name == "daily-overlap" {
            let overlap = name == "daily-overlap"
            let events = Mutex<[String]>([])
            let stored = Mutex<WireValue>(op.count > 1 ? op[1] : .null)
            let clock = Mutex<Double>(864_000_000)
            let runs = Mutex(0)
            let getFails = op.count > 3 && op[3] == .bool(true)
            let ticks = (op.count > 2 ? op[2].arrayValue : nil) ?? []
            let results = ticks.map { step -> String in
                let outcome = step.arrayValue?[1] ?? .bool(true)
                return outcome.stringValue ?? (outcome == .bool(false) ? "false" : "true")
            }
            let enteredGet = Signal()
            let finishRun = Signal()
            let store = DailyJobStore(
                get: { _ in
                    if getFails {
                        events.withLock { $0.append("get:reject") }
                        throw FixtureFailure(message: "database unavailable")
                    }
                    events.withLock { $0.append("get") }
                    if overlap { await enteredGet.open() }
                    return stored.withLock { $0 }
                },
                set: { _, value in
                    stored.withLock { $0 = .number(value) }
                    events.withLock { $0.append("set:\(numberText(value))") }
                }
            )
            let job = DailyJob(
                name: "example",
                run: {
                    events.withLock { $0.append("run") }
                    if overlap {
                        await finishRun.wait()
                        return true
                    }
                    let index = runs.withLock { (value: inout Int) in
                        defer { value += 1 }
                        return value
                    }
                    let result = index < results.count ? results[index] : "true"
                    if result == "error" { throw FixtureFailure(message: "failed") }
                    return result != "false"
                },
                store: store,
                now: { clock.withLock { $0 } }
            )
            if overlap {
                async let first: Void = job.tick()
                await enteredGet.wait()
                await job.tick()
                await finishRun.open()
                await first
            } else {
                for step in ticks {
                    clock.withLock { $0 += step.arrayValue?[0].wireNumber ?? 0 }
                    await job.tick()
                }
            }
            return object([("events", .array(events.withLock { $0 }.map(WireValue.string)))])
        }
        if name == "prepare" {
            let prepare = op.count > 1 ? op[1].stringValue ?? "" : ""
            let backfill = op.count > 2 ? op[2].stringValue ?? "" : ""
            let events = Mutex<[String]>([])
            do {
                try await prepareViewsAfterBackfill(
                    PrepareViewsEffects(
                        prepare: {
                            if prepare == "reject" { throw FixtureFailure(message: "prepare failed") }
                        },
                        backfill: {
                            if backfill == "reject" { throw FixtureFailure(message: "backfill failed") }
                            return backfill == "skipped"
                        },
                        refresh: { events.withLock { $0.append("refresh") } },
                        backfillFailed: { _ in events.withLock { $0.append("backfillFailed") } },
                        readable: { events.withLock { $0.append("readable") } }
                    ))
            } catch let failure as FixtureFailure {
                return object([
                    ("events", .array(events.withLock { $0 }.map(WireValue.string))),
                    ("error", .string(failure.message)),
                ])
            }
            return object([("events", .array(events.withLock { $0 }.map(WireValue.string)))])
        }
        throw UnknownOperation(name: name)
    }

    @Test func everyRecordedAnswerIsReproduced() async throws {
        let lines = try String(contentsOf: Self.corpus, encoding: .utf8).split(separator: "\n")
        var failures: [String] = []
        var mismatches = 0
        for (index, line) in lines.enumerated() {
            let recorded = try PlanFixture.object(String(line))
            guard case .array(let op)? = recorded["op"] else { continue }
            let got: WireValue
            do { got = try await Self.evaluate(op) } catch is UnknownOperation {
                throw PlanFixture.Malformed(what: String(line))
            }
            let want = PlanFixture.canonical(recorded["r"] ?? .null)
            let gotText = PlanFixture.canonical(got)
            if !gotText.utf8.elementsEqual(want.utf8) {
                mismatches += 1
                if failures.count < 12 {
                    failures.append(
                        "line \(index + 1) \(String(line.prefix(500)))\n  want \(want.prefix(700))\n  got  \(gotText.prefix(700))"
                    )
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(lines.count)\n\(failures.joined(separator: "\n"))")
        #expect(lines.count > 100)
    }
}
