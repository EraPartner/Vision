public import Foundation
import Observation

/// The inline row editor (`VirtualDataTable`'s editing row): the Date and Amount editors.
public struct TransactionRowEditor: Equatable, Sendable {
    public let id: TransactionID
    public var day: PlannedDay?
    public var amountText: String

    public init(row: TransactionRow, format: NumberFormat) {
        id = row.id
        day = PlannedDay(ymd: row.day, calendar: PlannedDates.local)
        amountText = LocaleNumber.editable(row.amount, format: format)
    }

    /// `aria-invalid`: text that does not read as a number.
    public func amountInvalid(format: NumberFormat) -> Bool {
        let trimmed = amountText.trimmingCharacters(in: .whitespaces)
        return !trimmed.isEmpty && LocaleNumber.parse(trimmed, format: format) == nil
    }

    /// `handleUpdate`'s PATCH: date, memo, amount, currency and comment of the edited row; an
    /// empty amount keeps the original. `nil` while the amount does not parse.
    public func patch(for row: TransactionRow, format: NumberFormat) -> TransactionPatch? {
        guard !amountInvalid(format: format) else { return nil }
        let trimmed = amountText.trimmingCharacters(in: .whitespaces)
        var patch = TransactionPatch()
        patch.transactionDate = day?.ymd ?? row.day
        patch.memo = .some(row.memo)
        patch.amount = trimmed.isEmpty ? row.amount : (LocaleNumber.parse(trimmed, format: format) ?? row.amount)
        patch.currency = row.currency
        patch.comment = .some(row.comment)
        return patch
    }

    /// Adds what was typed and differs from the row to a pick that saves from the same row;
    /// `false` while the amount does not parse (A17-2).
    func addChanges(from row: TransactionRow, format: NumberFormat, to patch: inout TransactionPatch) -> Bool {
        guard let typed = self.patch(for: row, format: format) else { return false }
        if typed.transactionDate != row.day { patch.transactionDate = typed.transactionDate }
        if amountText != LocaleNumber.editable(row.amount, format: format), typed.amount != row.amount {
            patch.amount = typed.amount
        }
        return true
    }
}

/// The action button of the screen's notice.
public enum TransactionNoticeAction: Equatable, Sendable {
    /// `undoNotice`'s Undo of a delete (also ⌘Z): puts the row back.
    case undoDelete(TransactionRow)
    /// The load-more failure's Retry.
    case retryLoadMore
}

/// A delete held for the Undo window: the removed row, where it stood, and its timer.
struct DeferredDelete {
    let row: TransactionRow
    let index: Int?
    let task: Task<Void, Never>
}

/// The notice's action while it may still be taken.
public struct TransactionPendingAction: Equatable, Sendable {
    public let noticeID: Int  // lint:allow raw-id local notice counter, not an API entity
    public let action: TransactionNoticeAction
}

/// What an empty table says.
public enum TransactionsEmptyState: Equatable, Sendable {
    /// Client column filters hid every loaded row (`table.noFilterResults`).
    case noFilterResults
    /// `txPage.empty` with `txPage.emptySearch`.
    case noSearchResults
    /// `txPage.empty` with `transactions.noTransactions` and the Import link.
    case noTransactions
}

/// A key on a focused row (`VirtualDataTable`'s row keyboard handling).
public enum TransactionRowKey: Equatable, Sendable {
    case up
    case down
    /// Enter: selects the row and opens the inspector.
    case open
    /// Space: Quick Look.
    case quickLook
    /// Escape: closes the inspector, or unchecks the checked rows.
    case close
    /// Shift with an arrow: checks the rows from where the range started.
    case extendUp
    case extendDown
    /// Home and End, Page Up and Page Down.
    case first
    case last
    case pageUp
    case pageDown
}

/// The state of `/transactions` (`TransactionsPage` with `useTransactionListData`): the paged
/// list for the URL's filters, the search and the sort, the toolbar, the filter banner, the
/// client column filters, inline editing, the checkbox selection, the row actions with their
/// notices, the inspector and Quick Look.
///
/// The URL stays the source of truth for the filters and the sort: filter changes push a
/// new route (`setSearchParams`), the search and the sort replace it, and `sync` reads the
/// route the screen reports. A mutation writes the server's row into the loaded list instead of
/// collapsing the scroll position with a refetch; a create (Duplicate, Undo, Use for all)
/// reloads the first page.
@MainActor
@Observable
public final class TransactionsModel: Sendable {
    /// `QUERY_STALE_TIME_MS.FREQUENT`.
    public static let staleAfter: TimeInterval = 30
    /// `DEFAULT_UNDO_TTL_MS`.
    public static let undoDuration: Duration = .seconds(8)
    public static let noticeDuration: Duration = .seconds(4)
    /// The table switches to its stacked layout below this width.
    public nonisolated static let compactWidth: Double = 960
    /// The inspector docks beside the list from this width (`lg`), otherwise it is a sheet.
    public nonisolated static let dockedInspectorWidth: Double = 1024
    public nonisolated static let inspectorWidth: Double = 332
    /// The rows Page Up and Page Down move by, about one screen of the list.
    nonisolated static let pageRows = 10
    /// The Split transaction dialog draws natively (`SplitDialogModel`).
    public nonisolated static let splitIsNative = true

    // MARK: List state

    /// The query the loaded rows answer.
    public private(set) var query: TransactionListQuery?
    /// `nil` until the first answer; kept while a new query loads (`placeholderData`).
    public private(set) var rows: [TransactionRow]? {
        didSet { rowsRevision &+= 1 }
    }
    /// Counts the changes of `rows`, for `visibleCache`.
    @ObservationIgnored private var rowsRevision = 0
    public private(set) var total = 0
    public private(set) var error: DomainError?
    public private(set) var isFetchingMore = false

    /// The search field's text; it drives the list and `?search=` once it settles.
    public var searchText = ""
    /// The settled search the list asks for.
    public private(set) var search = ""
    /// View › Show excluded (`showAll`, component state).
    public private(set) var showAll = false
    /// The client column filters over the loaded rows. A checked row that a filter hides is
    /// unchecked, so a bulk action touches only rows the table shows (A17-5).
    public var columnFilters = ServerColumnFilters() {
        didSet {
            guard columnFilters != oldValue, !columnFilters.isEmpty, !selection.isEmpty else { return }
            selection.leaveFilterMode()
            selection.keep(only: Set(visibleRows.map(\.id)))
        }
    }
    public private(set) var columnVisibility = TransactionColumnVisibility()
    /// Counts View › Reset columns, so the table drops the widths it keeps as well.
    public private(set) var columnResets = 0
    /// `useNeedsCategoryCount`.
    public private(set) var needsCategoryCount: Int?
    /// `useAccounts({ active: "all" })`: the Account filter's list.
    public private(set) var allAccounts: [OpenAPI.Account] = []

    /// Pickers may outlive a posting. Read both sides together when the selection changes.
    public func transferAccounts() async throws -> [OpenAPI.Account] {
        try await service.allAccounts()
    }

    public static func transferBalance(_ account: OpenAPI.Account, currency: CurrencyCode) -> Decimal? {
        guard account.isActive, account.currency == currency, !account.multiCurrencyCash,
            !AccountKinds.isHoldingsOnly(account), account.balanceIncomplete != true else { return nil }
        return account.computedBalance
    }
    /// An anchor tied on date also depends on bank chronology and the eventual row ID.
    public static func projectedBalance(
        _ account: OpenAPI.Account, currency: CurrencyCode, change: Decimal, postingDate: String, today: String
    ) -> Decimal? {
        guard !postingDate.isEmpty, postingDate <= today,
            let balance = transferBalance(account, currency: currency) else { return nil }
        if let anchor = account.anchorDate {
            if postingDate == anchor.description { return nil }
            if postingDate < anchor.description { return balance }
        }
        return balance + change
    }

    /// The banner's payee lookup for `recipient_id`.
    public private(set) var bannerRecipient: BannerRecipient = .loading
    /// The Export CSV / Export JSON running.
    public private(set) var exportingFormat: ExportFormat?

    // MARK: Selection and editing

