import Foundation
import Synchronization
import VisionNativeCore

/// The app-side wiring of the warmup (the last P27 sub-phase): the real `WarmupEffects` of
/// `startup/warmup.ts`'s `runWarmupTasks` composition, each closure bound to the now-ported
/// service, over the scheduler and daily-job adapters the Bun entry point passes. The two
/// recorded non-ports are documented no-ops here: `warmInfoCaches` warms TTL response caches
/// in front of the Express routes and the in-process backend has no response plane to cache
/// (ADR-270 response-memo decision, as the forecast payload memo), and
/// `clearExchangeRateCache` clears Bun's in-process rate cache, which the Swift backend
/// deliberately keeps none of (`Areas/ExchangeRates.swift`'s port note).
///
/// `BackgroundWork` starts the warmup, once per database file.
public enum WarmupAdapters {
    /// `Date.now()`, as the Bun entry points read it.
    static let systemNow: @Sendable () -> Double = { Date().timeIntervalSince1970 * 1000 }

    // MARK: - The settings-store reads and writes the adapters need

    /// A stored `user_settings` value, `JSON.parse`d as the connection layer reads it.
    static func storedSetting(_ session: BackendSession, _ key: String) throws -> WireValue? {
        guard let row = try session.row("SELECT value FROM user_settings WHERE key = ?", [.text(key)])
        else { return nil }
        return SettingsArea.revive(key: key, try SettingsArea.stored(row))
    }

    /// `settingsRepository.set(key, value)`'s upsert, without the optimistic-concurrency
    /// baseline the interactive route needs (a checkpoint write races no user edit).
    static func upsertSetting(_ session: BackendSession, _ key: String, _ value: WireValue) throws {
        let text = value.jsonText
        _ = try session.write(
            """
            INSERT INTO user_settings (key, value, updated_at) VALUES (?, vision_jsonb(?), NOW()) \
            ON CONFLICT (key) DO UPDATE SET value = vision_jsonb(?), updated_at = NOW()
            """,
            [.text(key), .text(text), .text(text)])
    }

    // MARK: - The daily jobs' settings store

    /// The `settingsRepository` slice `createDailyJob` keeps its checkpoint in
    /// (`DailyJobStore` of `startup/dailyJobs.ts`).
    public static func dailyJobStore(database: BackendDatabase) -> DailyJobStore {
        DailyJobStore(
            get: { key in
                try await database.run { session in try storedSetting(session, key) }
            },
            set: { key, at in
                try await database.run { session in try upsertSetting(session, key, .number(at)) }
            })
    }

    // MARK: - The scheduler

    /// One repeating task the scheduler returns a handle for: the tick runs on a detached
    /// loop, `setInterval`-style, and the handle cancels it.
    final class RepeatingTick: WarmupTimerHandle, Sendable {
        private let task = Mutex<Task<Void, Never>?>(nil)

