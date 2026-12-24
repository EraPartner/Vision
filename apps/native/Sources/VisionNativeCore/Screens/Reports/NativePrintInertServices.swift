import Foundation

/// The import, export, attachment and admin services of a frozen print shell: a print renders a
/// snapshot and never asks any of them, so every call fails as an absent backend does.
struct NativePrintInertServices: ImportService, ImportExportService, TransactionAttachmentsService, AdminService,
    DatabaseAdminService
{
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

    func databaseSummary() async throws -> AdminDatabaseSummary { throw APIError.backendUnavailable }
    func providerHealth() async throws -> [OpenAPI.ProviderHealth] { throw APIError.backendUnavailable }
    func probeProvider(_ provider: String) async throws -> OpenAPI.ProbeResult { throw APIError.backendUnavailable }
    func operationMetrics() async throws -> [OperationMetric] { throw APIError.backendUnavailable }

    func databaseStats() async throws -> OpenAPI.DbStats { throw APIError.backendUnavailable }
    func vacuum(table: String?) async throws -> OpenAPI.DbVacuumResult { throw APIError.backendUnavailable }
    func tableSchema(_ table: String) async throws -> OpenAPI.DbEditorTableSchema { throw APIError.backendUnavailable }
    func tableRows(_ table: String, _ query: TableRowsQuery) async throws -> OpenAPI.DbEditorRows {
        throw APIError.backendUnavailable
    }
    func mutateTable(_ table: String, changes: [TableChange], dryRun: Bool) async throws
        -> OpenAPI.DbEditorMutationResult
    {
        throw APIError.backendUnavailable
    }
}
