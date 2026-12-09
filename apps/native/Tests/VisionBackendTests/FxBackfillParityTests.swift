import Foundation
import Synchronization
import Testing

@testable import VisionBackend

/// Replays `parity/plans/fx-backfill.jsonl`: the portfolio FX backfill of
/// `services/currency/currencyConversionService.ts` (`backfillPortfolioHistoricalRates`,
/// `FxBackfill.backfill` here) and the rate fetcher's set-based resolver
/// (`getUnindexedRatesToEurForDates`, `FxBackfill.unindexedRatesToEur`), over a scratch database
/// the migrations built and the seed statements filled, with the ECB feeds, the clock, the
/// network policy and the repair flag each recorded scenario scripts. The answer is each call's
/// counts, the repair-flag events, the fetch log, and the persisted `exchange_rates` and
/// `portfolio_transactions` rows — what the retired TypeScript plan recorder (frozen, ADR-280) recorded from the
/// TypeScript.
@Suite struct FxBackfillParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("fx-backfill.jsonl")

    /// The scripted provider answers of one scenario: a status/body pair, or a transport failure.
    enum ScriptedAnswer: Sendable {
        case response(status: Int, body: String)
        case failure
    }

    /// The fetcher of one scenario: the recorded answers per URL, and the attempt log.
    final class ScriptedFetcher: ProviderFetching, @unchecked Sendable {  // lint:allow unchecked-sendable the answers and the log live behind a Mutex, as the recorder's stub does
        private let lock = Mutex<Inner>(.init())

        private struct Inner {
            var answers: [String: ScriptedAnswer] = [:]
            var log: [String] = []
        }

        init(answers: [String: ScriptedAnswer]) {
            self.lock.withLock { $0.answers = answers }
        }

        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            let urlString = url.absoluteString
            let answer: ScriptedAnswer? = lock.withLock { inner in
                inner.log.append(urlString)
                return inner.answers[urlString]
            }
            switch answer {
            case .failure, nil:
                throw BelgianInflationService.InflationError("fetch failed: \(urlString)")
            case .response(let status, let body):
                return ProviderResponse(status: status, body: Data(body.utf8))
            }
        }

        var log: [String] {
            lock.withLock { $0.log }
        }
    }

    /// The clock, the network policy and the repair flag the recorded calls fix.
    final class Scenario: Sendable {
        let now = Mutex<Double>(0)
        let policy = Mutex<String?>(nil)
        let flag = Mutex<Bool?>(nil)
        let flagEvents = Mutex<[[WireValue]]>([])
    }

    /// The deps of one scenario over the scripted collaborators.
    static func deps(
        _ database: BackendDatabase, _ fetcher: ScriptedFetcher, _ scenario: Scenario
    ) -> FxBackfill.Deps {
        FxBackfill.Deps(
            database: database,
            fetcher: fetcher,
            now: { scenario.now.withLock { $0 } },
            networkAllowed: {
                switch scenario.policy.withLock({ $0 }) {
                case "off":
                    throw BelgianInflationService.InflationError(
                        "The exchangeRates source is switched off (Settings \u{203A} Privacy)")
                case "offline":
                    throw BelgianInflationService.InflationError(
                        "Offline mode is on (Settings \u{203A} Privacy)")
                default:
                    return
                }
            },
            getRepairFlag: {
                let value = scenario.flag.withLock { $0 }
                scenario.flagEvents.withLock { $0.append([.string("get"), value.map { .bool($0) } ?? .null]) }
                return value ?? false
            },
            setRepairFlag: {
                scenario.flag.withLock { $0 = true }
                scenario.flagEvents.withLock { $0.append([.string("set"), .bool(true)]) }
            })
    }

    /// One recorded scenario, answered by the Swift counterpart of the backfill.
    static func evaluate(_ op: [WireValue]) async throws -> WireValue {
        let seed = (op[1].arrayValue ?? []).map { $0.stringValue ?? "" }
        let scripted: [String: ScriptedAnswer] = (op[2].objectValue ?? WireObject())
            .entries.reduce(into: [:]) { answers, entry in
                if entry.1.stringValue == "fail" {
                    answers[entry.0] = .failure
                } else if let answer = entry.1.objectValue {
                    answers[entry.0] = .response(
                        status: Int(answer["status"]?.wireNumber ?? 200),
                        body: answer["body"]?.stringValue ?? "")
                }
            }
        let file = try ParityTests.migratedDatabase(seed: seed, foreignKeysWhileSeeding: false)
        defer { try? FileManager.default.removeItem(at: file) }
        let scenario = Scenario()
        let database = BackendDatabase(
            path: file.path, time: ParityTests.recorderTime,
            wall: { SQLTimestamps.Instant(ms: Int64(scenario.now.withLock { $0 })) })
        let fetcher = ScriptedFetcher(answers: scripted)
        let state = FxHistoricalCache()
        state.clearFetchCaches()

        if op[0].stringValue == "unindexed", let given = op[3].objectValue {
            scenario.now.withLock { $0 = given["nowMs"]?.wireNumber ?? 0 }
            let datesByCurrency = (given["datesByCurrency"]?.arrayValue ?? []).compactMap {
                entry -> (currency: String, dates: [String])? in
                guard let pair = entry.arrayValue, let currency = pair.first?.stringValue else {
                    return nil
                }
                return (currency, (pair.count > 1 ? pair[1].arrayValue ?? [] : []).map {
                    $0.stringValue ?? ""
                })
            }
            let resolved = try await FxBackfill.unindexedRatesToEur(
                datesByCurrency: datesByCurrency,
                saveFetchedHistoricalRates: given["save"]?.wireNumber != 0,
                state: state,
                deps: deps(database, fetcher, scenario))
            return .object(
                WireObject([
                    (
                        "resolved",
                        .array(
                            resolved.map { entry in
                                .array([.string(entry.key), .number(entry.rate)])
                            })
                    ),
                    ("fetchLog", .array(fetcher.log.map { .string($0) })),
                    ("rates", try await persistedRates(database)),
                    ("stamps", .array([])),
                ]))
        }

        let calls = op[3].arrayValue ?? []
        if calls.first?.objectValue?["flag"]?.wireNumber == 1 {
            scenario.flag.withLock { $0 = true }
        }
        var answers: [WireValue] = []
        for call in calls {
            let record = call.objectValue ?? WireObject()
            scenario.now.withLock { $0 = record["nowMs"]?.wireNumber ?? 0 }
            scenario.policy.withLock { $0 = record["policy"]?.stringValue }
            let result = try await FxBackfill.backfill(
                state: state, deps: deps(database, fetcher, scenario))
            answers.append(
                .object(
                    WireObject([
                        ("inserted", .int(result.inserted)),
                        ("missing", .int(result.missing)),
                        ("repaired", .int(result.repaired)),
                        ("stamped", .int(result.stamped)),
                    ])))
        }
        return .object(
            WireObject([
                ("calls", .array(answers)),
                ("flag", .array(scenario.flagEvents.withLock { $0 }.map { .array($0) })),
                ("fetchLog", .array(fetcher.log.map { .string($0) })),
                ("rates", try await persistedRates(database)),
                ("stamps", try await stampedRows(database)),
            ]))
    }

    /// The persisted `exchange_rates` rows, as the recorder reads them back.
    static func persistedRates(_ database: BackendDatabase) async throws -> WireValue {
        try await database.run { session in
            .array(
                try session
                    .rows(
                        "SELECT currency_code, rate_date, rate_to_eur, is_latest FROM exchange_rates ORDER BY currency_code, rate_date")
                    .map { row in
                        .array([
                            .string(try row.text("currency_code")),
                            .string(try row.text("rate_date")),
                            .string(try row.text("rate_to_eur")),
                            .int(Int(try row.optionalInt64("is_latest") ?? 0)),
                        ])
                    })
        }
    }

    /// The `portfolio_transactions` stamps, as the recorder reads them back.
    static func stampedRows(_ database: BackendDatabase) async throws -> WireValue {
        try await database.run { session in
            .array(
                try session
                    .rows("SELECT id, fx_rate_to_eur FROM portfolio_transactions ORDER BY id")
                    .map { row in
                        .array([
                            .int(Int(try row.optionalInt64("id") ?? 0)),
                            try row.optionalText("fx_rate_to_eur").map { .string($0) } ?? .null,
                        ])
                    })
        }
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
                        "line \(index + 1) \(String(line.prefix(200)))\n  want \(want.prefix(500))\n  got  \(gotText.prefix(500))"
                    )
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(lines.count)\n\(failures.joined(separator: "\n"))")
        #expect(lines.count > 15)
    }
}