    /// The row the inspector shows.
    public internal(set) var selectedId: TransactionID?
    /// The row at the top of the scrolled list, kept with the rows so the list reopens where it
    /// was. Not observed: scrolling must not redraw the screen.
    @ObservationIgnored public var scrollAnchor: TransactionID?
    /// The selected row and top row when the screen was left, copied before its view tears
    /// down (which clears both), and restored when it is shown again with the same rows (#64).
    @ObservationIgnored public private(set) var returnPlace: (selected: TransactionID?, top: TransactionID?)?
    /// The inspector of the selected row.
    public internal(set) var inspector: TransactionInspectorModel?
    /// The row focus returns to after the inspector or Quick Look closes; a row gaining focus
    /// this way is not selected again.
    public private(set) var focusRequest: TransactionID?
    /// The checkbox selection the bulk bar acts on.
    public internal(set) var selection = ServerTableSelection<TransactionID>()
    /// The row being edited inline.
    public var rowEditor: TransactionRowEditor?
    /// The row the Quick Look dialog shows.
    public private(set) var quickLookId: TransactionID?
    /// The row the Delete transaction alert asks about.
    public private(set) var pendingDelete: TransactionRow?
    /// The Add transaction sheet.
    public private(set) var isAddPresented = false
    /// The Add transaction sheet's form; it stays when the sheet closes without adding.
    public internal(set) var addForm: AddTransactionModel?
    /// The Split transaction dialog's row.
    public private(set) var splitRequest: TransactionRow?
    /// The Split transaction dialog's state.
    public private(set) var splitForm: SplitDialogModel?
    /// The bulk dialog on screen.
    public internal(set) var bulkDialog: TransactionBulkDialog?
    /// The row a menu command checked to open its dialog; it is unchecked when that closes.
    @ObservationIgnored var commandCheckedRow: TransactionID?
    /// The bulk alert on screen.
    public internal(set) var bulkConfirmation: TransactionBulkConfirmation?
    /// A bulk request is running (`anyBusy`).
    public internal(set) var bulkBusy = false
    /// What the bulk dialogs hold between openings.
    public internal(set) var bulkDrafts = TransactionBulkDrafts()
    public internal(set) var notice: ScreenNotice?
    public private(set) var pendingAction: TransactionPendingAction?
    public private(set) var deletePending = false
    /// Updates in flight (`updateMutation.isPending`): the Status toggles wait.
    public private(set) var updatesInFlight = 0
    /// The shared picker lists of the editors, the inspector and the toolbar.
    public let pickers: PickerDataModel

    /// Saves bytes under a suggested name (the Save panel): `true` once written. The app
    /// target sets it; exports and attachment downloads use it.
    @ObservationIgnored public var save: @MainActor (Data, String) async throws -> Bool = { _, _ in false }

    /// Reads the text of a receipt on this Mac. The app target sets it.
    @ObservationIgnored public var readText: @Sendable (AttachmentUpload) async -> [ReceiptLine] = { _ in [] }

    /// `/owes`, which shares the split calls.
    public let owes: OwesModel

    @ObservationIgnored let service: any TransactionsService
    @ObservationIgnored let attachmentService: any TransactionAttachmentsService
    @ObservationIgnored let bulkService: any TransactionBulkService
    @ObservationIgnored let splitsService: any SplitsService
    @ObservationIgnored weak var shell: NativeShellModel?
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored public let calendar: Calendar
    @ObservationIgnored var fetchedAt: Date?
    @ObservationIgnored private var loadedOffset = 0
    /// Loaded rows edited since the last page: each may have left the query's rows or moved in
    /// them, so the next page starts that many rows earlier (Astra report 12 #12).
    @ObservationIgnored private var editedSincePage: Set<TransactionID> = []
    /// Deletes held for the Undo window: the row left the list, the server still has it, and
    /// each task sends the DELETE once the window ends or a flush asks for it.
    @ObservationIgnored private var deferredDeletes: [TransactionID: DeferredDelete] = [:]
    /// The deletes sent to the server, each with what its Undo runs.
    @ObservationIgnored private var sentDeletes: [TransactionID: Task<TransactionRestore, any Error>] = [:]
    /// How long a delete waits for Undo before it reaches the server; tests shorten it.
    @ObservationIgnored public var deleteDelay: Duration = TransactionsModel.undoDuration
    @ObservationIgnored private var listVersion = 0
    @ObservationIgnored private var inFlight: (query: TransactionListQuery, task: Task<Void, Never>)?
    /// The rows through the column filters, kept while the loaded rows, the filters and the
    /// labels are the ones it was built from.
    @ObservationIgnored private var visibleCache: VisibleRowsCache?
    /// How often the filtered rows were rebuilt, for tests.
    @ObservationIgnored public private(set) var visibleRowsBuilds = 0
    /// The `?search=` value last read or written, so only a new value from the route
    /// replaces the typed search (a palette search while the screen is open).
    @ObservationIgnored private var lastSearchParam: String?
    @ObservationIgnored var notices = NoticeCounter()
    @ObservationIgnored private var visibilitySetting: JSONValue?
    @ObservationIgnored private var visibilityBaseline: JSONValue?
    @ObservationIgnored private var visibilityLoaded = false
    @ObservationIgnored private var visibilityInFlight: Task<Void, Never>?
    @ObservationIgnored private var visibilitySaves: Task<Void, Never>?
    @ObservationIgnored private var accountsInFlight: Task<Void, Never>?
    @ObservationIgnored private var countInFlight: Task<Void, Never>?
    @ObservationIgnored private var bannerRecipientId: RecipientID?
    /// `QUERY_GC_TIME_MS.LARGE_LIST` (ADR-256 E3): the loaded rows are let go this long after
    /// the screen is left, so a long session does not keep every visited ledger resident.
    static let releaseAfter: Duration = .seconds(120)
    @ObservationIgnored var releaseDelay = TransactionsModel.releaseAfter
    @ObservationIgnored private var releaseTask: Task<Void, Never>?

    public init(
        service: any TransactionsService, attachments: any TransactionAttachmentsService,
        pickers: any PickerDataService, bulk: any TransactionBulkService, splits: any SplitsService,
        calendar: Calendar = PlannedDates.autoupdating, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.service = service
        attachmentService = attachments
        bulkService = bulk
        splitsService = splits
        self.pickers = PickerDataModel(service: pickers)
        owes = OwesModel(service: splits, calendar: calendar, now: now)
        self.calendar = calendar
        self.now = now
    }

    /// The shell this screen reads its route, settings and strings from and writes the URL
    /// through. `NativeShellModel` attaches itself.
    func attach(_ shell: NativeShellModel) {
        self.shell = shell
        owes.attach(shell)
    }

    var strings: any Localizing { shell?.strings ?? DictionaryStrings(language: .en, table: [:]) }
    var settings: NativeAppSettings { shell?.settings ?? .defaults }

    /// How the table writes its values, for the column filters.
    private var valueDisplay: TableValueDisplay {
        TableValueDisplay(
            settings, trueLabel: strings.t(.txPageStatusActive), falseLabel: strings.t(.txPageStatusInactive))
    }

    /// The fallbacks for a missing category or payee in the current language.
    public var labels: TransactionLabels { TransactionLabels(strings: strings) }

    /// Today's local day, for the date presets and the export file name.
    public var today: PlannedDay { PlannedDay(now(), calendar: calendar) }

    // MARK: Route

    /// The destination's state while the screen shows.
    private var state: Destination.Transactions? {
        guard case .transactions(let state)? = shell?.destination else { return nil }
        return state
    }

    /// The filters of the destination the screen shows.
    public var filters: TransactionFilters { state?.filters ?? TransactionFilters() }

    /// The list holds excluded rows: View › Show excluded, or a link to one transaction, which
    /// must show it either way (A17-4).
    var listsExcluded: Bool { showAll || filters.transactionId != nil }

    /// One transaction, wherever it stands in the list: a filter on its id, with its inspector
    /// open. A selection alone finds only a row of the first page.
    public nonisolated static func destination(_ id: TransactionID, label: String? = nil) -> Destination {
        var filters = TransactionFilters()
        filters.transactionId = id
        filters.filterLabel = label
        return .transactions(.init(filters: filters, selection: id))
    }

    /// The destination's sort.
    public var sort: LocalTableSort? { state?.sort }

