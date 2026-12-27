public import Foundation
import Observation

/// The state of the Import & export page (`ImportPage` with `TransactionImportCard` and
/// `ImportHistoryCard`): the commit receipt, the bank import card (file, bank source, the
/// custom CSV setup with saved parsers, the import with its progress panel), and Import
/// history with Roll back; in the sidebar the export card and the collapsible Setup and
/// reference card (Payees and Categories from CSV, Supported banks). It also owns the Review
/// import page's model, whose commit hands its receipt back here.
@MainActor
@Observable
public final class ImportsModel {
    /// The default notice duration.
    public nonisolated static let noticeDuration: Duration = .seconds(4)
    /// `PAGE_SIZE` of Import history.
    public nonisolated static let historyPageSize = 10
    /// How long the import history stays fresh.
    public nonisolated static let historyStaleAfter: TimeInterval = 30
    /// `QUERY_STALE_TIME_MS.STANDARD` (saved parsers).
    public nonisolated static let parsersStaleAfter: TimeInterval = 60
    /// `DEFAULT_TTL_MS` of the import handoff.
    public nonisolated static let handoffLifetime: TimeInterval = 30
    /// How long the Resume review notice of an import that finished off the screen stays.
    public nonisolated static let reviewReadyDuration: Duration = .seconds(10)

    /// The Detected columns panel.
    public enum HeadersPanel: Equatable, Sendable {
        /// No file chosen.
        case hidden
        /// `csvHeaders.unreadable`.
        case unreadable
        /// The headers and sample rows; `detectedSeparator` is set when the separator was
        /// sniffed from the file (a built-in bank) rather than set in the custom setup.
        case loaded(CSVPreview, detectedSeparator: String?)
    }

    // MARK: Bank import card

    public private(set) var file: ImportFile?
    /// The Bank source select's value (`bankSource`); starts on Detect automatically.
    public private(set) var selection: ImportSource = .auto
    /// What Detect automatically recognised in the current file (ADR-268); `nil` without a
    /// file or while another source is chosen.
    public private(set) var detection: BankImportDetection?
    /// The Parser name field (`customBank`).
    public var parserName = ""
    /// The custom CSV setup (`customConfig`).
    public var config = CSVParserConfig()
    /// A saved parser is open in the editor (`editingSaved`).
    public private(set) var isEditingSaved = false
    /// The parser name and setup the dirty check compares with (`parserBaseline`).
    public private(set) var baseline = CSVParserDraft()
    /// An import is running (`loading`).
    public private(set) var isImporting = false
    /// Cancel was pressed and the import has not answered yet.
    public private(set) var isCancelling = false
    /// The progress, completion or failure panel (`progress`).
    public private(set) var progress: ImportProgress?
    public private(set) var isSavingParser = false
    public private(set) var isDeletingParser = false
    /// The parser the Delete parser? alert asks about.
    public private(set) var pendingParserDelete: OpenAPI.CustomParserConfig?
    /// The built-in adapters; `nil` until the first answer.
    public private(set) var adapters: [ImportAdapter]?
    public private(set) var adaptersFailed = false
    /// The saved custom parsers; `nil` until the first answer.
    public private(set) var savedParsers: [OpenAPI.CustomParserConfig]?

    // MARK: Import history

    /// The first batch of the shown page.
    public private(set) var historyOffset = 0
    /// The screen on screen; the previous one stays while the next loads (`keepPreviousData`).
    public private(set) var historyPage: ImportBatchPage?
    public private(set) var historyError: APIError?
    public private(set) var isHistoryFetching = false
    /// The batches whose Roll back is running.
    public private(set) var rollingBack: Set<ImportBatchID> = []
    /// The batch the Roll back import? alert asks about.
    public private(set) var pendingRollback: OpenAPI.ImportBatch?

    // MARK: Page

    /// The receipt a review commit handed over (`importCommitReceipt`).
    public private(set) var commitReceipt: ImportCommitReceipt?
    /// The Setup and reference card is open (collapsed by default).
    public private(set) var isSetupReferenceExpanded = false
    /// A navigation the screen asks the shell for (the review of a parked import); the view
    /// performs it and calls `didHandleNavigation()`.
    public private(set) var navigationRequest: String?

