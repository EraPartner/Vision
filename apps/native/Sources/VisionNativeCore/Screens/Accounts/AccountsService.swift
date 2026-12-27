public import Foundation

/// The API calls of `/accounts` and `/accounts/:id` (apps/frontend/src/lib/api/accounts.ts,
/// transactions.ts, plannedTransactions.ts and portfolio.ts), so tests can use a fake.
public protocol AccountsService: Sendable {
    /// `getAccounts({ active })`: `"all"` for the hub and the detail, `"true"` for the broker
    /// destinations of Close account and Transfer lots.
    func accounts(active: String) async throws -> [OpenAPI.Account]
    /// Superseded readings, most recently replaced first. Older transports cannot supply them.
    func statementHistory(id: AccountID, currency: CurrencyCode) async throws -> [OpenAPI.Account.StatementBalancesItem]?
    /// The stored opening-balance anchor of one currency, which Set opening balance edits.
    func openingAnchor(id: AccountID, currency: CurrencyCode) async throws -> OpenAPI.Account.StatementBalancesItem?
    /// `getPortfolioSummary({ currency })`: its `byAccount` and `accountTotals` rows
    /// (`getBrokerAccountMetrics`).
    func portfolioAccountRows(currency: CurrencyCode) async throws -> AccountPortfolioSummary
    /// `getAccountTotals(currency)`: converted balances, group subtotals and Net cash,
    /// computed on the server (ADR-216).
    func accountTotals(currency: CurrencyCode) async throws -> OpenAPI.AccountTotals
    /// `getTransactions({ account_id, limit, offset, sort_by: "date", sort_dir: "desc",
    /// include_balance: true })`: one ledger page.
    func ledger(accountId: AccountID, offset: Int, limit: Int) async throws -> AccountLedgerPage
    /// `getPlannedTransactions({ account_id, active: true, is_executed: false, limit: 5000 })`.
    func plannedRows(accountId: AccountID) async throws -> AccountPlannedPage
    /// `createAccount(data)`: the new account's id.
    func createAccount(_ body: OpenAPI.AccountCreate) async throws -> AccountID
    /// `updateAccount(id, data)` with explicit nulls.
    func updateAccount(id: AccountID, patch: AccountPatch) async throws
    /// `deleteAccount(id)`.
    func deleteAccount(id: AccountID) async throws
    /// `setOpeningBalance(id, { balance, date, currency })`: the server's `warning`, if any.
    func setOpeningBalance(id: AccountID, balance: Decimal, date: String, currency: CurrencyCode) async throws -> String?
    /// `setStatementBalance(id, currency, { balance, date })`.
    func setStatementBalance(id: AccountID, currency: CurrencyCode, balance: Decimal, date: String) async throws
    /// Settles the difference with the statement. A reading typed just before is saved in the same
    /// step: both land or neither does.
    func reconcile(id: AccountID, mode: ReconcileMode, currency: CurrencyCode, reading: StatementReading?) async throws
    /// `previewMerge(sourceId, targetId)`.
    func mergePreview(sourceId: AccountID, targetId: AccountID) async throws -> AccountMergePreview
    /// `mergeAccounts(targetId, sourceIds)`: the moved counts.
    func merge(targetId: AccountID, sourceIds: [AccountID]) async throws -> AccountMergeCounts
    /// `closeAccount(id, balanceHandling)`.
    func closeAccount(id: AccountID, balanceHandling: CloseBalanceHandling) async throws
    /// `getAccountPortfolioLotRetagPreview(id)`.
    func lotPreview(accountId: AccountID) async throws -> AccountLotPreview
    /// `bulkRetagPortfolioTransactions({ transaction_ids, from_account_id, to_account_id,
    /// idempotency_key })`: `to_account_id: null` moves the lots to Unassigned.
    func retagLots(_ request: LotRetagRequest) async throws -> LotRetagReceipt
}

extension AccountsService {
    public func statementHistory(
        id: AccountID, currency: CurrencyCode
    ) async throws -> [OpenAPI.Account.StatementBalancesItem]? { nil }

    public func openingAnchor(
        id: AccountID, currency: CurrencyCode
    ) async throws -> OpenAPI.Account.StatementBalancesItem? { nil }
}

/// A balance the user read from a bank statement.
public struct StatementReading: Equatable, Sendable {
    public var balance: Decimal
    /// `YYYY-MM-DD`.
    public var date: String

    public init(balance: Decimal, date: String) {
        self.balance = balance
        self.date = date
    }
}

/// `ReconcileMode`.
public enum ReconcileMode: String, Sendable, CaseIterable {
    case accept
    case adjustment
}

