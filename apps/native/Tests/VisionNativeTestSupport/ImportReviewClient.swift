public import Foundation
public import VisionNativeCore

extension APIClient: ImportReviewService {
    public func importPreview(batchId: ImportBatchID) async throws -> ImportPreview {
        try await send(ImportPreviewRequest(batchId: batchId))
    }

    public func overrideImportRow(batchId: ImportBatchID, rowId: ImportStagingRowID, recipientId: RecipientID?) async throws {
        _ = try await send(ImportRowOverrideRequest(batchId: batchId, rowId: rowId, recipientId: recipientId))
    }

    public func overrideImportRowCategory(batchId: ImportBatchID, rowId: ImportStagingRowID, categoryId: CategoryID?) async throws {
        _ = try await send(ImportRowCategoryOverrideRequest(batchId: batchId, rowId: rowId, categoryId: categoryId))
    }

    public func setRecipientDefaultCategory(recipientId: RecipientID, categoryId: CategoryID) async throws {
        _ = try await send(
            OpenAPIOperations.UpdateRecipient(
                id: recipientId, body: OpenAPI.RecipientUpdate(defaultCategoryId: .value(categoryId))))
    }

    public func commitImportBatch(batchId: ImportBatchID) async throws -> ImportCommitResult {
        try await send(ImportCommitRequest(batchId: batchId))
    }

    public func discardImportBatch(batchId: ImportBatchID) async throws {
        _ = try await send(OpenAPIOperations.DeleteImportBatch(id: batchId))
    }

    public func allAccounts() async throws -> [OpenAPI.Account] {
        try await send(OpenAPIOperations.GetAccounts(active: "all")).items
    }
}

/// `GET /api/import/batches/{id}/preview`: the generated operation answers untyped JSON.
public struct ImportPreviewRequest: APIOperation {
    public typealias Response = ImportPreview
    public static let operationId = "previewImportBatch"
    public static let method = HTTPMethod.get
    public static let pathTemplate = "/api/import/batches/{id}/preview"

    public let batchId: ImportBatchID

    public init(batchId: ImportBatchID) {
        self.batchId = batchId
    }

    public var path: String { "/api/import/batches/\(APIPath.segment(batchId.rawValue))/preview" }
}

/// `POST /api/import/batches/{id}/commit`, typed.
public struct ImportCommitRequest: APIOperation {
    public typealias Response = ImportCommitResult
    public static let operationId = "commitImportBatch"
    public static let method = HTTPMethod.post
    public static let pathTemplate = "/api/import/batches/{id}/commit"

    public let batchId: ImportBatchID

    public init(batchId: ImportBatchID) {
        self.batchId = batchId
    }

    public var path: String { "/api/import/batches/\(APIPath.segment(batchId.rawValue))/commit" }
}

/// `POST /api/import/batches/{id}/rows/{rowId}/override` with `{ recipient_id }`: the web
/// sends an explicit `null` to clear, which the generated body (absent keys) drops.
public struct ImportRowOverrideRequest: APIOperation {
    public typealias Response = JSONValue
    public static let operationId = "overrideImportRow"
    public static let method = HTTPMethod.post
    public static let pathTemplate = "/api/import/batches/{id}/rows/{rowId}/override"

    public let batchId: ImportBatchID
    public let rowId: ImportStagingRowID
    public let recipientId: RecipientID?

    public init(batchId: ImportBatchID, rowId: ImportStagingRowID, recipientId: RecipientID?) {
        self.batchId = batchId
        self.rowId = rowId
        self.recipientId = recipientId
    }

    public var path: String {
        "/api/import/batches/\(APIPath.segment(batchId.rawValue))/rows/\(APIPath.segment(rowId.rawValue))/override"
    }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(NullableIdBody(key: "recipient_id", value: recipientId))
    }
}

/// `POST /api/import/batches/{id}/rows/{rowId}/category-override` with `{ category_id }`,
/// `null` included.
public struct ImportRowCategoryOverrideRequest: APIOperation {
    public typealias Response = JSONValue
    public static let operationId = "overrideImportRowCategory"
    public static let method = HTTPMethod.post
    public static let pathTemplate = "/api/import/batches/{id}/rows/{rowId}/category-override"

    public let batchId: ImportBatchID
    public let rowId: ImportStagingRowID
    public let categoryId: CategoryID?

    public init(batchId: ImportBatchID, rowId: ImportStagingRowID, categoryId: CategoryID?) {
        self.batchId = batchId
        self.rowId = rowId
        self.categoryId = categoryId
    }

    public var path: String {
        "/api/import/batches/\(APIPath.segment(batchId.rawValue))/rows/\(APIPath.segment(rowId.rawValue))/category-override"
    }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(NullableIdBody(key: "category_id", value: categoryId))
    }
}

/// `{ "<key>": <id or null> }`.
struct NullableIdBody<Tag: IdentifierTag>: Encodable {
    let key: String
    let value: IntIdentifier<Tag>?

    struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        if let value {
            try container.encode(value, forKey: Key(stringValue: key))
        } else {
            try container.encodeNil(forKey: Key(stringValue: key))
        }
    }
}
