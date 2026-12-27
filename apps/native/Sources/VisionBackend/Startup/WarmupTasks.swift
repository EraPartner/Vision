import Foundation
import Synchronization
import VisionNativeCore

/// The mutable `warmupStatus` record `main.ts` owns: a tri-state flag per warm task
/// ('pending' | 'ready' | 'failed'), written by reference as the TypeScript writes it.
public final class WarmupStatusBox: @unchecked Sendable {  // lint:allow unchecked-sendable the flags live behind a Mutex, the record the TypeScript mutates by reference
    private let flags = Mutex<[String: String]>([:])

    public init() {}

    public subscript(key: String) -> String? {
        get { flags.withLock { $0[key] } }
        set { flags.withLock { $0[key] = newValue } }
    }
}

/// The effects of the warmup orchestration — every outbound call of `runWarmupTasks` in
/// orchestration order, the Swift counterpart of `WarmupEffects` in `startup/warmupRun.ts`.
/// The app wires each closure to its service as that service's port lands; the parity test
/// wires fixtures that trace the orchestration.
public struct WarmupEffects: Sendable {
    public var hydrateResearchKeys: @Sendable () async throws -> Int
    public var createMaterializedViews: @Sendable () async throws -> Void
    public var ensureMaterializedViewIndexes: @Sendable () async throws -> Void
    /// Whether the transfer rewrite was skipped (the TypeScript's `skipped`).
    public var backfillTransfersOnce: @Sendable () async throws -> Bool
    public var refreshMaterializedViews: @Sendable () async throws -> Void
    public var pruneOldImportBatches: @Sendable () async -> Void
    public var isInternetReachable: @Sendable () async -> Bool
    /// The Settings network policy as the JSON the gates read.
    public var getNetworkPolicy: @Sendable () async -> WireObject
    public var warmExchangeRateCache: @Sendable () async throws -> Void
    public var clearExchangeRateCache: @Sendable () -> Void
    public var warmInflationCache: @Sendable (_ allowExternal: Bool) async throws -> Void
    public var clearInflationMemoryCache: @Sendable () -> Void
    public var backfillPortfolioHistoricalRates: @Sendable () async throws -> Void
    public var sanitizePersistedKinesisHistory: @Sendable () async throws -> Void
    public var computeAndStoreSnapshots: @Sendable () async throws -> Void
    public var warmInfoCaches: @Sendable () async throws -> Void
    public var backfillHistoricalAssetQuotes: @Sendable () async throws -> Void
    public var refreshInvestmentPricesOnStartup: @Sendable () async throws -> Void
    public var refreshActiveHoldingQuotes: @Sendable () async throws -> Void
    /// The failed backfills.
    public var backfillHoldingGaps: @Sendable () async throws -> Int
    /// The failed recomputes.
    public var refreshCashflowForecastMc: @Sendable () async throws -> Int