/// `AccountCloseBalanceHandling`: `adjustment` zeroes the residual, `preserve` keeps it.
public enum CloseBalanceHandling: String, Sendable {
    case preserve
    case adjustment
}

/// `AccountMergePreview`, with the server's optional fields read leniently.
public struct AccountMergePreview: Equatable, Sendable {
    public let into: AccountID
    public let source: AccountID
    public let transactions: Int
    public let planned: Int
    public let projectedBalance: Decimal
    public let projectedBalanceCurrency: CurrencyCode?
    public let balanceParts: [OpenAPI.Account.BalancePartsItem]
    public let projectedBalanceIncomplete: Bool
    public let unconvertedCurrencies: [CurrencyCode]
    public let stampsInterleaved: Bool
    /// Both accounts have bank balances, overlapping or not.
    public let balancesOnBoth: Bool
    /// Both accounts hold an opening balance in one currency, which makes the merge refuse.
    public let openingBalancesCollide: Bool
    /// The imported custody history that makes the merge refuse (Astra consolidated C3).
    public let custody: Custody

    public typealias CustodyRecord = OpenAPIOperations.PreviewAccountMerge.ResponseData.CustodyHistory.RecordsItem

    /// Asset adjustments and transfers on the source: their counts and the newest records.
    public struct Custody: Equatable, Sendable {
        public let adjustments: Int
        public let transfers: Int
        public let records: [CustodyRecord]

        public init(adjustments: Int = 0, transfers: Int = 0, records: [CustodyRecord] = []) {
            self.adjustments = adjustments
            self.transfers = transfers
            self.records = records
        }

        public init(_ history: OpenAPIOperations.PreviewAccountMerge.ResponseData.CustodyHistory?) {
            self.init(
                adjustments: history?.adjustments ?? 0, transfers: history?.transfers ?? 0,
                records: history?.records ?? [])
        }

        /// The merge refuses while any custody record references the source.
        public var blocksMerge: Bool { adjustments + transfers > 0 }

        /// Records counted but not listed.
        public var unlisted: Int { max(0, adjustments + transfers - records.count) }
    }

    public init(
        into: AccountID, source: AccountID, transactions: Int, planned: Int, projectedBalance: Decimal,
        projectedBalanceCurrency: CurrencyCode? = nil, balanceParts: [OpenAPI.Account.BalancePartsItem] = [],
        projectedBalanceIncomplete: Bool = false, unconvertedCurrencies: [CurrencyCode] = [], stampsInterleaved: Bool = false,
        balancesOnBoth: Bool = false, openingBalancesCollide: Bool = false, custody: Custody = Custody()
    ) {
        self.into = into
        self.source = source
        self.transactions = transactions
        self.planned = planned
        self.projectedBalance = projectedBalance
        self.projectedBalanceCurrency = projectedBalanceCurrency
        self.balanceParts = balanceParts
        self.projectedBalanceIncomplete = projectedBalanceIncomplete
        self.unconvertedCurrencies = unconvertedCurrencies
        self.stampsInterleaved = stampsInterleaved
        self.balancesOnBoth = balancesOnBoth
        self.openingBalancesCollide = openingBalancesCollide
        self.custody = custody
    }

    /// The server would refuse this merge, whatever the person confirms.
    public var isRefused: Bool { openingBalancesCollide || custody.blocksMerge }

    /// The parts `projectedBalance` leaves out.
    public var excludedParts: [OpenAPI.Account.BalancePartsItem] {
        balanceParts.filter { unconvertedCurrencies.contains($0.currency) }
    }
}

/// `AccountMergeResult.reassigned`: what the receipt notice reports.
public struct AccountMergeCounts: Equatable, Sendable {
    public let transactions: Int
    public let planned: Int

    public init(transactions: Int, planned: Int) {
        self.transactions = transactions
        self.planned = planned
    }
}

/// `AccountPortfolioLotRetagPreview`.
public struct AccountLotPreview: Equatable, Sendable {
    public let accountId: AccountID
    public let eligibleCount: Int
    public let transactionIds: [TransactionID]
    public let limit: Int

    public init(accountId: AccountID, eligibleCount: Int, transactionIds: [TransactionID], limit: Int) {
        self.accountId = accountId
        self.eligibleCount = eligibleCount
        self.transactionIds = transactionIds
        self.limit = limit
    }

    /// `eligible_count > limit`.
    public var isOverLimit: Bool { eligibleCount > limit }

    /// The whole selection is in hand: under the limit and every id listed.
    public var isComplete: Bool { !isOverLimit && transactionIds.count == eligibleCount }
}

