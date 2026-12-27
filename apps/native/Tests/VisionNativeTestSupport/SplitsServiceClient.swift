public import Foundation
public import VisionNativeCore

extension APIClient: SplitsService {
    public func repayments(splitId: SplitID) async throws -> [OpenAPI.SplitPayment] {
        try await send(OpenAPIOperations.GetSplitPayments(id: splitId)).items
    }

    public func splits(transactionId: TransactionID) async throws -> [OpenAPI.Split] {
        try await send(OpenAPIOperations.GetSplitsByTransaction(id: transactionId)).items
    }

    public func createSplits(transactionId: TransactionID, shares: [SplitShare]) async throws {
        let rows = shares.map { share in
            OpenAPIOperations.CreateSplitBatch.Body.SplitsItem(
                recipientId: share.recipientId, amount: share.amount, note: share.note)
        }
        _ = try await send(
            OpenAPIOperations.CreateSplitBatch(body: .init(transactionId: transactionId, splits: rows)))
    }

    public func bulkSplit(transactionIds: [TransactionID], recipientId: RecipientID, mode: BulkSplitMode) async throws
        -> OpenAPI.BulkSplitResult
    {
        try await send(
            OpenAPIOperations.CreateBulkSplits(
                body: .init(
                    transactionIds: transactionIds, recipientId: recipientId,
                    mode: OpenAPIOperations.CreateBulkSplits.Body.Mode(rawValue: mode.rawValue))))
    }

    public func owedSummary(currency: CurrencyCode) async throws -> OwedSummaryPage {
        let page = try await send(OpenAPIOperations.GetSplitsOwed(currency: currency))
        return OwedSummaryPage(items: page.items, summary: page.summary)
    }

    public func owed(recipientId: RecipientID, currency: CurrencyCode) async throws -> OwedDetailPage {
        let page = try await send(OpenAPIOperations.GetSplitOwedByRecipient(id: recipientId, currency: currency))
        return OwedDetailPage(items: page.items, summary: page.summary)
    }

    public func exportOwedCsv(recipientId: RecipientID) async throws -> Data {
        try await download(OpenAPIOperations.ExportSplitsOwedCsv(id: recipientId))
    }

    public func recordPayment(splitId: SplitID, amount: Decimal) async throws {
        _ = try await send(OpenAPIOperations.PaySplit(id: splitId, body: .init(amount: amount)))
    }

    public func settle(splitId: SplitID) async throws {
        _ = try await send(OpenAPIOperations.SettleSplit(id: splitId))
    }

    public func settleAll(recipientId: RecipientID) async throws -> Int {
        let answer = try await send(OpenAPIOperations.SettleAllSplitsForRecipient(id: recipientId))
        return answer.objectValue?["settled_count"].flatMap(Self.wholeNumber) ?? 0
    }

    public func deleteSplit(id: SplitID) async throws {
        _ = try await send(OpenAPIOperations.DeleteSplit(id: id))
    }

    public func recipientTransactions(groupId: RecipientGroupID, offset: Int, limit: Int) async throws -> TransactionPage {
        let list = try await send(
            OpenAPIOperations.GetTransactions(
                limit: limit, offset: offset, sortBy: "transaction_date", sortDir: "desc", recipientGroupId: groupId))
        return TransactionPage(items: list.items, total: list.total)
    }

    /// A JSON number as a whole count.
    static func wholeNumber(_ value: JSONValue) -> Int? {
        switch value {
        case .int(let number): return number
        case .double(let number): return number.isFinite ? Int(number) : nil
        default: return nil
        }
    }
}
