public import Foundation
import Observation

/// The source of a linked payment disclosure.
public enum PlannedAssociation: Equatable, Sendable {
    case account(AccountID)
    case transaction(TransactionID)
}

/// The planned-payment API calls of `/planned` (apps/frontend/src/lib/api/planned.ts and the
/// transaction lookup of the Payment history dialog), so tests can use a fake.
public protocol PlannedPaymentsService: Sendable {
    func associatedPayments(_ association: PlannedAssociation) async throws -> [OpenAPI.PlannedTransaction]
    func plannedCalculation(currency: CurrencyCode) async throws -> PlannedCalculation?
    /// `getPlannedTransactions({ active: !showAll, limit: 1000 })`: the rows.
    func plannedPayments(includePaused: Bool) async throws -> [OpenAPI.PlannedTransaction]
    /// `getPlannedTotals(currency)`: rest-of-month, Estimated monthly and the next-days window,
    /// computed and converted on the server (ADR-216). `nil` when a service has no totals.
    func plannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals?
    /// `updatePlannedTransaction(id, { is_active })`: Pause, Resume and their Undo.
    func setPlannedPaymentActive(id: PlannedTransactionID, isActive: Bool) async throws -> OpenAPI.PlannedTransaction
    /// `deletePlannedTransaction(id)`.
    func deletePlannedPayment(id: PlannedTransactionID) async throws
    /// `getTransactions({ transaction_id, limit: 1 })`: the transaction, if it exists.
    func transaction(id: TransactionID) async throws -> OpenAPI.Transaction?
    /// `transaction(id:)` for many ids, each with its own answer or failure.
    func transactions(ids: [TransactionID]) async -> [TransactionID: Result<OpenAPI.Transaction?, any Error>]
}

/// The in-process service captures contributions during the same read as the totals.
/// An absent receipt is distinct from an empty set of commitments.
public struct PlannedCalculation: Sendable {
    public struct Line: Equatable, Identifiable, Sendable {
        public let id: PlannedTransactionID
        public let dates: [String]
        public let amount: Decimal?
        public let label: String?
        package init(id: PlannedTransactionID, label: String?, dates: [String], amount: Decimal?) {
            self.label = label
            self.id = id
            self.dates = dates
            self.amount = amount
        }
    }
    public struct Record: Identifiable, Sendable {
        public let id: PlannedTransactionID
        public let label: String?
        public let isActive: Bool
        public let isExecuted: Bool
        package init(id: PlannedTransactionID, label: String?, isActive: Bool, isExecuted: Bool) {
            self.id = id
            self.label = label
            self.isActive = isActive
            self.isExecuted = isExecuted
        }
    }

    public let records: [Record]
    public let totals: OpenAPI.PlannedTotals
    public let window: [Line]?
    public let monthly: [Line]?
    public let restOfMonth: [Line]?
    package init(
        totals: OpenAPI.PlannedTotals, window: [Line]? = nil, monthly: [Line]? = nil,
        restOfMonth: [Line]? = nil, records: [Record] = []
    ) {
        self.records = records
        self.restOfMonth = restOfMonth
        self.totals = totals
        self.window = window
        self.monthly = monthly
    }
}

extension PlannedPaymentsService {
    public func associatedPayments(_ association: PlannedAssociation) async throws -> [OpenAPI.PlannedTransaction] {
        let rows = try await plannedPayments(includePaused: true)
        return rows.filter { row in
            switch association {
            case .account(let id):
                return row.accountId == id
            case .transaction(let id):
                return row.executedTransactionId == id || row.executions?.contains { $0.executedTransactionId == id } == true
            }
        }
    }

    public func plannedCalculation(currency: CurrencyCode) async throws -> PlannedCalculation? {
        try await plannedTotals(currency: currency).map { PlannedCalculation(totals: $0) }
    }
    public func plannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? { nil }

    public func transactions(ids: [TransactionID]) async -> [TransactionID: Result<OpenAPI.Transaction?, any Error>] {
        await transactionsOneByOne(ids: ids)
    }

