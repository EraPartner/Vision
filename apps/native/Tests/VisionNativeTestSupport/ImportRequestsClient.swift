import Foundation
public import VisionNativeCore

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
