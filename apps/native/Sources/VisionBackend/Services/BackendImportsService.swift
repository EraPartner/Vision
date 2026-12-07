public import Foundation
public import VisionNativeCore

/// The native import service of ADR-275: the Import page's `ImportService`,
/// `ImportExportService` and `ImportReviewService` served from the in-process import areas
/// (uploads, parsers, batches, review, commit, the export pipeline and `InfoArea`) — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The areas'
/// route parsers still read a request value the service builds from typed inputs
/// (`InProcessRequest.make`, ADR-276), until each gets its typed core.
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
            let request = try InProcessRequest.make(OpenAPIOperations.GetSupportedAdapters())
            return try InfoArea.supportedAdapters(session, request: request).data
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
            let request = try InProcessRequest.make(
                OpenAPIOperations.CreateCustomParser(body: .init(name: name, config: config.payload)))
            return try ImportParsersArea.create(session, try ImportParsersArea.createBody(request)).data
                .decode(OpenAPI.CustomParserConfig.self)
        }
    }

    public func updateCustomParser(id: CustomParserConfigID, name: String, config: CSVParserConfig) async throws
        -> OpenAPI.CustomParserConfig
    {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.UpdateCustomParser(id: id, body: .init(name: name, config: config.payload)))
            return try ImportParsersArea.update(
                session, id: try ImportParsersArea.pathId(request), try ImportParsersArea.updateBody(request)
            ).data.decode(OpenAPI.CustomParserConfig.self)
        }
    }

    public func deleteCustomParser(id: CustomParserConfigID) async throws {
        try await call { session in
            let request = try InProcessRequest.make(OpenAPIOperations.DeleteCustomParser(id: id))
            _ = try ImportParsersArea.delete(session, id: try ImportParsersArea.pathId(request))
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
            let request = try InProcessRequest.make(ImportCsvCustomRequest(file: file, bankName: bankName, config: config))
            let form = try ImportUploadsArea.form(request)
            let upload = try ImportUploadsArea.requireFile(try ImportUploadsArea.csvUpload(form.file), stream: false)
            let built = try ImportUploadsArea.buildCustomCsvConfig(form.fields)
            return try ImportUploadsArea.pipelineAnswer {
                let result = try ImportUploadsArea.runPipeline(
                    session, file: upload, adapterName: built.adapterName, customConfig: built.config,
                    filename: upload.originalName, size: upload.size, views: views, onProgress: nil)
                return try ImportUploadsArea.pipelineResult(result)
            }.data.decode(ImportCsvResponse.self).outcome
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
            let request: InProcessRequest
            switch format {
            case .csv:
                request = try InProcessRequest.make(
                    OpenAPIOperations.ExportTransactionsCsv(
                        startDate: filters.startDate?.calendarDay, endDate: filters.endDate?.calendarDay,
                        bankAccounts: filters.bankAccountsParameter, categoryIds: filters.categoryIdsParameter))
            case .json:
                request = try InProcessRequest.make(
                    OpenAPIOperations.ExportTransactionsJson(
                        startDate: filters.startDate?.calendarDay, endDate: filters.endDate?.calendarDay,
                        bankAccounts: filters.bankAccountsParameter, categoryIds: filters.categoryIdsParameter))
            }
            guard let file = try TransactionExportArea.export(
                session, request: request, format: format.rawValue
            ).file else { throw DomainError.internal("the export lost its file answer") }
            return file
        }
    }

    public func bankAccountLabels() async throws -> [String] {
        try await call { session in
            let request = try InProcessRequest.make(OpenAPIOperations.GetInfoBanks())
            return try InfoArea.banks(session, request: request).data
                .decode(OpenAPIOperations.GetInfoBanks.Response.self).items
        }
    }

    public func importRecipientsCSV(file: ImportFile, separator: String, encoding: String) async throws
        -> SimpleImportResult
    {
        try await call { session in
            let request = try InProcessRequest.make(
                ImportRecipientsRequest(file: file, separator: separator, encoding: encoding))
            return try ImportUploadsArea.recipients(session, request: request).data
                .decode(SimpleImportResult.self)
        }
    }

    public func importCategoriesCSV(file: ImportFile, separator: String, encoding: String) async throws
        -> SimpleImportResult
    {
        try await call { session in
            let request = try InProcessRequest.make(
                ImportCategoriesRequest(file: file, separator: separator, encoding: encoding))
            return try ImportUploadsArea.categories(session, request: request).data
                .decode(SimpleImportResult.self)
        }
    }

    // MARK: - ImportReviewService

    public func importPreview(batchId: ImportBatchID) async throws -> ImportPreview {
        try await call { session in
            let request = try InProcessRequest.make(ImportPreviewRequest(batchId: batchId))
            let batch = try ImportBatchesArea.batchId(request)
            guard (try session.row("SELECT id FROM import_batches WHERE id = ?", [.integer(Int64(batch))])) != nil
            else { throw BackendHTTPError.notFound("Import batch \(batch) not found") }
            return try ImportReviewArea.preview(session, batch: batch).data.decode(ImportPreview.self)
        }
    }

    public func overrideImportRow(
        batchId: ImportBatchID, rowId: ImportStagingRowID, recipientId: RecipientID?
    ) async throws {
        try await call { session in
            let request = try InProcessRequest.make(
                ImportRowOverrideRequest(batchId: batchId, rowId: rowId, recipientId: recipientId))
            let ids = try ImportReviewArea.batchRowIds(request)
            let value = try ImportReviewArea.overrideBody(request, field: "recipient_id")
            _ = try ImportReviewArea.override(
                session, batch: ids.batch, row: ids.row, column: "user_override_recipient_id", value: value)
        }
    }

    public func overrideImportRowCategory(
        batchId: ImportBatchID, rowId: ImportStagingRowID, categoryId: CategoryID?
    ) async throws {
        try await call { session in
            let request = try InProcessRequest.make(
                ImportRowCategoryOverrideRequest(batchId: batchId, rowId: rowId, categoryId: categoryId))
            let ids = try ImportReviewArea.batchRowIds(request)
            let value = try ImportReviewArea.overrideBody(request, field: "category_id")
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
            let request = try InProcessRequest.make(
                OpenAPIOperations.UpdateRecipient(
                    id: recipientId, body: OpenAPI.RecipientUpdate(defaultCategoryId: .value(categoryId))))
            let id = try RecipientsArea.pathId(request)
            let body = try RecipientsArea.parse(
                RecipientsArea.updateSchema, try RequestBody.parseJavaScript(request.body))
            guard (try RecipientsArea.update(session, id, RecipientsArea.changes(body))) != nil else {
                throw BackendHTTPError.notFound("Recipient not found")
            }
        }
        views.schedule()
    }

    public func commitImportBatch(batchId: ImportBatchID) async throws -> ImportCommitResult {
        try await call { session in
            let request = try InProcessRequest.make(ImportCommitRequest(batchId: batchId))
            let batch = try ImportBatchesArea.batchId(request)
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
        let request = try InProcessRequest.make(OpenAPIOperations.DeleteImportBatch(id: id))
        let result = try ImportBatchesArea.delete(session, id: try ImportBatchesArea.batchId(request))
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
