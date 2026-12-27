import Foundation
import VisionNativeCore

/// The portfolio performance snapshots of `services/portfolio/snapshotBuilder.ts`
/// (`computeDailySnapshots` and `computeAndStoreSnapshots`): the day walk from the first data
/// date to today, accumulating invested capital and market values per asset class over unit
/// holdings (the per-account partitions, the custody transfer and adjustment legs, the
/// FX-neutral cost-weighted series), the non-unit running states (savings/bond accrual,
/// real-estate appreciation), the inflation compounding, the spike sanitisation, and the
/// atomic replace of `portfolio_performance_snapshots`. The recorded scenarios of
/// `parity/plans/snapshots.jsonl` pin every layer. `SnapshotHistory.swift` keeps the stored
/// history as a whole: these snapshots, then today's value per broker account.
public enum SnapshotBuilder: Sendable {
    /// `FIXED_INCOME_ASSET_CLASSES`.
    static let fixedIncomeClasses: Set<String> = ["savings", "bond"]

    /// `REAL_ESTATE_ASSET_CLASS`.
    static let realEstateClass = "real_estate"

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
        /// The savings, bond and property part of `valueFxNeutral`; not stored.
        var cashValueFxNeutral: Double
        public var stocksEtfsInvested: Double
        public var cryptoInvested: Double
        public var metalsInvested: Double
        public var cumulativeInflation: Double
        public var inflationAdjustedValue: Double
        public var gainLoss: Double
        public var returnPct: Double
        /// Dividends, interest and rent received less fees and taxes paid, since the first day.
        public var netIncome: Double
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

    /// `NonUnitRunningState`: one non-unit investment across the walk, its amounts in the
    /// investment's own currency. The day being valued sets the exchange rate, as it does for the
    /// unit holdings and in the live summary (ADR-074).
    struct NonUnitState: Sendable {
        /// The money in the holding and its recorded value increases, by the live summary's rule.
        private(set) var position: PortfolioCore.CarriedPosition
        var firstBuyDate: String?
        var segmentStart: String?
        var closedPrincipalDays = PrecisionDecimal.zero
        /// The cost-weighted purchase-date rate of the principal, for the FX-neutral value.
        var purchaseRate = FxNeutral(weight: .zero, weightedRate: .zero)

        /// The money put in less the money taken out, each at the rate of its own day.
        private var netDeposits = PrecisionDecimal.zero

        init(assetClass: String) { position = PortfolioCore.CarriedPosition(assetClass: assetClass) }

        /// Recorded interest that has left with a withdrawal: the withdrawal is then its payment, so
        /// it does not count as income a second time.
        var interestTakenOut: PrecisionDecimal {
            position.principalConv.minus(position.realizedGainConv).minus(netDeposits)
        }

        var runningInvested: PrecisionDecimal { position.principal }

        /// Money put in: `converted` is the same amount in the target currency on its own date.
        mutating func add(_ amount: PrecisionDecimal, converted: PrecisionDecimal) {
            position.add(amount, converted: converted)
            netDeposits = netDeposits.plus(converted)
            purchaseRate.weight = purchaseRate.weight.plus(amount)
            purchaseRate.weightedRate = purchaseRate.weightedRate.plus(converted)
        }

        /// Money taken out on `day`: the rest keeps its average purchase rate. More than the money
        /// put in takes the interest up to that day along, as an interest payment does.
        mutating func withdraw(
            _ amount: PrecisionDecimal, converted: PrecisionDecimal, closes: Bool = false, on day: String
        ) {
            let before = runningInvested
            netDeposits = netDeposits.minus(converted)
            let paidOutInterest = position.withdraw(amount, converted: converted, closes: closes)
            let rest = runningInvested
            let factor = rest.gt(.zero) ? (try? rest.dividedBy(before)) ?? .zero : .zero
            purchaseRate.weight = purchaseRate.weight.times(factor)
            purchaseRate.weightedRate = purchaseRate.weightedRate.times(factor)
            if paidOutInterest, segmentStart != nil { restartAccrual(day) }
        }

        /// An interest payment, which resets the accrual clock to match `calculateAccruedInterest`.
        mutating func payInterest(_ amount: PrecisionDecimal, converted: PrecisionDecimal, on day: String) {
            position.credit(interest: amount, converted: converted)
            restartAccrual(day)
        }

        mutating func appreciate(_ amount: PrecisionDecimal) { position.appreciate(amount) }

        private mutating func restartAccrual(_ day: String) {
            segmentStart = day
            closedPrincipalDays = .zero
        }

        /// `closePrincipalSegment`: a principal change from `day` on accrues at the new principal.
        mutating func closePrincipalSegment(_ day: String) {
            guard let segmentStart, day > segmentStart else { return }
            let principal = runningInvested.gt(.zero) ? runningInvested : .zero
            closedPrincipalDays = closedPrincipalDays.plus(
                principal.times(decimal(Double(calendarDaysBetween(segmentStart, day)))))
            self.segmentStart = day
        }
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
        let fees: PrecisionDecimal
        let taxes: PrecisionDecimal
        let incomeRecognitionRole: String?
        let currency: String
        let fxRateToEur: Double?
        let closesPosition: Bool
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
        let closesPosition: Bool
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