    public init(
        hydrateResearchKeys: @escaping @Sendable () async throws -> Int,
        createMaterializedViews: @escaping @Sendable () async throws -> Void,
        ensureMaterializedViewIndexes: @escaping @Sendable () async throws -> Void,
        backfillTransfersOnce: @escaping @Sendable () async throws -> Bool,
        refreshMaterializedViews: @escaping @Sendable () async throws -> Void,
        pruneOldImportBatches: @escaping @Sendable () async -> Void,
        isInternetReachable: @escaping @Sendable () async -> Bool,
        getNetworkPolicy: @escaping @Sendable () async -> WireObject,
        warmExchangeRateCache: @escaping @Sendable () async throws -> Void,
        clearExchangeRateCache: @escaping @Sendable () -> Void,
        warmInflationCache: @escaping @Sendable (_ allowExternal: Bool) async throws -> Void,
        clearInflationMemoryCache: @escaping @Sendable () -> Void,
        backfillPortfolioHistoricalRates: @escaping @Sendable () async throws -> Void,
        sanitizePersistedKinesisHistory: @escaping @Sendable () async throws -> Void,
        computeAndStoreSnapshots: @escaping @Sendable () async throws -> Void,
        warmInfoCaches: @escaping @Sendable () async throws -> Void,
        backfillHistoricalAssetQuotes: @escaping @Sendable () async throws -> Void,
        refreshInvestmentPricesOnStartup: @escaping @Sendable () async throws -> Void,
        refreshActiveHoldingQuotes: @escaping @Sendable () async throws -> Void,
        backfillHoldingGaps: @escaping @Sendable () async throws -> Int,
        refreshCashflowForecastMc: @escaping @Sendable () async throws -> Int
    ) {
        self.hydrateResearchKeys = hydrateResearchKeys
        self.createMaterializedViews = createMaterializedViews
        self.ensureMaterializedViewIndexes = ensureMaterializedViewIndexes
        self.backfillTransfersOnce = backfillTransfersOnce
        self.refreshMaterializedViews = refreshMaterializedViews
        self.pruneOldImportBatches = pruneOldImportBatches
        self.isInternetReachable = isInternetReachable
        self.getNetworkPolicy = getNetworkPolicy
        self.warmExchangeRateCache = warmExchangeRateCache
        self.clearExchangeRateCache = clearExchangeRateCache
        self.warmInflationCache = warmInflationCache
        self.clearInflationMemoryCache = clearInflationMemoryCache
        self.backfillPortfolioHistoricalRates = backfillPortfolioHistoricalRates
        self.sanitizePersistedKinesisHistory = sanitizePersistedKinesisHistory
        self.computeAndStoreSnapshots = computeAndStoreSnapshots
        self.warmInfoCaches = warmInfoCaches
        self.backfillHistoricalAssetQuotes = backfillHistoricalAssetQuotes
        self.refreshInvestmentPricesOnStartup = refreshInvestmentPricesOnStartup
        self.refreshActiveHoldingQuotes = refreshActiveHoldingQuotes
        self.backfillHoldingGaps = backfillHoldingGaps
        self.refreshCashflowForecastMc = refreshCashflowForecastMc
    }
}

/// The opaque handle a scheduled timer answers, as the TypeScript's `NodeJS.Timeout`.
public protocol WarmupTimerHandle: Sendable {
    func cancel()
}

/// The timers the warmup schedules. The app's adapter starts real repeating tasks; the
/// parity test's adapter stores the ticks and fires them as the corpus scripts.
public struct WarmupScheduler: Sendable {
    public var interval:
        @Sendable (_ name: String, _ ms: Double, _ tick: @escaping @Sendable () async -> Void) -> (any WarmupTimerHandle)?
    public var timeout:
        @Sendable (_ name: String, _ ms: Double, _ run: @escaping @Sendable () async -> Void) -> (any WarmupTimerHandle)?

    public init(
        interval: @escaping @Sendable (
            _ name: String, _ ms: Double, _ tick: @escaping @Sendable () async -> Void
        ) -> (any WarmupTimerHandle)?,
        timeout: @escaping @Sendable (
            _ name: String, _ ms: Double, _ run: @escaping @Sendable () async -> Void
        ) -> (any WarmupTimerHandle)?
    ) {
        self.interval = interval
        self.timeout = timeout
    }
}

/// The three daily jobs the warmup schedules; each factory wraps the run and answers the
/// tick (`createDailyJob` in the TypeScript, `DailyJob` here).
public struct WarmupDailyJobs: Sendable {
    public var priceRefresh:
        @Sendable (@escaping @Sendable () async throws -> Bool) -> @Sendable () async -> Void
    public var cashflowForecast:
        @Sendable (@escaping @Sendable () async throws -> Bool) -> @Sendable () async -> Void
    public var holdingGaps:
        @Sendable (@escaping @Sendable () async throws -> Bool) -> @Sendable () async -> Void

