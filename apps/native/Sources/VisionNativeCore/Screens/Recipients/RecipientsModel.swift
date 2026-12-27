public import Foundation
import Observation

/// The inline edit of one payee row: the name and notes inputs.
public struct PayeeRowEdit: Equatable, Sendable {
    public let id: RecipientID
    public var name: String
    public var notes: String

    public init(id: RecipientID, name: String, notes: String) {
        self.id = id
        self.name = name
        self.notes = notes
    }
}

/// The Add payee dialog (`AddRecipientDialog`).
public struct PayeeAddDraft: Equatable, Sendable {
    /// The Name input's `maxLength`.
    public static let nameLimit = 200
    /// The Notes textarea's `maxLength`.
    public static let notesLimit = 1000

    public private(set) var name = ""
    public private(set) var notes = ""
    /// Set by a submit: the name error shows while the trimmed name is empty.
    public internal(set) var submitted = false
    public internal(set) var isSaving = false

    public init() {}

    public mutating func setName(_ text: String) {
        name = String(text.prefix(Self.nameLimit))
    }

    public mutating func setNotes(_ text: String) {
        notes = String(text.prefix(Self.notesLimit))
    }

    /// `form.nameRequired` under the name.
    public var showsNameError: Bool {
        submitted && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// What the notice's action does.
enum PayeePendingAction {
    /// `undoNotice`'s Undo of a status flip: the payee and the status it restores.
    case undoStatus(OpenAPI.Recipient, restore: Bool)
    /// Merge's rule suggestion: Create rule on the primary.
    case createRule(primaryId: RecipientID, pattern: String, kind: MatchRuleKind)
}

/// The state of `/recipients` (RecipientsPage): the server-paged payees table with its View
/// menu (Show inactive, Uncategorized only), search, sort, column filters on the loaded
/// rows, infinite scroll and its load-more Retry, the inline edit, each row's ••• menu
/// (Edit, Match rules, Unlink, Mark inactive / active with Undo, Delete), and the Add payee,
/// Merge payees and Match rules dialogs.
@MainActor
@Observable
public final class RecipientsModel {
    /// `QUERY_STALE_TIME_MS.FREQUENT` of `useVirtualRecipients`.
    public static let staleAfter: TimeInterval = 30
    /// How long the merge picker's full payee list stays fresh.
    public static let mergeListStaleAfter: TimeInterval = 120
    /// Merge payees loads every payee in pages of 1000.
    public nonisolated static let mergePageSize = 1000
    public static let noticeDuration: Duration = .seconds(4)
    /// `DEFAULT_UNDO_TTL_MS` of `undoNotice`.
    public static let undoDuration: Duration = .seconds(8)
    /// The rule suggestion notice's `duration`.
    public static let suggestionDuration: Duration = .seconds(10)

    /// The loaded payees; `nil` until the first page.
    public private(set) var rows: [OpenAPI.Recipient]? { didSet { shownRowsCache = nil } }
    public private(set) var total = 0
    public private(set) var error: APIError?
    public private(set) var isFetchingMore = false
    /// `recipientsPage.loadMoreFailed` with Retry.
    public private(set) var loadMoreFailed = false
    /// The search input as typed; the URL holds the gated value.
    public var searchText = ""
    /// The column filters over the loaded rows (never sent to the server).
    public private(set) var columnFilters = ServerColumnFilters() { didSet { shownRowsCache = nil } }
    /// The row in inline edit.
    public var editing: PayeeRowEdit? {
        didSet { if editingId != editing?.id { editingId = editing?.id } }
    }
    /// The row being edited. The rows read this and not `editing`, which changes with every typed
    /// character.
    public private(set) var editingId: RecipientID?

    /// The Add payee dialog.
    public var add: PayeeAddDraft?
    /// Bumped when a failed Add payee submit should focus the name.
    public internal(set) var addFocusRequest = 0
    /// The Merge payees dialog and its selection, kept while the dialog is dismissed.
    public let merge: PayeeMergeState
    /// The Match rules dialog.
    public var rules: MatchRulesState?
    /// The Delete payee alert, for this payee.
    public internal(set) var pendingDelete: OpenAPI.Recipient?
    /// A write is on its way (the row menu's items disable).
    public internal(set) var isUpdating = false
    public internal(set) var isTogglingStatus = false
    public internal(set) var isDeleting = false
    public internal(set) var isUnmerging = false
    public internal(set) var notice: ScreenNotice?
    @ObservationIgnored private(set) var pendingAction: (noticeID: Int, action: PayeePendingAction)?  // lint:allow raw-id local notice counter, not an API entity

    @ObservationIgnored let service: any RecipientsService
    @ObservationIgnored weak var shell: NativeShellModel?
    @ObservationIgnored var notices = NoticeCounter()
    @ObservationIgnored private(set) var visible = false
    @ObservationIgnored let now: @Sendable () -> Date
    @ObservationIgnored private var loadedKey: PayeeTableKey?
    @ObservationIgnored private var fetchedAt: Date?
    @ObservationIgnored private var offset = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var inFlight: (key: PayeeTableKey, task: Task<Void, Never>)?
    @ObservationIgnored private var shownRowsCache: (none: String, display: TableValueDisplay, rows: [OpenAPI.Recipient], indices: [RecipientID: Int])?

    public init(service: any RecipientsService, now: @escaping @Sendable () -> Date = { Date() }) {
        self.service = service
        self.now = now
        merge = PayeeMergeState(service: service, now: now)
        merge.owner = self
    }

    func attach(_ shell: NativeShellModel) {
        self.shell = shell
    }

    var strings: any Localizing { shell?.strings ?? DictionaryStrings(language: .en, table: [:]) }
    public var settings: NativeAppSettings { shell?.settings ?? .defaults }

    /// The pickers the inline category edit lists (shared with Transactions).
    public var pickers: PickerDataModel? { shell?.transactions.pickers }

    // MARK: Visibility

    /// The screen appeared: the search input takes the URL's search, and the first page
    /// loads (a fresh one is reused).
    public func appear() async {
        visible = true
        searchText = state?.search ?? ""
        await load()
    }

    /// The screen went away: the inline edit, the dialogs and the alert close. Merge
    /// payees' selection stays, like the mounted-but-closed web dialog.
    public func disappear() {
        visible = false
        shownRowsCache = nil
        editing = nil
        add = nil
        rules = nil
        pendingDelete = nil
        merge.isOpen = false
    }

    /// Merge payees' selection blocks leaving the screen (`useUnsavedChanges`).
    public var leaveGuard: NativeLeaveGuard {
        NativeLeaveGuard(
            id: RecipientsScreen.path,
            hasUnsavedChanges: { [weak self] in self?.merge.hasSelection ?? false },
            discard: { [weak self] in self?.merge.reset() })
    }

    // MARK: Route state

    /// The destination's state, read only while shown.
    private var state: Destination.Recipients? {
        guard visible, case .recipients(let state)? = shell?.destination else { return nil }
        return state
    }

    private func write(_ change: (inout Destination.Recipients) -> Void) {
        guard var next = state else { return }
        change(&next)
        shell?.replace(with: .recipients(next))
    }

    public var showAll: Bool { state?.showAll ?? false }

    public var uncategorizedOnly: Bool { state?.uncategorized ?? false }

    /// The committed server search.
    public var search: String { state?.search ?? "" }

    public var sort: LocalTableSort? { state?.sort }

    /// `appSettings.defaultPageSize`.
    public var pageSize: Int { settings.defaultPageSize > 0 ? settings.defaultPageSize : 50 }

    /// What the first page depends on; a change reloads it.
    public var tableKey: PayeeTableKey {
        PayeeTableKey(
            query: PayeePageQuery(
                active: !showAll, search: search.isEmpty ? nil : search, uncategorized: uncategorizedOnly,
                sortBy: sort?.key, sortDir: sort.map { $0.ascending ? "asc" : "desc" }),
            pageSize: pageSize)
    }

    /// View menu: Show inactive.
    public func setShowAll(_ on: Bool) async {
        guard visible else { return }
        write { $0.showAll = on }
        await load()
    }

    /// View menu: Uncategorized only.
    public func setUncategorizedOnly(_ on: Bool) async {
        guard visible else { return }
        write { $0.uncategorized = on }
        await load()
    }

    /// The debounced search: the gated text goes to the URL, then the first page.
    public func commitSearch() async {
        guard visible else { return }
        let gated = RecipientsScreen.gate(searchText)
        if gated != search {
            write { $0.search = gated }
        }
        await load()
    }

    /// A header's sort button: ascending, descending, then none, sorted by the server.
    public func toggleSort(_ key: String) async {
        await setSort(LocalTableSort.cycled(sort, key: key))
    }

    public func setSort(_ next: LocalTableSort?) async {
        guard visible else { return }
        // `handleSortChange`: a sort on an unknown column clears it.
        write { $0.sort = next.flatMap { RecipientsScreen.sortKeys.contains($0.key) ? $0 : nil } }
        await load()
    }

    /// A column filter (empty removes it); only the loaded rows are filtered.
    public func setColumnFilter(_ key: String, to value: String) {
        columnFilters.set(key, to: value)
    }

    /// Clear all: the search, the column filters and the sort.
    public func clearAll() async {
        guard visible else { return }
        searchText = ""
        columnFilters.removeAll()
        write { state in
            state.search = ""
            state.sort = nil
        }
        await load()
    }

    /// The table chrome's query: the typed search, the URL's sort and the column filters.
    public var tableQuery: LocalTableQuery {
        var query = LocalTableQuery()
        query.search = searchText
        for filter in columnFilters.filters { query.setFilter(filter.key, to: filter.value) }
        if let sort {
            query.toggleSort(sort.key)
            if !sort.ascending { query.toggleSort(sort.key) }
        }
        return query
    }

    /// A change the table chrome made to `tableQuery`: Clear all, the search input and its
    /// ×, a sort button or a column filter.
    public func apply(_ next: LocalTableQuery) async {
        let current = tableQuery
        if next == current { return }
        if !next.showsClearAll && current.showsClearAll {
            await clearAll()
            return
        }
        if next.filters != current.filters {
            columnFilters.removeAll()
            for filter in next.filters { columnFilters.set(filter.key, to: filter.value) }
        }
        if next.search != current.search {
            searchText = next.search
            // The × clears at once; typing waits for the debounce.
            if next.search.isEmpty { await commitSearch() }
        }
        if next.sort != current.sort {
            await setSort(next.sort)
        }
        await fillNarrowed()
    }

    // MARK: Loading

    public var isLoading: Bool { rows == nil && error == nil }

    /// More rows exist on the server.
    public var hasMore: Bool { rows != nil && offset < total }

    /// How the table writes its values, for the column filters.
    private var valueDisplay: TableValueDisplay {
        TableValueDisplay(
            settings, trueLabel: strings.t(.recipientsPageStatusActive),
            falseLabel: strings.t(.recipientsPageStatusInactive))
    }

    /// The rows the table shows: the loaded rows narrowed by the column filters.
    public var shownRows: [OpenAPI.Recipient] {
        // Read observable inputs even on a cache hit so consumers keep their dependencies.
        let rows = rows ?? []
        let filters = columnFilters
        let none = strings.t(.recipientsPageNone)
        let display = valueDisplay
        if let cached = shownRowsCache, cached.none == none, cached.display == display { return cached.rows }
        let interval = NativePerformance.begin("Recipients.presentation")
        defer { NativePerformance.end("Recipients.presentation", interval) }
        let shown = filters.apply(rows, display: display) { payee, key in
            PayeeColumns.value(payee, key: key, none: none)
        }
        let indices = Dictionary(shown.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        shownRowsCache = (none, display, shown, indices)
        return shown
    }

    /// A column filter's value list: the distinct raw values of the loaded rows.
    public func filterValues(_ key: String) -> [String] {
        let none = strings.t(.recipientsPageNone)
        return LocalTableQuery.uniqueValues(rows ?? [], key: key, display: valueDisplay) { payee, key in
            PayeeColumns.value(payee, key: key, none: none)
        }
    }

    /// The first page for the current key: one request at a time, a fresh answer reused
    /// unless `force`. The loaded rows stay until the new page arrives, and a reload of the same
    /// key reads as many rows as were loaded, so the place in the list stays (A18-6).
    public func load(force: Bool = false) async {
        let key = tableKey
        if let inFlight, inFlight.key == key {
            await inFlight.task.value
            if !force { return }
        }
        if !force, loadedKey == key, rows != nil, error == nil, let fetchedAt,
            now().timeIntervalSince(fetchedAt) < Self.staleAfter
        {
            return
        }
        let service = service
        let wanted = loadedKey == key && rows != nil ? max(key.pageSize, offset) : key.pageSize
        let task = Task { [weak self] in
            do {
                let page = try await Self.firstRows(wanted, of: key.query, service: service)
                guard let self, self.tableKey == key || !self.visible else { return }
                self.generation += 1
                self.rows = page.items
                self.total = page.total
                self.offset = page.items.count
                self.error = nil
                self.loadMoreFailed = false
                self.loadedKey = key
                self.fetchedAt = self.now()
                if let editing = self.editing, !page.items.contains(where: { $0.id == editing.id }) {
                    self.editing = nil
                }
            } catch is CancellationError {
                return
            } catch {
                guard let self, self.tableKey == key || !self.visible else { return }
                self.error = APIError.wrapping(error)
                self.fetchedAt = nil
            }
        }
        inFlight = (key, task)
        await task.value
        if inFlight?.task == task { inFlight = nil }
        await fillNarrowed()
    }

    /// The first `count` payees, in pages the server allows.
    private static func firstRows(
        _ count: Int, of query: PayeePageQuery, service: any RecipientsService
    ) async throws -> (items: [OpenAPI.Recipient], total: Int) {
        let limit = min(count, mergePageSize)
        let first = try await service.payeePage(query, offset: 0, limit: limit)
        var items = first.items
        var total = first.total
        while items.count < min(count, total) {
            let page = try await service.payeePage(query, offset: items.count, limit: limit)
            if page.items.isEmpty { break }
            items += page.items
            total = page.total
        }
        return (items, total)
    }

    /// The error state's Retry: `refetch()`.
    public func retry() async {
        await load(force: true)
    }

    /// Another screen changed the payees.
    public func invalidate() {
        fetchedAt = nil
    }

    /// Infinite scroll: the next page, appended without repeats. A failure shows the
    /// load-more alert, whose Retry asks for the same offset.
    public func loadMore() async {
        await loadMore(pageSize: nil)
    }

    private func loadMore(pageSize: Int?) async {
        guard rows != nil, hasMore, !isFetchingMore, let key = loadedKey else { return }
        isFetchingMore = true
        loadMoreFailed = false
        let generation = generation
        defer { isFetchingMore = false }
        do {
            let page = try await service.payeePage(key.query, offset: offset, limit: max(pageSize ?? 0, key.pageSize))
            guard self.generation == generation else { return }
            let existing = Set((rows ?? []).map(\.id))
            let added = page.items.filter { !existing.contains($0.id) }
            let current = rows ?? []
            rows = current + added
            offset += page.items.count
            total = page.total
        } catch {
            if self.generation == generation { loadMoreFailed = true }
        }
    }

    /// While a column filter hides rows, further pages load until enough payees match or none
    /// are left, so a match on a later page is found (A18-4, as `OwesModel.fillNarrowedRecent`).
    /// `shown` rows were there before and are not enough: scrolling asked for more.
    public func fillNarrowed(past shown: Int = 0) async {
        while !columnFilters.isEmpty, !Task.isCancelled, hasMore, !loadMoreFailed, inFlight == nil,
            shownRows.count < max(TransactionsModel.narrowedFillTarget, shown + 1)
        {
            let start = offset
            await loadMore(pageSize: Self.mergePageSize)
            if offset == start { return }
        }
    }

    /// A drawn row near the end asks for the next page.
    public func rowAppeared(_ id: RecipientID) async {
        let shown = shownRows
        guard let index = shownRowsCache?.indices[id] else { return }
        let threshold = ServerTablePaging.loadMoreThreshold(pageSize: pageSize)
        guard
            ServerTablePaging.shouldLoadMore(
                rowIndex: index, shownCount: shown.count, threshold: threshold, hasMore: hasMore),
            !loadMoreFailed
        else { return }
        await loadMore()
        await fillNarrowed(past: shown.count)
    }

    // MARK: Rows

    /// The name link.
    public func openTransactions(_ payee: OpenAPI.Recipient) {
        guard visible else { return }
        shell?.navigate(to: .transactions(.init(filters: RecipientsScreen.transactionsFilters(payee))))
    }

    /// The default category badge's text.
    public func categoryText(_ payee: OpenAPI.Recipient) -> String {
        PayeeColumns.categoryLabel(payee.defaultCategoryName) ?? strings.t(.recipientsPageNone)
    }

    /// Double-click or the row menu's Edit: inline edit of that row.
    public func startEditing(_ payee: OpenAPI.Recipient) {
        editing = PayeeRowEdit(id: payee.id, name: payee.name, notes: payee.notes ?? "")
    }

    /// Cancel (✗) or Escape.
    public func cancelEditing() {
        editing = nil
    }

    /// Save (✓) or Return: `PATCH /api/recipients/:id` with `{ name, notes, is_active }`. Without a
    /// name the row stays in edit mode and says what is missing, as the Add dialog does.
    public func saveEditing() async {
        guard !isUpdating, let edit = editing, let payee = rows?.first(where: { $0.id == edit.id }) else { return }
        guard hasName(edit) else { return }
        await update(
            payee.id, PayeePatch(name: edit.name, notes: edit.notes, isActive: payee.isActive),
            from: PayeePatch(name: payee.name, notes: payee.notes ?? "", isActive: payee.isActive), undoName: .undoEditPayee)
    }

    private func hasName(_ edit: PayeeRowEdit) -> Bool {
        if !edit.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        post(.error, "form.nameRequired")
        return false
    }

    /// The inline category combobox: the default category is set at once (`null` for none),
    /// with a name or note typed in the same row (A18-2), and edit mode ends.
    public func setDefaultCategory(_ payee: OpenAPI.Recipient, to categoryId: CategoryID?) async {
        var patch = PayeePatch(defaultCategoryId: .some(categoryId))
        var old = PayeePatch(defaultCategoryId: .some(payee.defaultCategoryId))
        if let edit = editing, edit.id == payee.id {
            guard hasName(edit) else { return }
            if edit.name != payee.name {
                patch.name = edit.name
                old.name = payee.name
            }
            if edit.notes != payee.notes ?? "" {
                patch.notes = edit.notes
                old.notes = payee.notes ?? ""
            }
        } else {
            editing = nil
        }
        await update(payee.id, patch, from: old, undoName: .undoChangeCategory)
    }

    private func update(
        _ id: RecipientID, _ patch: PayeePatch, from old: PayeePatch, undoName: NativeTextKey
    ) async {
        guard await write(patch, to: id) else { return }
        notices.recordEdit(undoName, from: old, to: patch) { [weak self] patch in
            await self?.write(patch, to: id) ?? false
        }
    }

    /// The row's edit mode ends once the write succeeded: after a failure the typed text is
    /// still there (A18-7).
    private func write(_ patch: PayeePatch, to id: RecipientID) async -> Bool {
        isUpdating = true
        defer { isUpdating = false }
        do {
            try await service.updatePayee(id: id, patch: patch)
        } catch {
            post(.error, "recipients.updateFailedTitle", detail: errorText(error))
            return false
        }
        if editing?.id == id { editing = nil }
        post(.success, "recipients.updated")
        await refreshAfterWrite(touchesTransactions: false)
        return true
    }

    /// The row menu's Mark inactive / Mark active: the PATCH at once, then the Undo notice.
    public func toggleStatus(_ payee: OpenAPI.Recipient) async {
        guard !isTogglingStatus else { return }
        let nextActive = !payee.isActive
        isTogglingStatus = true
        defer { isTogglingStatus = false }
        do {
            try await service.updatePayee(id: payee.id, patch: PayeePatch(isActive: nextActive))
        } catch {
            post(.error, "recipientsPage.toggleFailed", detail: errorText(error))
            return
        }
        let notice = notices.make(
            .success, nextActive ? "recipientsPage.toast.active" : "recipientsPage.toast.inactive", ["name": payee.name]
        )
        self.notice = notice
        pendingAction = (notice.id, .undoStatus(payee, restore: !nextActive))
        notices.offerAction(
            for: notice, titleKey: "common.undo", lifetime: 8, isUndo: true,
            undoName: nextActive ? .undoMarkActive : .undoMarkInactive,
            redo: { [weak self] in await self?.restoreStatus(id: payee.id, active: nextActive) ?? false }
        ) { [weak self] in
            await self?.restoreStatus(id: payee.id, active: !nextActive)
        }
        await refreshAfterWrite(touchesTransactions: false)
    }

    /// The row menu's Unlink (aliases only): the payee is its own again, and what the merge moved
    /// stays with the payee that was kept.
    public func unmerge(_ payee: OpenAPI.Recipient) async {
        guard payee.primaryRecipientId != nil, !isUnmerging else { return }
        isUnmerging = true
        defer { isUnmerging = false }
        do {
            try await service.unmergePayee(id: payee.id)
        } catch {
            post(.error, "recipients.unmergeFailedTitle", detail: errorText(error))
            return
        }
        post(.success, "recipients.unmerged")
        await refreshAfterWrite(touchesTransactions: true)
    }

    // MARK: Delete payee

    /// The row menu's Delete.
    public func requestDelete(_ payee: OpenAPI.Recipient) {
        pendingDelete = payee
    }

    public func cancelDelete() {
        pendingDelete = nil
    }

    /// The alert's title, message and confirm label.
    public func deleteText() -> (title: String, message: String, action: String)? {
        guard let payee = pendingDelete else { return nil }
        return (
            strings.t(.recipientsPageDeleteTitle),
            strings.t(.recipientsPageDeleteDesc, ["name": payee.name]),
            strings.t(.recipientsPageDeleteConfirm)
        )
    }

    /// Delete: `DELETE /api/recipients/:id`.
    public func confirmDelete() async {
        guard let payee = pendingDelete, !isDeleting else { return }
        pendingDelete = nil
        isDeleting = true
        defer { isDeleting = false }
        do {
            try await service.deletePayee(id: payee.id)
        } catch {
            post(.error, "recipients.deleteFailedTitle", detail: errorText(error))
            return
        }
        post(.success, "recipients.deleted")
        await refreshAfterWrite(touchesTransactions: false)
    }

    // MARK: Add payee

    /// The header's Add payee.
    public func openAdd() {
        add = PayeeAddDraft()
    }

    public func closeAdd() {
        add = nil
    }

    /// Add payee (button or Return): a blank name shows `form.nameRequired` and takes focus.
    public func submitAdd() async {
        guard var draft = add, !draft.isSaving else { return }
        draft.submitted = true
        add = draft
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            addFocusRequest += 1
            return
        }
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        add?.isSaving = true
        let created: Bool
        do {
            created = try await service.createPayee(name: name, notes: notes.isEmpty ? nil : notes)
        } catch {
            add?.isSaving = false
            post(.error, "recipients.createFailedTitle", detail: errorText(error))
            return
        }
        if created {
            post(.success, "recipients.created")
        } else {
            post(.info, "recipients.exists")
        }
        add = nil
        await refreshAfterWrite(touchesTransactions: false)
    }

    // MARK: Match rules

    /// The row menu's Match rules.
    public func openRules(_ payee: OpenAPI.Recipient) async {
        let state = MatchRulesState(recipientId: payee.id, recipientName: payee.name)
        rules = state
        await reloadRules()
    }

    public func closeRules() {
        rules = nil
    }

    /// `useRecipientPatterns`: the dialog's list ; a failed load keeps the rules shown before and offers a
    /// retry.
    public func reloadRules() async {
        guard let state = rules else { return }
        rules?.loadFailed = false
        do {
            let loaded = try await service.matchRules(recipientId: state.recipientId)
            guard isCurrent(state) else { return }
            rules?.patterns = loaded
        } catch {
            guard isCurrent(state) else { return }
            rules?.loadFailed = true
        }
    }

    /// Add pattern: an empty form.
    public func startNewRule() {
        rules?.startNew()
    }

    /// The rule menu's Edit: loads the rule into the form, or closes the form when that rule
    /// is already being edited.
    public func editRule(_ rule: OpenAPI.RecipientPattern) {
        if rules?.editingId == rule.id {
            rules?.resetForm()
        } else {
            rules?.startEdit(rule)
        }
    }

    /// The form's Cancel.
    public func cancelRuleForm() {
        rules?.resetForm()
    }

    /// Preview: the match count for the trimmed pattern; an answer for a superseded draft is
    /// dropped.
    public func previewRule() async {
        guard let state = rules, let form = state.form, !state.isPreviewing else { return }
        let pattern = form.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pattern.isEmpty else { return }
        let version = state.previewVersion
        rules?.isPreviewing = true
        do {
            let count = try await service.previewMatchRule(
                recipientId: state.recipientId, pattern: pattern, kind: form.kind, caseSensitive: form.caseSensitive)
            guard isCurrent(state, version: version) else { return }
            rules?.previewCount = count
        } catch {
            guard isCurrent(state, version: version) else { return }
            post(.error, "recipientPatterns.toast.error")
        }
        if isCurrent(state, version: version) { rules?.isPreviewing = false }
    }

    /// The dialog is still the one `state` came from and, with `version`, has the same draft.
    private func isCurrent(_ state: MatchRulesState, version: Int? = nil) -> Bool {
        guard let rules, rules.session == state.session else { return false }
        return version.map { rules.previewVersion == $0 } ?? true
    }

    /// Save (button or Return): create, or update the rule being edited.
    public func saveRule() async {
        guard let state = rules, let form = state.form, !state.isSaving, let body = form.body else { return }
        rules?.isSaving = true
        do {
            if let editingId = state.editingId {
                try await service.updateMatchRule(
                    recipientId: state.recipientId, patternId: editingId, patch: MatchRulePatch(body))
                post(.success, "recipientPatterns.toast.updated")
            } else {
                try await service.createMatchRule(recipientId: state.recipientId, body: body)
                post(.success, "recipientPatterns.toast.created")
            }
        } catch {
            if isCurrent(state) { rules?.isSaving = false }
            post(.error, "recipientPatterns.toast.error")
            return
        }
        guard isCurrent(state) else { return }
        rules?.isSaving = false
        rules?.resetForm()
        await reloadRules()
    }

    /// A rule's Active switch: `{ is_active }`; like any update it closes the form.
    public func toggleRule(_ rule: OpenAPI.RecipientPattern) async {
        guard let state = rules, !state.isSaving else { return }
        rules?.isSaving = true
        do {
            try await service.updateMatchRule(
                recipientId: state.recipientId, patternId: rule.id, patch: .active(!rule.isActive))
        } catch {
            if isCurrent(state) { rules?.isSaving = false }
            post(.error, "recipientPatterns.toast.error")
            return
        }
        post(.success, "recipientPatterns.toast.updated")
        guard isCurrent(state) else { return }
        rules?.isSaving = false
        rules?.resetForm()
        await reloadRules()
    }

    /// The rule menu's Delete: the Delete pattern alert.
    public func requestRuleDelete(_ rule: OpenAPI.RecipientPattern) {
        rules?.pendingDelete = rule
    }

    public func cancelRuleDelete() {
        rules?.pendingDelete = nil
    }

    /// Delete: `DELETE /api/recipients/:id/patterns/:patternId`.
    public func confirmRuleDelete() async {
        guard let state = rules, let rule = state.pendingDelete else { return }
        rules?.pendingDelete = nil
        rules?.isDeleting = true
        do {
            try await service.deleteMatchRule(recipientId: state.recipientId, patternId: rule.id)
        } catch {
            if isCurrent(state) { rules?.isDeleting = false }
            post(.error, "recipientPatterns.toast.error")
            return
        }
        post(.success, "recipientPatterns.toast.deleted")
        guard isCurrent(state) else { return }
        rules?.isDeleting = false
        await reloadRules()
    }

    // MARK: Merge payees

    /// The header menu's Merge payees.
    public func openMerge() async {
        merge.isOpen = true
        await merge.loadList()
    }

    /// A merge went through: the merged notice, and the rule suggestion's Create rule.
    func merged(_ result: PayeeMergeResult) async {
        let variables = ["n": String(result.mergedIds.count), "name": result.primary.name]
        if let suggestion = result.suggestion, let kind = MatchRuleKind(rawValue: suggestion.kind) {
            let notice = notices.make(
                .success, "recipients.merged", variables,
                detail: strings.t(
                    "recipients.createRuleSuggestion",
                    ["pattern": suggestion.pattern, "n": String(suggestion.matchCount)]))
            self.notice = notice
            pendingAction = (
                notice.id, .createRule(primaryId: result.primary.id, pattern: suggestion.pattern, kind: kind)
            )
            let primaryId = result.primary.id
            let pattern = suggestion.pattern
            notices.offerAction(for: notice, titleKey: "recipients.createRule", lifetime: 10, isUndo: false) {
                [weak self] in
                await self?.createSuggestedRule(primaryId: primaryId, pattern: pattern, kind: kind)
            }
        } else {
            post(.success, "recipients.merged", variables)
        }
        await refreshAfterWrite(touchesTransactions: true)
    }

    func mergeFailed(_ error: any Error) {
        post(.error, "recipients.mergeFailedTitle", detail: errorText(error))
    }

    // MARK: Notices

    /// The notice's action: Undo (also ⌘Z) or Create rule.
    public func performPendingAction() async {
        guard let pending = pendingAction else { return }
        pendingAction = nil
        if notice?.id == pending.noticeID { notice = nil }
        switch pending.action {
        case .undoStatus(let payee, let restore):
            await restoreStatus(id: payee.id, active: restore)
        case .createRule(let primaryId, let pattern, let kind):
            await createSuggestedRule(primaryId: primaryId, pattern: pattern, kind: kind)
        }
    }

    private func createSuggestedRule(primaryId: RecipientID, pattern: String, kind: MatchRuleKind) async {
        do {
            try await service.createMatchRule(
                recipientId: primaryId,
                body: MatchRuleBody(pattern: pattern, kind: kind, caseSensitive: false, priority: nil, notes: nil))
            post(.success, "recipientPatterns.toast.created")
        } catch { post(.error, "recipientPatterns.toast.error") }
    }

    @discardableResult
    private func restoreStatus(id: RecipientID, active: Bool) async -> Bool {
        isTogglingStatus = true
        defer { isTogglingStatus = false }
        do {
            try await service.updatePayee(id: id, patch: PayeePatch(isActive: active))
        } catch {
            post(.error, "recipientsPage.toggleFailed", detail: errorText(error))
            return false
        }
        await refreshAfterWrite(touchesTransactions: false)
        return true
    }

    public func attachNotices(_ center: NativeNoticeCenter) {
        notices.attach(center) { [weak self] in self?.clearNotice($0) }
    }

    /// The label of the notice's action.
    public func actionTitle(for notice: ScreenNotice) -> String? {
        guard let pendingAction, pendingAction.noticeID == notice.id else { return nil }
        switch pendingAction.action {
        case .undoStatus: return strings.t(.commonUndo)
        case .createRule: return strings.t(.recipientsCreateRule)
        }
    }

    /// ⌘Z answers only an Undo.
    public var actionIsUndo: Bool {
        guard let pendingAction, pendingAction.noticeID == notice?.id else { return false }
        if case .undoStatus = pendingAction.action { return true }
        return false
    }

    /// The Undo notice lives as long as its Undo; the rule suggestion 10 s.
    public func duration(of notice: ScreenNotice) -> Duration {
        guard let pendingAction, pendingAction.noticeID == notice.id else { return Self.noticeDuration }
        switch pendingAction.action {
        case .undoStatus: return Self.undoDuration
        case .createRule: return Self.suggestionDuration
        }
    }

    /// The notice was dismissed or timed out; its action goes with it.
    public func clearNotice(_ id: Int) {
        if notice?.id == id { notice = nil }
        if pendingAction?.noticeID == id { pendingAction = nil }
    }

    // MARK: After a write

    /// `invalidateQueries(recipientKeys.all)` (and the transactions after a merge or an
    /// unmerge): the first page again, and the native caches of payees refetch.
    func refreshAfterWrite(touchesTransactions: Bool) async {
        invalidate()
        merge.invalidate()
        shell?.transactions.pickers.reset()
        if touchesTransactions {
            shell?.transactions.invalidate()
            shell?.planned.invalidate()
        }
        await load(force: true)
    }

    func post(_ kind: ScreenNotice.Kind, _ key: String, _ variables: [String: String] = [:], detail: String? = nil) {
        notice = notices.make(kind, key, variables, detail: detail)
    }

    func errorText(_ error: any Error) -> String {
        APIErrorMessage.text(APIError.wrapping(error), strings: strings)
    }
}

/// The first page's inputs.
public struct PayeeTableKey: Equatable, Sendable {
    public let query: PayeePageQuery
    public let pageSize: Int
}
