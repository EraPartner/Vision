import Foundation
import VisionNativeCore

/// The scheduled entry points of `services/quoteBackfillService.ts` — the half the
/// transaction-triggered `QuoteBackfill` above does not cover: the startup full backfill
/// (`backfillHistoricalAssetQuotes`), the hourly refresh of the open positions
/// (`refreshActiveHoldingQuotes`) and the daily gap-filling backfill (`backfillHoldingGaps`),
/// each over the all-investments holding-window loader and `forEachConcurrent`'s work queue.
///
/// The provider fetch half (`fetchHistoricalPrices`' per-provider historical fetches — the
/// Binance klines pagination, the Yahoo chart, the custom JSON and the Kinesis trendline) is
/// already ported and corpus-pinned as `PricesArea.historicalPoints`, which the per-investment
/// core (`backfillInvestmentQuotes`) calls; these jobs compose it exactly as the TypeScript
/// orchestration does, over the same wall clock the caller passes (the Bun entry points read
/// `Date.now()` themselves — the warmup wiring hands the ported jobs the runtime's clock).
extension QuoteBackfill {
    /// `BACKFILL_CONCURRENCY`: the worker count of the jobs' `forEachConcurrent`.
    static let backfillConcurrency = 4

    /// `HOURLY_LOOKBACK_DAYS`: the hourly refresh's lookback.
    static let hourlyLookbackDays = 7

    /// `GAP_THRESHOLD_DAYS`: a stored series with a larger interior (or edge) date gap is
    /// re-fetched by `backfillHoldingGaps`.
    static let gapThresholdDays = 9

    /// `HISTORY_DAY_MS`.
    static let historyDayMs = 86_400_000.0

    /// `InvestmentHoldingWindows`: one map entry of `getInvestmentsWithHoldingWindows`.
    struct InvestmentWindows: Sendable {
        let id: Int
        let investment: PricesArea.Investment
        let windows: [HoldingWindow]
    }

    /// The outcome of one investment's leg of a job's concurrent walk: the per-investment
    /// counters the TypeScript increments inline, with the failure split the gap walk makes
    /// (a row-contract violation is a data fault that aborts the job, not a per-investment
    /// failure — `error instanceof RowContractError`, the session's decoding error here).
    enum WalkOutcome: Sendable {
        /// `backfillHistoricalAssetQuotes`: `hasHistory` counted into `withHistory`.
        case backed(hasHistory: Bool)
        /// `refreshActiveHoldingQuotes`: one investment's open windows refreshed.
        case refreshed
        /// `backfillHoldingGaps`: no window tripped the threshold.
        case dense
        /// `backfillHoldingGaps`: the threshold tripped; `filled` when the walk added a date.
        case filled(did: Bool)
        /// The investment's own failure (`failed += 1`).
        case failed
        /// A row-contract violation: rethrown by `backfillHoldingGaps` once the walk settles.
        case contractViolation(SQLRowDecodingError)
    }

    // MARK: - Reads

    /// `getInvestmentsWithHoldingWindows`: every priceable investment with its buy, gift,
    /// sell and split legs, walked into its holding windows — only the investments with at least one,
    /// in `i.id` order (the TypeScript map's insertion order). Includes inactive investments.
    static func investmentsWithHoldingWindows(
        _ session: BackendSession
    ) throws -> [InvestmentWindows] {
        let classes = WireValue.array(priceableAssetClasses.map { .string($0) }).jsonText
        let rows = try session.rows(
            """
            SELECT i.id, NULL AS name, NULL AS current_price, i.asset_class, i.currency, \
            i.price_provider, i.price_provider_id, i.symbol, i.price_provider_url, \
            i.price_provider_latest_url, i.price_provider_latest_path, i.price_provider_history_url, \
            i.price_provider_history_path, i.price_provider_history_ts_path, \
            i.price_provider_history_price_path, \
            pt.id AS tx_id, pt.type AS tx_type, pt.date AS tx_date, COALESCE(pt.units, '0') AS tx_units \
            FROM investments i \
            JOIN portfolio_transactions pt ON pt.investment_id = i.id AND pt.type IN ('buy', 'gift', 'sell', 'split') \
            WHERE i.asset_class IN (SELECT value FROM json_each(?)) \
            ORDER BY i.id, pt.date, pt.id
            """,
            [.text(classes)])
        var entries: [(id: Int, investment: PricesArea.Investment, transactions: [HoldingTx])] = []
        for row in rows {
            let id = try row.integerId("id")
            if entries.last?.id != id {
                entries.append((id, try PricesArea.Investment(row), []))
            }
            entries[entries.count - 1].transactions.append(HoldingTx(
                id: try row.integerId("tx_id"), type: try row.text("tx_type"), date: try row.text("tx_date"),
                units: NumberText.fromString(try row.optionalText("tx_units") ?? "0")))
        }
        return entries.compactMap { entry in
            let windows = holdingWindows(entry.transactions)
            guard !windows.isEmpty else { return nil }
            return InvestmentWindows(id: entry.id, investment: entry.investment, windows: windows)
        }
    }

