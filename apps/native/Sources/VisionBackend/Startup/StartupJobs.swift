import Foundation
import Synchronization

/// The slice of the settings store `createDailyJob` reads and writes, the same shape as
/// `DailyJobStore` of `startup/dailyJobs.ts`: a JSON value per key, an epoch-ms number per
/// checkpoint write. The real store is wired in with the P27 warmup work.
public struct DailyJobStore: Sendable {
    public var get: @Sendable (String) async throws -> WireValue?
    public var set: @Sendable (String, Double) async throws -> Void

    public init(
        get: @escaping @Sendable (String) async throws -> WireValue?,
        set: @escaping @Sendable (String, Double) async throws -> Void,
    ) {
        self.get = get
        self.set = set
    }
}

/// `createDailyJob` of `startup/dailyJobs.ts`: single-instance durable daily work. The
/// checkpoint in the settings store persists the completion time, missed periods coalesce
/// into one run, and failed or incomplete work retries after an hour without advancing the
/// checkpoint. A thrown checkpoint read, run or write is swallowed, as the TypeScript logs it
/// and keeps serving; the settings store and clock are injected, so the parity corpus
/// (`parity/plans/startup.jsonl`) can replay every branch. The store closure guard keeps a
/// startup tick and a timer tick from overlapping, standing in for the JavaScript `running`
/// flag across `await` points.
public final class DailyJob: Sendable {
    /// `DAY_MS` and `RETRY_MS`.
    private static let dayMs: Double = 86_400_000
    private static let retryMs: Double = 3_600_000

    private struct State {
        var running = false
        var retryAfter: Double = 0
    }

    private let run: @Sendable () async throws -> Bool
    private let store: DailyJobStore
    private let now: @Sendable () -> Double
    private let key: String
    private let state = Mutex(State())

    public init(
        name: String,
        run: @escaping @Sendable () async throws -> Bool,
        store: DailyJobStore,
        now: @escaping @Sendable () -> Double,
    ) {
        self.run = run
        self.store = store
        self.now = now
        self.key = "daily_job_\(name)"
    }

    /// One tick of the closure `createDailyJob` returns: check the checkpoint, run the work
    /// when it is due and persist the completion time.
    public func tick() async {
        let proceed = state.withLock { (state: inout State) -> Bool in
            if state.running || now() < state.retryAfter { return false }
            state.running = true
            return true
        }
        guard proceed else { return }
        do {
            let completedAt = try await store.get(key)
            var fresh = false
            if case .number(let at)? = completedAt,
                at.isFinite, at >= 0, at <= now(), now() - at < Self.dayMs
            { fresh = true }
            if !fresh {
                if try await run() {
                    try await store.set(key, now())
                    state.withLock { $0.retryAfter = 0 }
                } else {
                    state.withLock { $0.retryAfter = now() + Self.retryMs }
                }
            }
        } catch {
            state.withLock { $0.retryAfter = now() + Self.retryMs }
        }
        state.withLock { $0.running = false }
    }
}

/// The effects `prepareViewsAfterBackfill` of `startup/prepareViews.ts` runs: the materialized
/// view preparation and the first-launch backfill, the single refresh after both settle, and
/// the callbacks around it. `backfill` answers whether it rewrote the views' inputs (the
/// TypeScript's `skipped`).
public struct PrepareViewsEffects: Sendable {
    public var prepare: @Sendable () async throws -> Void
    public var backfill: @Sendable () async throws -> Bool
    public var refresh: @Sendable () async throws -> Void
    public var backfillFailed: @Sendable (any Error) -> Void
    public var readable: (@Sendable () -> Void)?

    public init(
        prepare: @escaping @Sendable () async throws -> Void,
        backfill: @escaping @Sendable () async throws -> Bool,
        refresh: @escaping @Sendable () async throws -> Void,
        backfillFailed: @escaping @Sendable (any Error) -> Void,
        readable: (@Sendable () -> Void)? = nil,
    ) {
        self.prepare = prepare
        self.backfill = backfill
        self.refresh = refresh
        self.backfillFailed = backfillFailed
        self.readable = readable
    }
}

/// `prepareViewsAfterBackfill` of `startup/prepareViews.ts`: one refresh after both inputs
/// settle, where a rejected backfill still fails loudly through `backfillFailed` and a late
/// backfill that rewrote the views' inputs forces the refresh even when the preparation
/// failed. `readable` fires before that refresh when the views exist and no backfill rewrote
/// their inputs, so callers can serve the previous launch's aggregates meanwhile. The
/// preparation's error is rethrown last, as the JavaScript rethrows `prepared.reason`.
public func prepareViewsAfterBackfill(_ effects: PrepareViewsEffects) async throws {
    let settled = await withTaskGroup(
        of: (Int, Result<Bool, any Error>).self
    ) { group -> [Int: Result<Bool, any Error>] in
        group.addTask { () -> (Int, Result<Bool, any Error>) in
            do { try await effects.prepare(); return (0, .success(false)) } catch { return (0, .failure(error)) }
        }
        group.addTask { () -> (Int, Result<Bool, any Error>) in
            do { return (1, .success(try await effects.backfill())) } catch { return (1, .failure(error)) }
        }
        var collected: [Int: Result<Bool, any Error>] = [:]
        for await (which, result) in group { collected[which] = result }
        return collected
    }
    let prepared = settled[0] ?? .success(false)
    let backfilled = settled[1] ?? .success(true)
    if case .failure(let error) = backfilled { effects.backfillFailed(error) }
    let preparedSucceeded: Bool
    if case .success = prepared { preparedSucceeded = true } else { preparedSucceeded = false }
    let rewritten: Bool
    if case .success(let skipped) = backfilled { rewritten = !skipped } else { rewritten = false }
    if preparedSucceeded && !rewritten { effects.readable?() }
    if preparedSucceeded || rewritten { try await effects.refresh() }
    if case .failure(let error) = prepared { throw error }
}
