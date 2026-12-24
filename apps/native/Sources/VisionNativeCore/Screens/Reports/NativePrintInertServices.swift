import Foundation

/// The import, export, attachment and admin services of a frozen print shell: a print renders a
/// snapshot and never asks any of them, so every call fails as an absent backend does.
struct NativePrintInertServices: ImportService, ImportExportService, TransactionAttachmentsService, AdminService,
    DatabaseAdminService
{
    func supportedAdapters() async throws -> [ImportAdapter] { throw DomainError.notReady }
    func customParsers() async throws -> [OpenAPI.CustomParserConfig] { throw DomainError.notReady }
    func createCustomParser(name: String, config: CSVParserConfig) async throws -> OpenAPI.CustomParserConfig {
        throw DomainError.notReady
    }
    func updateCustomParser(id: CustomParserConfigID, name: String, config: CSVParserConfig) async throws
        -> OpenAPI.CustomParserConfig
    {
        throw DomainError.notReady
    }
    func deleteCustomParser(id: CustomParserConfigID) async throws { throw DomainError.notReady }
    func importStream(
        file: ImportFile, bankName: String, onProgress: @escaping @Sendable (ImportProgress) async -> Void
    ) async throws -> ImportOutcome {
        throw DomainError.notReady
    }
    func importCustom(file: ImportFile, bankName: String, config: CSVParserConfig) async throws -> ImportOutcome {
        throw DomainError.notReady
    }
    func importBatches(limit: Int, offset: Int) async throws -> ImportBatchPage { throw DomainError.notReady }
    func rollbackImportBatch(id: ImportBatchID) async throws -> Int { throw DomainError.notReady }

    func exportTransactions(_ format: ExportFormat, filters: ExportFilters) async throws -> Data {
        throw DomainError.notReady
    }
    func bankAccountLabels() async throws -> [String] { throw DomainError.notReady }
    func importRecipientsCSV(file: ImportFile, separator: String, encoding: String) async throws -> SimpleImportResult {
        throw DomainError.notReady
    }
    func importCategoriesCSV(file: ImportFile, separator: String, encoding: String) async throws -> SimpleImportResult {
        throw DomainError.notReady
    }

    func attachments(transactionId: TransactionID) async throws -> [OpenAPI.Attachment] {
        throw DomainError.notReady
    }
    func uploadAttachment(transactionId: TransactionID, file: AttachmentUpload) async throws -> OpenAPI.Attachment {
        throw DomainError.notReady
    }
    func downloadAttachment(id: AttachmentID) async throws -> Data { throw DomainError.notReady }
    func deleteAttachment(id: AttachmentID) async throws { throw DomainError.notReady }

    func databaseSummary() async throws -> AdminDatabaseSummary { throw DomainError.notReady }
    func providerHealth() async throws -> [OpenAPI.ProviderHealth] { throw DomainError.notReady }
    func probeProvider(_ provider: String) async throws -> OpenAPI.ProbeResult { throw DomainError.notReady }
    func operationMetrics() async throws -> [OperationMetric] { throw DomainError.notReady }

    func databaseStats() async throws -> OpenAPI.DbStats { throw DomainError.notReady }
    func vacuum(table: String?) async throws -> OpenAPI.DbVacuumResult { throw DomainError.notReady }
    func tableSchema(_ table: String) async throws -> OpenAPI.DbEditorTableSchema { throw DomainError.notReady }
    func tableRows(_ table: String, _ query: TableRowsQuery) async throws -> OpenAPI.DbEditorRows {
        throw DomainError.notReady
    }
    func mutateTable(_ table: String, changes: [TableChange], dryRun: Bool) async throws
        -> OpenAPI.DbEditorMutationResult
    {
        throw DomainError.notReady
    }
}
