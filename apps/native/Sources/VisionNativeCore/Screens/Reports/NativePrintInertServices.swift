import Foundation

/// The import, export and attachment services of a frozen print shell: a print renders a
/// snapshot and never imports, exports or touches attachments, so every call fails as an
/// absent backend does. These calls left the generated client in ADR-276.
struct NativePrintInertServices: ImportService, ImportExportService, TransactionAttachmentsService {
    func supportedAdapters() async throws -> [ImportAdapter] { throw APIError.backendUnavailable }
    func customParsers() async throws -> [OpenAPI.CustomParserConfig] { throw APIError.backendUnavailable }
    func createCustomParser(name: String, config: CSVParserConfig) async throws -> OpenAPI.CustomParserConfig {
        throw APIError.backendUnavailable
    }
    func updateCustomParser(id: CustomParserConfigID, name: String, config: CSVParserConfig) async throws
        -> OpenAPI.CustomParserConfig
    {
        throw APIError.backendUnavailable
    }
    func deleteCustomParser(id: CustomParserConfigID) async throws { throw APIError.backendUnavailable }
    func importStream(
        file: ImportFile, bankName: String, onProgress: @escaping @Sendable (ImportProgress) async -> Void
    ) async throws -> ImportOutcome {
        throw APIError.backendUnavailable
    }
    func importCustom(file: ImportFile, bankName: String, config: CSVParserConfig) async throws -> ImportOutcome {
        throw APIError.backendUnavailable
    }
    func importBatches(limit: Int, offset: Int) async throws -> ImportBatchPage { throw APIError.backendUnavailable }
    func rollbackImportBatch(id: ImportBatchID) async throws -> Int { throw APIError.backendUnavailable }

    func exportTransactions(_ format: ExportFormat, filters: ExportFilters) async throws -> Data {
        throw APIError.backendUnavailable
    }
    func bankAccountLabels() async throws -> [String] { throw APIError.backendUnavailable }
    func importRecipientsCSV(file: ImportFile, separator: String, encoding: String) async throws -> SimpleImportResult {
        throw APIError.backendUnavailable
    }
    func importCategoriesCSV(file: ImportFile, separator: String, encoding: String) async throws -> SimpleImportResult {
        throw APIError.backendUnavailable
    }

    func attachments(transactionId: TransactionID) async throws -> [OpenAPI.Attachment] {
        throw APIError.backendUnavailable
    }
    func uploadAttachment(transactionId: TransactionID, file: AttachmentUpload) async throws -> OpenAPI.Attachment {
        throw APIError.backendUnavailable
    }
    func downloadAttachment(id: AttachmentID) async throws -> Data { throw APIError.backendUnavailable }
    func deleteAttachment(id: AttachmentID) async throws { throw APIError.backendUnavailable }
}
