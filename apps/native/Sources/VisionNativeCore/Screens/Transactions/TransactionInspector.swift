public import Foundation
import Observation

/// An editable row of the inspector's Details (`InfoEditableField`).
public enum TransactionDetailField: String, CaseIterable, Sendable {
    case date
    case memo
    case amount
    case currency
    case bank
    case comment

    /// `txPage.field.*`.
    public var labelKey: String {
        switch self {
        case .date: return "txPage.field.date"
        case .memo: return "txPage.field.description"
        case .amount: return "txPage.field.amount"
        case .currency: return "txPage.field.currency"
        case .bank: return "txPage.field.bankAccount"
        case .comment: return "txPage.field.comment"
        }
    }
}

/// The Transaction inspector of one row (`TransactionInspector`): the Details field being
/// edited, the local tag chips, the payee and its uncategorised count behind the category
/// tips, and the Attachments panel. Saving goes through `TransactionsModel`, which owns the
/// row.
@MainActor
@Observable
public final class TransactionInspectorModel: Identifiable, Sendable {
    public let id: TransactionID
    public private(set) var editingField: TransactionDetailField?
    /// Escape can arrive through the still-focused table row while a rule is being edited.
    public var rulePayee: RecipientID?
    public var ruleCategory: CategoryID?
    public var ruleFailed = false
    private var ruleWrite: Task<Void, Never>?
    public var savingRule: Bool { ruleWrite != nil }

    /// Keep a submitted edit alive when the same inspector moves between a drawer and a dock.
    public func submitRule(_ write: @escaping @MainActor (CategoryID?) async -> Void) {
        guard ruleWrite == nil, rulePayee != nil else { return }
        ruleFailed = false
        // lint:allow fire-and-forget-task a submitted write must finish; `ruleWrite` holds it
        ruleWrite = Task { [ruleCategory] in
            defer { ruleWrite = nil }
            await write(ruleCategory)
        }
    }

    /// The text of the field being edited (description, amount, currency, comment, account).
    public var editingValue = ""
    /// The date being edited.
    public var editingDate: PlannedDay?
    /// The account picked while editing Account.
    public var editingAccountId: AccountID?
    /// `addTxn.invalidAmount` under the amount field.
    public private(set) var amountError = false
    /// The currency being edited is not a code (`validation.currencyCode`).
    public private(set) var currencyError = false
    public internal(set) var isSaving = false
    /// The chips shown, ahead of the row while a tag change is saved.
    public internal(set) var tagSlugs: [String]
    /// `useRecipient(recipientId)`.
    public private(set) var recipient: OpenAPI.Recipient?
    /// `useUncategorisedCountForRecipient(recipientId)`.
    public private(set) var uncategorisedCount: Int?
    /// The payee's most recent other transactions, newest first, and how many it has in all:
    /// context for the amount being looked at (#112). Nil while loading or without a payee.
    public private(set) var payeeHistory: PayeeHistory?
    public struct PayeeHistory: Equatable, Sendable {
        public let rows: [TransactionRow]
        public let total: Int
    }
    public let attachments: TransactionAttachmentsModel

    @ObservationIgnored private let service: any TransactionsService
    @ObservationIgnored private var loadedRecipientId: RecipientID?
    @ObservationIgnored private var inFlight: (recipientId: RecipientID?, task: Task<Void, Never>)?

    init(
        row: TransactionRow, service: any TransactionsService, attachments: any TransactionAttachmentsService,
        save: @escaping @MainActor (Data, String) async throws -> Bool
    ) {
        id = row.id
        tagSlugs = row.tags.map(\.slug)
        self.service = service
        self.attachments = TransactionAttachmentsModel(transactionId: row.id, service: attachments, save: save)
    }

    static let payeeHistoryLimit = 5

    // MARK: Payee tips

    /// The payee and its uncategorised count for the row's payee; one request per payee at a
    /// time, `force` after a change on the server.
    public func load(recipientId: RecipientID?, force: Bool = false) async {
        if let inFlight, inFlight.recipientId == recipientId {
            await inFlight.task.value
            if !force { return }
        }
        if !force, loadedRecipientId == recipientId, recipientId == nil || recipient != nil { return }
        let service = service
        let task = Task { [weak self] in
            guard let recipientId else {
                self?.recipient = nil
                self?.uncategorisedCount = nil
                self?.payeeHistory = nil
                self?.loadedRecipientId = nil
                return
            }
            async let found = service.recipient(id: recipientId)
            async let count = service.uncategorisedCount(recipientId: recipientId)
            var filters = TransactionFilters()
            filters.recipientId = recipientId
            // The server lists newest first; one extra row covers the transaction shown.
            async let recent = service.transactionPage(
                TransactionListQuery(filters: filters, pageSize: Self.payeeHistoryLimit + 1), offset: 0)
            let recipient = try? await found
            let total = try? await count
            let page = try? await recent
            guard let self else { return }
            self.recipient = recipient
            self.uncategorisedCount = total
            self.payeeHistory = page.map { page in
                PayeeHistory(
                    rows: Array(page.items.lazy.map(TransactionRow.init).filter { $0.id != self.id }
                        .prefix(Self.payeeHistoryLimit)),
                    total: page.total)
            }
            self.loadedRecipientId = recipientId
        }
        inFlight = (recipientId, task)
        await task.value
        if inFlight?.task == task { inFlight = nil }
    }

