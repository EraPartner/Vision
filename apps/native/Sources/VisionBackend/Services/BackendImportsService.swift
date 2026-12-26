public import Foundation
public import VisionNativeCore

/// The native import service of ADR-275: the Import screen's `ImportService`,
/// `ImportExportService` and `ImportReviewService` served from the in-process import areas
/// (uploads, parsers, batches, review, commit, the export pipeline and `InfoArea`) — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The upload
/// and body parses take the seam's typed values directly (ADR-276), and a running import
/// reports its panels as it goes (`ImportRunPanels`).
public struct BackendImportsService: Sendable, ImportService, ImportExportService, ImportReviewService {
    let scope: ServiceScope
    private let followUps: LedgerFollowUps

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, followUps: dependencies.followUps)
    }

    init(database: BackendDatabase, followUps: LedgerFollowUps) {
        scope = ServiceScope(database)
        self.followUps = followUps
    }

    // MARK: - ImportService

    public func supportedAdapters() async throws -> [ImportAdapter] {
        try await call { session in
            try InfoArea.supportedAdapters(session).data
                .decode(OpenAPIOperations.GetSupportedAdapters.Response.self).items
        }
    }

    public func customParsers() async throws -> [OpenAPI.CustomParserConfig] {
        try await call { session in
            try ImportParsersArea.list(session).data
                .decode(OpenAPIOperations.GetCustomParsers.Response.self).items
        }
    }

    public func createCustomParser(name: String, config: CSVParserConfig) async throws -> OpenAPI.CustomParserConfig {
        try await call { session in
            let body = try ImportParsersArea.createBody(
                name: .string(name), config: WireValue(try JSONValue(encoding: config.payload)))
            return try ImportParsersArea.create(session, body).data
                .decode(OpenAPI.CustomParserConfig.self)
        }
    }

    public func updateCustomParser(id: CustomParserConfigID, name: String, config: CSVParserConfig) async throws
        -> OpenAPI.CustomParserConfig
    {
        try await call { session in
            let body = try ImportParsersArea.updateBody(
                name: .string(name), config: WireValue(try JSONValue(encoding: config.payload)))
            return try ImportParsersArea.update(session, id: id.rawValue, body)
                .data.decode(OpenAPI.CustomParserConfig.self)
        }
    }

    public func deleteCustomParser(id: CustomParserConfigID) async throws {
        try await call { session in
            _ = try ImportParsersArea.delete(session, id: id.rawValue)
        }
    }

    public func importStream(
        file: ImportFile, bankName: String, onProgress: @escaping @Sendable (ImportProgress) async -> Void
    ) async throws -> ImportOutcome {
        try await ImportRunPanels.deliver(to: onProgress) { report in
            let (outcome, panel) = try await call { session in
                let upload = try ImportUploadsArea.uploadedFile(file)
                guard !bankName.isEmpty else {
                    throw BackendHTTPError.validation("Missing required parameter: bank_name")
                }
                return Self.ending(
                    try ImportUploadsArea.runPipeline(
                        session, file: upload, adapterName: bankName, customConfig: nil,
                        filename: upload.originalName, size: upload.size, followUps: followUps,
                        onProgress: { report(ImportRunPanels.panel($0)) }))
            }
            report(panel)
            return outcome
        }
    }

    public func importCustom(file: ImportFile, bankName: String, config: CSVParserConfig) async throws
        -> ImportOutcome
    {
        try await call { session in
            try ImportUploadsArea.custom(
                session, file: file, bankName: bankName, config: config, followUps: followUps)
                .data.decode(ImportCsvResponse.self).outcome
        }
    }

    public func importBatches(limit: Int, offset: Int) async throws -> ImportBatchPage {
        try await call { session in
            try ImportBatchesArea.list(session, limit: Double(limit), offset: Double(offset)).data
                .decode(ImportBatchPage.self)
        }
    }

    public func rollbackImportBatch(id: ImportBatchID) async throws -> Int {
        let root = await database.attachmentsDirectory
        return try await call { session in
            try ImportBatchesArea.rollback(session, id: try ImportBatchesArea.batchInt(id.rawValue), root: root).data
                .decode(OpenAPIOperations.DeleteImportBatch.Response.self).deleted
        }
    }

    // MARK: - ImportExportService

    public func exportTransactions(_ format: ExportFormat, filters: ExportFilters) async throws -> Data {
        try await call { session in
            let selection = TransactionExportArea.exportSelection(
                startDate: filters.startDate?.ymd, endDate: filters.endDate?.ymd,
                bankAccounts: filters.bankAccounts, categoryIds: filters.categoryIds.map(\.rawValue))
            guard let file = try TransactionExportArea.export(
                session, selection: selection, includeBalance: false, format: format.rawValue
            ).file else { throw DomainError.internal("the export lost its file answer") }
            return file
        }
    }

    public func bankAccountLabels() async throws -> [String] {
        try await call { session in
            try InfoArea.banks(session).data
                .decode(OpenAPIOperations.GetInfoBanks.Response.self).items
        }
    }

    public func importRecipientsCSV(file: ImportFile, separator: String, encoding: String) async throws
        -> SimpleImportResult
    {
        try await call { session in
            let upload = try ImportUploadsArea.uploadedFile(file)
            return try ImportUploadsArea.recipients(
                session, file: upload, separator: separator, encoding: encoding)
                .data.decode(SimpleImportResult.self)
        }
    }

    public func importCategoriesCSV(file: ImportFile, separator: String, encoding: String) async throws
        -> SimpleImportResult
    {
        try await call { session in
            let upload = try ImportUploadsArea.uploadedFile(file)
            return try ImportUploadsArea.categories(
                session, file: upload, separator: separator, encoding: encoding)
                .data.decode(SimpleImportResult.self)
        }
    }

    // MARK: - ImportReviewService

    public func importPreview(batchId: ImportBatchID) async throws -> ImportPreview {
        try await call { session in
            let batch = try ImportBatchesArea.batchInt(batchId.rawValue)
            guard (try session.row("SELECT id FROM import_batches WHERE id = ?", [.integer(Int64(batch))])) != nil
            else { throw BackendHTTPError.notFound("Import batch \(batch) not found") }
            return try ImportReviewArea.preview(session, batch: batch).data.decode(ImportPreview.self)
        }
    }

    public func overrideImportRow(
        batchId: ImportBatchID, rowId: ImportStagingRowID, recipientId: RecipientID?
    ) async throws {
        try await call { session in
            let ids = try ImportReviewArea.batchRowIds(batch: batchId.rawValue, row: rowId.rawValue)
            _ = try ImportReviewArea.override(
                session, batch: ids.batch, row: ids.row, column: "user_override_recipient_id",
                value: recipientId?.rawValue)
        }
    }

    public func overrideImportRowCategory(
        batchId: ImportBatchID, rowId: ImportStagingRowID, categoryId: CategoryID?
    ) async throws {
        try await call { session in
            let ids = try ImportReviewArea.batchRowIds(batch: batchId.rawValue, row: rowId.rawValue)
            let value = categoryId?.rawValue
            if let value {
                guard (try session.row(
                    "SELECT id FROM categories WHERE id = ?", [.integer(Int64(value))])) != nil
                else { throw BackendHTTPError.validation("Category \(value) not found") }
            }
            _ = try ImportReviewArea.override(
                session, batch: ids.batch, row: ids.row, column: "override_category_id", value: value)
        }
    }

    public func setRecipientDefaultCategory(recipientId: RecipientID, categoryId: CategoryID) async throws {
        try await call { session in
            var patch = PayeePatch()
            patch.defaultCategoryId = .some(categoryId)
            guard (try RecipientsArea.update(session, recipientId, try RecipientsArea.changes(patch))) != nil else {
                throw BackendHTTPError.notFound("Recipient not found")
            }
        }
    }

    public func commitImportBatch(batchId: ImportBatchID) async throws -> ImportCommitResult {
        try await call { session in
            let batch = try ImportBatchesArea.batchInt(batchId.rawValue)
            return try ImportCommitArea.commit(session, batch: batch, followUps: followUps).data
                .decode(ImportCommitResult.self)
        }
    }

    public func discardImportBatch(batchId: ImportBatchID) async throws {
        let root = await database.attachmentsDirectory
        try await call { session in
            _ = try ImportBatchesArea.rollback(
                session, id: try ImportBatchesArea.batchInt(batchId.rawValue), root: root)
        }
    }

    public func allAccounts() async throws -> [OpenAPI.Account] {
        try await call { session in
            let page = try AccountsArea.list(session, active: QueryInput.activeOrAll("all"), page: nil)
            return try Self.items(of: page).decode([OpenAPI.Account].self)
        }
    }

    // MARK: - The seam's helpers

    /// How a run ended, for the screen, and the panel it leaves.
    static func ending(_ result: ImportUploadsArea.PipelineResult) -> (ImportOutcome, ImportProgress) {
        let batchId = ImportBatchNumericID(result.batchId)
        guard !result.requiresReview else {
            return (.reviewRequired(batchId: batchId), ImportProgress(phase: .reviewRequired, percent: 100))
        }
        let imported = result.imported ?? 0
        let duplicates = result.duplicates ?? 0
        let errors = result.errors ?? 0
        return (
            .completed(
                ImportCompletion(
                    total: result.total, imported: imported, duplicates: duplicates, errors: errors, batchId: batchId)),
            ImportProgress(phase: .complete, imported: imported, duplicates: duplicates, errors: errors, percent: 100)
        )
    }

    private static func items(of page: HandlerResult) throws -> JSONValue {
        guard let items = page.data.objectValue?["items"] else {
            throw DomainError.internal("the accounts page lost its shape")
        }
        return items
    }
}