/// `PortfolioBrokerRetagRequest`.
public struct LotRetagRequest: Equatable, Sendable, Encodable {
    public let transactionIds: [TransactionID]
    public let fromAccountId: AccountID
    /// `nil` sends `null`: Unassigned.
    public let toAccountId: AccountID?
    public let idempotencyKey: String

    public init(transactionIds: [TransactionID], fromAccountId: AccountID, toAccountId: AccountID?, idempotencyKey: String) {
        self.transactionIds = transactionIds
        self.fromAccountId = fromAccountId
        self.toAccountId = toAccountId
        self.idempotencyKey = idempotencyKey
    }

    enum CodingKeys: String, CodingKey {
        case transactionIds = "transaction_ids"
        case fromAccountId = "from_account_id"
        case toAccountId = "to_account_id"
        case idempotencyKey = "idempotency_key"
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(transactionIds, forKey: .transactionIds)
        try container.encode(fromAccountId, forKey: .fromAccountId)
        if let toAccountId {
            try container.encode(toAccountId, forKey: .toAccountId)
        } else {
            try container.encodeNil(forKey: .toAccountId)
        }
        try container.encode(idempotencyKey, forKey: .idempotencyKey)
    }
}

/// The receipt card of Transfer lots and the moved count of Close account.
public struct LotRetagReceipt: Equatable, Sendable {
    /// `retagMovedCount`: a replayed request moved nothing now, so it reports the selected count.
    public let movedCount: Int

    public init(movedCount: Int) {
        self.movedCount = movedCount
    }
}

extension OpenAPI.PortfolioBrokerRetagReceipt {
    /// `retagMovedCount` in `apps/frontend/src/lib/api/portfolio.ts`.
    public var movedCount: Int { replayed ? selectedCount : changedCount }
}

// MARK: - Hand-written requests

/// `AccountUpdate` as the Edit sheet and Reopen send it (`toAccountPayload(values,
/// "update")`): an absent field is left alone, and an emptied display name or institution
/// is sent as `null` so the server clears it, which the generated body cannot express.
public struct AccountPatch: Equatable, Sendable, Encodable {
    public var name: String?
    /// `.some(nil)` sends `null`.
    public var displayName: String??
    /// `.some(nil)` sends `null`.
    public var institution: String??
    public var currency: CurrencyCode?
    public var type: OpenAPI.AccountUpdate.AccountUpdateType?
    public var owner: OpenAPI.AccountUpdate.Owner?
    public var liquidityClass: OpenAPI.AccountUpdate.LiquidityClass?
    public var taxWrapper: OpenAPI.AccountUpdate.TaxWrapper?
    public var spendable: Bool?
    public var inNetWorth: Bool?
    public var multiCurrencyCash: Bool?
    public var hasCashSleeve: Bool?
    public var isActive: Bool?

    public init() {}

    /// Reopen: `{ is_active: true }`.
    public static var reopen: AccountPatch {
        var patch = AccountPatch()
        patch.isActive = true
        return patch
    }

    enum CodingKeys: String, CodingKey {
        case name
        case displayName = "display_name"
        case institution
        case currency
        case type
        case owner
        case liquidityClass = "liquidity_class"
        case taxWrapper = "tax_wrapper"
        case spendable
        case inNetWorth = "in_net_worth"
        case multiCurrencyCash = "multi_currency_cash"
        case hasCashSleeve = "has_cash_sleeve"
        case isActive = "is_active"
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        try Self.encode(displayName, forKey: .displayName, in: &container)
        try Self.encode(institution, forKey: .institution, in: &container)
        try container.encodeIfPresent(currency, forKey: .currency)
        try container.encodeIfPresent(type, forKey: .type)
        try container.encodeIfPresent(owner, forKey: .owner)
        try container.encodeIfPresent(liquidityClass, forKey: .liquidityClass)
        try container.encodeIfPresent(taxWrapper, forKey: .taxWrapper)
        try container.encodeIfPresent(spendable, forKey: .spendable)
        try container.encodeIfPresent(inNetWorth, forKey: .inNetWorth)
        try container.encodeIfPresent(multiCurrencyCash, forKey: .multiCurrencyCash)
        try container.encodeIfPresent(hasCashSleeve, forKey: .hasCashSleeve)
        try container.encodeIfPresent(isActive, forKey: .isActive)
    }

    /// Absent: nothing; `.some(nil)`: `null`; a value: the value.
    private static func encode(
        _ value: String??, forKey key: CodingKeys, in container: inout KeyedEncodingContainer<CodingKeys>
    ) throws {
        guard let value else { return }
        if let value {
            try container.encode(value, forKey: key)
        } else {
            try container.encodeNil(forKey: key)
        }
    }
}