    /// The tips of the Category and payee section.
    public struct Tips: Equatable, Sendable {
        /// `txPage.inspector.othersNeedCategory` with Use for all.
        public let othersNeedingCategory: Int
        public let showsUseForAll: Bool
        /// `txPage.inspector.alwaysUseQuestion` with Always use.
        public let canSetUsual: Bool
        /// `txPage.inspector.ruleApplies` with Edit rule….
        public let ruleApplies: Bool

        public var showsTipBox: Bool { canSetUsual || othersNeedingCategory > 0 }
    }

    public func tips(for row: TransactionRow, labels: TransactionLabels) -> Tips? {
        guard let recipient, recipient.id == row.recipientId else { return nil }
        let others = max(0, (uncategorisedCount ?? 0) - (row.isUncategorised(labels) ? 1 : 0))
        let canSetUsual = row.categoryId != nil && recipient.defaultCategoryId != row.categoryId
        let ruleApplies = recipient.defaultCategoryId != nil && recipient.defaultCategoryId == row.categoryId
        return Tips(
            othersNeedingCategory: others, showsUseForAll: others > 0 && row.categoryId != nil,
            canSetUsual: canSetUsual, ruleApplies: ruleApplies)
    }

    // MARK: Details

    /// The pencil: the field switches to an editor with the row's value.
    public func startEdit(_ field: TransactionDetailField, row: TransactionRow, format: NumberFormat) {
        amountError = false
        currencyError = false
        editingField = field
        editingAccountId = field == .bank ? row.accountId : nil
        editingDate = nil
        switch field {
        case .date:
            editingValue = row.day
            editingDate = PlannedDay(ymd: row.day, calendar: PlannedDates.local)
        case .memo: editingValue = row.memo ?? ""
        case .amount: editingValue = LocaleNumber.editable(row.amount, format: format)
        case .currency: editingValue = row.currency?.rawValue ?? ""
        case .bank: editingValue = row.bank ?? ""
        case .comment: editingValue = row.comment ?? ""
        }
    }

    /// Cancel: the field leaves edit mode.
    public func cancelEdit() {
        amountError = false
        currencyError = false
        editingField = nil
        editingValue = ""
        editingDate = nil
        editingAccountId = nil
    }

    /// The PATCH of the field being edited, or `nil` when the value does not validate (the
    /// amount shows its error; an unknown account or an invalid date does nothing).
    public func patch(accounts: [OpenAPI.Account], format: NumberFormat) -> TransactionPatch? {
        guard let field = editingField else { return nil }
        let trimmed = editingValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var patch = TransactionPatch()
        switch field {
        case .amount:
            guard let amount = LocaleNumber.parse(trimmed, format: format) else {
                amountError = true
                return nil
            }
            amountError = false
            patch.amount = amount
        case .date:
            guard let day = editingDate else { return nil }
            patch.transactionDate = day.ymd
        case .memo:
            patch.memo = .some(trimmed.isEmpty ? nil : trimmed)
        case .currency:
            // The currency is required, and read as in the Add form (A17-11).
            guard let code = CurrencyCode(rawValue: trimmed.uppercased()) else {
                currencyError = true
                return nil
            }
            currencyError = false
            patch.currency = code
        case .bank:
            if trimmed.isEmpty {
                patch.accountId = .some(nil)
            } else {
                let lowered = trimmed.lowercased()
                guard
                    let account = accounts.first(where: { $0.id == editingAccountId })
                        ?? accounts.first(where: {
                            $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == lowered
                        })
                else { return nil }
                patch.accountId = .some(account.id)
            }
        case .comment:
            patch.comment = .some(trimmed.isEmpty ? nil : trimmed)
        }
        return patch
    }
}

