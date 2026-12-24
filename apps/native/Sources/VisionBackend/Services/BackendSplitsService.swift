public import Foundation
public import VisionNativeCore

/// The native splits service of ADR-275: the screens' `SplitsService` served from the
/// in-process `SplitsArea` (and the transactions list behind the person detail) — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The typed
/// cores of ADR-276 take the screens' values directly; the wire schemas stay on the parity
/// envelope.
public struct BackendSplitsService: SplitsService, Sendable {
    let scope: ServiceScope

    public init(database: BackendDatabase) {
        scope = ServiceScope(database)
    }

    public func splits(transactionId: TransactionID) async throws -> [OpenAPI.Split] {
        try await call { session in
            try SplitsArea.splitsByTransaction(session, transaction: transactionId, page: nil).data
                .decode(OpenAPIOperations.GetSplitsByTransaction.Response.self).items
        }
    }

    public func createSplits(transactionId: TransactionID, shares: [SplitShare]) async throws {
        guard !shares.isEmpty else {
            throw DomainError.validation("Missing required fields: transaction_id, splits[]")
        }
        let prepared = shares.map { share in
            SplitsArea.PreparedSplit(
                recipient: share.recipientId,
                amount: NSDecimalNumber(decimal: share.amount).doubleValue,
                note: share.note)
        }
        try await call { session in
            _ = try SplitsArea.createBatch(session, transaction: transactionId, splits: prepared)
        }
    }

    public func bulkSplit(
        transactionIds: [TransactionID], recipientId: RecipientID, mode: BulkSplitMode
    ) async throws -> OpenAPI.BulkSplitResult {
        try await call { session in
            try SplitsArea.createBulk(
                session, transactions: transactionIds, recipient: recipientId, mode: mode.rawValue, note: nil)
                .data.decode(OpenAPI.BulkSplitResult.self)
        }
    }

    public func owedSummary(currency: CurrencyCode) async throws -> OwedSummaryPage {
        try await call { session in
            let page = try SplitsArea.owedSummaryResult(session, target: currency.rawValue, page: nil).data
                .decode(OpenAPIOperations.GetSplitsOwed.Response.self)
            return OwedSummaryPage(items: page.items, summary: page.summary)
        }
    }

    public func owed(recipientId: RecipientID, currency: CurrencyCode) async throws -> OwedDetailPage {
        try await call { session in
            let page = try SplitsArea.owedByRecipientResult(
                session, recipient: recipientId, target: currency.rawValue, page: nil)
                .data.decode(OpenAPIOperations.GetSplitOwedByRecipient.Response.self)
            return OwedDetailPage(items: page.items, summary: page.summary)
        }
    }

    public func exportOwedCsv(recipientId: RecipientID) async throws -> Data {
        try await call { session in
            guard let file = try SplitsArea.owedExport(session, recipient: recipientId).file else {
                throw DomainError.internal("the owed export wrote no file")
            }
            return file
        }
    }

    public func repayments(splitId: SplitID) async throws -> [OpenAPI.SplitPayment] {
        try await call { session in
            try SplitsArea.payments(session, split: splitId, page: nil).data
                .decode(OpenAPIOperations.GetSplitPayments.Response.self).items
        }
    }

    public func recordPayment(splitId: SplitID, amount: Decimal) async throws {
        try await call { session in
            _ = try SplitsArea.pay(
                session, id: splitId, amount: NSDecimalNumber(decimal: amount).doubleValue, note: nil, paidAt: nil)
        }
    }

    public func settle(splitId: SplitID) async throws {
        try await call { session in
            _ = try SplitsArea.settle(session, id: splitId)
        }
    }

    public func settleAll(recipientId: RecipientID) async throws -> Int {
        try await call { session in
            let answer = try SplitsArea.settleAll(session, recipient: recipientId).data
                .decode(JSONValue.self)
            return answer["settled_count"].flatMap(Self.wholeNumber) ?? 0
        }
    }

    public func deleteSplit(id: SplitID) async throws {
        try await call { session in
            _ = try SplitsArea.delete(session, id: id)
        }
    }

    public func recipientTransactions(
        groupId: RecipientGroupID, offset: Int, limit: Int
    ) async throws -> TransactionPage {
        try await call { session in
            var query = TransactionsArea.ListQuery()
            query.filters.recipientGroupId = RecipientID(rawValue: groupId.rawValue)
            query.limit = IntegralDouble(value: Double(limit))
            query.offset = IntegralDouble(value: Double(offset))
            query.sortBy = "transaction_date"
            query.sortDir = "desc"
            let list = try TransactionsArea.list(session, query).data.decode(OpenAPI.TransactionList.self)
            return TransactionPage(items: list.items, total: list.total)
        }
    }

    // MARK: - The seam's helpers

    static func wholeNumber(_ value: JSONValue?) -> Int? {
        if case .int(let number) = value { return number }
        if case .double(let number) = value { return number.isFinite ? IntegralDouble.saturating(number) : nil }
        return nil
    }
}