    public init(
        priceRefresh: @escaping @Sendable (@escaping @Sendable () async throws -> Bool) -> @Sendable () async -> Void,
        cashflowForecast: @escaping @Sendable (@escaping @Sendable () async throws -> Bool) -> @Sendable () async -> Void,
        holdingGaps: @escaping @Sendable (@escaping @Sendable () async throws -> Bool) -> @Sendable () async -> Void
    ) {
        self.priceRefresh = priceRefresh
        self.cashflowForecast = cashflowForecast
        self.holdingGaps = holdingGaps
    }
}

/// `runWarmupPlan` of `startup/warmupRun.ts`: the warmup orchestration over injected
/// effects, scheduler and daily jobs. The warm chains run as detached tasks exactly where
/// the TypeScript kicks them off fire-and-forget; each chain is internally sequential, so
/// the chain-tagged trace (`parity/plans/warmup-run.jsonl`, replayed by
/// `WarmupRunParityTests`) answers in causal order per chain without pinning one
/// runtime's cross-chain interleaving.
public enum WarmupTasks {
    public static let twelveHoursMs: Double = 12 * 60 * 60 * 1000
    public static let oneHourMs: Double = 60 * 60 * 1000
    public static let dailyJobPollMs: Double = 60 * 1000
    /// Outbound quote backfill and live-price refresh wait this long after boot.
    public static let startupPriceRefreshDelayMs: Double = 20 * 1000

    /// `withInFlightGuard`: a slow run can't overlap the next tick.
    private static func inFlightGuard(
        _ name: String, _ fn: @escaping @Sendable () async throws -> Void
    ) -> @Sendable () async -> Void {
        let running = Mutex(false)
        return {
            let proceed = running.withLock { (value: inout Bool) -> Bool in
                if value { return false }
                value = true
                return true
            }
            guard proceed else { return }
            await DiagnosticLog.shared.attempt(name) { try await fn() }
            running.withLock { $0 = false }
        }
    }

    /// The warmup run's answer: the interval handles, as `runWarmupTasks` returns them,
    /// and a task that settles once every warm chain (and its catch-up tick) finished.
    public struct WarmupPlanHandle: Sendable {
        public var exchangeRateRefresh: (any WarmupTimerHandle)?
        public var quotesRefresh: (any WarmupTimerHandle)?
        public var cashflowForecastRefresh: (any WarmupTimerHandle)?
        public var holdingGapBackfill: (any WarmupTimerHandle)?
        public var startupPriceRefreshTimer: (any WarmupTimerHandle)?
        public var settle: Task<Void, Never>

        public init(
            exchangeRateRefresh: (any WarmupTimerHandle)?,
            quotesRefresh: (any WarmupTimerHandle)?,
            cashflowForecastRefresh: (any WarmupTimerHandle)?,
            holdingGapBackfill: (any WarmupTimerHandle)?,
            startupPriceRefreshTimer: (any WarmupTimerHandle)?,
            settle: Task<Void, Never>
        ) {
            self.exchangeRateRefresh = exchangeRateRefresh
            self.quotesRefresh = quotesRefresh
            self.cashflowForecastRefresh = cashflowForecastRefresh
            self.holdingGapBackfill = holdingGapBackfill
            self.startupPriceRefreshTimer = startupPriceRefreshTimer
            self.settle = settle
        }
    }

