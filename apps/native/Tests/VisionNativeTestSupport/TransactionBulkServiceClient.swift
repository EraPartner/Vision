public import Foundation
public import VisionNativeCore

extension APIClient: TransactionBulkService {
    public func bulkUpdate(_ selector: BulkSelector, fields: BulkUpdateFields) async throws -> BulkUpdateResult {
        try await send(TransactionBulkUpdateRequest(selector: selector, fields: fields))
    }

    public func bulkDelete(_ selector: BulkSelector) async throws -> BulkDeleteResult {
        try await send(TransactionBulkDeleteRequest(selector: selector))
    }

    public func bulkExport(_ selector: BulkSelector, format: ExportFormat) async throws -> BulkExportFile {
        let response = try await downloadResponse(TransactionBulkExportRequest(selector: selector, format: format))
        let count = response.headers["x-exported-count"].flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        return BulkExportFile(data: response.body, exportedCount: count.flatMap { $0 >= 0 ? $0 : nil })
    }

    public func bulkTag(ids: [TransactionID], add: [String], remove: [String]) async throws -> OpenAPI.BulkTagResult {
        try await send(
            OpenAPIOperations.BulkTagTransactions(
                body: OpenAPI.BulkTagRequest(transactionIds: ids, addSlugs: add, removeSlugs: remove)))
    }

    public func markTransfer(_ first: TransactionID, _ second: TransactionID) async throws {
        _ = try await send(OpenAPIOperations.MarkTransfer(body: .init(aId: first, bId: second)))
    }

    /// No route writes a transfer as one operation, and three requests could leave half of one.
    /// The app's own service is `BackendTransactionsService`; this client serves the print previews.
    public func createRecipient(name: String) async throws -> CreatedRecipient {
        try await send(OpenAPIOperations.CreateRecipient(body: OpenAPI.RecipientCreate(name: name)))
    }

    /// No route writes a transfer as one operation, and three requests could leave half of one.
    /// The app's own service is `BackendTransactionsService`.
    public func createTransfer(_ transfer: NewTransfer) async throws -> TransferLegs {
        throw DomainError.notReady
    }
}

/// `POST /api/transactions/bulk-update` (operationId `bulkUpdateTransactions`) with a
/// selector: the generated body has no `ids` / `filter` (a `oneOf`).
public struct TransactionBulkUpdateRequest: APIOperation {
    public typealias Response = BulkUpdateResult
    public static let operationId = OpenAPIOperations.BulkUpdateTransactions.operationId
    public static let method = OpenAPIOperations.BulkUpdateTransactions.method
    public static let pathTemplate = OpenAPIOperations.BulkUpdateTransactions.pathTemplate

    public let selector: BulkSelector
    public let fields: BulkUpdateFields

    public init(selector: BulkSelector, fields: BulkUpdateFields) {
        self.selector = selector
        self.fields = fields
    }

    public var path: String { Self.pathTemplate }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(BulkRequestBody(selector: selector, fields: fields))
    }
}

/// `POST /api/transactions/bulk-delete` (operationId `bulkDeleteTransactions`).
public struct TransactionBulkDeleteRequest: APIOperation {
    public typealias Response = BulkDeleteResult
    public static let operationId = OpenAPIOperations.BulkDeleteTransactions.operationId
    public static let method = OpenAPIOperations.BulkDeleteTransactions.method
    public static let pathTemplate = OpenAPIOperations.BulkDeleteTransactions.pathTemplate

    public let selector: BulkSelector

    public init(selector: BulkSelector) {
        self.selector = selector
    }

    public var path: String { Self.pathTemplate }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(BulkRequestBody(selector: selector))
    }
}