    // MARK: Sidebar and review

    /// The notices this page and the review page share.
    public let importNotices: ImportNoticeCenter
    /// The export card.
    public let export: TransactionExportModel
    /// Payees from CSV.
    public let recipientsCSV: SimpleCSVImportModel
    /// Categories from CSV.
    public let categoriesCSV: SimpleCSVImportModel
    /// `/import/:batchId/review`.
    public let review: ImportReviewModel

    /// An import or a rollback changed data that other screens show.
    @ObservationIgnored public var didMutateData: (@MainActor () async -> Void)?
    /// An import is done, waits for a review, or failed; not when the user cancelled it.
    @ObservationIgnored public var didFinishImport: (@MainActor () -> Void)?
    /// An import ended: the shell brings a file that was opened meanwhile.
    @ObservationIgnored public var didEndImport: (@MainActor () -> Void)?

    @ObservationIgnored private let service: any ImportService
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var bypassNextNavigation = false
    @ObservationIgnored private var isVisible = false
    @ObservationIgnored private var pendingHandoff: (file: ImportFile, expiresAt: Date)?
    @ObservationIgnored private var sampleRowsOverride: Bool?
    @ObservationIgnored private var importGeneration = 0
    @ObservationIgnored private var streamTask: Task<ImportOutcome, any Error>?
    @ObservationIgnored private var adaptersInFlight: Task<Void, Never>?
    @ObservationIgnored private var parsersInFlight: Task<Void, Never>?
    @ObservationIgnored private var parsersFetchedAt: Date?
    @ObservationIgnored private var historyCache: [Int: (page: ImportBatchPage, fetchedAt: Date)] = [:]
    @ObservationIgnored private var historyInFlight: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var previewCache: (key: PreviewKey, value: CSVPreview?)?
    @ObservationIgnored private var separatorCache: (file: UUID, separator: String)?

    public init(
        service: any ImportService, exports: any ImportExportService, review: any ImportReviewService,
        pickers: any PickerDataService, now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = PlannedDates.local
    ) {
        let importNotices = ImportNoticeCenter()
        self.service = service
        self.now = now
        self.importNotices = importNotices
        self.export = TransactionExportModel(
            service: exports, pickers: pickers, importNotices: importNotices, now: now, calendar: calendar)
        self.recipientsCSV = SimpleCSVImportModel(kind: .recipients, service: exports, importNotices: importNotices)
        self.categoriesCSV = SimpleCSVImportModel(kind: .categories, service: exports, importNotices: importNotices)
        self.review = ImportReviewModel(service: review, pickers: pickers, importNotices: importNotices)
        self.review.onCommitted = { [weak self] receipt in self?.showCommitReceipt(receipt) }
        self.review.onHistoryChanged = { [weak self] in self?.invalidateHistory() }
        self.review.didMutateData = { [weak self] in await self?.didMutateData?() }
        self.recipientsCSV.didMutateData = { [weak self] in await self?.didMutateData?() }
        self.categoriesCSV.didMutateData = { [weak self] in await self?.didMutateData?() }
    }

    // MARK: Lifecycle