    /// One run of the warmup composition over the injected effects, scheduler and daily
    /// jobs.
    @discardableResult
    public static func run(
        warmupStatus: WarmupStatusBox,
        effects: WarmupEffects,
        scheduler: WarmupScheduler,
        dailyJobs: WarmupDailyJobs,
        trace: (@Sendable (String, String) -> Void)? = nil
    ) async -> WarmupPlanHandle {
        @Sendable func event(_ chain: String, _ text: String) { trace?(chain, text) }

        // Load Settings-managed research provider API keys; a failure only logs.
        do {
            let hydrated = try await effects.hydrateResearchKeys()
            event("startup", "hydrate:\(hydrated)")
        } catch {
            event("startup", "hydrate:failed")
        }

        // The whole materialized-view lifecycle — fill, index, refresh — plus the one-time
        // transfer rewrite before the initial refresh. Failure is degradation, not a boot
        // failure: the flag settles 'failed' and every read falls back to the live query.
        let materializedViewsReady = Task<Void, Never> { () -> Void in
            do {
                try await prepareViewsAfterBackfill(
                    PrepareViewsEffects(
                        prepare: {
                            event("viewsPrepare", "mv:create")
                            try await effects.createMaterializedViews()
                            event("viewsPrepare", "mv:index")
                            try await effects.ensureMaterializedViewIndexes()
                        },
                        backfill: {
                            event("viewsBackfill", "mv:backfill")
                            return try await effects.backfillTransfersOnce()
                        },
                        refresh: {
                            event("views", "mv:refresh")
                            try await effects.refreshMaterializedViews()
                        },
                        backfillFailed: { _ in
                            event("viewsBackfill", "mv:backfill-failed")
                        },
                        readable: {
                            warmupStatus["materializedViews"] = "ready"
                            event("views", "mv:readable")
                            event("views", "status:materializedViews=ready")
                        }
                    )
                )
                warmupStatus["materializedViews"] = "ready"
                event("views", "status:materializedViews=ready")
            } catch {
                warmupStatus["materializedViews"] = "failed"
                event("views", "status:materializedViews=failed")
            }
        }

        // Prune only terminal import staging; a failure is swallowed and traced.
        let importPrune = Task<Void, Never> {
            await effects.pruneOldImportBatches()
            event("prune", "prune")
        }

        let online = await effects.isInternetReachable()
        event("startup", "online:\(online)")
        let policy = await effects.getNetworkPolicy()
        let gates = Warmup.startupDataGates(online, policy)

        // Exchange-rate cache: warm when the gate allows, 'ready' either way, 'failed' on
        // a rejected warm.
        let exchangeRateWarm = Task<Void, Never> { () -> Void in
            if gates.fxOnline {
                event("rates", "warm-exchange-rates")
                do {
                    try await effects.warmExchangeRateCache()
                } catch {
                    warmupStatus["exchangeRates"] = "failed"
                    event("rates", "status:exchangeRates=failed")
                    return
                }
            }
            warmupStatus["exchangeRates"] = "ready"
            event("rates", "status:exchangeRates=ready")
        }

        // Belgian inflation cache: external fetches only while the source switch and the
        // internet allow; the cached/DB data still warms offline.
        let allowInflationExternal = online && Warmup.source(policy, "inflation")
        let inflationWarm = Task<Void, Never> { () -> Void in
            event("inflation", "warm-inflation:\(allowInflationExternal ? "external" : "default")")
            do {
                try await effects.warmInflationCache(allowInflationExternal)
                warmupStatus["inflation"] = "ready"
                event("inflation", "status:inflation=ready")
            } catch {
                warmupStatus["inflation"] = "failed"
                event("inflation", "status:inflation=failed")
            }
        }

        // Portfolio historical-rate backfill: outbound only, a failure only logs.
        let fxBackfill = Task<Void, Never> { () -> Void in
            if gates.fxOnline {
                event("fx", "fx-backfill")
                do {
                    try await effects.backfillPortfolioHistoricalRates()
                } catch {
                    event("fx", "fx-backfill-failed")
                }
            }
        }

        // Kinesis history sanitize: fire-and-forget, a failure only logs.
        let kinesisSanitize = Task<Void, Never> {
            do {
                try await effects.sanitizePersistedKinesisHistory()
                event("kinesis", "kinesis-sanitize")
            } catch {
                event("kinesis", "kinesis-sanitize-failed")
            }
        }

        // Snapshots after both FX chains settle, then the info caches; either failure marks
        // its own flag, a snapshots failure marks both.
        let portfolioWarm = Task<Void, Never> { () -> Void in
            await exchangeRateWarm.value
            await fxBackfill.value
            event("portfolio", "snapshots")
            do {
                try await effects.computeAndStoreSnapshots()
                warmupStatus["portfolioSnapshots"] = "ready"
                event("portfolio", "status:portfolioSnapshots=ready")
            } catch {
                warmupStatus["portfolioSnapshots"] = "failed"
                warmupStatus["infoCaches"] = "failed"
                event("portfolio", "status:portfolioSnapshots=failed")
                event("portfolio", "status:infoCaches=failed")
                return
            }
            do {
                try await effects.warmInfoCaches()
                warmupStatus["infoCaches"] = "ready"
                event("portfolio", "status:infoCaches=ready")
            } catch {
                warmupStatus["infoCaches"] = "failed"
                event("portfolio", "status:infoCaches=failed")
            }
        }

        // The launch-time price work: historical backfill plus a live refresh, both at
        // once; every part of it must settle fulfilled.
        @Sendable func runStartupPriceWork() async -> Bool {
            event("price", "price-work")
            let results = await withTaskGroup(of: (Int, (any Error)?).self) { group -> [(Int, (any Error)?)] in
                group.addTask {
                    do {
                        try await effects.backfillHistoricalAssetQuotes()
                        return (0, nil)
                    } catch { return (0, error) }
                }
                group.addTask {
                    do {
                        try await effects.refreshInvestmentPricesOnStartup()
                        return (1, nil)
                    } catch { return (1, error) }
                }
                var collected: [(Int, (any Error)?)] = []
                for await item in group { collected.append(item) }
                return collected.sorted { $0.0 < $1.0 }
            }
            for (which, error) in results {
                if error != nil {
                    event("price", which == 0 ? "price-backfill:failed" : "price-refresh:failed")
                }
            }
            return results.allSatisfy { $0.1 == nil }
        }

        let refreshDailyPrices = dailyJobs.priceRefresh {
            let current = await effects.getNetworkPolicy()
            guard Warmup.dailyPriceRefreshDue(current) else { return false }
            guard await effects.isInternetReachable() else { return false }
            let launchOk = await runStartupPriceWork()
            var quotesOk = true
            do {
                try await effects.refreshActiveHoldingQuotes()
                event("dailyPrice", "quotes-refresh:ok")
            } catch {
                quotesOk = false
                event("dailyPrice", "quotes-refresh:failed")
            }
            return launchOk && quotesOk
        }

        // The delayed launch price work, or its skip with the logged reason.
        let launchPriceDispatch = Warmup.startupPriceDispatch(online, policy)
        var startupPriceRefreshTimer: (any WarmupTimerHandle)?
        if launchPriceDispatch != nil {
            startupPriceRefreshTimer = scheduler.timeout(
                "startupPriceRefresh", startupPriceRefreshDelayMs
            ) {
                if launchPriceDispatch == "daily" { await refreshDailyPrices() }  // lint:allow string-literal-compare the daily setting takes the daily job
                else { _ = await runStartupPriceWork() }
            }
        } else {
            event("startup", "timer:none:\(gates.skipReason ?? "offline")")
        }

        // The twelve-hour tick: exchange rates and inflation behind the same interval,
        // each behind its own source switch, skipped while offline.
        let exchangeRateRefresh = scheduler.interval(
            "exchangeRateRefresh", twelveHoursMs,
            inFlightGuard("exchange rate refresh") {
                guard await effects.isInternetReachable() else {
                    event("fx", "fx-tick:offline")
                    return
                }
                let current = await effects.getNetworkPolicy()
                for action in Warmup.exchangeRateTickActions(true, current) {
                    if action == "exchange-rates" {  // lint:allow string-literal-compare the tick action labels
                        event("fx", "fx-tick:exchange-rates")
                        effects.clearExchangeRateCache()
                        do {
                            try await effects.warmExchangeRateCache()
                        } catch {
                            event("fx", "fx-tick:exchange-rates-failed")
                        }
                    } else {
                        event("fx", "fx-tick:inflation")
                        effects.clearInflationMemoryCache()
                        do {
                            try await effects.warmInflationCache(true)
                        } catch {
                            event("fx", "fx-tick:inflation-failed")
                        }
                    }
                }
            })

        // The hourly quote tick: the policy decides first, then the probe; daily runs the
        // daily job, otherwise the active holdings' quotes refresh.
        let quotesRefresh = scheduler.interval(
            "quotesRefresh", oneHourMs,
            inFlightGuard("quote refresh") {
                let current = await effects.getNetworkPolicy()
                guard Warmup.quotesTickAction(true, current) != "skip-policy" else { return }
                let action = Warmup.quotesTickAction(await effects.isInternetReachable(), current)
                if action == "skip-offline" {  // lint:allow string-literal-compare the tick action labels
                    event("quotes", "quotes-tick:offline")
                    return
                }
                if action == "daily" {  // lint:allow string-literal-compare the tick action labels
                    event("quotes", "quotes-tick:daily")
                    await refreshDailyPrices()
                    return
                }
                event("quotes", "quotes-tick:refresh")
                do {
                    try await effects.refreshActiveHoldingQuotes()
                } catch {
                    event("quotes", "quotes-tick:refresh-failed")
                }
            })

        // The daily jobs: the forecast recomputes after the snapshots settle; the gaps
        // backfill also waits for the views, honors its own gate, and always recomputes
        // the snapshots.
        let refreshDailyForecast = dailyJobs.cashflowForecast {
            await portfolioWarm.value
            let failed = try await effects.refreshCashflowForecastMc()
            event("forecast", "forecast:\(failed)")
            return failed == 0
        }
        let backfillDailyGaps = dailyJobs.holdingGaps {
            await portfolioWarm.value
            await materializedViewsReady.value
            let current = await effects.getNetworkPolicy()
            guard Warmup.holdingGapBackfillDue(current) else { return false }
            guard await effects.isInternetReachable() else { return false }
            let failed = try await effects.backfillHoldingGaps()
            event("gaps", "gaps-snapshots")
            try await effects.computeAndStoreSnapshots()
            event("gaps", "gaps:\(failed)")
            return failed == 0
        }

        // Catch up once after the startup dependencies settle; the interval ticks use the
        // same daily jobs, so restarts cannot postpone work.
        let catchUpForecast = Task<Void, Never> {
            await exchangeRateWarm.value
            await fxBackfill.value
            await refreshDailyForecast()
        }
        let catchUpGaps = Task<Void, Never> {
            await materializedViewsReady.value
            await backfillDailyGaps()
        }
        let cashflowForecastRefresh = scheduler.interval(
            "cashflowForecastRefresh", dailyJobPollMs) { await refreshDailyForecast() }
        let holdingGapBackfill = scheduler.interval(
            "holdingGapBackfill", dailyJobPollMs) { await backfillDailyGaps() }

        let settle = Task<Void, Never> {
            await materializedViewsReady.value
            await portfolioWarm.value
            await kinesisSanitize.value
            await inflationWarm.value
            await importPrune.value
            await catchUpForecast.value
            await catchUpGaps.value
        }
        return WarmupPlanHandle(
            exchangeRateRefresh: exchangeRateRefresh,
            quotesRefresh: quotesRefresh,
            cashflowForecastRefresh: cashflowForecastRefresh,
            holdingGapBackfill: holdingGapBackfill,
            startupPriceRefreshTimer: startupPriceRefreshTimer,
            settle: settle
        )
    }
}
