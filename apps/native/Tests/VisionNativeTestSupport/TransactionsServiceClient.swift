public import Foundation
public import VisionNativeCore

extension APIClient: TransactionsService {
    public func transactionPage(_ query: TransactionListQuery, offset: Int) async throws -> TransactionPage {
        let list = try await send(query.operation(offset: offset))
        return TransactionPage(items: list.items, total: list.total)
    }

    public func uncategorisedCount(recipientId: RecipientID?) async throws -> Int {
        try await send(
            OpenAPIOperations.GetTransactions(limit: 1, recipientId: recipientId, active: true, uncategorised: true)
        ).total
    }

    public func transactions(withIds ids: [TransactionID]) async throws -> [OpenAPI.Transaction] {
        var found: [OpenAPI.Transaction] = []
        for id in ids {
            do {
                found.append(try await send(OpenAPIOperations.GetTransaction(id: id)))
            } catch {
                guard case .notFound? = error as? DomainError else { throw error }
            }
        }
        return found
    }

    public func updateTransaction(id: TransactionID, patch: TransactionPatch) async throws -> OpenAPI.Transaction {
        try await send(TransactionPatchRequest(id: id, patch: patch))
    }

    public func createTransaction(_ body: OpenAPI.TransactionCreate) async throws -> OpenAPI.Transaction {
        try await send(OpenAPIOperations.CreateTransaction(body: body))
    }

    public func deleteTransaction(id: TransactionID) async throws -> TransactionRestore {
        _ = try await send(OpenAPIOperations.DeleteTransaction(id: id))
        return { throw DomainError.notReady }
    }

    public func categorizeUncategorised(recipientId: RecipientID, categoryId: CategoryID, expectedCount: Int) async throws
        -> BulkUpdateResult
    {
        try await send(
            TransactionBulkCategoryRequest(recipientId: recipientId, categoryId: categoryId, expectedCount: expectedCount))
    }

    public func exportFilteredTransactions(_ format: ExportFormat, query: TransactionExportQuery) async throws -> Data {
        switch format {
        case .csv: return try await download(query.csv)
        case .json: return try await download(query.json)
        }
    }
}

/// The generated client's attachment reads and deletes; uploads go through the native
/// transactions service.
extension APIClient {
    public func attachments(transactionId: TransactionID) async throws -> [OpenAPI.Attachment] {
        try await send(OpenAPIOperations.GetTransactionAttachments(id: transactionId)).items
    }

    public func downloadAttachment(id: AttachmentID) async throws -> Data {
        try await download(OpenAPIOperations.DownloadAttachment(id: id), fallbackMessage: "Download failed")
    }

    public func deleteAttachment(id: AttachmentID) async throws {
        _ = try await send(OpenAPIOperations.DeleteAttachment(id: id))
    }
}

/// `PATCH /api/transactions/{id}` (operationId `updateTransaction`) with `TransactionPatch`.
public struct TransactionPatchRequest: APIOperation {
    public typealias Response = OpenAPI.Transaction
    public static let operationId = OpenAPIOperations.UpdateTransaction.operationId
    public static let method = OpenAPIOperations.UpdateTransaction.method
    public static let pathTemplate = OpenAPIOperations.UpdateTransaction.pathTemplate

    public var id: TransactionID
    public var patch: TransactionPatch

    public init(id: TransactionID, patch: TransactionPatch) {
        self.id = id
        self.patch = patch
    }

    public var path: String { OpenAPIOperations.UpdateTransaction(id: id, body: OpenAPI.TransactionUpdate()).path }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(patch)
    }
}
