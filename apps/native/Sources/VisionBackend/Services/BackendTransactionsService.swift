public import Foundation
public import VisionNativeCore

/// The native transactions service of ADR-275: the screens' `TransactionsService`,
/// `TransactionBulkService` and `TransactionAttachmentsService` served from the in-process
/// areas — the pages and mutations of `TransactionsArea`, the bulk actions, the transfer mark,
/// the exports and the attachments — Swift values in and out, `DomainError` failures, no
/// envelope, no path, no status. The mutations schedule the routes' transfer reconcile; the bodies
/// cross as values at the seam (ADR-276) — the wire parses stay on the
/// parity envelope.
public struct BackendTransactionsService: Sendable, TransactionsService, TransactionBulkService,
    TransactionAttachmentsService {
    let scope: ServiceScope
    private let followUps: LedgerFollowUps
    /// The filtered totals of the lists being scrolled.
    private let counts = ResponseMemo<Int>(maxEntries: 8)

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, followUps: dependencies.followUps)
    }

    init(database: BackendDatabase, followUps: LedgerFollowUps) {
        scope = ServiceScope(database)
        self.followUps = followUps
    }

    // MARK: - TransactionsService

    public func transactionPage(_ query: TransactionListQuery, offset: Int) async throws -> TransactionPage {
        try await call { session in
            let list = try TransactionsArea.list(session, Self.listQuery(query, offset: offset), counts: counts).data
                .decode(OpenAPI.TransactionList.self)
            return TransactionPage(items: list.items, total: list.total)
        }
    }

    public func uncategorisedCount(recipientId: RecipientID?) async throws -> Int {
        try await call { session in
            var list = TransactionsArea.ListQuery()
            list.filters.recipientId = recipientId
            list.filters.active = true
            list.uncategorised = true
            return try TransactionsArea.uncategorisedCount(session, list)
        }
    }

    public func transactions(withIds ids: [TransactionID]) async throws -> [OpenAPI.Transaction] {
        guard !ids.isEmpty else { return [] }
        return try await call { session in
            var query = TransactionsArea.ListQuery()
            query.filters.transactionIds = ids
            query.limit = IntegralDouble(value: Double(ids.count))
            return try TransactionsArea.attachTags(session, TransactionsArea.page(session, query))
                .map { try $0.json.decode(OpenAPI.Transaction.self) }
        }
    }

    public func updateTransaction(id: TransactionID, patch: TransactionPatch) async throws -> OpenAPI.Transaction {
        let updated = try await call { session in
            let fields = try TransactionsArea.patchFields(WireValue(try JSONValue(encoding: patch)))
            return try TransactionsArea.update(session, id: id, fields: fields).data
                .decode(OpenAPI.Transaction.self)
        }
        // Transfers pair by date, account, amount and currency among active rows, so another
        // field changes no pair (consolidated-95 #71).
        if patch.movesRunningBalances { followUps.scheduleReconcile() }
        return updated
    }

    public func createTransaction(_ body: OpenAPI.TransactionCreate) async throws -> OpenAPI.Transaction {
        let created = try await call { session in try Self.create(session, body) }
        followUps.scheduleReconcile()
        return created
    }

    public func deleteTransaction(id: TransactionID) async throws -> TransactionRestore {
        let root = await awaitSelfAttachmentsRoot()
        let deleted = try await call { session in
            let row = try TransactionsArea.deletedRow(session, id: id)
            _ = try TransactionsArea.delete(session, id: id, root: root)
            return row
        }
        followUps.scheduleReconcile()
        return {
            guard let deleted else { return }
            try await restoreTransaction(deleted)
        }
    }

    private func restoreTransaction(_ deleted: TransactionsArea.DeletedRow) async throws {
        try await call { session in try TransactionsArea.restore(session, deleted) }
        followUps.scheduleReconcile()
    }

    public func categorizeUncategorised(
        recipientId: RecipientID, categoryId: CategoryID, expectedCount: Int
    ) async throws -> BulkUpdateResult {
        try await perform {
            let result = try await run { session in
                let body = TransactionBulkCategoryRequest.Body(
                    filter: TransactionBulkCategoryRequest.Body.Filter(recipientId: recipientId),
                    expectedCount: expectedCount,
                    fields: TransactionBulkCategoryRequest.Body.Fields(categoryId: categoryId))
                return try TransactionBulkArea.update(session, body: WireValue(try JSONValue(encoding: body)))
            }
            // Only the category changed, which no transfer pair depends on (consolidated-95 #71).
            return try result.data.decode(BulkUpdateResult.self)
        }
    }

    public func setRecipientDefaultCategory(recipientId: RecipientID, categoryId: CategoryID) async throws {
        try await call { session in
            var patch = PayeePatch()
            patch.defaultCategoryId = .some(categoryId)
            let changes = try RecipientsArea.changes(patch)
            guard try RecipientsArea.update(session, recipientId, changes) != nil else {
                throw BackendHTTPError.notFound("Recipient not found")
            }
        }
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
            let selection = TransactionWhere(
                query.filters, search: query.search, includeExcluded: query.includeExcluded)
            let result = try TransactionExportArea.export(
                session, selection: selection, uncategorised: query.filters.uncategorised, includeBalance: false,
                format: format.rawValue)
            guard let file = result.file else { throw DomainError.internal("the export wrote no file") }
            return file
        }
    }

    public func setting(key: SettingKey) async throws -> OpenAPI.Setting {
        try await call { session in
            try SettingsArea.record(session, key: key.rawValue)
        }
    }

    public func saveSetting(key: SettingKey, value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await call { session in
            try SettingsArea.save(session, key: key.rawValue, value: value, expected: expected)
        }
    }

    // MARK: - TransactionBulkService

    // The bulk writes schedule the reconcile as the routes do (Astra report 9 #16).
    public func bulkUpdate(_ selector: BulkSelector, fields: BulkUpdateFields) async throws -> BulkUpdateResult {
        try await perform {
            let result = try await run { session in
                let body = WireValue(try JSONValue(encoding: BulkRequestBody(selector: selector, fields: fields)))
                return try TransactionBulkArea.update(session, body: body)
            }
            if TransactionBulkArea.count(result, "updated") > 0 { followUps.scheduleReconcile() }
            return try result.data.decode(BulkUpdateResult.self)
        }
    }

    public func bulkDelete(_ selector: BulkSelector) async throws -> BulkDeleteResult {
        try await perform {
            let root = await awaitSelfAttachmentsRoot()
            let result = try await run { session in
                let body = WireValue(try JSONValue(encoding: BulkRequestBody(selector: selector)))
                return try TransactionBulkArea.delete(session, body: body, root: root)
            }
            if TransactionBulkArea.count(result, "deleted") > 0 { followUps.scheduleReconcile() }
            return try result.data.decode(BulkDeleteResult.self)
        }
    }

    public func bulkExport(_ selector: BulkSelector, format: ExportFormat) async throws -> BulkExportFile {
        try await call { session in
            let body = WireValue(try JSONValue(encoding: BulkRequestBody(selector: selector, format: format)))
            let result = try TransactionExportArea.bulkExport(session, body: body)
            guard let file = result.file else { throw DomainError.internal("the export wrote no file") }
            let count = result.headers["X-Exported-Count"].flatMap {
                Int($0.trimmingCharacters(in: .whitespaces))
            }
            return BulkExportFile(data: file, exportedCount: count.flatMap { $0 >= 0 ? $0 : nil })
        }
    }

    public func bulkTag(ids: [TransactionID], add: [String], remove: [String]) async throws -> OpenAPI.BulkTagResult {
        let result = try await call { session in
            try TransactionBulkArea.tag(
                session,
                ids: ids.map { WireValue.number(Double($0.rawValue)) },
                add: add.map(WireValue.string),
                remove: remove.map(WireValue.string)).data
                .decode(OpenAPI.BulkTagResult.self)
        }
        followUps.scheduleReconcile()
        return result
    }

    public func markTransfer(_ first: TransactionID, _ second: TransactionID) async throws {
        try await call { session in
            _ = try TransfersArea.mark(session, aId: first, bId: second)
        }
        followUps.scheduleReconcile()
    }

    public func createRecipient(name: String) async throws -> CreatedRecipient {
        try await call { session in try Self.payee(session, name: name) }
    }

    public func createTransfer(_ transfer: NewTransfer) async throws -> TransferLegs {
        let legs = try await call { session in
            try session.transaction {
                let toPayee = try Self.payee(session, name: transfer.to.accountName).id
                let fromPayee = try Self.payee(session, name: transfer.from.accountName).id
                let outflow = try Self.create(session, transfer.outflow(payee: toPayee)).id
                let inflow = try Self.create(session, transfer.inflow(payee: fromPayee)).id
                _ = try TransfersArea.mark(session, aId: outflow, bId: inflow)
                return TransferLegs(outflow: outflow, inflow: inflow)
            }
        }
        followUps.scheduleReconcile()
        return legs
    }

    private static func payee(_ session: BackendSession, name: String) throws -> CreatedRecipient {
        guard !name.isEmpty else { throw DomainError.validation("Missing required field") }
        try RecipientsArea.assertNamed(name)
        return try RecipientsArea.create(session, RecipientsArea.CreateInput(name: name)).data
            .decode(CreatedRecipient.self)
    }

    private static func create(
        _ session: BackendSession, _ body: OpenAPI.TransactionCreate
    ) throws -> OpenAPI.Transaction {
        let fields = try TransactionsArea.createFields(WireValue(try JSONValue(encoding: body)))
        return try TransactionsArea.create(session, fields: fields).data.decode(OpenAPI.Transaction.self)
    }

    // MARK: - TransactionAttachmentsService

    public func attachments(transactionId: TransactionID) async throws -> [OpenAPI.Attachment] {
        try await call { session in
            try AttachmentsArea.list(session, transactionId: transactionId.rawValue, page: nil).data
                .decode(OpenAPIOperations.GetTransactionAttachments.Response.self).items
        }
    }

    public func uploadAttachment(
        transactionId: TransactionID, file: AttachmentUpload
    ) async throws -> OpenAPI.Attachment {
        let root = await awaitSelfAttachmentsRoot()
        return try await call { session in
            return try AttachmentsArea.upload(session, transactionId: transactionId, file: file, root: root)
                .data.decode(OpenAPI.Attachment.self)
        }
    }

    public func downloadAttachment(id: AttachmentID) async throws -> Data {
        let root = await awaitSelfAttachmentsRoot()
        return try await call { session in
            let result = try AttachmentsArea.download(session, id: try AttachmentsArea.attachmentId(id.rawValue), root: root)
            guard let file = result.file else { throw DomainError.internal("the attachment wrote no file") }
            return file
        }
    }

    public func deleteAttachment(id: AttachmentID) async throws {
        let root = await awaitSelfAttachmentsRoot()
        try await call { session in
            _ = try AttachmentsArea.delete(session, id: try AttachmentsArea.attachmentId(id.rawValue), root: root)
        }
    }

    // MARK: - The seam's helpers

    /// The list query over the screen's typed filters (ADR-276).
    private static func listQuery(_ query: TransactionListQuery, offset: Int) -> TransactionsArea.ListQuery {
        var list = TransactionsArea.ListQuery()
        list.filters = TransactionWhere(query.filters, search: query.search, includeExcluded: query.includeExcluded)
        list.sortBy = query.sort?.key
        list.sortDir = query.sort.map { $0.ascending ? "asc" : "desc" }
        list.includeBalance = true
        list.uncategorised = query.filters.uncategorised
        list.limit = IntegralDouble(value: Double(query.pageSize))
        list.offset = IntegralDouble(value: Double(offset))
        return list
    }

    private func awaitSelfAttachmentsRoot() async -> String? {
        await database.attachmentsDirectory
    }

}