        func start(_ ms: Double, _ tick: @escaping @Sendable () async -> Void) {
            task.withLock { slot in
                slot = Task {
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds: UInt64(ms * 1_000_000))
                        guard !Task.isCancelled else { break }
                        await tick()
                    }
                }
            }
        }

        func cancel() {
            task.withLock { $0?.cancel() }
        }
    }

    /// `setInterval`/`setTimeout`: repeating and one-shot detached tasks, as the Bun
    /// composition's scheduler passes them.
    public static func scheduler() -> WarmupScheduler {
        WarmupScheduler(
            interval: { name, ms, tick in
                let handle = RepeatingTick()
                handle.start(ms, tick)
                return handle
            },
            timeout: { name, ms, run in
                _ = name
                _ = Task {
                    try? await Task.sleep(nanoseconds: UInt64(ms * 1_000_000))
                    guard !Task.isCancelled else { return }
                    await run()
                }
                return nil
            })
    }

    // MARK: - The network probe and the policy

    /// `hasRoutableNetworkInterface` of `lib/network.ts` over `getifaddrs`: any up,
    /// non-loopback IPv4 address that is not link-local (169.254.x.x), or any such IPv6
    /// address that is not in fe80::/10 (fe[89ab] prefix).
    public static func hasRoutableNetworkInterface() -> Bool {
        var interfacePointer: UnsafeMutablePointer<ifaddrs>? = nil  // lint:allow unsafe-pointer getifaddrs C-interop, freed below
        guard getifaddrs(&interfacePointer) == 0, let first = interfacePointer else { return false }
        defer { freeifaddrs(interfacePointer) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first  // lint:allow unsafe-pointer getifaddrs C-interop, freed below
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            guard let address = current.pointee.ifa_addr else { continue }
            let flags = Int32(current.pointee.ifa_flags)
            guard flags & IFF_UP == IFF_UP, flags & IFF_LOOPBACK != IFF_LOOPBACK else { continue }
            if address.pointee.sa_family == UInt8(AF_INET) {
                let inetAddress = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0 }
                var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                var raw = inetAddress.pointee.sin_addr
                inet_ntop(AF_INET, &raw, &text, socklen_t(INET_ADDRSTRLEN))
                let addressText = String(decoding: text.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if !addressText.hasPrefix("169.254.") { return true }
            } else if address.pointee.sa_family == UInt8(AF_INET6) {
                let inetAddress = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0 }
                var text = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                var raw = inetAddress.pointee.sin6_addr
                inet_ntop(AF_INET6, &raw, &text, socklen_t(INET6_ADDRSTRLEN))
                let addressText = String(decoding: text.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }, as: UTF8.self).lowercased()
                if !addressText.hasPrefix("fe8")
                    && !addressText.hasPrefix("fe9")
                    && !addressText.hasPrefix("fea")
                    && !addressText.hasPrefix("feb")
                { return true }
            }
        }
        return false
    }

    /// `isInternetReachable`: the synthetic-smoke switch, the policy's offline mode, then
    /// the routable-interface probe.
    public static func internetReachable(database: BackendDatabase) async -> Bool {
        if ProcessInfo.processInfo.environment["VISION_SYNTHETIC_SMOKE_OFFLINE"] == "1" {  // lint:allow string-literal-compare the synthetic-smoke switch the TypeScript compares literally
            return false
        }
        if await NetworkPolicy.stored(in: database).offlineMode { return false }
        return hasRoutableNetworkInterface()
    }

    /// `getNetworkPolicy` as the JSON the warmup gates read: the stored policy's fields in
    /// the parsed shape (`offlineMode`, `sources`, `priceRefresh`).
    public static func networkPolicy(database: BackendDatabase) async -> WireObject {
        let policy = await NetworkPolicy.stored(in: database)
        return WireObject([
            ("offlineMode", .bool(policy.offlineMode)),
            (
                "sources",
                .object(WireObject([
                    ("exchangeRates", .bool(policy.exchangeRates)),
                    ("inflation", .bool(policy.inflation)),
                    ("marketData", .bool(policy.marketData)),
                ]))
            ),
            ("priceRefresh", .string(policy.priceRefresh.rawValue)),
        ])
    }

    // MARK: - The materialized-view maintenance (`createMaterializedViews`)

    /// `createMaterializedViews`: fill every empty view table (the previous launch's
    /// aggregates serve until the refresh replaces them) in one transaction, then give the
    /// fresh tables planner statistics — best effort, a failed ANALYZE never fails warmup.
    static func createMaterializedViews(_ session: BackendSession) throws {
        try session.transaction {
            for fill in MaterializedViewRefresher.fills {
                if try session.row("SELECT 1 FROM \(fill.table) LIMIT 1") == nil {
                    _ = try session.rows(fill.sql)
                }
            }
        }
        for fill in MaterializedViewRefresher.fills {
            DiagnosticLog.shared.attempt("view statistics") { try session.rows("ANALYZE \(fill.table)") }
        }
    }

    /// `ensureMaterializedViewIndexes`: the two unique indexes, idempotent, each failure
    /// only logged (the warmup keeps going).
    static func ensureMaterializedViewIndexes(_ session: BackendSession) {
        for view in [
            (index: "idx_mv_monthly_summary", table: "mv_monthly_summary",
                columns: "(month_start, currency, category_id_key)"),
            (index: "idx_mv_category_totals", table: "mv_category_totals", columns: "(category_id, currency)"),
        ] {
            DiagnosticLog.shared.attempt("view indexes") {
                try session.write(
                    "CREATE UNIQUE INDEX IF NOT EXISTS \(view.index) ON \(view.table) \(view.columns)")
            }
        }
    }

    // MARK: - The one-time transfer backfill

    /// `backfillTransfersOnce`: gated by the `transfers_backfilled` settings flag, one
    /// `reconcileTransfers` pass over the existing transactions, then the flag.
    static func backfillTransfersOnce(_ database: BackendDatabase) async throws -> Bool {
        try await database.run { session in
            _ = try TransferReconciliation.reconcile(session)  // at every start: a quit loses the debounced one
            if try session.row(
                "SELECT key FROM user_settings WHERE key = 'transfers_backfilled' LIMIT 1") != nil
            { return true }
            _ = try session.write(
                """
                INSERT INTO user_settings (key, value, updated_at) \
                VALUES ('transfers_backfilled', vision_jsonb('true'), NOW()) \
                ON CONFLICT (key) DO NOTHING
                """)
            return false
        }
    }

    // MARK: - The startup live-price refresh

    /// `refreshInvestmentPricesOnStartup`: the active holdings with a live-price config
    /// split into the immediate refresh and the deferred Kinesis one (a usable stored price
    /// defers), the immediate half refreshed and persisted, the deferred half on a
    /// zero-delay task, exactly the `warmup.ts` entry point's shape.
    static func refreshInvestmentPricesOnStartup(
        database: BackendDatabase, service: PricesService
    ) async throws {
        let all = try await database.run { session in try PricesArea.activeInvestments(session) }
        let toRefresh = all.filter { PricesArea.hasLivePriceRefreshConfig($0) }
        guard !toRefresh.isEmpty else { return }
        let cachedPrices = Dictionary(uniqueKeysWithValues: toRefresh.map { ($0.id, $0.currentPrice ?? 0) })
        var immediate: [PricesArea.Investment] = []
        var deferredKinesis: [PricesArea.Investment] = []
        for investment in toRefresh {
            // `splitStartupPriceRefresh`: a Kinesis holding with a usable stored price defers.
            if investment.providerOrManual == "kinesis",  // lint:allow string-literal-compare the Kinesis deferral
                let stored = investment.currentPrice, Warmup.isValidStoredPrice(.number(stored))
            {
                deferredKinesis.append(investment)
            } else {
                immediate.append(investment)
            }
        }
        if !immediate.isEmpty {
            let now = try await database.run { $0.currentInstant() }
            let prices = await PricesArea.livePricesDetailed(
                immediate, now: Double(now.ms), service: service, database: database,
                cachedPrices: cachedPrices)
            _ = try await PricesArea.storeLivePrices(prices.entries, of: immediate, at: now, database: database)
        }
        guard !deferredKinesis.isEmpty else { return }
        let database = database
        let service = service
        _ = Task {
            do {
                let now = try await database.run { $0.currentInstant() }
                let prices = await PricesArea.livePricesDetailed(
                    deferredKinesis, now: Double(now.ms), service: service, database: database,
                    cachedPrices: [:])
                _ = try await PricesArea.storeLivePrices(
                    prices.entries, of: deferredKinesis, at: now, database: database)
            } catch {
                DiagnosticLog.shared.failure("deferred price refresh", error)
            }
        }
    }

    // MARK: - The effects

    /// The real `WarmupEffects` over the services the rest of the backend uses, and the two
    /// states only the warmup keeps: the inflation cache with its single-flight background
    /// refresh, and the FX fetch caches. A failed effect goes to the log; the warmup itself
    /// degrades and goes on.
    static func effects(services: InProcessBackend.AppDependencies) -> WarmupEffects {
        let database = services.database
        let caches = services.caches
        let priceService = services.prices
        let inflationState = BelgianInflationState()
        let fxState = FxHistoricalCache()
        let inflationFetcher = services.network.fetcher(for: .inflation)
        let ratesFetcher = services.network.fetcher(for: .exchangeRates)
        let inflationDeps = BelgianInflationService.Deps(
            database: database,
            fetcher: inflationFetcher,
            now: systemNow,
            sleep: { ms in try? await Task.sleep(nanoseconds: UInt64(ms * 1_000_000)) },
            networkAllowed: { try await allowed(inflationFetcher) },
            recordProviderSuccess: { provider in
                Task { await ProviderHealth.record(provider, in: database) }  // lint:allow fire-and-forget-task one row write, ends by itself
            },
            recordProviderError: { provider, message in
                Task {  // lint:allow fire-and-forget-task one row write, ends by itself
                    await ProviderHealth.record(
                        provider, failure: BelgianInflationService.InflationError(message), in: database)
                }
            })
        let fxDeps = FxBackfill.Deps(
            database: database,
            fetcher: ratesFetcher,
            now: systemNow,
            networkAllowed: { try await allowed(ratesFetcher) },
            getRepairFlag: {
                guard case .bool(true)? = try await database.run({ session in
                    try storedSetting(session, "fx_full_history_repair_done")
                }) else { return false }
                return true
            },
            setRepairFlag: {
                try await database.run { session in
                    try upsertSetting(session, "fx_full_history_repair_done", .bool(true))
                }
            })
        let effects = WarmupEffects(
            hydrateResearchKeys: { try await services.keys.hydrate() },
            createMaterializedViews: {
                try await database.run { session in try createMaterializedViews(session) }
            },
            ensureMaterializedViewIndexes: {
                try await database.run { session in ensureMaterializedViewIndexes(session) }
            },
            backfillTransfersOnce: { try await backfillTransfersOnce(database) },
            refreshMaterializedViews: { try await services.views.refresh() },
            pruneOldImportBatches: {
                await DiagnosticLog.shared.attempt("import batch pruning") {
                    try await database.run {
                        InterruptedImports.settle($0)
                        SavedAnalysisRuns.settleInterrupted($0)
                        ImportBatchPruning.prune($0)
                    }
                }
            },
            isInternetReachable: { await internetReachable(database: database) },
            getNetworkPolicy: { await networkPolicy(database: database) },
            warmExchangeRateCache: {
                _ = await ExchangeRatesArea.refresh(database: database, fetcher: ratesFetcher)
            },
            clearExchangeRateCache: {
                // Bun's in-process rate cache; the Swift backend keeps none (its port note).
            },
            warmInflationCache: { allowExternal in
                _ = try await BelgianInflationService.warmCache(
                    allowExternal: allowExternal, state: inflationState, deps: inflationDeps)
            },
            clearInflationMemoryCache: {
                inflationState.clear()
            },
            backfillPortfolioHistoricalRates: {
                _ = try await FxBackfill.bringUpToDate(state: fxState, deps: fxDeps)
            },
            sanitizePersistedKinesisHistory: {
                _ = try await database.run { session in
                    _ = try PriceProviders.sanitizePersistedKinesisHistory(session)
                }
            },
            computeAndStoreSnapshots: { try await SnapshotBuilder.refreshHistory(database: database) },
            warmInfoCaches: {
                // A no-op: TTL response caches in front of the Express routes; the in-process
                // backend has no response plane to cache (ADR-270 response-memo decision).
            },
            backfillHistoricalAssetQuotes: {
                let (now, before) = try await database.run { session in
                    (Double(session.currentInstant().ms), try QuoteBasis.stored(session))
                }
                _ = try await QuoteBackfill.backfillHistoricalAssetQuotes(
                    database: database, service: priceService, now: now)
                // Renewed closes change the whole history, which was computed before they came.
                if try await database.run({ session in try QuoteBasis.stored(session) }) != before {
                    services.quotes.snapshots.schedule()
                }
            },
            refreshInvestmentPricesOnStartup: {
                try await refreshInvestmentPricesOnStartup(database: database, service: priceService)
            },
            refreshActiveHoldingQuotes: {
                let now = try await database.run { Double($0.currentInstant().ms) }
                _ = try await QuoteBackfill.refreshActiveHoldingQuotes(
                    database: database, service: priceService, now: now)
                // The holdings' own prices too: "every hour" in Settings means the values the
                // portfolio shows, not only the stored closes behind the charts.
                try await refreshInvestmentPricesOnStartup(database: database, service: priceService)
            },
            backfillHoldingGaps: {
                let now = try await database.run { Double($0.currentInstant().ms) }
                return try await QuoteBackfill.backfillHoldingGaps(
                    database: database, service: priceService, now: now).failed
            },
            refreshCashflowForecastMc: {
                let failed = try await CashflowForecast.refreshNightlyMc(database).failed
                await warmHomeForecast(database: database, caches: caches)
                return failed
            })
        return logged(effects)
    }

    /// `work` with its failure in the diagnostic log.
    private static func log<Value: Sendable>(
        _ name: String, _ work: @escaping @Sendable () async throws -> Value
    ) -> @Sendable () async throws -> Value {
        {
            do {
                return try await work()
            } catch {
                DiagnosticLog.shared.failure("warmup \(name)", error)
                throw error
            }
        }
    }

    /// `effects` with every failure in the diagnostic log: the warmup degrades and goes on, so
    /// the log is the only place that names what did not run.
    private static func logged(_ effects: WarmupEffects) -> WarmupEffects {
        var logged = effects
        logged.hydrateResearchKeys = log("research keys", effects.hydrateResearchKeys)
        logged.createMaterializedViews = log("views", effects.createMaterializedViews)
        logged.ensureMaterializedViewIndexes = log("view indexes", effects.ensureMaterializedViewIndexes)
        logged.backfillTransfersOnce = log("transfer backfill", effects.backfillTransfersOnce)
        logged.refreshMaterializedViews = log("view refresh", effects.refreshMaterializedViews)
        logged.warmExchangeRateCache = log("exchange rates", effects.warmExchangeRateCache)
        logged.warmInflationCache = { allowExternal in
            _ = try await log("inflation") { try await effects.warmInflationCache(allowExternal) }()
        }
        logged.backfillPortfolioHistoricalRates = log("historical rates", effects.backfillPortfolioHistoricalRates)
        logged.sanitizePersistedKinesisHistory = log("Kinesis history", effects.sanitizePersistedKinesisHistory)
        logged.computeAndStoreSnapshots = log("snapshots", effects.computeAndStoreSnapshots)
        logged.backfillHistoricalAssetQuotes = log("quote history", effects.backfillHistoricalAssetQuotes)
        logged.refreshInvestmentPricesOnStartup = log("prices", effects.refreshInvestmentPricesOnStartup)
        logged.refreshActiveHoldingQuotes = log("holding quotes", effects.refreshActiveHoldingQuotes)
        logged.backfillHoldingGaps = log("holding gaps", effects.backfillHoldingGaps)
        logged.refreshCashflowForecastMc = log("cash-flow forecast", effects.refreshCashflowForecastMc)
        return logged
    }

    /// Fills the forecast Home opens with, so its first view of the day reads it from memory: the
    /// nightly rows hold other percentiles and never answer Home (consolidated-95 #33). A failure
    /// leaves the work to Home.
    static func warmHomeForecast(database: BackendDatabase, caches: BackendResponseCaches) async {
        do {
            let exclusions = try await BackendHomeService(database: database, caches: caches)
                .homeExclusions(scope: "dashboard")
            // The first run stores the backtest's accuracy, which is an input of the forecast. The
            // second run is the one Home finds; it costs nothing when the accuracy stayed the same.
            for _ in 0..<2 {
                try await ForecastSimulations.run({ try await database.run($0) }) { session, simulations in
                    let currency = CurrencyCode(rawValue: try AiToolSupport.displayCurrency(nil, session)) ?? .eur
                    let options = BackendHomeService.monthOptions(
                        currency: currency, exclusions: exclusions, options: InsightForecastOptions())
                    _ = try ForecastRoutesArea.methods(
                        session, options: options, caches: caches, simulations: simulations)
                }
            }
        } catch {
            // Home asks for the forecast itself and shows its own failure.
            DiagnosticLog.shared.failure("home forecast warmup", error)
        }
    }

    /// The source's gate as the inflation and FX services read it, in their own error type.
    private static func allowed(_ fetcher: NetworkPolicyFetcher) async throws {
        do {
            try await fetcher.preflight()
        } catch let blocked as NetworkBlockedError {
            throw BelgianInflationService.InflationError(blocked.failureMessage)
        }
    }

    // MARK: - The boot entry

    /// Returns once the warmup settled `materializedViews` (`ready` or `failed`): the
    /// `caches.materializedViews` of `/health/detailed` (`warmupStatus[k] !== "pending"`) that
    /// Electron's first navigation waits for. A failure degrades to the live queries, so it
    /// releases the gate too.
    public static func materializedViewsSettled(
        _ status: WarmupStatusBox, poll: Duration = .milliseconds(50)
    ) async {
        while status["materializedViews"] == nil, !Task.isCancelled {
            try? await Task.sleep(for: poll)
        }
    }

    /// `runWarmupTasks`: the whole composition over the real adapters — the effects, the
    /// Task-backed scheduler and the three daily jobs over the settings-store checkpoint.
    static func startWarmup(
        services: InProcessBackend.AppDependencies, status: WarmupStatusBox
    ) async -> WarmupTasks.WarmupPlanHandle {
        let store = dailyJobStore(database: services.database)
        let now = systemNow
        return await WarmupTasks.run(
            warmupStatus: status,
            effects: effects(services: services),
            scheduler: scheduler(),
            dailyJobs: WarmupDailyJobs(
                priceRefresh: { run in
                    let job = DailyJob(name: "price_refresh", run: run, store: store, now: now)
                    return { await job.tick() }
                },
                cashflowForecast: { run in
                    let job = DailyJob(name: "cashflow_forecast", run: run, store: store, now: now)
                    return { await job.tick() }
                },
                holdingGaps: { run in
                    let job = DailyJob(name: "holding_gaps", run: run, store: store, now: now)
                    return { await job.tick() }
                }))
    }
}