    /// A lookup per id, in parallel.
    public func transactionsOneByOne(
        ids: [TransactionID]
    ) async -> [TransactionID: Result<OpenAPI.Transaction?, any Error>] {
        await withTaskGroup(of: (TransactionID, Result<OpenAPI.Transaction?, any Error>).self) { group in
            for id in Set(ids) {
                group.addTask {
                    do {
                        return (id, .success(try await transaction(id: id)))
                    } catch {
                        return (id, .failure(error))
                    }
                }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }
}

extension APIClient: PlannedPaymentsService {
    public func plannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? {
        try await send(OpenAPIOperations.GetPlannedTotals(currency: currency))
    }

    public func plannedPayments(includePaused: Bool) async throws -> [OpenAPI.PlannedTransaction] {
        try await send(OpenAPIOperations.GetPlannedTransactions(limit: 1000, active: !includePaused)).items
    }

    public func setPlannedPaymentActive(id: PlannedTransactionID, isActive: Bool) async throws -> OpenAPI.PlannedTransaction {
        try await send(
            OpenAPIOperations.UpdatePlannedTransaction(
                id: id, body: OpenAPIOperations.UpdatePlannedTransaction.Body(isActive: isActive)))
    }

    public func deletePlannedPayment(id: PlannedTransactionID) async throws {
        _ = try await send(OpenAPIOperations.DeletePlannedTransaction(id: id))
    }

    public func transaction(id: TransactionID) async throws -> OpenAPI.Transaction? {
        try await send(OpenAPIOperations.GetTransactions(limit: 1, transactionId: id)).items.first
    }
}

/// The Undo action of the Pause and Resume notice (`undoNotice`).
public struct PlannedUndo: Equatable, Sendable {
    /// The notice it belongs to.
    public let noticeID: Int  // lint:allow raw-id local notice counter, not an API entity
    public let paymentID: PlannedTransactionID
    public let restoreActive: Bool
}

/// A request to open the planned-payment sheet: `payment` is `nil` for Add payment.
public struct PlannedEditorRequest: Equatable, Sendable, Identifiable {
    public let id: Int
    public let payment: PlannedPayment?
}

/// The state of the Planned screen (`PlannedPaymentsPage` with `usePlannedPayments`): the list
/// for the `show_all` view, the eight-day strip and Estimated monthly (server totals in the
/// default currency, `usePlannedTotals`),
/// the table's search, filters and sort, Pause and Resume with Undo, Delete behind its
/// confirmation, and the Payment history dialog.
///
/// The list is cached per `show_all` value like React Query's key (30 s stale time), and a
/// mutation writes the server's row into the current list instead of refetching.
@MainActor
@Observable
public final class PlannedPaymentsModel {
    /// How long loaded planned payments stay fresh.
    public static let staleAfter: TimeInterval = 30
    /// `DEFAULT_UNDO_TTL_MS`: how long the Undo notice lives.
    public static let undoDuration: Duration = .seconds(8)
    /// The default notice duration.
    public static let noticeDuration: Duration = .seconds(4)

    /// One `show_all` view's query.
    public struct ListState: Equatable, Sendable {
        /// `nil` until the first answer.
        public var payments: [PlannedPayment]?
        public var error: APIError?
        var fetchedAt: Date?
    }

    /// The empty state the table shows when it has no rows.
    public enum EmptyState: Equatable, Sendable {
        /// `plannedPage.empty` with Add payment.
        case noPayments
        /// `plannedPage.emptyFiltered` with Include paused.
        case allPaused
        /// Search or a column filter matched nothing (`table.noFilterResults`).
        case noFilterResults
    }

    /// `show_all` of the route the screen shows.
    public private(set) var showAll = false
    /// The route's direction and due window (#75); `nil` shows every row of the view.
    public private(set) var focus: Destination.PlannedFocus?
    public private(set) var lists: [Bool: ListState] = [:]
    /// The table's search, column filters and sort (component state, not in the URL).
    public var table = LocalTableQuery()
    /// A Pause, Resume or Delete request is running (`actionLoading`): row actions wait.
    public private(set) var actionLoading = false
    public private(set) var notice: ScreenNotice?
    /// The Undo of the current notice, while it may still be taken.
    public private(set) var undo: PlannedUndo?
    /// The payment the Delete planned payment alert asks about.
    public private(set) var pendingDelete: PlannedPayment?
    public private(set) var isHistoryPresented = false
    public let history: PlannedHistoryModel
    /// `usePlannedTotals(currency)`: `nil` until the server answers (the totals show skeletons).
    public private(set) var calculation: PlannedCalculation?
    public var totals: OpenAPI.PlannedTotals? { calculation?.totals }
    /// The open planned-payment sheet's request.
    public private(set) var editorRequest: PlannedEditorRequest?
    /// The planned-payment sheet (`PlannedPaymentForm`) while it is open.
    public private(set) var editor: PlannedPaymentFormModel?
    /// The payment the Mark as paid dialog is for.
    public private(set) var linkRequest: PlannedPayment?
    /// The Mark as paid dialog (`LinkTransactionDialog`) while it is open.
    public private(set) var link: PlannedLinkModel?
    /// `usePlannedMatchSuggestions`: planned payments with likely unlinked matches.
    public private(set) var suggestions: [PlannedMatchSuggestion] = []
    /// `RecurringDetectionPanel`.
    public let recurring: PlannedRecurringModel
    /// The shared picker lists of the sheet.
    public let pickers: PickerDataModel

    @ObservationIgnored private let service: any PlannedPaymentsService
    @ObservationIgnored private let editing: any PlannedEditingService
    @ObservationIgnored private let pickerService: any PickerDataService
    @ObservationIgnored private var totalsKey: String?
    @ObservationIgnored private var totalsFetchedAt: Date?
    /// Counts the writes: an answer asked for before the latest one is not fresh.
    @ObservationIgnored private var totalsRevision = 0
    @ObservationIgnored private var totalsInFlight: Task<Void, Never>?
    /// The totals refetch a planned mutation starts (tests await it).
    @ObservationIgnored private(set) var totalsRefresh: Task<Void, Never>?
    @ObservationIgnored private var suggestionsFetchedAt: Date?
    /// Counts the writes, as `totalsRevision` does for the totals.
    @ObservationIgnored private var suggestionsRevision = 0
    @ObservationIgnored private var suggestionsInFlight: Task<Void, Never>?
    @ObservationIgnored private var suggestionsInFlightRevision = 0
    /// The suggestions refetch Mark as paid starts after it closes (tests await it).
    @ObservationIgnored private(set) var suggestionsRefresh: Task<Void, Never>?
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let retryDelay: Duration
    @ObservationIgnored public let calendar: Calendar
    @ObservationIgnored private var defaultCurrency = LedgerCurrency.display(.defaults)
    @ObservationIgnored private var inFlight: [Bool: Task<Void, Never>] = [:]
    @ObservationIgnored private var notices = NoticeCounter()
    @ObservationIgnored private var editorCount = 0

    public init(
        service: any PlannedPaymentsService, editing: any PlannedEditingService, pickers: any PickerDataService,
        rates: ExchangeRatesModel? = nil, dismissals: PlannedDismissalStore = .userDefaults,
        calendar: Calendar = PlannedDates.autoupdating, now: @escaping @Sendable () -> Date = { Date() },
        retryDelay: Duration = .seconds(1)
    ) {
        self.service = service
        self.retryDelay = retryDelay
        self.editing = editing
        pickerService = pickers
        self.calendar = calendar
        self.now = now
        history = PlannedHistoryModel(service: service)
        recurring = PlannedRecurringModel(service: editing, store: dismissals, now: now)
        self.pickers = PickerDataModel(service: pickers)
    }

    // MARK: List

    private var current: ListState { lists[showAll] ?? ListState() }

    /// Every loaded payment of the view (`payments`): the strip, Estimated monthly, the
    /// table subtitle and the Payment history read these.
    public var payments: [PlannedPayment] { current.payments ?? [] }

    /// The query failed (`error`): the screen shows its error state, even over older data.
    public var error: APIError? { current.error }

    /// `loading`: no answer yet for this view.
    public var isLoading: Bool { current.payments == nil && current.error == nil }

    /// The screen appeared or the route's `show_all` changed: fetch unless a fresh answer for
    /// that view is cached. The server totals load alongside.
    public func appear(showAll: Bool, focus: Destination.PlannedFocus? = nil, defaultCurrency: CurrencyCode) async {
        setDefaultCurrency(defaultCurrency)
        self.showAll = showAll
        self.focus = focus
        let totalsTask = Task { [weak self] in await self?.loadTotals() }
        let state = current
        if let fetchedAt = state.fetchedAt, state.error == nil, now().timeIntervalSince(fetchedAt) < Self.staleAfter {
            await totalsTask.value
            return
        }
        await fetch(showAll)
        await totalsTask.value
    }

    /// `usePlannedTotals`: keyed by the default currency and today, 5 minute stale time. A
    /// failed fetch keeps the last answer.
    func loadTotals() async {
        let key = "\(defaultCurrency.rawValue)|\(Self.dayKey(now(), calendar: calendar))"
        if key == totalsKey, let fetched = totalsFetchedAt,
            now().timeIntervalSince(fetched) < Self.totalsStaleAfter
        {
            return
        }
        while let totalsInFlight {
            await totalsInFlight.value
            if key == totalsKey, totalsFetchedAt != nil { return }
        }
        let currency = defaultCurrency
        let service = service
        let revision = totalsRevision
        let task = Task { [weak self] in
            // Cleared here, before any waiting caller goes on, so each of them sees the end.
            defer { self?.totalsInFlight = nil }
            let answer = try? await service.plannedCalculation(currency: currency)
            guard let self, !Task.isCancelled else { return }
            if key != self.totalsKey { self.calculation = nil }
            if let answer {
                self.calculation = answer
                self.totalsKey = key
                self.totalsFetchedAt = revision == self.totalsRevision ? self.now() : nil
            }
        }
        totalsInFlight = task
        await task.value
    }

    /// Planned mutations invalidate the totals through the upcoming prefix.
    private func invalidateTotals() {
        totalsFetchedAt = nil
        totalsRevision += 1
        suggestionsFetchedAt = nil
        suggestionsRevision += 1
        totalsRefresh = Task { [weak self] in await self?.loadTotals() }
    }

    static let totalsStaleAfter: TimeInterval = 5 * 60

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    /// The error state's Retry: `refetch()`.
    public func retry() async {
        await fetch(showAll)
    }

    /// `queryKey` holds the default currency: a change maps the cached rows again.
    private func setDefaultCurrency(_ code: CurrencyCode) {
        guard code != defaultCurrency else { return }
        defaultCurrency = code
        for (key, state) in lists {
            guard let payments = state.payments else { continue }
            lists[key]?.payments = payments.map { PlannedPayment($0.wire, defaultCurrency: code) }
        }
    }

    public func associatedPayments(_ association: PlannedAssociation, currency: CurrencyCode) async throws -> [PlannedPayment] {
        try await service.associatedPayments(association).map { PlannedPayment($0, defaultCurrency: currency) }
    }

    /// One request per view at a time: a second caller awaits the one in flight.
    private func fetch(_ key: Bool) async {
        if let running = inFlight[key] {
            await running.value
            return
        }
        let request = Task { await run(key) }
        inFlight[key] = request
        await request.value
        inFlight[key] = nil
    }

    /// The query's `retry: 1`: a failed load is tried once more after React Query's first
    /// retry delay before the screen shows its error.
    private func load(_ key: Bool) async throws -> [OpenAPI.PlannedTransaction] {
        do {
            return try await service.plannedPayments(includePaused: key)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try await Task.sleep(for: retryDelay)
            return try await service.plannedPayments(includePaused: key)
        }
    }

    private func run(_ key: Bool) async {
        do {
            let rows = try await load(key)
            let currency = defaultCurrency
            var state = lists[key] ?? ListState()
            state.payments = rows.map { PlannedPayment($0, defaultCurrency: currency) }
            state.error = nil
            state.fetchedAt = now()
            lists[key] = state
        } catch is CancellationError {
            return
        } catch {
            var state = lists[key] ?? ListState()
            state.error = APIError.wrapping(error)
            state.fetchedAt = nil
            lists[key] = state
        }
    }

    /// `setQueryData` on the view the mutation started on (`key`, its `show_all`): the
    /// server's row replaces the one with its id.
    private func replace(_ wire: OpenAPI.PlannedTransaction, in key: Bool) {
        guard var list = lists[key]?.payments else { return }
        let currency = defaultCurrency
        list = list.map { $0.id == wire.id ? PlannedPayment(wire, defaultCurrency: currency) : $0 }
        lists[key]?.payments = list
        invalidateTotals()
    }

    private func remove(id: PlannedTransactionID, in key: Bool) {
        lists[key]?.payments?.removeAll { $0.id == id }
        invalidateTotals()
    }

    /// `setList((prev) => [...prev, created])` on the view the mutation started on.
    private func append(_ wire: OpenAPI.PlannedTransaction, in key: Bool) {
        guard lists[key]?.payments != nil else { return }
        lists[key]?.payments?.append(PlannedPayment(wire, defaultCurrency: defaultCurrency))
        invalidateTotals()
    }

    /// Another native screen moved or removed planned rows (an account merge or close), or
    /// imported transactions: both lists, the pickers and the patterns refetch on the next load.
    public func invalidate() {
        for key in Array(lists.keys) { lists[key]?.fetchedAt = nil }
        totalsFetchedAt = nil
        totalsRevision += 1
        suggestionsFetchedAt = nil
        suggestionsRevision += 1
        pickers.reset()
        recurring.invalidate()
    }

    /// Days until a payment and the totals count from today.
    func dayDidChange() {
        for key in Array(lists.keys) { lists[key]?.fetchedAt = nil }
        totalsFetchedAt = nil
        recurring.invalidate()
    }

    /// Track invalidated every planned list: both views go stale and the shown one refetches.
    private func invalidateLists() async {
        for key in Array(lists.keys) { lists[key]?.fetchedAt = nil }
        invalidateTotals()
        await fetch(showAll)
    }

    // MARK: Figures

    /// The server's totals are still loading: the totals show skeletons.
    public var isTotalsLoading: Bool { totals == nil }

    /// The Next 7 days strip from today.
    public var strip: PlannedStrip {
        let input = StripInput(
            payments: payments, due: calculation?.window, day: calendar.startOfDay(for: now()), calendar: calendar)
        return stripMemo.output(for: input) {
            PlannedStrip(payments: input.payments, due: input.due, today: input.day, calendar: input.calendar)
        }
    }
    /// Everything the strip reads: a new day, calendar or time zone rebuilds it.
    private struct StripInput: Equatable {
        let payments: [PlannedPayment]
        let due: [PlannedCalculation.Line]?
        let day: Date
        let calendar: Calendar
    }
    @ObservationIgnored private let stripMemo = ChartDerivedMemo<StripInput, PlannedStrip>()
    /// How often the strip was built, for tests.
    var stripBuilds: Int { stripMemo.builds }

    /// The window total (`next_days_total`): net money due and the occurrences left out.
    public var windowTotal: OpenAPI.PlannedTotals.NextDaysTotal? { totals?.nextDaysTotal }

    /// Estimated monthly (`monthly_equivalent`): active recurring rows, converted on the server.
    public var estimatedMonthly: OpenAPI.PlannedTotals.MonthlyEquivalent? { totals?.monthlyEquivalent }

    /// The Due date badge of a row, relative to today.
    public func dueState(_ payment: PlannedPayment) -> PlannedDueState {
        PlannedDueState(dueDate: payment.dueDate, today: now(), calendar: calendar)
    }

    // MARK: Table

    /// `filteredPayments`: without `show_all`, paused rows are hidden even when loaded.
    /// A focus from a summary figure narrows them further by direction and due date.
    public var tablePayments: [PlannedPayment] {
        let input = TableInput(payments: payments, showAll: showAll, focus: focus)
        return tablePaymentsMemo.output(for: input) {
            let shown = input.showAll ? input.payments : input.payments.filter { $0.isActive }
            guard let focus = input.focus else { return shown }
            return shown.filter {
                focus.includes(
                    amount: $0.amount, dueDate: $0.dueDate, isRecurring: $0.isRecurring, isExecuted: $0.isExecuted)
            }
        }
    }
    private struct TableInput: Equatable {
        let payments: [PlannedPayment]
        let showAll: Bool
        let focus: Destination.PlannedFocus?
    }
    /// One filtered array per input, so the row memo compares it in O(1).
    @ObservationIgnored private let tablePaymentsMemo = ChartDerivedMemo<TableInput, [PlannedPayment]>()

    /// How the table writes its values, for its filters; the view sets it from the settings.
    public var tableDisplay: TableValueDisplay?
    /// The rows the table shows: filtered, searched and sorted on the raw fields.
    public var visibleRows: [PlannedPayment] {
        let payments = tablePayments
        let query = tableDisplay.map(table.displayed) ?? table
        return visibleRowsMemo.rows(source: payments, context: 0, query: query) {
            query.apply(payments, keys: PlannedColumn.allCases.map(\.rawValue)) { payment, key in
                payment.rawValue(key)
            }
        }
    }
    @ObservationIgnored private let visibleRowsMemo = LocalTableMemo<[PlannedPayment], Int, PlannedPayment>()
    /// How often the visible rows were rebuilt, for tests.
    public var visibleRowBuilds: Int { visibleRowsMemo.builds }

    /// The distinct values the column filter lists.
    public func filterValues(_ column: PlannedColumn) -> [String] {
        LocalTableQuery.uniqueValues(
            tablePayments, key: column.rawValue, display: tableDisplay
        ) { payment, key in payment.rawValue(key) }
    }

    /// What an empty table says.
    public var emptyState: EmptyState {
        if table.isNarrowed { return .noFilterResults }
        if payments.isEmpty { return .noPayments }
        return focus == nil ? .allPaused : .noFilterResults
    }

    // MARK: Row actions

    /// Add payment, a strip item or Edit: the sheet opens fresh for a new payment and with
    /// the row's values for an edit.
    public func openEditor(for payment: PlannedPayment?, settings: NativeAppSettings = .defaults) {
        editorCount += 1
        editorRequest = PlannedEditorRequest(id: editorCount, payment: payment)
        editor = PlannedPaymentFormModel(
            id: editorCount, initial: payment, settings: settings, today: PlannedDay(now(), calendar: calendar),
            calendar: calendar)
    }

    /// Cancel, the close button, Escape, or Leave and discard: the sheet closes unsaved.
    public func dismissEditor() {
        editor?.resetErrors()
        editorRequest = nil
        editor = nil
    }

    /// The sheet's Add payment or Save changes (and Enter): validates, then creates or
    /// updates. Success writes the server's row into the list, notices and closes the sheet;
    /// a failure notices `plannedPage.saveFailed` and keeps it open.
    public func saveEditor(strings: any Localizing) async {
        guard let form = editor, !actionLoading, let submission = form.submit() else { return }
        form.resetErrors()
        let key = showAll
        actionLoading = true
        defer { actionLoading = false }
        do {
            if let initial = form.initial {
                let updated = try await editing.updatePlannedPayment(id: initial.id, patch: submission.patch)
                replace(updated, in: key)
                post(.success, "plannedPage.toast.updated", ["name": submission.name])
                recordEdit(of: initial, from: form.savedPatch, to: submission.patch)
            } else {
                let created = try await editing.createPlannedPayment(submission.create)
                append(created, in: key)
                post(.success, "plannedPage.toast.created", ["name": submission.name])
                recordCreation(of: created, from: submission.create)
            }
            if editor === form { dismissEditor() }
            suggestionsRefresh = Task { [weak self] in await self?.loadSuggestions(force: true) }
        } catch {
            post(
                .error, "plannedPage.saveFailed",
                ["msg": APIErrorMessage.text(APIError.wrapping(error), strings: strings)])
        }
    }

    /// Edit › Undo Edit Planned Payment. New loan terms rebuild the installments on the server, so a
    /// save that touched them is not a step.
    private func recordEdit(
        of payment: PlannedPayment, from old: PlannedPaymentPatch?, to new: PlannedPaymentPatch
    ) {
        guard new.isLoan == (payment.isLoan ? nil : false) else { return }
        let id = payment.id
        notices.recordEdit(.undoEditPlannedPayment, from: old, to: new) { [weak self] patch in
            guard let self else { return false }
            let key = showAll
            do {
                replace(try await editing.updatePlannedPayment(id: id, patch: patch), in: key)
                post(.success, "plannedPage.toast.updated", ["name": patch.memo ?? payment.name])
                return true
            } catch {
                post(.error, "undo.failed")
                return false
            }
        }
    }

    /// Edit › Undo Add Planned Payment deletes the new payment, unless it changed since or was paid.
    private func recordCreation(of created: OpenAPI.PlannedTransaction, from body: OpenAPI.PlannedTransactionCreate) {
        let creation = NativeCreation(PlannedPayment(created, defaultCurrency: defaultCurrency))
        notices.recordUndo(
            NativeUndoStep(name: .undoAddPlannedPayment) { [weak self] in
                guard let self else { return false }
                let key = showAll
                let current = creation.made
                let shown = payments.first { $0.id == current.id }
                guard shown == nil || shown == current else {
                    post(.error, "undo.failed")
                    return false
                }
                do {
                    try await service.deletePlannedPayment(id: current.id)
                    remove(id: current.id, in: key)
                    post(.success, "plannedPage.toast.deleted", ["name": current.name])
                    return true
                } catch {
                    post(.error, "undo.failed")
                    return false
                }
            } redo: { [weak self] in
                guard let self else { return false }
                let key = showAll
                do {
                    let created = try await editing.createPlannedPayment(body)
                    append(created, in: key)
                    creation.made = PlannedPayment(created, defaultCurrency: defaultCurrency)
                    post(.success, "plannedPage.toast.created", ["name": creation.made.name])
                    return true
                } catch {
                    post(.error, "undo.failed")
                    return false
                }
            })
    }

    /// `useUnsavedChanges(open && dirty)`: while the sheet holds edits, the shell asks before
    /// leaving `/planned`; Leave and discard closes the sheet.
    public var leaveGuard: NativeLeaveGuard {
        NativeLeaveGuard(
            id: PlannedPaymentsRoute.path,
            hasUnsavedChanges: { [weak self] in self?.editor?.isDirty ?? false },
            discard: { [weak self] in self?.dismissEditor() })
    }

    /// Mark as paid (and the match suggestions' Review).
    public func openLinkDialog(
        for payment: PlannedPayment, numberFormat: NumberFormat = NativeAppSettings.defaults.numberFormat
    ) {
        linkRequest = payment
        link = PlannedLinkModel(
            payment: payment, service: editing, pickers: pickerService, calendar: calendar, numberFormat: numberFormat)
    }

    /// Cancel, the close button or Escape: selection and search go with the dialog.
    public func dismissLinkDialog() {
        linkRequest = nil
        link = nil
    }

    /// Link and mark as paid: `POST …/execute` with the chosen transaction and its date. On
    /// success the row updates in place, a notice confirms, the dialog closes and the
    /// suggestions refetch in the background; a failure notices `plannedPage.link.executeFailed`
    /// and keeps it open.
    public func executeLink(strings: any Localizing) async {
        guard let dialog = link, let transactionId = dialog.selectedTransaction?.id, !dialog.isExecuting else { return }
        let key = showAll
        dialog.isExecuting = true
        defer { dialog.isExecuting = false }
        do {
            let updated = try await editing.executePlannedPayment(
                id: dialog.payment.id, transactionId: transactionId, executionDate: dialog.executionDate)
            replace(updated, in: key)
            post(.success, "plannedPage.toast.executed", ["name": dialog.payment.name])
            if let notice {
                let payment = dialog.payment
                notices.offerAction(for: notice, titleKey: "common.undo", lifetime: 8, isUndo: true) { [weak self] in
                    await self?.unlink(id: payment.id, name: payment.name, transactionId: transactionId)
                }
            }
            if link === dialog { dismissLinkDialog() }
            suggestionsRefresh = Task { [weak self] in  // lint:allow fire-and-forget-task one read, ends by itself
                await self?.loadSuggestions(force: true)
            }
        } catch {
            post(
                .error, "plannedPage.link.executeFailed",
                ["msg": APIErrorMessage.text(APIError.wrapping(error), strings: strings)])
        }
    }

    /// Takes back a payment that was marked as paid with the wrong transaction: the notice's Undo
    /// and the history's Unlink. The transaction stays, and the plan stands on that due date again.
    public func unlink(id: PlannedTransactionID, name: String, transactionId: TransactionID) async {
        guard !actionLoading else { return }
        let key = showAll
        actionLoading = true
        defer { actionLoading = false }
        do {
            let updated = try await editing.unlinkPlannedPayment(id: id, transactionId: transactionId)
            replace(updated, in: key)
            post(.success, "plannedPage.toast.unlinked", ["name": name])
            suggestionsRefresh = Task { [weak self] in  // lint:allow fire-and-forget-task one read, ends by itself
                await self?.loadSuggestions(force: true)
            }
        } catch {
            post(.error, "plannedPage.unlinkFailed", ["name": name])
        }
    }

    // MARK: Match suggestions

    /// The suggestions query (5 minute stale time); `force` refetches after a confirm. A
    /// failed fetch keeps the last answer.
    public func loadSuggestions(force: Bool = false) async {
        if let suggestionsInFlight {
            let asked = suggestionsInFlightRevision
            await suggestionsInFlight.value
            if !force, asked == suggestionsRevision { return }
        }
        if !force, let fetched = suggestionsFetchedAt,
            now().timeIntervalSince(fetched) < PlannedRecurringModel.staleAfter
        {
            return
        }
        let editing = editing
        let revision = suggestionsRevision
        suggestionsInFlightRevision = revision
        let task = Task { [weak self] in
            guard let answer = try? await editing.matchSuggestions() else { return }
            guard let self else { return }
            self.suggestions = answer
            self.suggestionsFetchedAt = revision == self.suggestionsRevision ? self.now() : nil
        }
        suggestionsInFlight = task
        await task.value
        suggestionsInFlight = nil
    }

    /// The banner's Review: the Mark as paid dialog for the first suggestion's payment, only
    /// when that payment is in the loaded list.
    public func reviewSuggestion() {
        guard let plannedId = suggestions.first?.planned?.id,
            let payment = payments.first(where: { $0.id == plannedId })
        else { return }
        openLinkDialog(for: payment)
    }

    // MARK: Recurring detection

    /// Track: creates a recurring planned payment from the pattern (no sheet), then refreshes
    /// the patterns and the planned list.
    public func track(_ pattern: PlannedRecurringPattern, strings: any Localizing) async {
        let memo = strings.t(.recurringAutoDetectedMemo, ["name": pattern.recipientName])
        do {
            _ = try await editing.trackPlannedPayment(pattern.trackBody(memo: memo))
            post(.success, "recurring.toast.created", ["name": pattern.recipientName])
            await recurring.reloadPatterns()
            await invalidateLists()
        } catch {
            post(
                .error, "recurring.toast.failed",
                ["msg": APIErrorMessage.text(APIError.wrapping(error), strings: strings)])
        }
    }

    /// Mark as paid is disabled while an action runs and on a paused row.
    public func canMarkAsPaid(_ payment: PlannedPayment) -> Bool {
        !actionLoading && payment.isActive
    }

    /// No app took the calendar file of a payment.
    public func calendarDidFail() { post(.error, "plannedPage.addToCalendarFailed") }

    /// Pause or Resume: flips `is_active` of the cached row at once, then offers Undo for
    /// eight seconds. The notice names the action the row showed when it was chosen.
    public func toggleActive(_ payment: PlannedPayment) async {
        guard !actionLoading, let cached = payments.first(where: { $0.id == payment.id }) else { return }
        actionLoading = true
        defer { actionLoading = false }
        do {
            try await flipActive(id: payment.id)
            let notice = notices.make(
                .success, payment.isActive ? "plannedPage.toast.paused" : "plannedPage.toast.resumed",
                detail: payment.name)
            self.notice = notice
            undo = PlannedUndo(noticeID: notice.id, paymentID: payment.id, restoreActive: cached.isActive)
            let id = payment.id
            let restore = cached.isActive
            notices.offerAction(
                for: notice, titleKey: "common.undo", lifetime: 8, isUndo: true,
                undoName: restore ? .undoPause : .undoResume,
                redo: { [weak self] in await self?.restoreStatus(id: id, active: !restore) ?? false }
            ) { [weak self] in
                await self?.restoreStatus(id: id, active: restore)
            }
        } catch {
            post(.error, "plannedPage.toggleFailed")
        }
    }

    /// The notice's Undo: flips the same row back once.
    public func undoToggle() async {
        guard let undo else { return }
        self.undo = nil
        if notice?.id == undo.noticeID { notice = nil }
        await restoreStatus(id: undo.paymentID, active: undo.restoreActive)
    }

    @discardableResult
    private func restoreStatus(id: PlannedTransactionID, active: Bool) async -> Bool {
        let key = showAll
        do {
            let updated = try await service.setPlannedPaymentActive(id: id, isActive: active)
            replace(updated, in: key)
            return true
        } catch {
            post(.error, "plannedPage.toggleFailed")
            return false
        }
    }

    public func attachNotices(_ center: NativeNoticeCenter) {
        notices.attach(center) { [weak self] in self?.clearNotice($0) }
    }

    /// `toggleMutation`: the cached row's `is_active` flipped; a row no longer cached is left
    /// alone.
    private func flipActive(id: PlannedTransactionID) async throws {
        let key = showAll
        guard let cached = payments.first(where: { $0.id == id }) else { return }
        let updated = try await service.setPlannedPaymentActive(id: id, isActive: !cached.isActive)
        replace(updated, in: key)
    }

    /// Delete: asks first (there is no restore endpoint).
    public func requestDelete(_ payment: PlannedPayment) {
        pendingDelete = payment
    }

    /// The alert's Cancel or Escape.
    public func cancelDelete() {
        pendingDelete = nil
    }

    /// The alert's Delete: `DELETE`, then the row leaves the list.
    public func confirmDelete() async {
        guard let payment = pendingDelete else { return }
        pendingDelete = nil
        let key = showAll
        actionLoading = true
        defer { actionLoading = false }
        do {
            try await service.deletePlannedPayment(id: payment.id)
            remove(id: payment.id, in: key)
            post(.success, "plannedPage.toast.deleted", ["name": payment.name])
        } catch {
            post(.error, "plannedPage.deleteFailed")
        }
    }

    // MARK: Notices

    /// The notice was dismissed or timed out; its Undo goes with it.
    public func clearNotice(_ id: Int) {
        if notice?.id == id { notice = nil }
        if undo?.noticeID == id { undo = nil }
    }

    /// How long a notice stays: the Undo notice lives as long as its Undo.
    public func duration(of notice: ScreenNotice) -> Duration {
        undo?.noticeID == notice.id ? Self.undoDuration : Self.noticeDuration
    }

    private func post(_ kind: ScreenNotice.Kind, _ key: String, _ variables: [String: String] = [:]) {
        notice = notices.make(kind, key, variables)
    }

    // MARK: Payment history

    /// The screen menu's Payment history.
    public func openHistory() {
        isHistoryPresented = true
    }

    /// The dialog closed: an answer still in flight is dropped.
    public func closeHistory() {
        isHistoryPresented = false
        history.cancel()
    }

    /// The screen went away: its dialogs, alert and table state go with it, like an
    /// unmounted page. A notice and its Undo stay.
    public func disappear() {
        closeHistory()
        pendingDelete = nil
        dismissEditor()
        dismissLinkDialog()
        recurring.patternsExpanded = false
        recurring.alertsExpanded = false
        pickers.reset()
        table = LocalTableQuery()
    }
}

/// `ExecutionHistoryDialog`: one row per execution of every loaded payment, with its linked
/// transaction.
@MainActor
@Observable
public final class PlannedHistoryModel {
    public struct Entry: Equatable, Sendable, Identifiable {
        public let plannedPaymentId: PlannedTransactionID
        public let plannedPaymentName: String
        public let executionDate: String
        public let transactionId: TransactionID
        public let transactionDate: String
        public let recipientName: String?
        public let categoryName: String?
        public let amount: Decimal
        public let currency: CurrencyCode?
        public let memo: String?

        public var id: String { "\(plannedPaymentId.rawValue)-\(transactionId.rawValue)-\(executionDate)" }

        /// The Linked transaction's first line: memo, payee or `plannedPage.link.txFallback`.
        public func title(_ strings: any Localizing) -> String {
            if let memo, !memo.isEmpty { return memo }
            if let recipientName, !recipientName.isEmpty { return recipientName }
            return strings.t(.plannedPageLinkTxFallback, ["id": String(transactionId.rawValue)])
        }

        /// "payee · category · date" of the non-empty parts.
        public func detail(format: AppDateFormat) -> String {
            [recipientName, categoryName, VisionFormat.appDate(transactionDate, format: format)]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " · ")
        }

        /// `/transactions?transaction_id={id}`.
        public var route: String { PlannedLinks.transactionRoute(transactionId) }
    }

    /// One execution to look up.
    struct Link: Equatable, Sendable {
        let plannedPaymentId: PlannedTransactionID
        let plannedPaymentName: String
        let executionDate: String
        let transactionId: TransactionID
    }

    public private(set) var entries: [Entry] = []
    public private(set) var isLoading = false
    /// At least one lookup failed (`plannedPage.history.loadFailed` with Retry).
    public private(set) var failed = false

    @ObservationIgnored private let service: any PlannedPaymentsService
    @ObservationIgnored private var version = 0
    /// The load in progress and the transaction links it covers, so the sheet's `.task` and a
    /// caller asking for the same executions share one request instead of racing (like
    /// ExchangeRatesModel); a refetch that changed the executions loads again.
    @ObservationIgnored private var inFlight: (links: [Link], task: Task<Void, Never>)?

    init(service: any PlannedPaymentsService) {
        self.service = service
    }

    /// The executions of every payment, falling back to the linked transaction with the last
    /// executed (or due) date.
    static func links(_ payments: [PlannedPayment]) -> [Link] {
        payments.flatMap { payment -> [Link] in
            if !payment.executions.isEmpty {
                return payment.executions.map { execution in
                    Link(
                        plannedPaymentId: payment.id, plannedPaymentName: payment.name,
                        executionDate: execution.executionDate.description, transactionId: execution.executedTransactionId)
                }
            }
            if let transactionId = payment.executedTransactionId, transactionId != 0 {
                let date = payment.lastExecutedDate.flatMap { $0.isEmpty ? nil : $0 } ?? payment.dueDate
                return [
                    Link(
                        plannedPaymentId: payment.id, plannedPaymentName: payment.name, executionDate: date,
                        transactionId: transactionId)
                ]
            }
            return []
        }
    }

    /// `loadExecutionHistory`: every lookup in one read; a missing transaction is skipped and
    /// a failed one marks the history partial. Newest execution first.
    public func load(payments: [PlannedPayment]) async {
        let links = Self.links(payments)
        if let inFlight, inFlight.links == links {
            await inFlight.task.value
            return
        }
        let request = Task { await run(payments: payments) }
        inFlight = (links, request)
        await request.value
        if inFlight?.task == request { inFlight = nil }
    }

    private func run(payments: [PlannedPayment]) async {
        version += 1
        let mine = version
        failed = false
        let links = Self.links(payments)
        guard !links.isEmpty else {
            entries = []
            isLoading = false
            return
        }
        isLoading = true
        let results = await service.transactions(ids: links.map(\.transactionId))
        guard mine == version else { return }
        var resolved: [(Int, Entry)] = []
        var anyFailed = false
        for (index, link) in links.enumerated() {
            switch results[link.transactionId] {
            case .success(let transaction):
                guard let transaction else { continue }
                resolved.append(
                    (
                        index,
                        Entry(
                            plannedPaymentId: link.plannedPaymentId, plannedPaymentName: link.plannedPaymentName,
                            executionDate: link.executionDate, transactionId: link.transactionId,
                            transactionDate: transaction.transactionDate.description, recipientName: transaction.recipientName,
                            categoryName: transaction.categoryName, amount: transaction.amount,
                            currency: transaction.currency, memo: transaction.memo)
                    ))
            case .failure, nil:
                anyFailed = true
            }
        }
        // `Promise.allSettled` keeps the input order; the sort is stable on it.
        resolved.sort { left, right in
            if left.1.executionDate == right.1.executionDate { return left.0 < right.0 }
            return left.1.executionDate > right.1.executionDate
        }
        failed = anyFailed
        entries = resolved.map { $0.1 }
        isLoading = false
    }

    /// The dialog closed: an answer still in flight is dropped.
    public func cancel() {
        version += 1
        inFlight = nil
        isLoading = false
    }
}
