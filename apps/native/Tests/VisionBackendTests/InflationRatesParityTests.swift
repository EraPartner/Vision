import Foundation
import Synchronization
import Testing

@testable import VisionBackend

/// Replays `parity/plans/inflation-rates.jsonl`: the Belgian inflation orchestration of
/// `services/belgianInflationService.ts` (`getInflationRates` and `warmInflationCache`,
/// `BelgianInflationService` here) over a scratch database the migrations built and the seed
/// statements filled, with the fetches, the clock and the network policy each recorded
/// scenario scripts. The answer is each call's result, the provider-health events, the fetch
/// log and the persisted month rows after the background refresh settled — what
/// the retired TypeScript plan recorder (frozen, ADR-280) recorded from the TypeScript.
@Suite struct InflationRatesParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("inflation-rates.jsonl")

    /// One scripted provider answer: a status/body pair, a transport failure, or a one-shot
    /// hold the scenario releases after its calls ran.
    enum ScriptedAnswer: Sendable {
        case response(status: Int, body: String)
        case failure
        case hold(status: Int, body: String)
    }

    /// The fetcher of one scenario: the recorded answers per URL, the transport error the
    /// recorder's stub throws, and the fetch log the answer pins.
    final class ScriptedFetcher: ProviderFetching, @unchecked Sendable {  // lint:allow unchecked-sendable the answers, the log and the held answers live behind a Mutex, as the recorder's stub does
        private let lock = Mutex<Inner>(.init())

        private struct Inner {
            var answers: [String: ScriptedAnswer] = [:]
            var log: [String] = []
            var held: [(status: Int, body: String, continuation: CheckedContinuation<ProviderResponse, any Error>)] = []
            /// Set by `releaseHeld`: a background refresh that reaches its held fetch only
            /// after the release (its Task was scheduled late) answers at once instead of
            /// waiting for a release that already happened.
            var released = false
        }

        init(answers: [String: ScriptedAnswer]) {
            self.lock.withLock { $0.answers = answers }
        }

        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            let urlString = url.absoluteString
            let answer: ScriptedAnswer? = lock.withLock { inner in
                inner.log.append(urlString)
                let answer = inner.answers[urlString]
                if case .hold = answer { inner.answers[urlString] = nil }
                return answer
            }
            switch answer {
            case .failure, nil:
                throw BelgianInflationService.InflationError("fetch failed: \(urlString)")
            case .response(let status, let body):
                return ProviderResponse(status: status, body: Data(body.utf8))
            case .hold(let status, let body):
                _ = try await withCheckedThrowingContinuation { continuation in
                    let releaseNow = lock.withLock { inner -> Bool in
                        if inner.released { return true }
                        inner.held.append((status, body, continuation))
                        return false
                    }
                    if releaseNow {
                        continuation.resume(returning: ProviderResponse(status: status, body: Data(body.utf8)))
                    }
                }
                return ProviderResponse(status: status, body: Data(body.utf8))
            }
        }

        /// The recorded attempt log, in order.
        var log: [String] {
            lock.withLock { $0.log }
        }

        /// `hold` answers released, after the scenario's calls ran.
        func releaseHeld() {
            let held = lock.withLock { inner -> [(status: Int, body: String, continuation: CheckedContinuation<ProviderResponse, any Error>)] in
                let held = inner.held
                inner.held = []
                inner.released = true
                return held
            }
            for answer in held {
                answer.continuation.resume(
                    returning: ProviderResponse(status: answer.status, body: Data(answer.body.utf8)))
            }
        }
    }

    /// The clock and the network policy the recorded calls fix.
    final class ScenarioClock: Sendable {
        let now = Mutex<Double>(0)
        let policy = Mutex<String?>(nil)
    }

    /// One recorded scenario, answered by the Swift counterpart of the orchestration.
    static func evaluate(_ op: [WireValue]) async throws -> WireValue {
        let seed = (op[1].arrayValue ?? []).map { $0.stringValue ?? "" }
        let scripted: [String: ScriptedAnswer] = (op[2].objectValue ?? WireObject())
            .entries.reduce(into: [:]) { answers, entry in
                answers[entry.0] = Self.answer(entry.1)
            }
        let calls = op[3].arrayValue ?? []

        let file = try ParityTests.migratedDatabase(seed: seed, foreignKeysWhileSeeding: false)
        defer { try? FileManager.default.removeItem(at: file) }
        let clock = ScenarioClock()
        let database = BackendDatabase(
            path: file.path, time: ParityTests.recorderTime,
            wall: { SQLTimestamps.Instant(ms: Int64(clock.now.withLock { $0 })) })
        let fetcher = ScriptedFetcher(answers: scripted)
        let state = BelgianInflationState()
        let health = Mutex<[[WireValue]]>([])
        let deps = BelgianInflationService.Deps(
            database: database,
            fetcher: fetcher,
            now: { clock.now.withLock { $0 } },
            sleep: { _ in },
            networkAllowed: {
                let blocked = clock.policy.withLock { $0 }
                switch blocked {
                case "off":
                    throw BelgianInflationService.InflationError(
                        "The inflation source is switched off (Settings \u{203A} Privacy)")
                case "offline":
                    throw BelgianInflationService.InflationError(
                        "Offline mode is on (Settings \u{203A} Privacy)")
                default:
                    return
                }
            },
            recordProviderSuccess: { provider in
                health.withLock { $0.append([.string(provider), .string("success"), .null]) }
            },
            recordProviderError: { provider, message in
                health.withLock { $0.append([.string(provider), .string("error"), .string(message)]) }
            })

        state.clear()
        var answers: [WireValue] = []
        for call in calls {
            let record = call.objectValue ?? WireObject()
            clock.now.withLock { $0 = record["nowMs"]?.wireNumber ?? 0 }
            clock.policy.withLock { $0 = record["policy"]?.stringValue }
            let givenOptions = record["options"]?.objectValue
            let options = BelgianInflationService.Options(
                startMonth: givenOptions?["startMonth"],
                endMonth: givenOptions?["endMonth"],
                forceRefresh: givenOptions?["forceRefresh"],
                dbOnly: givenOptions?["dbOnly"],
                scheduleBackgroundRefresh: givenOptions?["scheduleBackgroundRefresh"])
            let result: BelgianInflationService.Result
            if record["kind"]?.stringValue == "warm" {
                result = try await BelgianInflationService.warmCache(
                    allowExternal: record["allowExternal"]?.wireNumber != 0,
                    state: state,
                    deps: deps)
            } else {
                result = try await BelgianInflationService.rates(options, state: state, deps: deps)
            }
            answers.append(
                .object(
                    WireObject([
                        ("source", .string(result.source)),
                        (
                            "rates",
                            .array(
                                result.rates.map { (rate: BelgianInflation.Rate) -> WireValue in
                                    .object(
                                        WireObject([
                                            ("month", .string(rate.month)),
                                            ("monthly_rate", .number(rate.monthlyRate)),
                                        ]))
                                }))
                    ])))
        }
        fetcher.releaseHeld()
        if let background = state.backgroundRefresh() { await background.value }
        let ratesRows = try await database.run { session -> [WireValue] in
            try session
                .rows("SELECT month_date, monthly_rate, source FROM belgian_inflation_rates ORDER BY month_date")
                .map { row in
                    .array([
                        .string(try row.text("month_date")),
                        .string(try row.text("monthly_rate")),
                        .string(try row.text("source")),
                    ])
                }
        }
        return .object(
            WireObject([
                ("calls", .array(answers)),
                ("health", .array(health.withLock { $0 }.map { .array($0) })),
                ("fetchLog", .array(fetcher.log.map { .string($0) })),
                ("rates", .array(ratesRows)),
            ]))
    }

    /// One scripted answer, as the corpus encodes it.
    static func answer(_ value: WireValue) -> ScriptedAnswer {
        if value.stringValue == "fail" { return .failure }
        guard let object = value.objectValue else { return .failure }
        if let hold = object["hold"]?.objectValue {
            return .hold(
                status: Int(hold["status"]?.wireNumber ?? 200),
                body: hold["body"]?.stringValue ?? "")
        }
        return .response(
            status: Int(object["status"]?.wireNumber ?? 200),
            body: object["body"]?.stringValue ?? "")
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
                        "line \(index + 1) \(String(line.prefix(300)))\n  want \(want.prefix(500))\n  got  \(gotText.prefix(500))"
                )
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(lines.count)\n\(failures.joined(separator: "\n"))")
        #expect(lines.count > 20)
    }
}
}