    /// The destination moved (or the screen appeared): a palette search lands in the search
    /// field, the one-shot Add sheet and selection are handled and dropped with replace, and the
    /// list loads for the filters, search, sort, Show excluded and page size.
    public func sync() async {
        guard let shell, var next = state else { return }
        releaseTask?.cancel()
        releaseTask = nil
        let param = next.search.isEmpty ? nil : next.search
        if param != lastSearchParam {
            lastSearchParam = param
            // A link without a search opens the whole list it names: a search typed before would
            // narrow another account's or payee's rows (Astra report 12 #13).
            searchText = param ?? ""
            search = param ?? ""
        }
        let consumesIntent = next.opensNewTransaction || next.selection != nil
        if next.opensNewTransaction {
            requestAdd()
            next.opensNewTransaction = false
        }
        if let id = next.selection {
            select(id)
            next.selection = nil
            returnPlace = nil
        } else if let place = returnPlace, let id = place.selected, selectedId == nil, row(id) != nil {
            select(id)
        }
        if consumesIntent { shell.replace(with: .transactions(next)) }
        await load(currentQuery())
        await loadBannerRecipient()
    }

    private func currentQuery() -> TransactionListQuery {
        let pageSize = settings.defaultPageSize > 0 ? settings.defaultPageSize : 50
        return TransactionListQuery(
            filters: filters, search: search, sort: sort, includeExcluded: listsExcluded, pageSize: pageSize)
    }

    /// A filter control's change: the new filter set is pushed like `setSearchParams`; the
    /// search and the sort stay.
    private func applyFilters(_ change: (inout TransactionFilters) -> Void) {
        var next = state ?? Destination.Transactions()
        change(&next.filters)
        shell?.navigate(to: .transactions(next))
    }

    /// `handleAccountFilterChange`: the account and its label, or neither.
    public func setAccountFilter(_ account: OpenAPI.Account?) {
        applyFilters { filters in
            filters.accountId = account?.id
            filters.filterLabel = account.map(Self.accountLabel)
        }
    }

    /// `handleCategoryFilterChange`: a subtree filter always goes; the category and its label
    /// are set, or both go.
    public func setCategoryFilter(_ id: CategoryID?) {
        let label = id.flatMap { pickers.categoryLabel($0) }
        applyFilters { filters in
            filters.categoryIds = nil
            filters.categoryId = label == nil ? nil : id
            filters.filterLabel = label
        }
    }

    /// `handleDatePresetChange`.
    public func setDatePreset(_ preset: TransactionDatePreset) {
        let range = preset.range(today: today, calendar: calendar)
        applyFilters { filters in
            filters.startDate = range.flatMap { CalendarDay($0.start) }
            filters.endDate = range.flatMap { CalendarDay($0.end) }
        }
    }

    public func setType(_ type: TransactionTypeFilter?) {
        applyFilters { $0.transactionType = type }
    }

    public func setNeedsCategory(_ on: Bool) {
        applyFilters { $0.uncategorised = on }
    }

    /// A search suggestion: its parameters merge into the filter set.
    public func applyQuickFilter(_ parameters: [QuickFilterParameter]) {
        applyFilters { $0 = DestinationURL.applying(parameters, to: $0) }
    }

    /// The banner's clear: every filter goes, the sort stays.
    public func clearFilters() {
        columnFilters.removeAll()
        searchText = ""
        search = ""
        lastSearchParam = nil
        shell?.navigate(to: .transactions((state ?? Destination.Transactions()).clearingFilters))
    }

    /// The banner's tag clear.
    public func clearTags() {
        applyFilters { $0.tags = nil }
    }

    /// The account's label: its display name, else its name.
    public nonisolated static func accountLabel(_ account: OpenAPI.Account) -> String {
        if let name = account.displayName, !name.isEmpty { return name }
        return account.name
    }

    /// The Account chip: the filtered account's label, else All accounts.
    public func accountChipLabel() -> String {
        guard let id = filters.accountId else { return strings.t(.txPageFilterAllAccounts) }
        if let account = allAccounts.first(where: { $0.id == id }) { return Self.accountLabel(account) }
        return strings.t(.txPageFilterAllAccounts)
    }

    /// The Category chip: the filtered category's path, else All categories.
    public func categoryChipLabel() -> String {
        filters.categoryId.flatMap { pickers.categoryLabel($0) } ?? strings.t(.txPageFilterAllCategories)
    }

    /// The Date chip: the preset, or the custom range.
    public func dateChipLabel() -> String {
        if let preset = filters.datePreset(today: today, calendar: calendar) { return strings.t(preset.labelKey) }
        return filters.customDateLabel(format: settings.dateFormat) ?? strings.t(.txPageFilterDateCustom)
    }

    /// The Type chip.
    public func typeChipLabel() -> String {
        filters.transactionType.map { strings.t($0.labelKey) } ?? strings.t(.txPageFilterTypeAll)
    }

    /// The banner's descriptor.
    public func bannerLabel() -> String {
        TransactionFilterDescriptor.label(filters, recipient: bannerRecipient, settings: settings, strings: strings)
    }

    // MARK: Search and sort

    /// The search settled (300 ms after typing): the list asks for it and `?search=` mirrors
    /// it with replace.
    public func commitSearch() async {
        guard searchText != search else { return }
        search = searchText
        let value = search.isEmpty ? nil : search
        lastSearchParam = value
        if var next = state, next.search != search {
            next.search = search
            shell?.replace(with: .transactions(next))
        }
        await load(currentQuery())
    }

    /// The search field's clear button.
    public func clearSearch() async {
        searchText = ""
        await commitSearch()
    }

    /// A header click: none → ascending → descending → none, written with replace.
    public func toggleSort(_ column: TransactionColumn) async {
        guard column.sortable, var next = state else { return }
        next.sort = LocalTableSort.cycled(sort, key: column.rawValue)
        shell?.replace(with: .transactions(next))
        await load(currentQuery())
    }

    /// Reset table: the search, the column filters and the sort go. URL filters stay.
    public func clearAll() async {
        columnFilters.removeAll()
        searchText = ""
        if var next = state, next.sort != nil {
            next.sort = nil
            shell?.replace(with: .transactions(next))
        }
        if search.isEmpty {
            await load(currentQuery())
        } else {
            await commitSearch()
        }
    }

    /// Reset table shows with a search, a column filter or a sort.
    public var canClearAll: Bool { !searchText.isEmpty || !columnFilters.isEmpty || sort != nil }

    /// View › Show excluded.
    public func setShowAll(_ value: Bool) async {
        guard value != showAll else { return }
        showAll = value
        await load(currentQuery())
    }

    // MARK: Loading

    /// `isLoading`: no answer for the screen yet.
    public var isLoading: Bool { rows == nil && error == nil }

    /// More rows exist on the server.
    public var hasMore: Bool { loadedOffset < total }

    /// The first page for `next`: one request per query at a time, and a fresh answer for
    /// the same query (30 s) is reused unless `force`.
    public func load(_ next: TransactionListQuery, force: Bool = false) async {
        // A held delete reaches the server first, or the read would bring the row back.
        await flushDeferredDeletes()
        if let inFlight, inFlight.query == next {
            await inFlight.task.value
            if !force { return }
        }
        if !force, query == next, rows != nil, error == nil, let fetchedAt,
            now().timeIntervalSince(fetchedAt) < Self.staleAfter
        {
            return
        }
        if let query, Self.selectionScope(query) != Self.selectionScope(next) {
            // Any filter change clears the checkbox selection.
            selection.clear()
        }
        query = next
        listVersion += 1
        isFetchingMore = false
        let mine = listVersion
        let task = Task { await run(next, version: mine) }
        inFlight = (next, task)
        await task.value
        if inFlight?.task == task { inFlight = nil }
        await fillNarrowed()
    }

    /// The selection survives a sort or page-size change, not a filter, search or Show
    /// excluded change (`currentFilter`).
    private static func selectionScope(_ query: TransactionListQuery) -> TransactionListQuery {
        var scope = query
        scope.sort = nil
        scope.pageSize = 0
        return scope
    }

