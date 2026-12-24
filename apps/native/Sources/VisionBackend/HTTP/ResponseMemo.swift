import Foundation
import Synchronization
public import VisionNativeCore

/// `(which connection, how many rows its statements changed)`: the write stamp a cached
/// response was filled under (ADR-273). Every data write through the backend's single
/// connection bumps the count, and a reopen (`suspend`, or `resume` onto another file)
/// swaps the identity, so a stamped entry answers only while no write and no reopen
/// happened since it was filled — the single connection's equivalent of the Bun caches'
/// synchronous clears on every mutation funnel.
public struct BackendChangeStamp: Sendable, Equatable {
    private let connection: UInt64
    private let changes: Int64

    init(connection: UInt64, changes: Int64) {
        self.connection = connection
        self.changes = changes
    }
}

/// One keyed TTL cache of the response caches (ADR-273): the port of
/// `services/info/cache.ts`'s caches over the backend's single serialized connection. A
/// handler runs wholly inside `BackendDatabase.run`, so one handler at a time consults and
/// fills an entry — the actor's serialization is the single-flight deduplication the
/// TypeScript needed a separate in-flight promise for. An entry answers while it is within
/// its TTL and, when a stamp is given, the stamp has not moved; the caller reads the stamp
/// before the loader runs, so a loader that itself writes must not be cached with a stamp.
public final class ResponseMemo<Value: Sendable>: Sendable {
    private struct Entry {
        var value: Value
        var expiresAtMs: Int64?
        var stamp: BackendChangeStamp?
    }

    private struct State {
        var entries: [String: Entry] = [:]
        var order: [String] = []
    }

    private let maxEntries: Int
    private let lock = Mutex<State>(State())

    public init(maxEntries: Int = 100) {
        self.maxEntries = maxEntries
    }

    /// The stored keys, oldest first, for tests.
    var storedKeys: [String] { lock.withLock { $0.order } }

    /// The cached value, or the loader's. A `ttlMs` of nil never expires; a nil `stamp`
    /// skips the write check, for a key (the forecast payload memo's) that already covers
    /// the loader's inputs.
    public func resolve(
        key: String, ttlMs: Int64?, nowMs: Int64, stamp: BackendChangeStamp?,
        _ loader: () throws -> Value
    ) rethrows -> Value {
        try lock.withLock { state in
            if let entry = state.entries[key],
                entry.stamp == stamp, entry.expiresAtMs.map({ nowMs < $0 }) ?? true
            {
                return entry.value
            }
            let value = try loader()
            // A stopped read may have been swallowed on the way here (`BackendDatabase.read`).
            if Task.isCancelled { return value }
            state.entries[key] = Entry(value: value, expiresAtMs: ttlMs.map { nowMs + $0 }, stamp: stamp)
            state.order.removeAll { $0 == key }
            state.order.append(key)
            while state.order.count > maxEntries, let oldest = state.order.first {
                state.order.removeFirst()
                state.entries[oldest] = nil
            }
            return value
        }
    }
}

/// The response caches one `InProcessBackend.live` shares (ADR-273): the `/api/info`
/// figure caches of `services/info/cache.ts`, the statistics pivots of
/// `_statisticsCache.ts`, the investments list and bulk caches of `investmentService.ts`,
/// the recurring-pattern and category-outlier detector memos, and the month forecast's
/// payload memo. One instance per backend, so the entries die with the process that
/// filled them, like the Bun module-scoped caches they port.
public final class BackendResponseCaches: Sendable {
    /// `/portfolio-summary` (`PORTFOLIO_SUMMARY_CACHE_TTL_MS`, 1 minute).
    let portfolioSummary = ResponseMemo<Answer<PortfolioSummaryData>>()
    /// The active holdings' summary behind the portfolio, net-worth and account-total reads.
    let activePortfolio = ResponseMemo<PortfolioSummaryResponse.Result>(maxEntries: 4)
    /// The account rows with their balances, for the account list and the account totals.
    let accountRows = ResponseMemo<[SQLRow]>(maxEntries: 1)
    /// `/portfolio-performance` (`PERF_CACHE_TTL_MS`, 5 minutes).
    let performance = ResponseMemo<Answer<PortfolioPerformanceData>>()
    /// `/net-worth` (`NET_WORTH_CACHE_TTL_MS`, 5 minutes), the unpaged series.
    let netWorth = ResponseMemo<OpenAPI.NetWorthResponse>()
    /// `/api/aggregations/bank-balances` (`BANK_BALANCES_CACHE_TTL_MS`, 1 minute).
    let bankBalances = ResponseMemo<AggregationsArea.Enveloped<HomeBankBalances>>()
    /// The statistics pivots (`STATISTICS_CACHE_TTL_MS`, a 5 minute safety net).
    let recipientYears = ResponseMemo<AggregationsArea.Enveloped<StatisticsRecipientYears>>()
    let recipientPivots = ResponseMemo<AggregationsArea.Enveloped<CustomRecipientPivot>>()
    let tagPivots = ResponseMemo<AggregationsArea.Enveloped<CustomTagPivot>>()
    /// The category pivot's data (`STATISTICS_CACHE_TTL_MS`), for the tax dashboard's call too.
    let categoryPivotData = ResponseMemo<AggregationsArea.Tallied<StatisticsCategoryPivot>>()
    /// The investments list's default request (`INVESTMENTS_CACHE_TTL_MS`, 1 minute).
    let investmentsList = ResponseMemo<PortfolioPage<PortfolioInvestment>>()
    /// The bulk transactions answer of one composed key (`bulkTxnCache`, 1 minute).
    let bulkTransactions = ResponseMemo<PortfolioPage<PortfolioTransaction>>()
    /// The recurring-pattern detector's answer (`RECURRING_CACHE_TTL_MS`, 3 minutes),
    /// a single entry like the TypeScript's.
    let recurringPatterns = ResponseMemo<[InfoArea.RecurringPattern]>()
    /// The category-outlier detector's raw pre-suppression findings
    /// (`CATEGORY_OUTLIER_CACHE_TTL_MS`, 3 minutes), a single entry.
    let outlierFindings = ResponseMemo<[InsightsArea.OutlierFinding]>()
    /// The month forecast's payload memo (`PAYLOAD_MEMO_MAX`, 8), keyed by its inputs.
    public let forecastPayload = ResponseMemo<WireObject>(maxEntries: 8)
    /// The rolling forecast's methods, keyed by their inputs: opening the diagnostics adds the
    /// backtest to the forecast already shown.
    let rollingForecastEngine = ResponseMemo<CashflowForecast.EngineOutput>(maxEntries: 2)

    public init() {}
}

/// `statsKeyPart`: an optional numeric-id list as a stable, order-independent key fragment;
/// an empty list and a nil one share one slot.
func statsKeyPart(_ ids: [Int]) -> String {
    ids.isEmpty ? "" : ids.map(String.init).sorted().joined(separator: ",")
}
