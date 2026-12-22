import Foundation
import VisionNativeCore

/// The portfolio performance snapshots of `services/portfolio/snapshotBuilder.ts`
/// (`computeDailySnapshots` and `computeAndStoreSnapshots`): the day walk from the first data
/// date to today, accumulating invested capital and market values per asset class over unit
/// holdings (the per-account partitions, the custody transfer and adjustment legs, the
/// FX-neutral cost-weighted series), the non-unit running states (savings/bond accrual,
/// real-estate appreciation), the inflation compounding, the spike sanitisation, and the
/// atomic replace of `portfolio_performance_snapshots`. The recorded scenarios of
/// `parity/plans/snapshots.jsonl` pin every layer; the broker-split wrapper of
/// `portfolioPerformanceSnapshotService.ts` (today's `portfolio_broker_snapshots` row over
/// the summary) is the read-side work that follows.
public enum SnapshotBuilder {
    /// `FIXED_INCOME_ASSET_CLASSES`.
    static let fixedIncomeClasses: Set<String> = ["savings", "bond"]

    /// `REAL_ESTATE_ASSET_CLASS`.
    static let realEstateClass = "real_estate"

    /// `NON_UNIT_ASSET_CLASSES`, in the query's parameter order.
    static let nonUnitClasses = ["savings", "bond", "real_estate"]

    /// `SNAPSHOT_SLEEVE_BY_ASSET_CLASS`.
    static let sleeveByAssetClass: [String: String] = [
        "stock": "stocks_etfs",
        "etf": "stocks_etfs",
        "crypto": "crypto",
        "metals": "metals",
    ]

    /// `SNAPSHOT_SLEEVES`.
    static let sleeves = ["stocks_etfs", "crypto", "metals"]

    /// `SnapshotError`: the walk's thrown messages, as the corpus records them.
    public struct SnapshotError: Error, Sendable {
        public let message: String

        public init(_ message: String) {
            self.message = message
        }
    }

    /// `SnapshotRow`: one day's computed snapshot, as the day walk pushes it and the
    /// post-sanitise pass rewrites `gainLoss` / `returnPct` / `inflationAdjustedValue`.
    public struct Row: Sendable {
        public var snapshotDate: String
        public var invested: Double
        public var value: Double
        public var valueFxNeutral: Double
        public var stocksEtfsValue: Double
        public var cryptoValue: Double
        public var metalsValue: Double
        public var cashValue: Double
        public var stocksEtfsInvested: Double
        public var cryptoInvested: Double
        public var metalsInvested: Double
        public var cumulativeInflation: Double
        public var inflationAdjustedValue: Double
        public var gainLoss: Double
        public var returnPct: Double
    }

    /// `ParsedUnitInvestment`: an `investmentsById` value.
    struct UnitInvestment: Sendable {
        let id: Double
        let currency: String
        let currentPrice: Double
        let assetClass: String
    }

    /// `ParsedNonUnitInvestment`: a `nonUnitInvestments` entry.
    struct NonUnitInvestment: Sendable {
        let id: Double
        let currency: String
        let currentPrice: Double
        let interestRate: Double
        let assetClass: String
        let activeFrom: String
    }

    /// `FxNeutralAccumulator`: cost-weighted purchase-date FX (m&#772;), per partition.
    struct FxNeutral: Sendable {
        var weight: PrecisionDecimal
        var weightedRate: PrecisionDecimal
    }

    /// `NonUnitRunningState`: one non-unit investment across the walk.
    struct NonUnitState: Sendable {
        var runningInvested: PrecisionDecimal
        var runningAppreciation: PrecisionDecimal
        var lastInterestDate: String?
        var firstBuyDate: String?
        var segmentStart: String?
        var closedPrincipalDays: PrecisionDecimal
    }

    /// `SnapshotTxEntry`: one replayed transaction of the walk.
    struct TxEntry: Sendable {
        let investmentId: Double
        let id: Double
        let type: String
        let amount: PrecisionDecimal
        let units: PrecisionDecimal
        let accountId: Double?
        let sourceAccountId: Double?
        let destinationAccountId: Double?
        let feeUnits: PrecisionDecimal
        let currency: String
        let fxRateToEur: Double?
    }

    /// One union row of `getRowsForPortfolioMath`, kept raw for the partition projection.
    struct UnionRow: Sendable {
        let id: String
        let investmentId: Double
        let type: String
        let amount: String
        let units: String
        let fees: String
        let taxes: String
        let day: String
        let currency: String
        let fxRateToEur: Double?
        let accountId: Double?
        let sourceAccountId: Double?
        let destinationAccountId: Double?
        let feeUnits: String
        let sourceRecordHash: String?
        /// The adjustment leg's custody columns and the income role, which the TypeScript
        /// hands the custody projection through its `...row` spread.
        let adjustmentKind: String?
        let basisPolicy: String?
        let eligibleSourceRecordHashes: [String?]
        let incomeRecognitionRole: String?
    }

    /// A map keyed by partition, in first-touch order (a TS `Map<account | null, V>`).
    struct OrderedPartitions<Value> {
        private(set) var keys: [Double?] = []
        private var buckets: [Double: Value] = [:]
        private var nullBucket: Value?

        subscript(key: Double?) -> Value? {
            get {
                if let key { return buckets[key] }
                return nullBucket
            }
            set {
                if let key {
                    if buckets[key] == nil { keys.append(key) }
                    buckets[key] = newValue
                } else {
                    if !keys.contains(nil) { keys.append(nil) }
                    nullBucket = newValue
                }
            }
        }

        /// The entries in first-touch order, as `[...map.entries()]` yields them.
        var entries: [(key: Double?, value: Value?)] {
            keys.map { ($0, self[$0]) }
        }
    }
}