    /// `getStoredPriceDates(investmentId)`: the sorted set of days that already have a stored
    /// close row.
    static func storedPriceDates(
        _ session: BackendSession, _ investment: Int
    ) throws -> [String] {
        try session
            .rows(
                "SELECT price_date AS d FROM asset_price_history WHERE investment_id = ? ORDER BY price_date",
                [.integer(Int64(investment))])
            .map { try $0.text("d") }
    }

    // MARK: - The gap decision

    /// `holdingWindowsNeedBackfill(holdingWindows, storedDates, { thresholdDays, todayUtc })`:
    /// whether any holding window has a consecutive-date gap (window edge to stored date to
    /// window edge) larger than the threshold. An unparseable boundary is not evidence of a
    /// gap — the TypeScript catches the day difference's throw and still advances, as here.
    static func holdingWindowsNeedBackfill(
        _ holdingWindows: [HoldingWindow], _ storedDates: [String],
        thresholdDays: Int = gapThresholdDays, todayUtc: String
    ) -> Bool {
        guard !holdingWindows.isEmpty else { return false }
        let sortedStored = storedDates.sorted()
        for window in holdingWindows {
            let fromDate = window.fromDate
            let toDate = window.toDate ?? todayUtc
            if fromDate.isEmpty || toDate.isEmpty || fromDate > toDate { continue }
            let inWindow = sortedStored.filter { $0 >= fromDate && $0 <= toDate }
            var previous = fromDate
            for boundary in inWindow + [toDate] {
                if let from = epochDay(previous), let to = epochDay(boundary), to - from > thresholdDays {
                    return true
                }
                previous = boundary
            }
        }
        return false
    }

