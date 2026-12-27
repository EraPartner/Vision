public import Foundation

/// The split calls of the Split transaction dialog, the bulk Split and `/owes`
/// (apps/frontend/src/lib/api/splits.ts), so tests can use a fake.
public protocol SplitsService: Sendable {
    func repayments(splitId: SplitID) async throws -> [OpenAPI.SplitPayment]
    /// `getSplitsByTransaction(transactionId)`.
    func splits(transactionId: TransactionID) async throws -> [OpenAPI.Split]
    /// `createSplitsBatch(transactionId, splits)`.
    func createSplits(transactionId: TransactionID, shares: [SplitShare]) async throws
    /// `createBulkSplits({ transaction_ids, recipient_id, mode })`.
    func bulkSplit(transactionIds: [TransactionID], recipientId: RecipientID, mode: BulkSplitMode) async throws
        -> OpenAPI.BulkSplitResult
    /// `getOwedSummary(currency)`: the server converts the amounts to `currency` and totals the
    /// outstanding amount (`summary`, ADR-216).
    func owedSummary(currency: CurrencyCode) async throws -> OwedSummaryPage
    /// `getOwedByRecipient(recipientId, currency)`: the open splits and their server total.
    func owed(recipientId: RecipientID, currency: CurrencyCode) async throws -> OwedDetailPage
    /// `exportOwedByRecipientCsv(recipientId)`: the file's bytes.
    func exportOwedCsv(recipientId: RecipientID) async throws -> Data
    /// `recordSplitPayment(splitId, amount)`.
    func recordPayment(splitId: SplitID, amount: Decimal) async throws
    /// `settleSplit(splitId)`.
    func settle(splitId: SplitID) async throws
    /// `settleAllSplitsByRecipient(recipientId)`: `settled_count`.
    func settleAll(recipientId: RecipientID) async throws -> Int
    /// `deleteSplit(splitId)`.
    func deleteSplit(id: SplitID) async throws
    /// `getTransactions({ recipient_group_id, limit, offset, sort_by: "transaction_date",
    /// sort_dir: "desc" })`: the person detail's Recent transactions.
    func recipientTransactions(groupId: RecipientGroupID, offset: Int, limit: Int) async throws -> TransactionPage
}

/// `GET /api/splits/owed`: who owes what, and the total outstanding (`OwedTotals`).
public struct OwedSummaryPage: Equatable, Sendable {
    public let items: [OpenAPI.SplitOwed]
    public let summary: OpenAPI.OwedTotals

    public init(items: [OpenAPI.SplitOwed], summary: OpenAPI.OwedTotals) {
        self.items = items
        self.summary = summary
    }
}

/// `GET /api/splits/owed/{id}`: one person's open splits, and their total outstanding.
public struct OwedDetailPage: Equatable, Sendable {
    public let items: [OpenAPI.SplitOwedDetail]
    public let summary: OpenAPI.OwedTotals

    public init(items: [OpenAPI.SplitOwedDetail], summary: OpenAPI.OwedTotals) {
        self.items = items
        self.summary = summary
    }
}

/// One person's share the Split transaction dialog sends (`SplitCreateInput`).
public struct SplitShare: Equatable, Sendable {
    public let recipientId: RecipientID
    public let amount: Decimal
    /// `note || undefined`: `nil` leaves it out.
    public let note: String?

    public init(recipientId: RecipientID, amount: Decimal, note: String?) {
        self.recipientId = recipientId
        self.amount = amount
        self.note = note
    }
}

/// `BulkSplitMode`: `equal` is 50/50, `full` is 0/100 (the payee owes everything).
public enum BulkSplitMode: String, CaseIterable, Sendable {
    case equal
    case full

    /// `txPage.bulk.splitEqualHint` / `txPage.bulk.splitFullHint`.
    public var hintKey: String { self == .equal ? "txPage.bulk.splitEqualHint" : "txPage.bulk.splitFullHint" }

    /// `splitDialog.equalSplit` / `splitDialog.othersPayAll`.
    public var labelKey: String { self == .equal ? "splitDialog.equalSplit" : "splitDialog.othersPayAll" }
}

extension SplitsService {
    public func repayments(splitId: SplitID) async throws -> [OpenAPI.SplitPayment] {
        throw DomainError.unavailable("Payment history unavailable")
    }
}