/// `AttachmentPanel`: the transaction's files. Images and PDFs come in from the Open panel, a
/// drop, Paste or an iPhone; they go out through Quick Look, a drag, the share menu and the Save
/// panel. Delete asks first.
@MainActor
@Observable
public final class TransactionAttachmentsModel: Sendable {
    public let transactionId: TransactionID
    /// `nil` until the first answer.
    public private(set) var items: [OpenAPI.Attachment]?
    /// `txPage.attachmentsError`.
    public private(set) var loadFailed = false
    public private(set) var isUploading = false
    /// `txPage.uploadError` with the reason, until the next upload.
    public private(set) var uploadError: String?
    private var hasRefusedFiles = false
    public var uploadFailed: Bool { uploadError != nil || hasRefusedFiles }
    /// The attachment the Delete attachment alert asks about.
    public private(set) var pendingDelete: OpenAPI.Attachment?
    public private(set) var deletingId: AttachmentID?
    /// `txPage.deleteAttachmentError` with the reason, for the screen's notice.
    public private(set) var deleteError: DomainError?
    /// `txPage.downloadAttachmentError` with the reason, for the screen's notice (#342).
    public private(set) var downloadError: DomainError?
    /// The attachment whose bytes are being fetched; React's `downloading` state.
    public private(set) var downloadingId: AttachmentID?
    /// The local copy Quick Look shows.
    public private(set) var previewURL: URL?
    /// The local copies the Quick Look arrows go through, in the panel's order.
    public private(set) var previewURLs: [URL] = []
    /// Small image bytes for the thumbnails, by attachment id.
    public private(set) var thumbnails: [AttachmentID: Data] = [:]

    @ObservationIgnored private let service: any TransactionAttachmentsService
    @ObservationIgnored private let save: @MainActor (Data, String) async throws -> Bool
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    /// The copies Quick Look has shown, with what they looked like when written.
    @ObservationIgnored private var previewCopies: [AttachmentID: PreviewCopy] = [:]

    init(
        transactionId: TransactionID, service: any TransactionAttachmentsService,
        save: @escaping @MainActor (Data, String) async throws -> Bool
    ) {
        self.transactionId = transactionId
        self.service = service
        self.save = save
    }

    public var isLoading: Bool { items == nil && !loadFailed }

    /// `useAttachments(transactionId)`; a second caller awaits the request in flight, and
    /// `force` refetches after an upload or delete.
    public func load(force: Bool = false) async {
        if let inFlight {
            await inFlight.value
            if !force { return }
        }
        if !force, items != nil { return }
        let service = service
        let id = transactionId
        let task = Task { [weak self] in
            do {
                let answer = try await service.attachments(transactionId: id)
                self?.items = answer
                self?.loadFailed = false
            } catch is CancellationError {
                return
            } catch {
                self?.loadFailed = true
            }
        }
        inFlight = task
        await task.value
        if inFlight == task { inFlight = nil }
    }

    /// `attachment.mime_type.startsWith("image/")`.
    public static func isImage(_ attachment: OpenAPI.Attachment) -> Bool {
        attachment.mimeType.hasPrefix("image/")
    }

