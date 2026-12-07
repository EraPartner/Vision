public import Foundation
public import VisionNativeCore

/// The native import service of ADR-275: the Import page's `ImportService`,
/// `ImportExportService` and `ImportReviewService` served from the in-process import areas
/// (uploads, parsers, batches, review, commit, the export pipeline and `InfoArea`) — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The upload
/// and body parses take the seam's typed values directly (ADR-276); the SSE stream parse
/// stays for phase 3.
public struct BackendImportsService: Sendable, ImportService, ImportExportService, ImportReviewService {
    private let database: BackendDatabase
    private let views: MaterializedViewRefresher

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, views: dependencies.views)
    }

    init(database: BackendDatabase, views: MaterializedViewRefresher) {
        self.database = database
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
                name: .string(name), config: JSValue(try JSONValue(encoding: config.payload)))
            return try ImportParsersArea.create(session, body).data
                .decode(OpenAPI.CustomParserConfig.self)
        }
    }

    public func updateCustomParser(id: CustomParserConfigID, name: String, config: CSVParserConfig) async throws
        -> OpenAPI.CustomParserConfig
    {
        try await call { session in
            let body = try ImportParsersArea.updateBody(
                name: .string(name), config: JSValue(try JSONValue(encoding: config.payload)))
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
        let run: (outcome: ImportOutcome, panels: [ImportProgress]) = try await call { session in
            var form = MultipartFormData()
            form.append(
                file: "file", filename: file.name, contentType: file.mimeType ?? "application/octet-stream",
                data: file.data)
            form.append("bank_name", bankName)
            let request = try InProcessRequest.make(
                // lint:allow raw-id an OpenAPI operationId, not an entity identifier
                operationId: "importCsvStream", method: .post, template: "/api/import/csv/stream",
                path: "/api/import/csv/stream", body: form.encoded(), headers: ["Content-Type": form.contentType])
            let answer = try ImportUploadsArea.stream(session, request: request, views: views)
            guard let stream = answer.file else {
                throw DomainError.internal("the import stream lost its answer")
            }
            var parser = ServerSentEventParser()
            var events = parser.feed(stream)
            events.append(contentsOf: parser.finish())
            var outcome: ImportOutcome?
            var panels: [ImportProgress] = []
            for event in events {
                guard let next = try ImportStreamEvents.handle(event) else { continue }
                switch next {
                case .progress(let progress):
                    panels.append(progress)
                case .finished(let result, let panel):
                    outcome = result
                    panels.append(panel)
                }
            }
            return (
                outcome ?? .completed(ImportCompletion(total: 0, imported: 0, duplicates: 0, errors: 0)), panels)
        }
        for progress in run.panels {
            await onProgress(progress)
        }
        return run.outcome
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
        try await call { session in
            try Self.deleteBatch(session, id: id, views: views).data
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
        try await call { session in
            _ = try Self.deleteBatch(session, id: batchId, views: views)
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
    private static func deleteBatch(
        _ session: BackendSession, id: ImportBatchID, views: MaterializedViewRefresher
    ) throws -> HandlerResult {
        let result = try ImportBatchesArea.delete(session, id: try ImportBatchesArea.batchInt(id.rawValue))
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

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }
}