    /// The screen appeared: a handed-off file pre-fills the dropzone (after a running import
    /// ends), and the adapters, saved parsers and Import history load unless a fresh answer is
    /// cached.
    public func appear(strings: any Localizing) async {
        isVisible = true
        if !isImporting { consumeHandoff() }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.loadAdapters(strings: strings) }
            group.addTask { await self.loadParsers() }
            group.addTask { await self.loadHistory(strings: strings) }
        }
    }

    /// The screen went away: like an unmounted page, the card, the history page, the receipt
    /// and the alerts reset. A running import finishes in the background and keeps its card.
    public func disappear() {
        isVisible = false
        // A review request the view never performed must not keep bypassing the leave guard.
        navigationRequest = nil
        bypassNextNavigation = false
        pendingParserDelete = nil
        pendingRollback = nil
        commitReceipt = nil
        isSetupReferenceExpanded = false
        export.reset()
        recipientsCSV.reset()
        categoriesCSV.reset()
        historyOffset = 0
        if let cached = historyCache[0] { historyPage = cached.page }
        if !isImporting { resetCard(keepingProgress: false) }
    }

    /// `useUnsavedChanges(file !== null || parserDirty)`: a chosen file (also while it
    /// imports) or an unsaved parser edit asks before leaving `/import`.
    public var leaveGuard: NativeLeaveGuard {
        NativeLeaveGuard(
            id: ImportRoutes.path,
            hasUnsavedChanges: { [weak self] in self?.hasUnsavedChanges ?? false },
            discard: { [weak self] in self?.resetCard(keepingProgress: false) })
    }

    public var hasUnsavedChanges: Bool {
        !bypassNextNavigation && (file != nil || isParserDirty)
    }

    /// The view performed `navigationRequest`.
    public func didHandleNavigation() {
        navigationRequest = nil
        bypassNextNavigation = false
    }

    /// The import parked its batch for review. On the screen the review opens; when the import
    /// finished after the user left `/import`, nothing navigates away from where they are: the
    /// card resets, Import history goes stale and a notice offers Resume review (the batch is
    /// also resumable from Import history).
    private func requestReview(_ batchId: ImportBatchNumericID) {
        let path = ImportRoutes.reviewPath(batchId)
        guard isVisible else {
            resetCard(keepingProgress: false)
            invalidateHistory()
            post(
                .info, "importHistory.status.awaiting_review",
                action: ImportNoticeCenter.Action(
                    titleKey: "importHistory.resumeReview", route: path, duration: Self.reviewReadyDuration))
            return
        }
        // `bypassNextNavigation()`: the parked import is the outcome, not unsaved work.
        bypassNextNavigation = true
        navigationRequest = path
    }

    // MARK: Handoff

    /// A CSV opened from Finder or the dock, or dropped on another native screen
    /// (`registerPendingImportFile`): it pre-fills the dropzone when the screen shows, within
    /// 30 seconds. The import never starts by itself; the user still picks the bank. While an
    /// import runs the file waits until it ends, so the running import keeps its card.
    public func handoff(_ file: ImportFile) {
        guard file.isCSV else { return }
        pendingHandoff = (file, now().addingTimeInterval(Self.handoffLifetime))
        if isVisible && !isImporting { consumeHandoff() }
    }

    /// The import ended on the screen: a file handed off meanwhile pre-fills the card now.
    private func importDidEnd() {
        if isVisible && !isImporting { consumeHandoff() }
        didEndImport?()
    }

    /// `consumePendingImportFile`.
    private func consumeHandoff() {
        guard let pending = pendingHandoff else { return }
        pendingHandoff = nil
        guard now() <= pending.expiresAt, pending.file.isCSV else { return }
        setFile(pending.file)
    }

    // MARK: File

    /// The dropzone's drop, the Open panel's choice: a file that is not a CSV is refused with
    /// `importPage.toast.noFile`.
    public func chooseFile(_ file: ImportFile) {
        guard file.isCSV else {
            post(.error, "importPage.toast.noFile")
            return
        }
        setFile(file)
    }

    /// A dropped or picked file that could not be read (a folder, unreadable, or above
    /// `CSVHandoff.maximumBytes`): refused with the reason.
    public func fileUnreadable(_ failure: ImportFile.ReadFailure) {
        post(.error, failure.messageKey, failure.messageValues)
    }

    /// The dropzone's Remove: the file goes without opening the picker.
    public func removeFile() {
        setFile(nil)
    }

    private func setFile(_ next: ImportFile?) {
        file = next
        sampleRowsOverride = nil
        detect()
    }

    // MARK: Bank source

    /// The source the import runs with (`source`): the chosen one, or on Detect automatically
    /// the one recognised source; `nil` while none is known.
    public var source: ImportSource? {
        guard selection == .auto else { return selection }
        if case .detected(let detected) = detection { return detected }
        return nil
    }

    /// Detect automatically reads the file's head against the built-in formats and the saved
    /// parsers; a recognised saved parser loads its name and setup. Runs again when the file,
    /// the saved parsers or the selection change.
    private func detect() {
        guard selection == .auto, let file else {
            detection = nil
            return
        }
        let result = BankImportDetector.detect(file.data, savedParsers: savedParsers ?? [])
        detection = result
        if case .detected(.saved(let id)) = result { loadSaved(id) }
    }

    private func loadSaved(_ id: CustomParserConfigID) {
        guard let parser = savedParsers?.first(where: { $0.id == id }) else { return }
        let loaded = CSVParserConfig(saved: parser.config)
        config = loaded
        parserName = parser.name
        baseline = CSVParserDraft(name: parser.name, config: loaded)
    }

    /// The Detect automatically status line: the recognised source, the candidates, or none.
    /// `nil` when the select is on another source or no file is chosen.
    public func detectionStatus(_ strings: any Localizing) -> String? {
        guard selection == .auto, file != nil, let detection else { return nil }
        switch detection {
        case .detected(let source):
            return strings.t(.importPageDetectFound, ["name": sourceLabel(source)])
        case .ambiguous(let candidates):
            return strings.t(
                "importPage.detect.ambiguous", ["names": candidates.map(sourceLabel).joined(separator: ", ")])
        case .none:
            return strings.t(.importPageDetectNone)
        }
    }

    /// `sourceLabel`: a saved parser's or adapter's name, else its select value.
    private func sourceLabel(_ source: ImportSource) -> String {
        switch source {
        case .saved(let id): return savedParsers?.first { $0.id == id }?.name ?? source.value
        case .adapter(let key): return adapters?.first { $0.key == key }?.name ?? key
        case .auto, .custom: return source.value
        }
    }

    public var isSaved: Bool {
        if case .saved = source { return true }
        return false
    }

    /// A custom or saved setup: the card shows the Custom CSV setup.
    public var isCustomLike: Bool { source?.isCustomLike ?? false }

    /// The saved parser the source names, once the list has it.
    public var selectedParser: OpenAPI.CustomParserConfig? {
        guard case .saved(let id) = source else { return nil }
        return savedParsers?.first { $0.id == id }
    }

    /// While the adapters load, the select shows `importPage.loading`.
    public var isLoadingAdapters: Bool { adapters == nil && !adaptersFailed }

    /// `handleBankChange`: a saved parser loads its name and setup, Custom starts blank, and
    /// any change clears the panel and leaves edit mode.
    public func selectSource(_ next: ImportSource?) {
        selection = next ?? .auto
        progress = nil
        isEditingSaved = false
        switch selection {
        case .saved(let id):
            loadSaved(id)
        case .custom:
            config = CSVParserConfig()
            parserName = ""
            baseline = CSVParserDraft()
        case .auto, .adapter:
            break
        }
        detect()
    }

    /// The bank name the import sends (`resolvedBank`).
    public var resolvedBank: String {
        switch source {
        case .saved: return selectedParser.map { $0.name.isEmpty ? "generic" : $0.name } ?? "generic"
        case .custom: return parserName.isEmpty ? "generic" : parserName
        case .adapter(let key): return key
        case .auto, nil: return ""
        }
    }

    // MARK: Custom CSV setup

    /// The editable setup shows for Custom, or for a saved parser after Edit.
    public var showsEditor: Bool {
        switch source {
        case .custom: return true
        case .saved: return isEditingSaved
        default: return false
        }
    }

    /// The read-only Saved setup of a saved parser.
    public var showsSavedSummary: Bool { isSaved && !isEditingSaved }

    /// `parserDirty`: the name or setup differs from what was loaded or saved.
    public var isParserDirty: Bool {
        isCustomLike && CSVParserDraft(name: parserName, config: config) != baseline
    }

    /// Save parser / Save changes is enabled with a name and the three required columns.
    public var canSaveParser: Bool {
        !isSavingParser && config.hasRequiredMapping && !parserName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The rows of the Saved setup (`summaryRows`).
    public func summaryRows(_ strings: any Localizing) -> [(label: String, value: String)] {
        [
            (strings.t(.importPageDateCol), config.dateColumn),
            (strings.t(.importPageRecipientCol), config.recipientColumn),
            (strings.t(.importPageAmountCol), config.amountColumn),
            (strings.t(.importPageMemoCol), config.memoColumn.isEmpty ? "—" : config.memoColumn),
            (strings.t(.importPageSeparator), config.separator),
            (strings.t(.importPageDateFormat), config.dateFormat),
            (strings.t(.importPageNumberFormatLabel), strings.t(CSVFormatOptions.numberFormatKey(config.numberFormat))),
        ]
    }

    /// Edit: the saved parser opens in the editor.
    /// Edit: the saved parser opens in the editor; a detected parser is pinned so a new file
    /// cannot swap it mid-edit.
    public func startEditing() {
        guard isSaved, let source else { return }
        selection = source
        detection = nil
        isEditingSaved = true
    }

    /// The editor's Cancel: back to the saved parser's name and setup.
    public func cancelEditing() {
        isEditingSaved = false
        if let parser = selectedParser {
            config = CSVParserConfig(saved: parser.config)
            parserName = parser.name
        }
    }

    /// Save parser (new setup) or Save changes (saved parser): creates or updates it. A new
    /// parser becomes the selected source.
    public func saveParser(strings: any Localizing) async {
        let name = parserName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            post(.error, "importPage.customParser.nameRequired")
            return
        }
        guard config.hasRequiredMapping else {
            post(.error, "importPage.toast.noConfig")
            return
        }
        guard !isSavingParser else { return }
        let saved = config
        isSavingParser = true
        defer { isSavingParser = false }
        do {
            if case .saved(let id) = source, selectedParser != nil {
                let updated = try await service.updateCustomParser(id: id, name: name, config: saved)
                storeParser(updated)
                post(.success, "importPage.customParser.updated")
                isEditingSaved = false
            } else {
                let created = try await service.createCustomParser(name: name, config: saved)
                storeParser(created)
                post(.success, "importPage.customParser.saved")
                selection = .saved(created.id)
                detection = nil
                isEditingSaved = false
            }
            baseline = CSVParserDraft(name: name, config: saved)
            await loadParsers(force: true)
        } catch {
            post(.error, "importPage.customParser.saveFailed", detail: ImportErrorText.text(error, strings: strings))
        }
    }

    private func storeParser(_ parser: OpenAPI.CustomParserConfig) {
        var list = savedParsers ?? []
        if let index = list.firstIndex(where: { $0.id == parser.id }) {
            list[index] = parser
        } else {
            list.append(parser)
        }
        savedParsers = list
    }

    /// Delete: asks first.
    public func requestParserDelete() {
        guard let parser = selectedParser, !isDeletingParser else { return }
        pendingParserDelete = parser
    }

    /// The alert's Cancel or Escape.
    public func cancelParserDelete() {
        pendingParserDelete = nil
    }

    /// The alert's Delete: the parser goes, and the source and setup reset.
    public func confirmParserDelete(strings: any Localizing) async {
        guard let parser = pendingParserDelete else { return }
        pendingParserDelete = nil
        isDeletingParser = true
        defer { isDeletingParser = false }
        do {
            try await service.deleteCustomParser(id: parser.id)
            savedParsers?.removeAll { $0.id == parser.id }
            post(.success, "importPage.customParser.deleted")
            selection = .auto
            detection = nil
            parserName = ""
            config = CSVParserConfig()
            baseline = CSVParserDraft()
            await loadParsers(force: true)
        } catch {
            post(.error, "importPage.customParser.deleteFailed", detail: ImportErrorText.text(error, strings: strings))
        }
    }

    // MARK: Detected columns

    struct PreviewKey: Equatable {
        let file: UUID
        let separator: String
        let encoding: String
        let skipRows: Int
    }

    /// The Detected columns panel (`FileHeadersPanel`): the custom setup's separator, encoding
    /// and skipped rows, or for a built-in bank a sniffed separator, UTF-8 and no skipped rows.
    public var headersPanel: HeadersPanel {
        guard let file else { return .hidden }
        let separator = isCustomLike ? config.separator : detectedSeparator(file)
        let encoding = isCustomLike ? config.encoding : "utf-8"
        let skipRows = isCustomLike ? config.skipRows : 0
        guard let preview = preview(file, separator: separator, encoding: encoding, skipRows: skipRows) else {
            return .unreadable
        }
        return .loaded(preview, detectedSeparator: isCustomLike ? nil : separator)
    }

    /// The headers the column mapper offers; empty without a readable file (text fields then).
    public var mapperHeaders: [String] {
        guard let file,
            let preview = preview(file, separator: config.separator, encoding: config.encoding, skipRows: config.skipRows)
        else { return [] }
        return preview.headers
    }

    /// The mapped headers the panel highlights (custom setups only).
    public var highlightedHeaders: Set<String> {
        guard isCustomLike else { return [] }
        return Set(config.mappedColumns.filter { !$0.isEmpty })
    }

    /// Sample rows starts collapsed for a custom or saved setup and open for a built-in bank.
    public var isSampleRowsExpanded: Bool {
        sampleRowsOverride ?? !isCustomLike
    }

    public func setSampleRowsExpanded(_ expanded: Bool) {
        sampleRowsOverride = expanded
    }

    private func preview(_ file: ImportFile, separator: String, encoding: String, skipRows: Int) -> CSVPreview? {
        let key = PreviewKey(file: file.id, separator: separator, encoding: encoding, skipRows: skipRows)
        if let cached = previewCache, cached.key == key { return cached.value }
        let value = CSVPreview.make(file.data, separator: separator, encoding: encoding, skipRows: skipRows)
        previewCache = (key, value)
        return value
    }

    private func detectedSeparator(_ file: ImportFile) -> String {
        if let cached = separatorCache, cached.file == file.id { return cached.separator }
        let separator = CSVPreview.detectSeparator(file.data)
        separatorCache = (file.id, separator)
        return separator
    }

    // MARK: Import

    /// What still blocks the import, in the card's order (`hint`); `nil` when ready.
    public var hintKey: String? {
        if file == nil { return "importPage.hint.file" }
        if source == nil { return "importPage.hint.bank" }
        if isCustomLike && !config.hasRequiredMapping { return "importPage.hint.mapping" }
        return nil
    }

    public var canImport: Bool { hintKey == nil && !isImporting }

    /// Import transactions: a built-in bank streams with live progress; a custom or saved
    /// setup posts one request. A parked batch opens its review; a committed one notices,
    /// refreshes Import history and resets the card.
    public func startImport(strings: any Localizing) async {
        guard let file else {
            post(.error, "importPage.toast.noFileSel")
            return
        }
        let bank = resolvedBank
        guard !bank.isEmpty else {
            post(.error, "importPage.toast.noBank")
            return
        }
        if isCustomLike && !config.hasRequiredMapping {
            post(.error, "importPage.toast.noConfig")
            return
        }
        guard !isImporting else { return }
        importGeneration += 1
        let generation = importGeneration
        isImporting = true
        progress = .connecting
        let service = service
        let custom = isCustomLike
        let setup = config
        let selected = selection
        do {
            let task = Task {
                try await keepingAwake("Import") {
                    if custom { return try await service.importCustom(file: file, bankName: bank, config: setup) }
                    return try await service.importStream(file: file, bankName: bank) { progress in
                        await self.receive(progress, generation: generation)
                    }
                }
            }
            streamTask = task
            let outcome = try await task.value
            // Also after Cancel: an import that was already booking ran to its end.
            streamTask = nil
            isImporting = false
            isCancelling = false
            didFinishImport?()
            switch outcome {
            case .reviewRequired(let batchId):
                requestReview(batchId)
            case .completed(let result):
                if custom {
                    progress = ImportProgress(
                        phase: .complete, current: result.total, total: result.total, imported: result.imported,
                        duplicates: result.duplicates, errors: result.errors, percent: 100)
                }
                post(
                    .success, "importPage.toast.importSuccess",
                    ["n": String(result.imported), "dups": String(result.duplicates), "total": String(result.total)])
                finishCard(imported: file, selection: selected, setup: setup)
                importDidEnd()
                await didMutateData?()
                await refreshHistory(strings: strings)
            }
        } catch is CancellationError where isCancelling {
            // The import stopped before it booked anything and discarded its batch.
            streamTask = nil
            isImporting = false
            isCancelling = false
            progress = nil
            post(.info, "importPage.toast.importCancelled")
            importDidEnd()
            await refreshHistory(strings: strings)
        } catch {
            streamTask = nil
            isImporting = false
            isCancelling = false
            didFinishImport?()
            post(.error, "importPage.toast.serverError", detail: ImportErrorText.text(error, strings: strings))
            if progress != nil { progress?.phase = .error }
            importDidEnd()
        }
    }

    private func receive(_ next: ImportProgress, generation: Int) {
        guard generation == importGeneration, isImporting else { return }
        progress = next
    }

    /// Cancel (while importing): asks the import to stop. It stops until it starts booking the
    /// rows; `startImport` then says what happened, canceled or the finished import.
    public func cancelImport() {
        guard let task = streamTask, !isCancelling else { return }
        isCancelling = true
        task.cancel()
    }

    /// The card after an import. A file chosen while it ran stays for the next import, with the bank
    /// source if that was chosen for it too.
    private func finishCard(imported: ImportFile, selection selected: ImportSource, setup: CSVParserConfig) {
        guard let next = file, next != imported else { return resetCard(keepingProgress: true) }
        guard selection == selected, config == setup else { return }
        resetCard(keepingProgress: true)
        setFile(next)
    }

    /// The card after an import, a discard or leaving: no file, no source, a blank setup.
    private func resetCard(keepingProgress: Bool) {
        selection = .auto
        setFile(nil)
        parserName = ""
        config = CSVParserConfig()
        baseline = CSVParserDraft()
        isEditingSaved = false
        if !keepingProgress { progress = nil }
    }

    // MARK: Lists

    /// The bank adapters: loaded once and never stale; a failure posts a notice and the next
    /// appearance asks again.
    public func loadAdapters(strings: any Localizing) async {
        if adapters != nil { return }
        if let adaptersInFlight {
            await adaptersInFlight.value
            return
        }
        let service = service
        let task = Task {
            do {
                let list = try await service.supportedAdapters()
                self.adapters = list
                self.adaptersFailed = false
            } catch is CancellationError {
                return
            } catch {
                self.adaptersFailed = true
                self.post(.error, "importPage.toast.parsersError")
            }
        }
        adaptersInFlight = task
        await task.value
        adaptersInFlight = nil
    }

    /// `useCustomParserConfigs` (one minute stale time); `force` refetches after a save or
    /// delete. A failed load keeps the last list.
    public func loadParsers(force: Bool = false) async {
        if let parsersInFlight {
            await parsersInFlight.value
            if !force { return }
        }
        if !force, let fetched = parsersFetchedAt, now().timeIntervalSince(fetched) < Self.parsersStaleAfter { return }
        let service = service
        let task = Task {
            guard let list = try? await service.customParsers() else { return }
            self.savedParsers = list
            self.parsersFetchedAt = self.now()
            self.detect()
        }
        parsersInFlight = task
        await task.value
        if parsersInFlight == task { parsersInFlight = nil }
    }

    // MARK: Import history

    public var historyBatches: [OpenAPI.ImportBatch] { historyPage?.items ?? [] }

    /// No page could be loaded: the card says so and offers Retry.
    public var historyFailed: Bool { historyPage == nil && historyError != nil && !isHistoryFetching }

    /// The section loader shows until the first answer.
    public var isHistoryLoading: Bool { historyPage == nil && !historyFailed }

    public var historyTotalPages: Int {
        let total = historyPage?.total ?? 0
        return (total + Self.historyPageSize - 1) / Self.historyPageSize
    }

    public var historyCurrentPage: Int { historyOffset / Self.historyPageSize + 1 }

    public var canShowPreviousPage: Bool { historyOffset > 0 && !isHistoryFetching }

    public var canShowNextPage: Bool {
        historyOffset + Self.historyPageSize < (historyPage?.total ?? 0) && !isHistoryFetching
    }

    /// The shown page, unless a fresh copy is cached.
    public func loadHistory(strings: any Localizing) async {
        let offset = historyOffset
        if let cached = historyCache[offset], now().timeIntervalSince(cached.fetchedAt) < Self.historyStaleAfter {
            historyPage = cached.page
            return
        }
        await fetchHistory(offset, strings: strings)
    }

    /// Refresh, an import or a roll back (`invalidateQueries(batchesAll)`): every cached page
    /// goes stale and the shown one loads again.
    public func refreshHistory(strings: any Localizing) async {
        historyCache = [:]
        await fetchHistory(historyOffset, strings: strings)
    }

    /// The review page committed or discarded a batch: the next visit loads Import history
    /// again.
    func invalidateHistory() {
        historyCache = [:]
    }

    /// Previous: back ten batches.
    public func showPreviousPage(strings: any Localizing) async {
        guard canShowPreviousPage else { return }
        historyOffset = max(0, historyOffset - Self.historyPageSize)
        await loadHistory(strings: strings)
    }

    /// Next: forward ten batches.
    public func showNextPage(strings: any Localizing) async {
        guard canShowNextPage else { return }
        historyOffset += Self.historyPageSize
        await loadHistory(strings: strings)
    }

    /// One request per page at a time. A failure notices `importHistory.loadFailed`; the last
    /// page stays on screen. `isHistoryFetching` holds while any page loads.
    private func fetchHistory(_ offset: Int, strings: any Localizing) async {
        if let running = historyInFlight[offset] {
            await running.value
            return
        }
        let service = service
        let task = Task {
            do {
                let page = try await service.importBatches(limit: Self.historyPageSize, offset: offset)
                self.historyCache[offset] = (page, self.now())
                if offset == self.historyOffset {
                    self.historyPage = page
                    self.historyError = nil
                }
            } catch is CancellationError {
            } catch {
                if offset == self.historyOffset {
                    self.historyError = APIError.wrapping(error)
                    self.post(.error, "importHistory.loadFailed", detail: ImportErrorText.text(error, strings: strings))
                }
            }
        }
        historyInFlight[offset] = task
        isHistoryFetching = true
        await task.value
        if historyInFlight[offset] == task { historyInFlight[offset] = nil }
        isHistoryFetching = !historyInFlight.isEmpty
    }

    /// Roll back: asks first.
    public func requestRollback(_ batch: OpenAPI.ImportBatch) {
        guard batch.canRollBack, !rollingBack.contains(batch.id) else { return }
        pendingRollback = batch
    }

    /// The alert's Cancel or Escape.
    public func cancelRollback() {
        pendingRollback = nil
    }

    /// The alert's Yes, roll back: the batch's transactions go, then the history refreshes.
    public func confirmRollback(strings: any Localizing) async {
        guard let batch = pendingRollback else { return }
        pendingRollback = nil
        guard batch.numericId != nil else {
            post(.error, "importHistory.rollbackFailed", detail: strings.t(.apiErrorUnknown))
            return
        }
        rollingBack.insert(batch.id)
        defer { rollingBack.remove(batch.id) }
        do {
            let deleted = try await service.rollbackImportBatch(id: batch.id)
            post(.success, "importHistory.rollbackSuccess", ["n": String(deleted)])
            await didMutateData?()
            await refreshHistory(strings: strings)
        } catch {
            post(.error, "importHistory.rollbackFailed", detail: ImportErrorText.text(error, strings: strings))
        }
    }

    // MARK: Commit receipt

    /// The review page committed a parked import and returned here with its receipt.
    public func showCommitReceipt(_ receipt: ImportCommitReceipt) {
        commitReceipt = receipt
    }

    /// The receipt's dismiss button.
    public func dismissCommitReceipt() {
        commitReceipt = nil
    }

    // MARK: Setup and reference

    /// The chevron of Setup and reference.
    public func toggleSetupReference() {
        isSetupReferenceExpanded.toggle()
    }

    // MARK: Notices

    /// The newest notice.
    public var notice: ScreenNotice? { importNotices.latest }

    public func clearNotice(_ id: Int) {
        importNotices.clear(id)
    }

    private func post(
        _ kind: ScreenNotice.Kind, _ key: String, _ variables: [String: String] = [:], detail: String? = nil,
        action: ImportNoticeCenter.Action? = nil
    ) {
        importNotices.post(kind, key, variables, detail: detail, action: action)
    }
}

/// The description line of an import notice (`apiErrorToMessage`): a stream `error` event's
/// detail passes through when it is written for people.
public enum ImportErrorText {
    public static func text(_ error: any Error, strings: any Localizing) -> String {
        if let failure = error as? ImportStreamFailure {
            return APIErrorMessage.isAuthored(failure.detail)
                ? failure.detail.trimmingCharacters(in: .whitespacesAndNewlines) : strings.t(.apiErrorUnknown)
        }
        return APIErrorMessage.text(APIError.wrapping(error), strings: strings)
    }
}
