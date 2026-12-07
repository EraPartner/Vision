import Foundation

/// The API calls of the Import & export page (apps/frontend/src/lib/api/imports.ts and
/// info.ts), so tests can use a fake.
public protocol ImportService: Sendable {
    /// `getSupportedParsers()`: the built-in bank adapters.
    func supportedAdapters() async throws -> [ImportAdapter]
    /// `listCustomParserConfigs()`.
    func customParsers() async throws -> [OpenAPI.CustomParserConfig]
    /// `createCustomParserConfig(name, config)`.
    func createCustomParser(name: String, config: CSVParserConfig) async throws -> OpenAPI.CustomParserConfig
    /// `updateCustomParserConfig(id, { name, config })`.
    func updateCustomParser(id: CustomParserConfigID, name: String, config: CSVParserConfig) async throws
        -> OpenAPI.CustomParserConfig
    /// `deleteCustomParserConfig(id)`.
    func deleteCustomParser(id: CustomParserConfigID) async throws
    /// The streamed import of a built-in bank: each progress panel (and the final complete or
    /// review-required panel) goes to `onProgress`, in order; a failed run throws
    /// `ImportStreamFailure`.
    func importStream(
        file: ImportFile, bankName: String, onProgress: @escaping @Sendable (ImportProgress) async -> Void
    ) async throws -> ImportOutcome
    /// The one-shot import with a custom parser setup.
    func importCustom(file: ImportFile, bankName: String, config: CSVParserConfig) async throws -> ImportOutcome
    /// `listImportBatches(limit, offset)`.
    func importBatches(limit: Int, offset: Int) async throws -> ImportBatchPage
    /// `rollbackImportBatch(id)`: the number of transactions deleted.
    func rollbackImportBatch(id: ImportBatchID) async throws -> Int
}

/// One page of `GET /api/import/batches`.
public typealias ImportBatchPage = OpenAPIOperations.GetImportBatches.ResponseData

/// The generated client's adapter, parser and batch reads and writes.
extension APIClient {
    public func supportedAdapters() async throws -> [ImportAdapter] {
        try await send(OpenAPIOperations.GetSupportedAdapters()).items
    }

    public func customParsers() async throws -> [OpenAPI.CustomParserConfig] {
        try await send(OpenAPIOperations.GetCustomParsers()).items
    }

    public func createCustomParser(name: String, config: CSVParserConfig) async throws -> OpenAPI.CustomParserConfig {
        try await send(OpenAPIOperations.CreateCustomParser(body: .init(name: name, config: config.payload)))
    }

    public func updateCustomParser(id: CustomParserConfigID, name: String, config: CSVParserConfig) async throws
        -> OpenAPI.CustomParserConfig
    {
        try await send(OpenAPIOperations.UpdateCustomParser(id: id, body: .init(name: name, config: config.payload)))
    }

    public func deleteCustomParser(id: CustomParserConfigID) async throws {
        _ = try await send(OpenAPIOperations.DeleteCustomParser(id: id))
    }

    public func importBatches(limit: Int, offset: Int) async throws -> ImportBatchPage {
        try await send(OpenAPIOperations.GetImportBatches(limit: limit, offset: offset))
    }

    public func rollbackImportBatch(id: ImportBatchID) async throws -> Int {
        try await send(OpenAPIOperations.DeleteImportBatch(id: id)).deleted
    }
}

/// The two bodies of the custom import: `201` with the committed counts
/// (`ImportCsvResult`), or `202` when rows need review (`ImportCsvReviewRequired`), told
/// apart by `requires_review` (`isReviewRequired`).
public struct ImportCsvResponse: Decodable, Equatable, Sendable {
    public let outcome: ImportOutcome

    enum CodingKeys: String, CodingKey {
        case requiresReview = "requires_review"
        case batchId = "batch_id"
        case total, imported, duplicates, errors
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.requiresReview) {
            _ = try container.decode(Bool.self, forKey: .requiresReview)
            outcome = .reviewRequired(batchId: try container.decode(ImportBatchNumericID.self, forKey: .batchId))
            return
        }
        outcome = .completed(
            ImportCompletion(
                total: try container.decode(Int.self, forKey: .total),
                imported: try container.decode(Int.self, forKey: .imported),
                duplicates: try container.decode(Int.self, forKey: .duplicates),
                errors: try container.decode(Int.self, forKey: .errors),
                batchId: try container.decodeIfPresent(ImportBatchNumericID.self, forKey: .batchId)))
    }
}