    /// `ymdToEpochDay`, nil where the TypeScript throws: strict `YYYY-MM-DD` whose round trip
    /// reproduces the text (so a normalized day like `2026-02-30` is refused).
    static func epochDay(_ ymd: String) -> Int? {
        let parts = ymd.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
            parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
            parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } })
        else { return nil }
        let number = SnapshotBuilder.dayNumber(ymd)
        guard SnapshotBuilder.civilDay(number) == ymd else { return nil }
        return number
    }

    // MARK: - The concurrent walk

    /// `forEachConcurrent(items, BACKFILL_CONCURRENCY, fn)` over the loader's investments:
    /// at most `backfillConcurrency` legs run at once, each pulling the next investment off
    /// the shared queue, so the walk's answers come back in completion order. Each leg's
    /// failures are its own outcome — the walk itself never throws.
    static func walk(
        _ entries: [InvestmentWindows],
        _ leg: @escaping @Sendable (InvestmentWindows) async -> WalkOutcome
    ) async -> [WalkOutcome] {
        await withTaskGroup(of: WalkOutcome.self) { group in
            var answers: [WalkOutcome] = []
            var next = 0
            while next < entries.count && next < backfillConcurrency {
                let entry = entries[next]
                group.addTask { await leg(entry) }
                next += 1
            }
            while let answer = await group.next() {
                answers.append(answer)
                if next < entries.count {
                    let entry = entries[next]
                    group.addTask { await leg(entry) }
                    next += 1
                }
            }
            return answers
        }
    }

    // MARK: - The scheduled entry points

    /// `backfillHistoricalAssetQuotes`: the startup full backfill — every investment with a
    /// holding window is backfilled (the provider series spike-sanitized and re-saved), then
    /// the stale quotes outside the windows are pruned (the cleanup's own failures only log).
    static func backfillHistoricalAssetQuotes(
        database: BackendDatabase, service: PricesService, now: Double
    ) async throws -> (processed: Int, withHistory: Int, failed: Int) {
        let entries = try await database.run { session in
            try investmentsWithHoldingWindows(session)
        }
        guard !entries.isEmpty else { return (0, 0, 0) }

        let outcomes = await walk(entries) { entry in
            do {
                let hasHistory = try await backfillInvestmentQuotes(
                    entry.investment, entry.windows, force: false, now: now,
                    database: database, service: service)
                return .backed(hasHistory: hasHistory)
            } catch {
                return .failed
            }
        }
        var withHistory = 0
        var failed = 0
        for outcome in outcomes {
            switch outcome {
            case .backed(let hasHistory): if hasHistory { withHistory += 1 }
            case .failed: failed += 1
            case .refreshed, .dense, .filled, .contractViolation: break
            }
        }

        await DiagnosticLog.shared.attempt("stale quote cleanup") {
            try await database.run { session in
                try cleanupStaleQuotes(session, entries, todayUtc: PriceHistory.dateOnly(now) ?? "")
            }
        }
        return (entries.count, withHistory, failed)
    }

    /// `refreshActiveHoldingQuotes`: the hourly lightweight refresh — only the currently-open
    /// windows, only the last `HOURLY_LOOKBACK_DAYS` days.
    static func refreshActiveHoldingQuotes(
        database: BackendDatabase, service: PricesService, now: Double
    ) async throws -> (refreshed: Int, failed: Int) {
        let entries = try await database.run { session in
            try investmentsWithHoldingWindows(session)
        }
        let lookbackMs = now - Double(hourlyLookbackDays) * historyDayMs

        let outcomes = await walk(entries) { entry in
            let openWindows = entry.windows.filter { $0.toDate == nil }
            guard !openWindows.isEmpty else { return .dense }
            do {
                for window in openWindows {
                    let fromMs = max(PriceHistory.noon(window.fromDate), lookbackMs)
                    let raw = try await PricesArea.historicalPoints(
                        entry.investment, from: fromMs, to: now, dbOnly: false, force: false,
                        now: now, database: database, service: service)
                    guard !raw.isEmpty else { continue }
                    let clean = sanitizeIsolatedSpikes(raw)
                    try await database.run { session in
                        guard try PricesArea.isUnchanged(session, entry.investment) else { return }
                        try PricesArea.storePoints(
                            session, entry.investment.id, clean, entry.investment.provider)
                    }
                }
                return .refreshed
            } catch {
                return .failed
            }
        }
        var refreshed = 0
        var failed = 0
        for outcome in outcomes {
            switch outcome {
            case .refreshed: refreshed += 1
            case .failed: failed += 1
            case .backed, .dense, .filled, .contractViolation: break
            }
        }
        return (refreshed, failed)
    }

    /// `backfillHoldingGaps({ thresholdDays })`: the daily gap-filling backfill — every
    /// investment whose stored series has a hole larger than the threshold inside a holding
    /// window is force re-fetched. Idempotent: dense investments are skipped. A row-contract
    /// violation is a data fault and aborts the job (thrown once the walk settles, where the
    /// TypeScript's `forEachConcurrent` rejects); every other per-investment failure is
    /// counted.
    static func backfillHoldingGaps(
        thresholdDays: Int = gapThresholdDays, database: BackendDatabase, service: PricesService,
        now: Double
    ) async throws -> (checked: Int, needed: Int, filled: Int, failed: Int) {
        let entries = try await database.run { session in
            try investmentsWithHoldingWindows(session)
        }
        guard !entries.isEmpty else { return (0, 0, 0, 0) }

        let todayUtc = (try? PriceHistory.dateOnly(now)) ?? ""
        let outcomes = await walk(entries) { entry in
            do {
                let storedDates = try await database.run { session in
                    try storedPriceDates(session, entry.id)
                }
                let before = storedDates.count
                if !holdingWindowsNeedBackfill(
                    entry.windows, storedDates, thresholdDays: thresholdDays, todayUtc: todayUtc)
                {
                    return .dense
                }
                _ = try await backfillInvestmentQuotes(
                    entry.investment, entry.windows, force: true, now: now,
                    database: database, service: service)
                let after = try await database.run { session in
                    try storedPriceDates(session, entry.id).count
                }
                return .filled(did: after > before)
            } catch let error as SQLRowDecodingError {
                return .contractViolation(error)
            } catch {
                return .failed
            }
        }
        var needed = 0
        var filled = 0
        var failed = 0
        var violation: SQLRowDecodingError?
        for outcome in outcomes {
            switch outcome {
            case .filled(let did):
                needed += 1
                if did { filled += 1 }
            case .failed:
                needed += 1
                failed += 1
            case .contractViolation(let error):
                if violation == nil { violation = error }
            case .dense, .backed, .refreshed: break
            }
        }
        if let violation { throw violation }
        return (entries.count, needed, filled, failed)
    }

    // MARK: - Stale quote cleanup

    /// `cleanupStaleQuotes(investmentWindows)`: the batched variant over every walked
    /// investment — one DELETE over the investments' ids and their window bounds, an open
    /// window ending on UTC today. Its failures only log (the callers' `try?`, the
    /// TypeScript's own catch), and it carries no per-investment answers.
    static func cleanupStaleQuotes(
        _ session: BackendSession, _ investments: [InvestmentWindows], todayUtc: String
    ) throws -> Int {
        let invIds = WireValue.array(investments.map { .int($0.id) }).jsonText
        let windows = WireValue.array(investments.flatMap { entry in
            entry.windows.map { window in
                .object(WireObject([
                    ("inv", .int(entry.id)), ("from", .string(window.fromDate)),
                    ("to", .string(window.toDate ?? todayUtc)),
                ]))
            }
        }).jsonText
        return try session.write(
            """
            DELETE FROM asset_price_history AS aph \
             WHERE aph.investment_id IN (SELECT value FROM json_each(?)) \
               AND NOT EXISTS ( \
                 SELECT 1 FROM json_each(?) AS w \
                 WHERE w.value ->> 'inv' = aph.investment_id \
                   AND aph.price_date >= w.value ->> 'from' AND aph.price_date <= w.value ->> 'to' \
               )
            """,
            [.text(invIds), .text(windows)])
    }
}