    /// `formatBytes`: B, KB or MB with one decimal.
    public static func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        let kilobytes = Double(bytes) / 1024
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", kilobytes) }
        return String(format: "%.1f MB", kilobytes / 1024)
    }

    /// Upload: the files go up one after the other, then the list refetches. A file that fails
    /// does not stop the rest; it shows `txPage.uploadError` and why until the next upload.
    public func upload(_ files: [AttachmentUpload]) async {
        guard !isUploading, !files.isEmpty else { return }
        isUploading = true
        uploadError = nil
        defer { isUploading = false }
        hasRefusedFiles = false
        var stored = false
        for file in files {
            do {
                _ = try await service.uploadAttachment(transactionId: transactionId, file: file)
                stored = true
            } catch is CancellationError {
                break
            } catch {
                uploadError = error.localizedDescription
            }
        }
        if stored { await load(force: true) }
    }

    /// The transaction already has this file, by name and size.
    public func holds(_ file: AttachmentUpload) -> Bool {
        (items ?? []).contains { $0.filename == file.name && $0.sizeBytes == file.data.count }
    }

    /// Files that cannot be attached (another type, or unreadable) count as a failed upload.
    public func refuseFiles() {
        guard !isUploading else { return }
        hasRefusedFiles = true
    }

    /// The thumbnail bytes of the image attachments, each fetched once and one after the
    /// other. `shrink` makes the small copy that is kept, so the originals (up to 10 MiB each)
    /// are released at once; without one the original stays.
    public func loadThumbnails(shrink: @Sendable (Data) async -> Data?) async {
        for attachment in items ?? [] where Self.isImage(attachment) && thumbnails[attachment.id] == nil {
            guard !Task.isCancelled else { return }
            guard let data = try? await service.downloadAttachment(id: attachment.id) else { continue }
            thumbnails[attachment.id] = await shrink(data) ?? data
        }
    }

    private struct PreviewCopy {
        let url: URL
        let size: Int
        let modified: Date

        init?(_ url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                let size = (attributes[.size] as? NSNumber)?.intValue,
                let modified = attributes[.modificationDate] as? Date
            else { return nil }
            self.url = url
            self.size = size
            self.modified = modified
        }

        /// The file is still the one this copy was made from: not removed, not edited.
        var isUnchanged: Bool {
            guard let now = PreviewCopy(url) else { return false }
            return now.size == size && now.modified == modified
        }
    }

    /// The attachment as a file in the temporary folder, for Quick Look, a drag and the share
    /// menu. A copy that was not touched since is used again.
    public func localCopy(_ attachment: OpenAPI.Attachment) async throws -> URL {
        if let copy = previewCopies[attachment.id], copy.isUnchanged { return copy.url }
        let data = try await service.downloadAttachment(id: attachment.id)
        let folder = try HandedOutFiles.folder(Self.previewFolder(attachment.id))
        let file = folder.appendingPathComponent(Self.safeName(attachment.filename))
        try data.write(to: file, options: .atomic)
        previewCopies[attachment.id] = PreviewCopy(file)
        return file
    }

    /// The file name or thumbnail: Quick Look over a local copy. The other files follow, so its
    /// arrows go through all of them. A failure is reported through `downloadError`.
    public func preview(_ attachment: OpenAPI.Attachment) async {
        let file: URL
        do {
            file = try await localCopy(attachment)
        } catch is CancellationError {
            return
        } catch {
            closePreview()
            downloadError = DomainError.wrapping(error)
            return
        }
        previewURLs = [file]
        previewURL = file
        var copies = [attachment.id: file]
        for other in items ?? [] where other.id != attachment.id {
            guard let copy = try? await localCopy(other) else { continue }
            // Quick Look closed, or shows another opening of the panel.
            guard previewURL != nil, previewURLs.contains(file) else { return }
            copies[other.id] = copy
            previewURLs = (items ?? []).compactMap { copies[$0.id] }
        }
    }

    /// Quick Look closed (`nil`) or went to another of the files.
    public func showPreview(_ url: URL?) {
        guard let url else { return closePreview() }
        if previewURLs.contains(url) { previewURL = url }
    }

    private nonisolated static func previewFolder(_ id: AttachmentID? = nil) -> String {
        "attachments" + (id.map { "/" + $0.rawValue } ?? "")
    }

    /// Removes the copies of one attachment, or all of them (on quit): a receipt that was looked
    /// at must not stay behind in the temporary folder (A17-14).
    public nonisolated static func removePreviewCopies(of id: AttachmentID? = nil) {
        HandedOutFiles.remove(folder: previewFolder(id))
    }

    /// Quick Look closed.
    public func closePreview() {
        previewURL = nil
        previewURLs = []
    }

    /// Download: the file's bytes, saved where the Save panel says under its own name. A
    /// second tap while one runs is ignored (#342 `downloading`); a failure is reported
    /// through `downloadError` for the notice.
    public func download(_ attachment: OpenAPI.Attachment) async {
        guard downloadingId == nil else { return }
        downloadingId = attachment.id
        defer { downloadingId = nil }
        do {
            let data = try await service.downloadAttachment(id: attachment.id)
            _ = try await save(data, Self.safeName(attachment.filename))
        } catch is CancellationError {
            return
        } catch {
            downloadError = DomainError.wrapping(error)
        }
    }

    /// The screen showed the download failure.
    public func clearDownloadError() {
        downloadError = nil
    }

    /// A file name without path separators.
    static func safeName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return cleaned.isEmpty ? "attachment" : cleaned
    }

    /// The row's Delete: asks first.
    public func requestDelete(_ attachment: OpenAPI.Attachment) {
        pendingDelete = attachment
    }

    public func cancelDelete() {
        pendingDelete = nil
    }

    /// The alert's Delete: the file goes, then the list refetches; a failure is reported
    /// through `deleteError` for the notice.
    public func confirmDelete() async {
        guard let attachment = pendingDelete else { return }
        pendingDelete = nil
        deletingId = attachment.id
        defer { deletingId = nil }
        do {
            try await service.deleteAttachment(id: attachment.id)
            thumbnails[attachment.id] = nil
            previewCopies[attachment.id] = nil
            previewURL = nil
            Self.removePreviewCopies(of: attachment.id)
            await load(force: true)
        } catch is CancellationError {
            return
        } catch {
            deleteError = DomainError.wrapping(error)
        }
    }

    /// The screen showed the delete failure.
    public func clearDeleteError() {
        deleteError = nil
    }
}
