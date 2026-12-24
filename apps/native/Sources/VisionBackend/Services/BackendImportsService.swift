public import Foundation
public import VisionNativeCore

/// The native import service of ADR-275: the Import screen's `ImportService`,
/// `ImportExportService` and `ImportReviewService` served from the in-process import areas
/// (uploads, parsers, batches, review, commit, the export pipeline and `InfoArea`) — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The upload
/// and body parses take the seam's typed values directly (ADR-276), and the streamed import
/// reads the run's typed events, not SSE text.
public struct BackendImportsService: Sendable, ImportService, ImportExportService, ImportReviewService {
    let scope: ServiceScope
    private let views: MaterializedViewRefresher

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, views: dependencies.views)
    }

    init(database: BackendDatabase, views: MaterializedViewRefresher) {
        scope = ServiceScope(database)
        self.views = views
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
        // The panels reach the screen while the import runs, in order, and those already sent
        // stay sent when the import then fails (Astra report 9 #25).
        let (panels, continuation) = AsyncStream<ImportProgress>.makeStream()
        let delivery = Task {  // lint:allow fire-and-forget-task awaited below on every path; it ends when the stream finishes
            for await panel in panels { await onProgress(panel) }
        }
        let outcome: ImportOutcome
        do {
            outcome = try await call { session in
                let upload = try ImportUploadsArea.uploadedFile(file)
                guard !bankName.isEmpty else {
                    throw BackendHTTPError.validation("Missing required parameter: bank_name")
                }
                let events = try ImportUploadsArea.streamEvents(
                    session, file: upload, bankName: bankName, views: views,
                    onProgress: { event in
                        if case .progress(let progress) = Self.step(event) { continuation.yield(progress) }
                    })
                var outcome: ImportOutcome?
                for event in events {
                    switch Self.step(event) {
                    case .progress:
                        continue
                    case .finished(let result, let panel):
                        outcome = result
                        continuation.yield(panel)
                    case .failed(let failure):
                        throw failure
                    }
                }
                return outcome ?? .completed(ImportCompletion(total: 0, imported: 0, duplicates: 0, errors: 0))
            }
        } catch {
            continuation.finish()
            await delivery.value
            throw error
        }
        continuation.finish()
        await delivery.value
        return outcome
    }

    public func importCustom(file: ImportFile, bankName: String, config: CSVParserConfig) async throws
        -> ImportOutcome
    {
        try await call { session in
            try ImportUploadsArea.custom(session, file: file, bankName: bankName, config: config, views: views)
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
            try Self.deleteBatch(session, id: id, root: root, views: views).data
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
        views.schedule()
    }

    public func commitImportBatch(batchId: ImportBatchID) async throws -> ImportCommitResult {
        try await call { session in
            let batch = try ImportBatchesArea.batchInt(batchId.rawValue)
            return try ImportCommitArea.commit(session, batch: batch, views: views).data
                .decode(ImportCommitResult.self)
        }
    }

    public func discardImportBatch(batchId: ImportBatchID) async throws {
        let root = await database.attachmentsDirectory
        try await call { session in
            _ = try Self.deleteBatch(session, id: batchId, root: root, views: views)
        }
    }

    public func allAccounts() async throws -> [OpenAPI.Account] {
        try await call { session in
            let page = try AccountsArea.list(session, active: QueryInput.activeOrAll("all"), page: nil)
            return try Self.items(of: page).decode([OpenAPI.Account].self)
        }
    }

    // MARK: - The seam's helpers

    /// `DELETE /batches/:id`: the rollback, its orphan cleanup and its follow-up tail.
    /// What one typed stream event means to the Import card: a progress panel, the
    /// terminal outcome with the panel it leaves, or the failure that ends the run (a
    /// blank detail reads "Import failed").
    enum StreamStep: Equatable {
        case progress(ImportProgress)
        case finished(ImportOutcome, ImportProgress)
        case failed(ImportStreamFailure)
    }

    static func step(_ event: ImportUploadsArea.StreamEvent) -> StreamStep {
        switch event {
        case .progress(let progress, let percent):
            return .progress(
                ImportProgress(
                    phase: ImportPhase(rawValue: progress.phase), current: progress.current, total: progress.total,
                    imported: progress.imported ?? 0, duplicates: progress.duplicates ?? 0,
                    errors: progress.errors ?? 0, percent: percent))
        case .reviewRequired(let batchId, _, _):
            return .finished(
                .reviewRequired(batchId: ImportBatchNumericID(batchId)), ImportProgress(phase: .reviewRequired, percent: 100))
        case .complete(let result):
            let imported = result.imported ?? 0
            let duplicates = result.duplicates ?? 0
            let errors = result.errors ?? 0
            let completion = ImportCompletion(
                total: result.total, imported: imported, duplicates: duplicates, errors: errors,
                batchId: ImportBatchNumericID(result.batchId))
            return .finished(
                .completed(completion),
                ImportProgress(phase: .complete, imported: imported, duplicates: duplicates, errors: errors, percent: 100))
        case .failure(let detail, _):
            let blank = detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return .failed(ImportStreamFailure(detail: blank ? "Import failed" : detail))
        }
    }

    private static func deleteBatch(
        _ session: BackendSession, id: ImportBatchID, root: String?, views: MaterializedViewRefresher
    ) throws -> HandlerResult {
        let result = try ImportBatchesArea.delete(
            session, id: try ImportBatchesArea.batchInt(id.rawValue), root: root)
        let changed = TransactionBulkArea.count(result, "deleted") > 0
            || TransactionBulkArea.count(result, "recipientsRemoved") > 0
        LedgerFollowUps.afterImportRollback(session, changed: changed, views: views)
        return result
    }

    private static func items(of page: HandlerResult) throws -> JSONValue {
        guard let items = page.data.objectValue?["items"] else {
            throw DomainError.internal("the accounts page lost its shape")
        }
        return items
    }
}
