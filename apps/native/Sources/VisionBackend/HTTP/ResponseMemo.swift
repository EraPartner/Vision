import Foundation
import Synchronization
import VisionNativeCore

/// `(which connection, how many statements changed data on it, which day)`: the stamp a cached
/// response was filled under (ADR-302). Every data write through the backend's single connection
/// bumps the count, and a reopen (`suspend`, or `resume` onto another file) swaps the identity, so
/// a stamped entry answers only while no write, no reopen and no midnight came after it.
public struct BackendChangeStamp: Sendable, Equatable {
    private let connection: UInt64
    private let changes: Int64
    private let day: String

    init(connection: UInt64, changes: Int64, day: String = "") {
        self.connection = connection
        self.changes = changes
        self.day = day
    }
}

/// One keyed cache of the response caches (ADR-273, ADR-302) over the backend's single serialized
/// connection. A handler runs wholly inside `BackendDatabase.run`, so one handler at a time
/// consults and fills an entry — the actor's serialization is the single-flight deduplication the
/// TypeScript needed a separate in-flight promise for. An entry answers while its stamp has not
/// moved and, when a TTL is given, within it; the caller reads the stamp before the loader runs, so
/// a loader that itself changes data must not be cached with a stamp.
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

    /// The cached value, or the loader's. Only a cache that does not follow writes (the two
    /// detectors' `connectionStamp`) needs a `ttlMs`; a nil `stamp` skips the write check, for a
    /// key (the forecast payload memo's) that already covers the loader's inputs.
    public func resolve(
        key: String, ttlMs: Int64? = nil, nowMs: Int64 = 0, stamp: BackendChangeStamp?,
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
/// figures, the statistics pivots, the investments list and bulk caches of `investmentService.ts`,
/// the recurring-pattern and category-outlier detector memos, and the month forecast's
/// payload memo. One instance per backend, so the entries die with the process that
/// filled them, like the Bun module-scoped caches they port.
public final class BackendResponseCaches: Sendable {
    /// `/portfolio-summary`.
    let portfolioSummary = ResponseMemo<Answer<PortfolioSummaryData>>()
    /// The active holdings' summary behind the portfolio, net-worth and account-total reads.
    let activePortfolio = ResponseMemo<PortfolioSummaryResponse.Result>(maxEntries: 4)
    /// The account rows with their balances, for the account list and the account totals.
    let accountRows = ResponseMemo<[SQLRow]>(maxEntries: 1)
    /// `/portfolio-performance`.
    let performance = ResponseMemo<Answer<PortfolioPerformanceData>>()
    /// `/net-worth`, the unpaged series.
    let netWorth = ResponseMemo<OpenAPI.NetWorthResponse>()
    /// `/api/aggregations/bank-balances`.
    let bankBalances = ResponseMemo<AggregationsArea.Enveloped<HomeBankBalances>>()
    /// The statistics pivots.
    let recipientStatistics = ResponseMemo<AggregationsArea.RecipientStatistics>()
    let recipientPivots = ResponseMemo<AggregationsArea.Enveloped<CustomRecipientPivot>>()
    let tagPivots = ResponseMemo<AggregationsArea.Enveloped<CustomTagPivot>>()
    /// The category pivot's data, for the tax dashboard's call too.
    let categoryPivotData = ResponseMemo<AggregationsArea.Tallied<StatisticsCategoryPivot>>()
    /// The investments list's default request.
    let investmentsList = ResponseMemo<PortfolioPage<PortfolioInvestment>>()
    /// The bulk transactions answer of one composed key.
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