    private func run(_ next: TransactionListQuery, version: Int) async {
        do {
            let page = try await service.transactionPage(next, offset: 0)
            guard version == listVersion else { return }
            rows = page.items.map(TransactionRow.init)
            total = page.total
            loadedOffset = page.items.count
            editedSincePage = []
            error = nil
            fetchedAt = now()
            reconcileSelection()
        } catch is CancellationError {
            // `query` already names `next`: the rows still answer the previous query, so
            // they must not count as fresh for it.
            if version == listVersion { fetchedAt = nil }
            return
        } catch {
            guard version == listVersion else { return }
            self.error = DomainError.wrapping(error)
            fetchedAt = nil
        }
    }

    /// Another native screen changed accounts or their transactions (an account create,
    /// merge, close or reconcile): the list, the account filter and the pickers refetch on the
    /// next load instead of serving a cached answer.
    public func invalidate() {
        fetchedAt = nil
        allAccounts = []
        pickers.reset()
    }

    /// The screen was left: the rows go after `releaseDelay` unless it is shown again first.
    /// Coming back later shows the loading state, as the rows would refetch anyway once stale.
    public func didLeavePage() {
        returnPlace = (selectedId, scrollAnchor)
        releaseTask?.cancel()
        let delay = releaseDelay
        releaseTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.releaseRows()
        }
    }

    private func releaseRows() {
        releaseTask = nil
        guard state == nil, rows != nil else { return }
        guard inFlight == nil, !isFetchingMore, isSettled else {
            // A fetch, an edit or a delete is still running: try again once it had time to end.
            didLeavePage()
            return
        }
        listVersion += 1
        rows = nil
        total = 0
        loadedOffset = 0
        editedSincePage = []
        fetchedAt = nil
        visibleCache = nil
        returnPlace = nil
        MemoryRelief.shared.request(force: true)
    }

    /// The error state's Retry, and the reload after a create.
    public func reload() async {
        await load(currentQuery(), force: true)
    }

    /// A change elsewhere (a finished import, a pair of transfers found, a transaction added by a
    /// Shortcut): every loaded row is read again in one page, so the list keeps its length and
    /// scroll place.
    /// While the user is changing a row the answer would be older than the screen, so the list
    /// only goes stale.
    func refreshLoadedRows() async {
        // A page on its way may be older than the change.
        if let inFlight { await inFlight.task.value }
        fetchedAt = nil
        guard var query, rows != nil else { return await reload() }
        guard !isFetchingMore, isSettled, loadedOffset <= Self.balanceRefreshLimit else { return }
        let version = listVersion
        let edited = editedSincePage
        query.pageSize = max(query.pageSize, loadedOffset)
        guard let page = try? await service.transactionPage(query, offset: 0), version == listVersion, isSettled,
            edited == editedSincePage
        else { return }
        rows = page.items.map(TransactionRow.init)
        total = page.total
        loadedOffset = page.items.count
        editedSincePage = []
        fetchedAt = now()
        reconcileSelection()
    }

    /// No edit or delete is on its way.
    private var isSettled: Bool { updatesInFlight == 0 && !deletePending && deferredDeletes.isEmpty }

    /// `loadMore`: the next page after the loaded rows; a page answering an older query is
    /// dropped. A failure notices `txPage.loadMoreFailed` with Retry.
    public func loadMore() async {
        await loadMore(pageSize: nil)
    }

    private func loadMore(pageSize: Int?) async {
        guard rows != nil, !isFetchingMore, hasMore, inFlight == nil else { return }
        let deletes = !deferredDeletes.isEmpty
        await flushDeferredDeletes()
        // Read after the wait: the list may answer another query by now (A17-9).
        guard let query, rows != nil, !isFetchingMore, hasMore, inFlight == nil, error == nil else { return }
        var paged = query
        if let pageSize { paged.pageSize = max(pageSize, query.pageSize) }
        isFetchingMore = true
        let mine = listVersion
        do {
            // Pages of nothing but rows already shown (a whole page of them was edited) are passed.
            var appended = false
            repeat {
                let edited = editedSincePage
                let offset = max(0, loadedOffset - edited.count)
                let page = try await service.transactionPage(paged, offset: offset)
                guard mine == listVersion else { return }
                // Append in place: a new array per page would copy every loaded row.
                let existing = Set((rows ?? []).map(\.id))
                let fresh = page.items.filter { !existing.contains($0.id) }.map(TransactionRow.init)
                if rows == nil { rows = fresh } else { rows?.append(contentsOf: fresh) }
                loadedOffset = offset + page.items.count
                editedSincePage.subtract(edited)
                total = page.total
                appended = !fresh.isEmpty || page.items.isEmpty
            } while !appended && hasMore
        } catch is CancellationError {
            if mine == listVersion { isFetchingMore = false }
            return
        } catch {
            guard mine == listVersion else { return }
            let notice = notices.make(.error, "txPage.loadMoreFailed", detail: strings.t(.txPageLoadMoreFailedDesc))
            self.notice = notice
            pendingAction = TransactionPendingAction(noticeID: notice.id, action: .retryLoadMore)
            notices.offerAction(for: notice, titleKey: "common.retry", lifetime: 4, isUndo: false) { [weak self] in
                await self?.loadMore()
            }
        }
        if mine == listVersion {
            isFetchingMore = false
            if deletes { await refreshRunningBalances() }
        }
    }

    /// While a column filter hides rows, further pages load until enough rows match or none are
    /// left, so a match on a later page is found (A17-3, as `OwesModel.fillNarrowedRecent`).
    /// `shown` rows were there before and are not enough: scrolling asked for more.
    public func fillNarrowed(past shown: Int = 0) async {
        while !columnFilters.isEmpty, !Task.isCancelled, rows != nil, hasMore,
            visibleRows.count < max(Self.narrowedFillTarget, shown + 1)
        {
            let offset = loadedOffset
            await loadMore(pageSize: Self.narrowedPageSize)
            if loadedOffset == offset { return }
        }
    }
    /// About a screenful of rows.
    static let narrowedFillTarget = 25
    /// The filter reads many rows to find a few, so its pages are larger than a scrolled one.
    static let narrowedPageSize = 1000

    /// A page that scrolling asks for. Each page that arrives is compared with all the loaded rows on
    /// the main thread, in the middle of the scroll: few large pages stop it less often than many
    /// small ones, and a database on this Mac answers both at once.
    static let scrolledPageSize = 200
    /// Asked for this many rows before the end, so a fast scroll does not reach the end first.
    static let scrolledThreshold = 100

    /// A row was drawn: within the threshold of the end, the next page loads.
    public func rowAppeared(_ id: TransactionID) async {
        // Nothing to load past the last page: skip the search for the row.
        guard hasMore else { return }
        let shown = visibleRows
        let threshold = Self.scrolledThreshold
        // Only the last `threshold` rows can ask: scan that tail, not the whole list, for each drawn row.
        let tailStart = max(0, shown.count - max(1, threshold))
        guard let offset = shown[tailStart...].firstIndex(where: { $0.id == id }) else { return }
        if ServerTablePaging.shouldLoadMore(
            rowIndex: offset, shownCount: shown.count, threshold: threshold, hasMore: hasMore)
        {
            await loadMore(pageSize: Self.scrolledPageSize)
            await fillNarrowed(past: shown.count)
        }
    }

    /// `useAccounts({ active: "all" })`, once per visit.
    public func loadAllAccounts() async {
        if !allAccounts.isEmpty { return }
        if let accountsInFlight {
            await accountsInFlight.value
            return
        }
        let service = service
        let task = Task { [weak self] in
            guard let list = try? await service.allAccounts() else { return }
            self?.allAccounts = list
        }
        accountsInFlight = task
        await task.value
        accountsInFlight = nil
    }

    /// `useNeedsCategoryCount`: refetched after a change.
    public func refreshNeedsCategoryCount() async {
        if let countInFlight {
            await countInFlight.value
        }
        let service = service
        let task = Task { [weak self] in
            guard let total = try? await service.uncategorisedCount(recipientId: nil) else { return }
            self?.needsCategoryCount = total
        }
        countInFlight = task
        await task.value
        if countInFlight == task { countInFlight = nil }
    }

    /// `useRecipient(recipient_id)` of the banner.
    func loadBannerRecipient() async {
        let id = filters.recipientId
        guard id != bannerRecipientId else { return }
        bannerRecipientId = id
        guard let id else {
            bannerRecipient = .loading
            return
        }
        bannerRecipient = .loading
        do {
            let found = try await service.recipient(id: id)
            if bannerRecipientId == id { bannerRecipient = .found(found.name) }
        } catch {
            if bannerRecipientId == id { bannerRecipient = .failed }
        }
    }

    // MARK: Table

    /// The rows the table shows: the loaded rows through the client column filters.
    public var visibleRows: [TransactionRow] {
        let loaded = rows ?? []
        guard !columnFilters.isEmpty else { return loaded }
        let labels = labels
        let display = valueDisplay
        // Every row drawn, the footer and the header box ask for these rows; filtering a few
        // thousand of them each time made scrolling and hovering cost a pass over the list.
        if let cache = visibleCache, cache.filters == columnFilters, cache.labels == labels,
            cache.display == display, cache.revision == rowsRevision
        {
            return cache.result
        }
        let result = columnFilters.apply(loaded, display: display) { row, key in row.rawValue(key, labels: labels) }
        visibleCache = VisibleRowsCache(
            revision: rowsRevision, filters: columnFilters, labels: labels, display: display, result: result)
        visibleRowsBuilds += 1
        return result
    }

    /// The distinct values the column filter lists.
    public func filterValues(_ column: TransactionColumn) -> [String] {
        let labels = labels
        return LocalTableQuery.uniqueValues(rows ?? [], key: column.rawValue, display: valueDisplay) { row, key in
            row.rawValue(key, labels: labels)
        }
    }

    /// The columns shown after the select box.
    public var columns: [TransactionColumn] { TransactionColumn.shown(columnVisibility) }

    /// What an empty table says.
    public var emptyState: TransactionsEmptyState {
        if !columnFilters.isEmpty && !(rows ?? []).isEmpty { return .noFilterResults }
        return search.isEmpty ? .noTransactions : .noSearchResults
    }

    /// The account display names, for the Account cells.
    public var accountNames: [AccountID: String] {
        var names: [AccountID: String] = [:]
        for account in pickers.accounts where names[account.id] == nil {
            names[account.id] = Self.accountLabel(account)
        }
        return names
    }

    /// The header subtitle: `txPage.countInAccounts` with the active accounts, else
    /// `txPage.tableSubtitle`.
    public func subtitle() -> String {
        let accounts = pickers.accounts.count
        if accounts > 0 {
            return strings.t(.txPageCountInAccounts, ["n": String(total), "m": String(accounts)])
        }
        return strings.t(.txPageTableSubtitle, ["n": String(total)])
    }

    /// The footer: `table.shownOfFiltered` while column filters hide rows, else
    /// `table.loadedOf`, with ` · ` `table.scrollForMore` while more rows exist.
    public func footer() -> String {
        let loaded = rows?.count ?? 0
        let shown = visibleRows.count
        // An edited row stays listed after it left the query's rows.
        let total = max(total, loaded)
        var text =
            !columnFilters.isEmpty && shown != loaded
            ? strings.t(.tableShownOfFiltered, ["shown": String(shown), "total": String(total)])
            : strings.t(.tableLoadedOf, ["loaded": String(loaded), "total": String(total)])
        if hasMore { text += " · " + strings.t(.tableScrollForMore) }
        return text
    }

    // MARK: Column choices

    /// `useWidgetVisibility(TRANSACTIONS_COLUMNS_PAGE_KEY)`: read once per visit.
    public func loadColumnVisibility() async {
        if visibilityLoaded { return }
        if let visibilityInFlight {
            await visibilityInFlight.value
            return
        }
        let service = service
        let task = Task { [weak self] in
            do {
                let setting = try await service.setting(key: TransactionColumnVisibility.settingKey)
                guard let self else { return }
                self.visibilitySetting = setting.value
                self.visibilityBaseline = setting.expected.json
                self.columnVisibility = TransactionColumnVisibility.read(setting.value)
            } catch {
                if case .notFound = error as? DomainError {
                    self?.visibilityBaseline = .object(["exists": .bool(false)])
                }
            }
            self?.visibilityLoaded = true
        }
        visibilityInFlight = task
        await task.value
        visibilityInFlight = nil
    }

    /// A View menu column choice.
    public func setColumn(_ column: OptionalTransactionColumn, visible: Bool) {
        columnVisibility.stored[column.rawValue] = visible
        persistColumns()
    }

    /// View › Reset columns.
    public func resetColumns() {
        columnVisibility = TransactionColumnVisibility()
        columnResets += 1
        persistColumns()
    }

    private func persistColumns() {
        let columns = columnVisibility
        let previous = visibilitySaves
        let service = service
        visibilitySaves = Task { [weak self] in
            await previous?.value
            guard let self, let expected = self.visibilityBaseline else { return }
            do {
                let change = { (value: inout InsightWidgetVisibility) in
                    value = InsightWidgetVisibility(columns.written(into: value.json))
                }
                var value = InsightWidgetVisibility(self.visibilitySetting)
                change(&value)
                let saved = try await InsightWidgetVisibility.save(
                    value, change: change, expected: expected,
                    read: { try await service.setting(key: TransactionColumnVisibility.settingKey) },
                    write: {
                        try await service.saveSetting(
                            key: TransactionColumnVisibility.settingKey, value: $0, expected: $1)
                    })
                self.visibilitySetting = saved.value
                self.visibilityBaseline = .object(["exists": .bool(true), "value": saved.value])
            } catch {
                // The choice stays for this visit; the next visit reads the stored one.
                self.visibilityBaseline = nil
            }
        }
    }

    /// Waits for the column choices queued so far.
    public func settleColumns() async {
        await visibilitySaves?.value
    }

    // MARK: Inspector and focus

    /// The selected row, while it is loaded.
    public var selectedRow: TransactionRow? {
        guard let selectedId else { return nil }
        return rows?.first { $0.id == selectedId }
    }

    public func row(_ id: TransactionID) -> TransactionRow? {
        rows?.first { $0.id == id }
    }

    /// A row click, Enter or the row gaining focus: the inspector shows it.
    public func select(_ id: TransactionID) {
        guard selectedId != id || inspector == nil else { return }
        selectedId = id
        if let row = row(id) {
            makeInspector(for: row)
        } else {
            inspector = nil
        }
    }

    private func makeInspector(for row: TransactionRow) {
        guard inspector?.id != row.id else { return }
        inspector = TransactionInspectorModel(
            row: row, service: service, attachments: attachmentService,
            save: { [weak self] data, name in
                guard let self else { return false }
                return try await self.save(data, name)
            })
    }

    /// Below `dockedInspectorWidth` the inspector is a sheet. While it is, the Split dialog,
    /// the Delete alert and the Add sheet present from inside it (a window shows one sheet
    /// per presenter), so its Split and Delete keep the inspector open behind them.
    public func inspectorIsSheet(pageWidth: Double) -> Bool {
        pageWidth < Self.dockedInspectorWidth && selectedRow != nil && inspector != nil
    }

    /// The close button or Escape: the row loses the inspector and gets focus back.
    public func closeInspector() {
        let id = selectedId
        selectedId = nil
        inspector = nil
        focusRequest = id
    }

    /// A row gained keyboard focus: it is selected, unless focus is returning to it.
    public func rowFocused(_ id: TransactionID) {
        if focusRequest == id {
            focusRequest = nil
            return
        }
        select(id)
    }

    /// A row that left the loaded list closes the inspector; one that arrived later (a
    /// deep link answered by the screen) opens it.
    private func reconcileSelection() {
        if let rows {
            selection.keep(only: Set(rows.map(\.id)))
        }
        guard selectedId != nil else { return }
        if let row = selectedRow {
            makeInspector(for: row)
        } else if !isLoading, !(rows ?? []).isEmpty {
            self.selectedId = nil
            inspector = nil
        }
        if let quickLookId, row(quickLookId) == nil { self.quickLookId = nil }
    }

    /// A key on a focused row; returns the row focus moves to.
    public func handleRowKey(_ key: TransactionRowKey, from id: TransactionID) -> TransactionID? {
        let shown = visibleRows
        guard let index = shown.firstIndex(where: { $0.id == id }) else { return nil }
        switch key {
        case .up:
            return index > 0 ? shown[index - 1].id : nil
        case .down:
            return index + 1 < shown.count ? shown[index + 1].id : nil
        case .first:
            return index > 0 ? shown.first?.id : nil
        case .last:
            return index + 1 < shown.count ? shown.last?.id : nil
        case .pageUp:
            return index > 0 ? shown[max(index - Self.pageRows, 0)].id : nil
        case .pageDown:
            return index + 1 < shown.count ? shown[min(index + Self.pageRows, shown.count - 1)].id : nil
        case .extendUp, .extendDown:
            let next = key == .extendUp ? index - 1 : index + 1
            guard shown.indices.contains(next) else { return nil }
            selection.stretch(from: id, to: shown[next].id, in: shown.map(\.id))
            // The focus follows the range, and the inspector stays as it is.
            focusRequest = shown[next].id
            return nil
        case .open:
            select(id)
            return nil
        case .quickLook:
            toggleQuickLook(id)
            return nil
        case .close:
            if splitForm != nil {
                dismissSplit()
                return nil
            }
            guard let inspector else {
                clearSelection()
                return nil
            }
            guard !inspector.isSaving, !inspector.savingRule else { return nil }
            if inspector.editingField != nil {
                inspector.cancelEdit()
                return nil
            }
            if inspector.rulePayee != nil {
                inspector.rulePayee = nil
                return nil
            }
            closeInspector()
            return nil
        }
    }

    /// Space or the context menu's Quick Look; Space again closes it.
    public func toggleQuickLook(_ id: TransactionID) {
        if quickLookId == id {
            closeQuickLook()
        } else {
            quickLookId = id
        }
    }

    /// Quick Look closed: focus returns to its row.
    public func closeQuickLook() {
        let id = quickLookId
        quickLookId = nil
        if let id { focusRequest = id }
    }

    public var quickLookRow: TransactionRow? { quickLookId.flatMap(row) }

    // MARK: Checkbox selection

    private var shownIds: [TransactionID] { visibleRows.map(\.id) }

    public func toggleSelection(_ id: TransactionID) {
        selection.toggle(id)
    }

    /// Shift-click: a range from the last toggled row.
    public func extendSelection(to id: TransactionID) {
        selection.extend(to: id, in: shownIds)
    }

    /// Edit › Select All.
    public func selectAll() {
        selection.selectAll(shownIds)
    }

    /// The header box: every loaded row, or none.
    public func toggleSelectAll() {
        selection.toggleAll(shownIds)
    }

    public var allSelected: Bool { selection.mode == .filter || selection.coversAll(visibleRows.lazy.map(\.id)) }
    public var someSelected: Bool { !selection.ids.isEmpty && !allSelected }

    public func clearSelection() {
        selection.clear()
    }

    // MARK: Inline editing

    /// The Edit pencil, a double-click or Edit in row.
    public func startEditing(_ row: TransactionRow) {
        rowEditor = TransactionRowEditor(row: row, format: settings.numberFormat)
    }

    /// Cancel or Escape: focus returns to the row.
    public func cancelEditing() {
        let id = rowEditor?.id
        rowEditor = nil
        if let id { focusRequest = id }
    }

    /// The row's Save or Enter in the amount: the PATCH, then the server's row.
    public func saveEditing() async {
        guard let editor = rowEditor, let row = row(editor.id),
            let patch = editor.patch(for: row, format: settings.numberFormat)
        else { return }
        rowEditor = nil
        focusRequest = editor.id
        _ = await update(row.id, patch: patch, undoName: .undoEditTransaction)
    }

    // MARK: Row actions

    /// `handleSelectCategory`: the row shows the category at once, then the server's answer;
    /// a failure puts the old category back. `nil` clears it. A date or amount typed in the
    /// same row is saved along.
    public func selectCategory(_ row: TransactionRow, categoryId: CategoryID?) async {
        var patch = TransactionPatch()
        let typed = takeEditor(of: row, into: &patch)
        patch.categoryId = .some(categoryId)
        let name = categoryId == nil ? labels.uncategorized : categoryId.flatMap { pickers.categoryName($0) }
        let saved = await update(row.id, patch: patch, undoName: .undoChangeCategory) { edited in
            edited.categoryId = categoryId
            edited.categoryName = name
        }
        if !saved { reopen(typed) }
        await refreshAfterCategoryChange()
    }

    /// `handleSelectRecipient`, the same for the payee.
    public func selectRecipient(_ row: TransactionRow, recipientId: RecipientID?) async {
        var patch = TransactionPatch()
        let typed = takeEditor(of: row, into: &patch)
        patch.recipientId = .some(recipientId)
        let name = recipientId == nil ? labels.unknown : recipientId.flatMap { pickers.recipientName($0) }
        let saved = await update(row.id, patch: patch, undoName: .undoChangePayee) { edited in
            edited.recipientId = recipientId
            edited.recipientName = name
        }
        if !saved { reopen(typed) }
        if inspector?.id == row.id { await inspector?.load(recipientId: recipientId) }
        // The payee's default category counts as the row's (A01-7).
        await refreshNeedsCategoryCount()
    }

    /// A pick in the row being edited saves at once: what was typed joins its PATCH and the
    /// editor closes. An amount that does not parse keeps the editor open, so nothing typed is
    /// lost. Returns the editor that closed.
    private func takeEditor(of row: TransactionRow, into patch: inout TransactionPatch) -> TransactionRowEditor? {
        guard let editor = rowEditor, editor.id == row.id else { return nil }
        guard editor.addChanges(from: self.row(row.id) ?? row, format: settings.numberFormat, to: &patch) else {
            return nil
        }
        rowEditor = nil
        return editor
    }

    /// The save failed: the typed text comes back, unless another row is being edited by now.
    private func reopen(_ editor: TransactionRowEditor?) {
        if let editor, rowEditor == nil, row(editor.id) != nil { rowEditor = editor }
    }

    /// Exclude from totals / Include in totals and the Status toggle.
    public func toggleActive(_ row: TransactionRow) async {
        guard updatesInFlight == 0 else { return }
        var patch = TransactionPatch()
        patch.isActive = !row.isActive
        _ = await update(
            row.id, patch: patch, undoName: row.isActive ? .undoExcludeTransaction : .undoIncludeTransaction
        ) { edited in edited.isActive = !row.isActive }
        await refreshNeedsCategoryCount()
    }

    /// The PATCH every edit goes through: `optimistic` changes the loaded row first and is
    /// undone on failure. The server's row replaces it; a row excluded while Show excluded is
    /// off leaves the list, as the refetch would drop it. Notices `transactions.updated` or
    /// `transactions.updateFailedTitle` with the reason.
    ///
    /// - Parameter undoName: puts the edit in Edit › Undo under this name; `nil` for an Undo or
    ///   Redo itself.
    @discardableResult
    func update(
        _ id: TransactionID, patch: TransactionPatch, undoName: NativeTextKey? = nil,
        optimistic: ((inout TransactionRow) -> Void)? = nil
    ) async -> Bool {
        let before = row(id)
        if let optimistic, let index = rows?.firstIndex(where: { $0.id == id }), var edited = rows?[index] {
            optimistic(&edited)
            rows?[index] = edited
        }
        updatesInFlight += 1
        defer { updatesInFlight -= 1 }
        do {
            let wire = try await service.updateTransaction(id: id, patch: patch)
            if row(id) != nil { editedSincePage.insert(id) }
            if let index = rows?.firstIndex(where: { $0.id == id }), var merged = rows?[index] {
                merged.merge(wire)
                rows?[index] = merged
                if !listsExcluded && !merged.isActive { removeRow(id) }
            }
            if inspector?.id == id, let updated = row(id) { inspector?.tagSlugs = updated.tags.map(\.slug) }
            post(.success, "transactions.updated")
            if let undoName, let before, let change = TransactionChange(from: before, to: TransactionRow(wire)) {
                recordUndo(undoName, [change])
            }
            if patch.movesRunningBalances { await refreshRunningBalances() }
            return true
        } catch is CancellationError {
            if let before { restore(before) }
            return false
        } catch {
            if let before { restore(before) }
            post(.error, "transactions.updateFailedTitle", detail: error.localizedDescription)
            return false
        }
    }

    /// A change of amount, date, account, currency or exclusion moves the running balance of
    /// the row and of every later row in its ledger: the loaded range is read again and only
    /// the balances are taken, so the scroll position and any open editor stay.
    func refreshRunningBalances() async {
        guard var query, let loaded = rows, !loaded.isEmpty else { return }
        let mine = listVersion
        query.pageSize = min(Self.balanceRefreshLimit, max(loadedOffset, loaded.count))
        guard let page = try? await service.transactionPage(query, offset: 0), mine == listVersion else { return }
        var balances: [TransactionID: Decimal?] = [:]
        for item in page.items { balances.updateValue(item.runningBalance, forKey: item.id) }
        guard var current = rows else { return }
        var changed = false
        for index in current.indices {
            guard let balance = balances[current[index].id], current[index].runningBalance != balance else { continue }
            current[index].runningBalance = balance
            changed = true
        }
        if changed { rows = current }
    }

    /// The backend's page-size ceiling.
    static let balanceRefreshLimit = 5000

    private func restore(_ row: TransactionRow) {
        guard let index = rows?.firstIndex(where: { $0.id == row.id }) else { return }
        var restored = row
        // The running balance belongs to the list query.
        restored.runningBalance = rows?[index].runningBalance
        rows?[index] = restored
    }

    func removeRow(_ id: TransactionID) {
        guard let index = rows?.firstIndex(where: { $0.id == id }) else { return }
        rows?.remove(at: index)
        total = max(0, total - 1)
        // The server's list lost the row too: the next page starts one earlier, or it would
        // skip the row that moved up into this page.
        loadedOffset = max(0, loadedOffset - 1)
        editedSincePage.remove(id)
        reconcileSelection()
    }

    func refreshAfterCategoryChange() async {
        await refreshNeedsCategoryCount()
        if let inspector, let row = row(inspector.id) {
            await inspector.load(recipientId: row.recipientId, force: true)
        }
    }

    /// Duplicate: a copy confirmed as an intentional duplicate, then the first page again.
    public func duplicate(_ row: TransactionRow) async {
        guard let body = row.duplicateBody else { return }
        do {
            let created = try await service.createTransaction(body)
            post(.success, "transactions.created")
            recordCreation(.undoDuplicateTransaction, [TransactionRow(created)], again: body)
            await reload()
            await refreshNeedsCategoryCount()
        } catch {
            if case .conflict = error as? DomainError { return }
            post(.error, "transactions.createFailedTitle", detail: error.localizedDescription)
        }
    }

    /// Show all from {payee}: a fresh filter set of the payee, the search cleared.
    public func showAllFrom(_ row: TransactionRow) {
        guard let recipientId = row.recipientId else { return }
        searchText = ""
        search = ""
        lastSearchParam = nil
        var filters = TransactionFilters()
        filters.recipientId = recipientId
        filters.filterLabel = row.recipient(labels)
        shell?.navigate(to: .transactions(.init(filters: filters)))
    }

    /// Delete…: asks first.
    public func requestDelete(_ row: TransactionRow) {
        pendingDelete = row
    }

    public func cancelDelete() {
        pendingDelete = nil
    }

    /// The alert's Delete: the inspector closes if it shows the row and the row leaves the
    /// list at once. The DELETE waits for the Undo window (`deleteDelay`), so Undo puts the
    /// row back with everything it carries (splits, attachments, links) instead of recreating
    /// a copy (Astra report 1, finding 1). A failed DELETE puts the row back and notices
    /// `transactions.deleteFailedTitle`.
    public func confirmDelete() async {
        guard let row = pendingDelete else { return }
        pendingDelete = nil
        if selectedId == row.id {
            selectedId = nil
            inspector = nil
        }
        if rowEditor?.id == row.id { rowEditor = nil }
        let index = rows?.firstIndex(where: { $0.id == row.id })
        let removed = index.flatMap { rows?[$0] } ?? row
        removeRow(row.id)
        let id = row.id
        let delay = deleteDelay
        let task = Task { [weak self] in
            // Cancelled by a flush: send it now.
            try? await Task.sleep(for: delay)
            await self?.commitDelete(id)
        }
        deferredDeletes[id] = DeferredDelete(row: removed, index: index, task: task)
        let notice = notices.make(.success, "transactions.deleted")
        self.notice = notice
        pendingAction = TransactionPendingAction(noticeID: notice.id, action: .undoDelete(row))
        notices.offerAction(
            for: notice, titleKey: "common.undo", lifetime: 8, isUndo: true, undoName: .menuDelete
        ) { [weak self] in
            await self?.restoreDeleted(row)
        }
    }

    /// Sends every held delete now and waits for them: before a read, and on quit.
    public func flushDeferredDeletes() async {
        let tasks = deferredDeletes.values.map(\.task)
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
    }

    private func commitDelete(_ id: TransactionID) async {
        guard let held = deferredDeletes.removeValue(forKey: id) else { return }
        deletePending = true
        defer { deletePending = false }
        let service = service
        let request = Task { try await service.deleteTransaction(id: id) }
        sentDeletes[id] = request
        do {
            _ = try await request.value
            await refreshNeedsCategoryCount()
            // A flush is cancelled work: the read or the page after it brings the balances.
            if !Task.isCancelled { await refreshRunningBalances() }
        } catch {
            sentDeletes[id] = nil
            putBack(held)
            post(.error, "transactions.deleteFailedTitle", detail: error.localizedDescription)
        }
    }

    private func putBack(_ held: DeferredDelete) {
        guard let current = rows, !current.contains(where: { $0.id == held.row.id }) else { return }
        // Read the count before the in-place insert: an argument that reads `rows` while its
        // modify accessor is open is an exclusivity violation at runtime.
        let position = min(held.index ?? 0, current.count)
        rows?.insert(held.row, at: position)
        total += 1
        loadedOffset += 1
        reconcileSelection()
    }

    /// The notice's action: Undo (also ⌘Z) or Retry.
    public func performPendingAction() async {
        guard let pending = pendingAction else { return }
        pendingAction = nil
        if notice?.id == pending.noticeID { notice = nil }
        switch pending.action {
        case .retryLoadMore:
            await loadMore()
        case .undoDelete(let row):
            await restoreDeleted(row)
        }
    }

    private func restoreDeleted(_ row: TransactionRow) async {
        if let held = deferredDeletes.removeValue(forKey: row.id) {
            // Still held: the server never lost it.
            held.task.cancel()
            putBack(held)
            post(.success, "transactions.restored")
            return
        }
        // Already sent (a read or quit flushed it): the server puts it back.
        guard let request = sentDeletes.removeValue(forKey: row.id) else { return }
        // A delete that failed put the row back and said so itself
        guard let restore = try? await request.value else { return }
        do {
            try await restore()
            post(.success, "transactions.restored")
            await reload()
            await refreshNeedsCategoryCount()
        } catch {
            post(.error, "transactions.restoreFailedTitle", detail: error.localizedDescription)
        }
    }

    public func attachNotices(_ center: NativeNoticeCenter) {
        notices.attach(center) { [weak self] in self?.clearNotice($0) }
    }

    /// The label of the notice's action button.
    public func actionTitle(for notice: ScreenNotice) -> String? {
        guard let pendingAction, pendingAction.noticeID == notice.id else { return nil }
        switch pendingAction.action {
        case .undoDelete: return strings.t(.commonUndo)
        case .retryLoadMore: return strings.t(.commonRetry)
        }
    }

    /// ⌘Z answers only an Undo.
    public var actionIsUndo: Bool {
        if case .undoDelete? = pendingAction?.action { return true }
        return false
    }

    // MARK: Inspector actions

    /// The Details Save: the edited field's PATCH; the field stays open on failure.
    public func saveDetail() async {
        guard let inspector, let row = row(inspector.id),
            let patch = inspector.patch(accounts: pickers.accounts, format: settings.numberFormat)
        else { return }
        inspector.isSaving = true
        defer { inspector.isSaving = false }
        if await update(row.id, patch: patch, undoName: .undoEditTransaction) {
            inspector.cancelEdit()
        }
    }

    /// The Tags field: the chips change at once; a failure puts the row's tags back.
    public func setTags(_ slugs: [String]) async {
        guard let inspector, let row = row(inspector.id) else { return }
        inspector.tagSlugs = slugs
        var patch = TransactionPatch()
        patch.tags = slugs
        if !(await update(row.id, patch: patch, undoName: .undoChangeTags)) {
            inspector.tagSlugs = (self.row(row.id) ?? row).tags.map(\.slug)
        }
    }

    /// Use for all: the payee's other uncategorised transactions get this row's category.
    public func useForAll() async {
        guard let inspector, let row = row(inspector.id), let recipientId = row.recipientId,
            let categoryId = row.categoryId
        else { return }
        do {
            let result = try await service.categorizeUncategorised(
                recipientId: recipientId, categoryId: categoryId,
                expectedCount: inspector.uncategorisedCount ?? 0)
            let toast = Self.bulkUpdatedNotice(result, language: strings.language)
            notice = notices.make(.success, toast.key, toast.variables)
            await reload()
            await refreshAfterCategoryChange()
        } catch {
            post(.error, "txPage.bulk.failed", detail: error.localizedDescription)
        }
    }

    /// `useBulkUpdateTransactions`'s notice: the plural key `tc` picks for the count, with
    /// `{count}` filled like `tc`.
    static func bulkUpdatedNotice(_ result: BulkUpdateResult, language: NativeLanguage)
        -> (key: String, variables: [String: String])
    {
        func plural(_ key: String, _ count: Int, _ variables: [String: String]) -> (
            key: String, variables: [String: String]
        ) {
            let category = PluralCategory.of(count, language: language).rawValue
            return ("\(key).\(category)", variables.merging(["count": String(count)]) { given, _ in given })
        }
        if result.matched != result.requested {
            return plural(
                "txPage.bulk.updatedSelectionChanged", result.updated,
                [
                    "affected": String(result.updated), "requested": String(result.requested),
                    "matched": String(result.matched),
                ])
        }
        if result.updated == result.requested {
            return plural("txPage.bulk.updated", result.updated, ["n": String(result.updated)])
        }
        return plural(
            "txPage.bulk.updatedOf", result.requested,
            [
                "affected": String(result.updated), "requested": String(result.requested),
                "skipped": String(result.requested - result.updated),
            ])
    }

    /// Always use: the payee's default category becomes this row's.
    public func alwaysUse() async {
        guard let inspector, let row = row(inspector.id), let recipientId = row.recipientId,
            let categoryId = row.categoryId
        else { return }
        do {
            try await service.setRecipientDefaultCategory(recipientId: recipientId, categoryId: categoryId)
            post(.success, "recipients.updated")
            await inspector.load(recipientId: recipientId, force: true)
            // The category pickers name the payee's default.
            if let recipient = inspector.recipient { pickers.remember(recipient) }
        } catch {
            post(.error, "recipients.updateFailedTitle", detail: error.localizedDescription)
        }
    }

    /// Edit rule…: `/recipients`.
    public func editRule() {
        shell?.navigate(to: .recipients(.init()))
    }

    /// The attachment delete failed: the screen's notice.
    public func reportAttachmentDeleteFailure() {
        guard let inspector, let error = inspector.attachments.deleteError else { return }
        inspector.attachments.clearDeleteError()
        post(.error, "txPage.deleteAttachmentError", detail: error.localizedDescription)
    }

    /// The attachment download failed: the screen's `txPage.downloadAttachmentError` notice.
    public func reportAttachmentDownloadFailure() {
        guard let inspector, let error = inspector.attachments.downloadError else { return }
        inspector.attachments.clearDownloadError()
        post(.error, "txPage.downloadAttachmentError", detail: error.localizedDescription)
    }

    // MARK: Export

    /// The banner's Export CSV / Export JSON: the filtered rows, saved where the Save panel
    /// says. Notices `txPage.toast.exportSuccess` once written, or `txPage.toast.exportFailed`.
    public func export(_ format: ExportFormat) async {
        guard exportingFormat == nil else { return }
        exportingFormat = format
        defer { exportingFormat = nil }
        let query = TransactionExportQuery(filters: filters, search: search, includeExcluded: listsExcluded)
        do {
            let data = try await service.exportFilteredTransactions(format, query: query)
            if try await save(data, query.fileName(format, today: today)) {
                post(.success, "txPage.toast.exportSuccess")
            }
        } catch is CancellationError {
            return
        } catch {
            post(.error, "txPage.toast.exportFailed", detail: error.localizedDescription)
        }
    }

    // MARK: Sheets

    /// Add transaction (`new=1`, ⌘N, the header button): the kept form, or a fresh one. A receipt
    /// is another transaction than the one a kept form was for.
    public func requestAdd(isFresh: Bool = false) {
        if addForm?.isOutdated == true { addForm = nil }
        if addForm == nil || isFresh {
            let days = calendar
            let clock = now
            addForm = AddTransactionModel(
                defaultCurrency: LedgerCurrency.display(settings), pickers: pickers, calendar: days,
                today: { PlannedDay(clock(), calendar: days) })
        }
        isAddPresented = true
    }

    /// Cancel, Escape or the close button: the form stays for next time.
    public func dismissAdd() {
        isAddPresented = false
    }

    /// Split transaction: the dialog for the row, its existing splits loading.
    public func requestSplit(_ row: TransactionRow) {
        guard Self.splitIsNative else { return }
        splitRequest = row
        splitForm = SplitDialogModel(row: row, service: splitsService)
    }

    public func dismissSplit() {
        splitRequest = nil
        splitForm = nil
    }

    /// The Add sheet's or the Bulk tag dialog's unsaved work (`useUnsavedChanges`) holds a
    /// navigation to another page behind the Leave this page? alert.
    public var leaveGuard: NativeLeaveGuard {
        NativeLeaveGuard(
            id: TransactionsScreen.path,
            hasUnsavedChanges: { [weak self] in self?.hasUnsavedChanges ?? false },
            discard: { [weak self] in self?.discardUnsavedChanges() })
    }

    public var hasUnsavedChanges: Bool {
        if isAddPresented, addForm?.isDirty == true { return true }
        if bulkDialog == .tag, !bulkDrafts.tagsEmpty { return true }
        return false
    }

    private func discardUnsavedChanges() {
        isAddPresented = false
        addForm = nil
        if bulkDialog == .tag { bulkDialog = nil }
        bulkDrafts.tagsToAdd = []
        bulkDrafts.tagsToRemove = []
    }

    // MARK: Notices

    /// The notice was dismissed or timed out; its action goes with it.
    public func clearNotice(_ id: Int) {
        if notice?.id == id { notice = nil }
        if pendingAction?.noticeID == id { pendingAction = nil }
    }

    /// The Undo notice lives as long as its Undo.
    public func duration(of notice: ScreenNotice) -> Duration {
        if pendingAction?.noticeID == notice.id, actionIsUndo { return Self.undoDuration }
        return Self.noticeDuration
    }

    func post(_ kind: ScreenNotice.Kind, _ key: String, _ variables: [String: String] = [:], detail: String? = nil) {
        notice = notices.make(kind, key, variables, detail: detail)
    }


    /// The screen went away: its dialogs, editors and table state go with it, like an
    /// unmounted page. The loaded list stays cached; a notice and its Undo stay.
    public func disappear() {
        visibleCache = nil
        pendingDelete = nil
        rowEditor = nil
        quickLookId = nil
        isAddPresented = false
        addForm = nil
        splitRequest = nil
        splitForm = nil
        bulkDialog = nil
        bulkConfirmation = nil
        bulkDrafts = TransactionBulkDrafts()
        selectedId = nil
        // `returnPlace`, copied when the page was left, survives the view going away (#64).
        scrollAnchor = nil
        inspector = nil
        focusRequest = nil
        selection.clear()
        columnFilters.removeAll()
        showAll = false
        visibilityLoaded = false
        bannerRecipientId = nil
        pickers.reset()
    }
}

/// The filtered rows of `TransactionsModel.visibleRows` and what they were built from.
private struct VisibleRowsCache {
    /// `TransactionsModel.rowsRevision`: holding the rows themselves would make every change to
    /// them copy the list.
    let revision: Int
    let filters: ServerColumnFilters
    let labels: TransactionLabels
    let display: TableValueDisplay
    let result: [TransactionRow]
}
