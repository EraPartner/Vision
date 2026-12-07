public import Foundation
public import VisionNativeCore

/// The native transactions service of ADR-275: the screens' `TransactionsService`,
/// `TransactionBulkService` and `TransactionAttachmentsService` served from the in-process
/// areas — the pages and mutations of `TransactionsArea`, the bulk actions, the transfer mark,
/// the exports and the attachments — Swift values in and out, `DomainError` failures, no
/// envelope, no path, no status. The mutations schedule the routes' reconcile and view
/// refills; the areas' route parsers still read a request value the service builds from
/// typed inputs (`InProcessRequest.make`, ADR-276), until each gets its typed core.
public struct BackendTransactionsService: Sendable, TransactionsService, TransactionBulkService,
    TransactionAttachmentsService {
    private let database: BackendDatabase
    private let followUps: LedgerFollowUps
    private let views: MaterializedViewRefresher

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(
            database: dependencies.database, followUps: dependencies.followUps, views: dependencies.views)
    }

    init(database: BackendDatabase, followUps: LedgerFollowUps, views: MaterializedViewRefresher) {
        self.database = database
        self.followUps = followUps
        self.views = views
    }

    // MARK: - TransactionsService

    public func transactionPage(_ query: TransactionListQuery, offset: Int) async throws -> TransactionPage {
        try await call { session in
            let request = try InProcessRequest.make(query.operation(offset: offset))
            let list = try TransactionsArea.list(session, try TransactionsArea.listQuery(request)).data
                .decode(OpenAPI.TransactionList.self)
            return TransactionPage(items: list.items, total: list.total)
        }
    }

    public func uncategorisedCount(recipientId: RecipientID?) async throws -> Int {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.GetTransactions(
                    limit: 1, recipientId: recipientId, active: true, uncategorised: true))
            return try TransactionsArea.list(session, try TransactionsArea.listQuery(request)).data
                .decode(OpenAPI.TransactionList.self).total
        }
    }

    public func updateTransaction(id: TransactionID, patch: TransactionPatch) async throws -> OpenAPI.Transaction {
        let updated = try await call { session in
            let request = try InProcessRequest.make(TransactionPatchRequest(id: id, patch: patch))
            return try TransactionsArea.update(session, id: id, request: request).data
                .decode(OpenAPI.Transaction.self)
        }
        followUps.scheduleReconcile()
        return updated
    }

    public func createTransaction(_ body: OpenAPI.TransactionCreate) async throws -> OpenAPI.Transaction {
        let created = try await call { session in
            let request = try InProcessRequest.make(OpenAPIOperations.CreateTransaction(body: body))
            return try TransactionsArea.create(session, fields: try TransactionsArea.createFields(request)).data
                .decode(OpenAPI.Transaction.self)
        }
        followUps.scheduleReconcile()
        return created
    }

    public func deleteTransaction(id: TransactionID) async throws {
        let root = await awaitSelfAttachmentsRoot()
        try await call { session in
            _ = try TransactionsArea.delete(session, id: id, root: root)
        }
        followUps.scheduleReconcile()
    }

    public func categorizeUncategorised(
        recipientId: RecipientID, categoryId: CategoryID, expectedCount: Int
    ) async throws -> BulkUpdateResult {
        try await call { session in
            let request = try InProcessRequest.make(
                TransactionBulkCategoryRequest(
                    recipientId: recipientId, categoryId: categoryId, expectedCount: expectedCount))
            return try TransactionBulkArea.update(session, request: request).data.decode(BulkUpdateResult.self)
        }
    }

    public func setRecipientDefaultCategory(recipientId: RecipientID, categoryId: CategoryID) async throws {
        var patch = PayeePatch()
        patch.defaultCategoryId = .some(categoryId)
        let body = patch
        try await call { session in
            let changes = try RecipientsArea.changes(
                try RecipientsArea.parse(
                    RecipientsArea.updateSchema,
                    try RequestBody.parseJavaScript(try APIBody.encode(body))))
            guard try RecipientsArea.update(session, recipientId, changes) != nil else {
                throw BackendHTTPError.notFound("Recipient not found")
            }
        }
        views.schedule()
    }

    public func recipient(id: RecipientID) async throws -> OpenAPI.Recipient {
        try await call { session in
            guard let recipient = try RecipientsArea.getById(session, id) else {
                throw DomainError.notFound("Recipient not found")
            }
            return try JSONValue.object(RecipientsArea.withLinks(recipient.json))
                .decode(OpenAPI.Recipient.self)
        }
    }

    public func allAccounts() async throws -> [OpenAPI.Account] {
        try await call { session in
            try AccountsArea.list(session, active: nil, page: nil).data["items"]
                .map { try $0.decode([OpenAPI.Account].self) } ?? []
        }
    }

    public func exportFilteredTransactions(
        _ format: ExportFormat, query: TransactionExportQuery
    ) async throws -> Data {
        try await call { session in
            let request: InProcessRequest
            switch format {
            case .csv: request = try InProcessRequest.make(query.csv)
            case .json: request = try InProcessRequest.make(query.json)
            }
            let result = try TransactionExportArea.export(session, request: request, format: format.rawValue)
            guard let file = result.file else { throw DomainError.internal("the export wrote no file") }
            return file
        }
    }

    public func setting(key: SettingKey) async throws -> OpenAPI.Setting {
        try await call { session in
            guard try SettingsArea.get(session, key: key.rawValue).objectValue != nil else {
                throw DomainError.internal("the setting record lost its shape")
            }
            return try SettingsArea.get(session, key: key.rawValue).envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    public func saveSetting(key: SettingKey, value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await call { session in
            try SettingsArea.checkWriteKey(key.rawValue)
            guard let valueJSON = JSValue.parse(try APIBody.encode(value)),
                let expectedJSON = JSValue.parse(try APIBody.encode(expected)),
                let baseline = SettingsArea.Expectation(expectedJSON)
            else { throw DomainError.validation("Missing or invalid expected setting baseline") }
            let validated = try SettingsArea.validate(key: key.rawValue, value: valueJSON)
            guard try SettingsArea.replace(session, key: key.rawValue, value: validated, expected: baseline)
                .objectValue != nil
            else { throw DomainError.internal("the saved setting record lost its shape") }
            return try SettingsArea.replace(session, key: key.rawValue, value: validated, expected: baseline)
                .envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    // MARK: - TransactionBulkService

    public func bulkUpdate(_ selector: BulkSelector, fields: BulkUpdateFields) async throws -> BulkUpdateResult {
        try await call { session in
            let request = try InProcessRequest.make(TransactionBulkUpdateRequest(selector: selector, fields: fields))
            return try TransactionBulkArea.update(session, request: request).data.decode(BulkUpdateResult.self)
        }
    }

    public func bulkDelete(_ selector: BulkSelector) async throws -> BulkDeleteResult {
        let root = await awaitSelfAttachmentsRoot()
        return try await call { session in
            let request = try InProcessRequest.make(TransactionBulkDeleteRequest(selector: selector))
            return try TransactionBulkArea.delete(session, request: request, root: root)
                .data.decode(BulkDeleteResult.self)
        }
    }

    public func bulkExport(_ selector: BulkSelector, format: ExportFormat) async throws -> BulkExportFile {
        try await call { session in
            let request = try InProcessRequest.make(TransactionBulkExportRequest(selector: selector, format: format))
            let result = try TransactionExportArea.bulkExport(session, request: request)
            guard let file = result.file else { throw DomainError.internal("the export wrote no file") }
            let count = result.headers["X-Exported-Count"].flatMap {
                Int($0.trimmingCharacters(in: .whitespaces))
            }
            return BulkExportFile(data: file, exportedCount: count.flatMap { $0 >= 0 ? $0 : nil })
        }
    }

    public func bulkTag(ids: [TransactionID], add: [String], remove: [String]) async throws -> OpenAPI.BulkTagResult {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.BulkTagTransactions(
                    body: OpenAPI.BulkTagRequest(transactionIds: ids, addSlugs: add, removeSlugs: remove)))
            return try TransactionBulkArea.tag(session, request: request).data
                .decode(OpenAPI.BulkTagResult.self)
        }
    }

    public func markTransfer(_ first: TransactionID, _ second: TransactionID) async throws {
        try await call { session in
            let request = try InProcessRequest.make(
                OpenAPIOperations.MarkTransfer(body: .init(aId: first, bId: second)))
            _ = try TransfersArea.mark(session, request: request)
        }
        followUps.scheduleReconcile()
    }

    public func createRecipient(name: String) async throws -> CreatedRecipient {
        let body = try APIBody.encode(OpenAPI.RecipientCreate(name: name, notes: nil))
        return try await call { session in
            try RecipientsArea.create(session, try RecipientsArea.parse(RecipientsArea.createSchema, try Self.parsed(body))).data
                .decode(CreatedRecipient.self)
        }
    }

    // MARK: - TransactionAttachmentsService

    public func attachments(transactionId: TransactionID) async throws -> [OpenAPI.Attachment] {
        try await call { session in
            let request = try InProcessRequest.make(OpenAPIOperations.GetTransactionAttachments(id: transactionId))
            return try AttachmentsArea.list(session, request: request).data
                .decode(OpenAPIOperations.GetTransactionAttachments.Response.self).items
        }
    }

    public func uploadAttachment(
        transactionId: TransactionID, file: AttachmentUpload
    ) async throws -> OpenAPI.Attachment {
        let root = await awaitSelfAttachmentsRoot()
        return try await call { session in
            let request = try InProcessRequest.make(AttachmentUploadRequest(transactionId: transactionId, file: file))
            return try AttachmentsArea.upload(session, request: request, root: root).data
                .decode(OpenAPI.Attachment.self)
        }
    }

    public func downloadAttachment(id: AttachmentID) async throws -> Data {
        let root = await awaitSelfAttachmentsRoot()
        return try await call { session in
            let request = try InProcessRequest.make(OpenAPIOperations.DownloadAttachment(id: id))
            let result = try AttachmentsArea.download(session, request: request, root: root)
            guard let file = result.file else { throw DomainError.internal("the attachment wrote no file") }
            return file
        }
    }

    public func deleteAttachment(id: AttachmentID) async throws {
        let root = await awaitSelfAttachmentsRoot()
        try await call { session in
            let request = try InProcessRequest.make(OpenAPIOperations.DeleteAttachment(id: id))
            _ = try AttachmentsArea.delete(session, request: request, root: root)
        }
    }

    // MARK: - The seam's helpers

    private func awaitSelfAttachmentsRoot() async -> String? {
        await database.attachmentsDirectory
    }

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }

    static func parsed(_ body: Data) throws -> JSValue? {
        try RequestBody.parseJavaScript(body)
    }
}
