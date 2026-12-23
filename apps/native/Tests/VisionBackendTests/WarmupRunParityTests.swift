import Foundation
import Synchronization
import Testing

@testable import VisionBackend

/// Replays `parity/plans/warmup-run.jsonl`: full runs of the warmup orchestration
/// (`WarmupTasks.run`, the Swift counterpart of `runWarmupPlan` in `startup/warmupRun.ts`)
/// over scripted effects, a fake scheduler and the real `DailyJob` over a fixture store,
/// with the chain-tagged event trace the TypeScript produced (the retired TypeScript plan recorder (frozen, ADR-280)).
/// Each chain's events answer in causal order, so the trace pins the orchestration without
/// pinning one runtime's cross-chain interleaving.
@Suite struct WarmupRunParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("warmup-run.jsonl")

    private struct FixtureFailure: Error {}
    private struct Handle: WarmupTimerHandle { func cancel() {} }

    /// The chain order the recorder writes; the answer object uses the same one.
    private static let chains = [
        "startup", "viewsPrepare", "viewsBackfill", "views", "prune", "rates", "inflation",
        "fx", "kinesis", "portfolio", "price", "dailyPrice", "quotes", "forecast", "gaps",
    ]

    /// One recorded scenario, answered by the Swift composition the same scripted way.
    private static func evaluate(_ op: [WireValue]) async throws -> WireValue {
        let script = op.count > 1 ? op[1].objectValue ?? WireObject() : WireObject()
        let online = script["online"] == .bool(true)
        let policy = script["policy"]?.objectValue ?? WireObject()
        let failing = Set((script["fail"]?.arrayValue ?? []).map(\.stringValue))
        let backfillSkipped = script["backfillSkipped"] == .bool(true)
        let forecastFailed = Int(script["forecastFailed"]?.wireNumber ?? 0)
        let gapsFailed = Int(script["gapsFailed"]?.wireNumber ?? 0)
        let checkpoint = script["checkpoint"]?.stringValue ?? "none"
        let ticks = (script["ticks"]?.arrayValue ?? []).compactMap(\.objectValue)

        let events = Mutex<[(String, String)]>([])
        @Sendable func trace(_ chain: String, _ text: String) {
            events.withLock { $0.append((chain, text)) }
        }

        // The scripted reachability/policy state, which a tick may override while it runs.
        let current = Mutex<(online: Bool, policy: WireObject)>((online, policy))
        @Sendable func maybe(_ name: String) throws {
            if failing.contains(name) { throw FixtureFailure() }
        }

        let timers = Mutex<[String: @Sendable () async -> Void]>([:])
        let scheduler = WarmupScheduler(
            interval: { name, ms, tick in
                trace("startup", "interval:\(name)=\(Int(ms))")
                timers.withLock { $0[name] = tick }
                return Handle()
            },
            timeout: { name, ms, run in
                trace("startup", "scheduled:\(name)=\(Int(ms))")
                timers.withLock { $0[name] = run }
                return Handle()
            })

        // The real daily job over a fixture store, so the checkpoint semantics stay traced.
        @Sendable func jobChain(_ key: String) -> String {
            if key.hasSuffix("price_refresh") { return "dailyPrice" }
            if key.hasSuffix("cashflow_forecast") { return "forecast" }
            return "gaps"
        }
        let store = DailyJobStore(
            get: { key in
                trace(jobChain(key), "daily:get:\(key)")
                switch checkpoint {
                case "reject": throw FixtureFailure()
                case "fresh": return .number(863_000_000)
                case "stale": return .number(0)
                default: return nil
                }
            },
            set: { key, _ in
                trace(jobChain(key), "daily:set:\(key)")
            })

        let effects = WarmupEffects(
            hydrateResearchKeys: {
                try maybe("hydrate")
                return 3
            },
            createMaterializedViews: {
                try maybe("mvCreate")
            },
            ensureMaterializedViewIndexes: {
                try maybe("mvIndex")
            },
            backfillTransfersOnce: {
                try maybe("backfillTransfers")
                return backfillSkipped
            },
            refreshMaterializedViews: {
                try maybe("mvRefresh")
            },
            pruneOldImportBatches: {},
            isInternetReachable: { current.withLock { $0.online } },
            getNetworkPolicy: { current.withLock { $0.policy } },
            warmExchangeRateCache: {
                try maybe("warmRates")
            },
            clearExchangeRateCache: {
                trace("fx", "clear-exchange-rates")
            },
            warmInflationCache: { _ in
                try maybe("warmInflation")
            },
            clearInflationMemoryCache: {
                trace("fx", "clear-inflation")
            },
            backfillPortfolioHistoricalRates: {
                try maybe("fxBackfill")
            },
            sanitizePersistedKinesisHistory: {
                try maybe("kinesis")
            },
            computeAndStoreSnapshots: {
                try maybe("snapshots")
            },
            warmInfoCaches: {
                try maybe("infoCaches")
            },
            backfillHistoricalAssetQuotes: {
                try maybe("priceBackfill")
            },
            refreshInvestmentPricesOnStartup: {
                try maybe("priceRefresh")
            },
            refreshActiveHoldingQuotes: {
                try maybe("quotesRefresh")
            },
            backfillHoldingGaps: {
                try maybe("gaps")
                return gapsFailed
            },
            refreshCashflowForecastMc: {
                try maybe("forecast")
                return forecastFailed
            })

        let dailyJobs = WarmupDailyJobs(
            priceRefresh: { run in
                let job = DailyJob(name: "price_refresh", run: run, store: store, now: { 864_000_000 })
                return { await job.tick() }
            },
            cashflowForecast: { run in
                let job = DailyJob(name: "cashflow_forecast", run: run, store: store, now: { 864_000_000 })
                return { await job.tick() }
            },
            holdingGaps: { run in
                let job = DailyJob(name: "holding_gaps", run: run, store: store, now: { 864_000_000 })
                return { await job.tick() }
            })

        let handle = await WarmupTasks.run(
            warmupStatus: WarmupStatusBox(),
            effects: effects,
            scheduler: scheduler,
            dailyJobs: dailyJobs,
            trace: { chain, text in trace(chain, text) })
        await handle.settle.value

        for tick in ticks {
            let saved = current.withLock { $0 }
            if let override = tick["online"] { current.withLock { $0.online = override == .bool(true) } }
            if let overridePolicy = tick["policy"]?.objectValue {
                current.withLock { $0.policy = overridePolicy }
            }
            let fire = timers.withLock { $0[tick["which"]?.stringValue ?? ""] }
            if let fire { await fire() }
            current.withLock { $0 = saved }
        }

        let collected = events.withLock { $0 }
        var answer = WireObject()
        for chain in chains {
            answer[chain] = .array(
                collected.filter { $0.0 == chain }.map { .string($0.1) })
        }
        return .object(answer)
    }

    @Test func everyRecordedAnswerIsReproduced() async throws {
        let lines = try String(contentsOf: Self.corpus, encoding: .utf8).split(separator: "\n")
        var failures: [String] = []
        var mismatches = 0
        for (index, line) in lines.enumerated() {
            let recorded = try PlanFixture.object(String(line))
            guard case .array(let op)? = recorded["op"] else { continue }
            let got = try await Self.evaluate(op)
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
        #expect(lines.count > 40)
    }
}
