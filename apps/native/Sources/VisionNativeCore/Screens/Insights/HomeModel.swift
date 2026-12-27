public import Foundation
import Observation

public struct HomeCategorySlice: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    /// The name the colour follows: the category's root, so the slice matches the dots of the
    /// recent transactions and Statistics.
    public let root: String
    public let count: Int
    /// The drill-down the slice opens.
    public let destination: Destination
}

/// Home's independent queries keep successful data on refetch failures. Settings and
/// hidden categories resolve before filtered totals can appear.
@MainActor
@Observable
public final class HomeModel {
    public private(set) var monthly: InsightMonthlySummary?
    public private(set) var unfilteredMonthly: InsightMonthlySummary?
    public private(set) var pace: HomeSpendingPace?
    public private(set) var balances: HomeBankBalances?
    public private(set) var netWorth: HomeNetWorth?
    public private(set) var transactions: [OpenAPI.Transaction] = []
    public private(set) var filteredRecent: [OpenAPI.Transaction] = []
    public private(set) var accounts: [OpenAPI.Account] = []
    /// `usePlannedTotals(currency)`: the hero's Planned in and Planned out, converted on the
    /// server; `nil` until the server answers (the hero shows zero, like the web).
    public private(set) var plannedCalculation: PlannedCalculation?
    public var plannedTotals: OpenAPI.PlannedTotals? { plannedCalculation?.totals }
    /// `useAccountTotals(currency)`: converted balances that order the Accounts list.
    public private(set) var accountTotals: OpenAPI.AccountTotals?
    public private(set) var upcoming: [OpenAPI.PlannedTransaction] = []
    public private(set) var transactionCount = 0
    public private(set) var needsCategory = 0
    public private(set) var matchCount = 0
    /// The payees of the first three suggestions, the "looks paid" row's subtitle.
    public private(set) var matchPayees: [String] = []
    public private(set) var exclusions = InsightExclusions()
    public private(set) var widgets = InsightWidgetVisibility(nil)
    public private(set) var widgetsLoaded = false
    public private(set) var widgetSavePending = false
    public private(set) var widgetError: String?
    public private(set) var dismissedAccounts: [String: String] = [:]
    public private(set) var dismissedUpcoming: Set<String> = []
    public private(set) var errors: [String: String] = [:]
    public private(set) var isLoading = true
    /// Whether the rows the recent card reads have answered (success or failure) at least once.
    /// The card keeps its own pending state, so it never reports "no recent transactions"
    /// while its request is still out (the web gates the list on its own queries).
    private var transactionsAnswered = false
    private var filteredRecentAnswered = false
    public private(set) var isFetching = false
    public private(set) var forecast: InsightForecast?
    public private(set) var forecastError: String?
    public private(set) var isForecastLoading = false
    public var forecastOptions = InsightForecastOptions()
    public var cumulativeForecast = true
    public var selectedMethods: Set<String>?
    public var graphExclusions: [String: Bool] = [:]
    public var chartSelection: String?
    public var chartRangeStart: String?
    public private(set) var forecastAccuracy: InsightForecastAccuracy?

    @ObservationIgnored private let service: any HomeService
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let readLocal: @MainActor (NativeShellState.TextField) async -> JSONValue?
    @ObservationIgnored private let writeLocal: @MainActor (NativeShellState.TextField, JSONValue) async -> Void
    @ObservationIgnored private var currency = LedgerCurrency.eur
    @ObservationIgnored private var fetchedAt: Date?
    @ObservationIgnored private var inFlight: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var forecastRevision = UUID()
    @ObservationIgnored private var forecastTask: Task<Void, Never>?
    @ObservationIgnored private var widgetBaseline: JSONValue = .null
    @ObservationIgnored private var widgetRevision = UUID()
    @ObservationIgnored private var usesSharedUpcoming = false
    @ObservationIgnored private var upcomingDismissalRevision = UUID()
    @ObservationIgnored private var inactivityRevision = UUID()
    @ObservationIgnored private var localWriteTask: Task<Void, Never>?

    public init(
        service: any HomeService, calendar: Calendar = PlannedDates.local,
        now: @escaping @Sendable () -> Date = { Date() },
        readLocal: @escaping @MainActor (NativeShellState.TextField) async -> JSONValue? = { _ in nil },
        writeLocal: @escaping @MainActor (NativeShellState.TextField, JSONValue) async -> Void = { _, _ in }
    ) {
        self.service = service
        self.calendar = calendar
        self.now = now
        self.readLocal = readLocal
        self.writeLocal = writeLocal
    }

    public var hasExclusions: Bool { !exclusions.isEmpty }
    public var isFullPageError: Bool {
        monthly == nil && !isLoading && (errors["monthly"] != nil || errors["settings"] != nil)
    }
    public func isVisible(_ id: String) -> Bool {
        guard let widget = InsightWidget.home.first(where: { $0.id == id }) else { return false }
        return widgets.isVisible(widget, page: "dashboard")
    }

    public func appear(settings: NativeAppSettings, forecast: Destination.Forecast, force: Bool = false) async {
        let nextCurrency = LedgerCurrency.display(settings)
        let currencyChanged = nextCurrency != currency
        if currencyChanged {
            revision = UUID()
            inFlight?.cancel()
            inFlight = nil
            monthly = nil
            unfilteredMonthly = nil
            pace = nil
            balances = nil
            netWorth = nil
            transactions = []
            filteredRecent = []
            transactionsAnswered = false
            filteredRecentAnswered = false
            accounts = []
            plannedCalculation = nil
            accountTotals = nil
            fetchedAt = nil
        }
        currency = nextCurrency
        let routeOptions = InsightForecastOptions(forecast)
        let forecastChanged =
            routeOptions.mode != forecastOptions.mode
            || routeOptions.rollingDays != forecastOptions.rollingDays
        forecastOptions.mode = routeOptions.mode
        forecastOptions.rollingDays = routeOptions.rollingDays
        if !force, let fetchedAt, now().timeIntervalSince(fetchedAt) < 30, !currencyChanged {
            if forecastChanged { await loadForecast() }
            return
        }
        if let inFlight {
            await inFlight.value
            return
        }
        let token = UUID()
        revision = token
        let task = Task { [weak self] in
            guard let self else { return }
            await self.fetch(token: token)
        }
        inFlight = task
        await task.value
        if revision == token { inFlight = nil }
    }

    private func fetch(token: UUID) async {
        let interval = NativePerformance.begin("HomeDataLoad")
        defer { NativePerformance.end("HomeDataLoad", interval) }
        let widgetToken = widgetRevision
        let dismissalToken = upcomingDismissalRevision
        let inactivityToken = inactivityRevision
        let sharedUpcoming = usesSharedUpcoming
        isFetching = true
        isLoading = monthly == nil
        do {
            let resolved = try await service.homeExclusions(scope: "dashboard")
            guard token == revision, !Task.isCancelled else { return }
            if resolved != exclusions {
                monthly = nil
                filteredRecent = []
                filteredRecentAnswered = false
                isLoading = true
            }
            exclusions = resolved
            errors.removeValue(forKey: "settings")
        } catch {
            guard token == revision else { return }
            errors["settings"] = error.localizedDescription
            isLoading = false
            isFetching = false
            return
        }
        guard token == revision, !Task.isCancelled else { return }
        let service = service
        let currency = currency
        let exclusions = exclusions
        let today = day(now())
        let weekEnd = day(calendar.date(byAdding: .day, value: 7, to: now()) ?? now())
        // Each card publishes as its answer lands (no waiting for the slowest query). Monthly
        // also ends the skeleton; without exclusions it doubles as the unfiltered summary.
        async let monthly = publishAnswer(token: token, load: {
            try await service.homeMonthly(currency: currency, exclusions: exclusions)
        }) { answer in
            self.assign(answer, key: "monthly", to: &self.monthly)
            if exclusions.isEmpty { self.assign(answer, key: "unfilteredMonthly", to: &self.unfilteredMonthly) }
            self.isLoading = false
        }
        async let unfiltered: HomeResult<InsightMonthlySummary>? =
            exclusions.isEmpty
            ? nil
            : await publishAnswer(token: token, load: {
                try await service.homeMonthly(currency: currency, exclusions: InsightExclusions())
            }) { answer in self.assign(answer, key: "unfilteredMonthly", to: &self.unfilteredMonthly) }
        async let pace = publishAnswer(token: token, load: { try await service.homePace(currency: currency) }) {
            answer in self.assign(answer, key: "hero", to: &self.pace)
        }
        async let balances = publishAnswer(token: token, load: { try await service.homeBalances(currency: currency) }) {
            answer in self.assign(answer, key: "bankBalances", to: &self.balances)
        }
        async let worth = publishAnswer(token: token, load: { try await service.homeNetWorth(currency: currency) }) {
            answer in self.assign(answer, key: "netWorth", to: &self.netWorth)
        }
        // One first page serves both the transaction list and the filtered recent rows.
        let firstPage = Task { try await service.homeTransactions(offset: 0, limit: 50) }
        defer { firstPage.cancel() }
        async let transactions = publishAnswer(token: token, load: { try await firstPage.value }) { answer in
            self.transactionsAnswered = true
            switch answer {
            case .success(let page):
                self.transactions = page.items
                self.errors.removeValue(forKey: "transactions")
            case .failure(let error): self.errors["transactions"] = error
            }
        }
        async let recent = publishAnswer(token: token, load: {
            exclusions.isEmpty
                ? [] : try await Self.recent(service: service, exclusions: exclusions, firstPage: firstPage.value)
        }) { answer in
            self.filteredRecentAnswered = true
            self.assignList(answer, key: "recentTransactions", to: &self.filteredRecent)
        }
        async let accounts = publishAnswer(token: token, load: { try await service.homeAccounts() }) {
            answer in self.assignList(answer, key: "accounts", to: &self.accounts)
        }
        // Totals fail silently like the web: the hero shows zero and the list keeps its order.
        async let plannedTotals = publishAnswer(token: token, load: {
            try await service.homeCalculation(currency: currency)
        }) { answer in
            if case .success(let value) = answer { self.plannedCalculation = value }
        }
        async let accountTotals = publishAnswer(token: token, load: {
            try await service.homeAccountTotals(currency: currency)
        }) { answer in
            if case .success(let value) = answer { self.accountTotals = value }
        }
        async let upcoming: HomeResult<[OpenAPI.PlannedTransaction]>? =
            sharedUpcoming
            ? nil
            : await publishAnswer(token: token, load: {
                try await service.homePlanned(start: today, end: weekEnd, limit: 100)
            }) { answer in
                if !self.usesSharedUpcoming { self.assignList(answer, key: "upcoming", to: &self.upcoming) }
            }
        async let count = publishAnswer(token: token, load: { try await service.homeTransactionCount() }) { answer in
            if case .success(let value) = answer { self.transactionCount = value }
        }
        async let needsCategory = publishAnswer(token: token, load: { try await service.homeNeedsCategory() }) {
            answer in
            if case .success(let value) = answer { self.needsCategory = value }
        }
        async let matches = publishAnswer(token: token, load: { try await service.homeMatches() }) { answer in
            if case .success(let value) = answer {
                self.matchCount = value.count
                self.matchPayees = value.payees
            }
        }
        async let widgetSetting = publishAnswer(token: token, load: { try await service.homeWidgetSetting() }) {
            answer in
            if case .success(let value) = answer, !self.widgetSavePending, widgetToken == self.widgetRevision {
                self.widgetBaseline = value.expected.json
                self.widgets = InsightWidgetVisibility(value.value)
                self.widgetsLoaded = true
                self.widgetError = nil
            } else if case .failure(let error) = answer, widgetToken == self.widgetRevision {
                self.widgetError = error
            }
        }
        _ = await (
            monthly, unfiltered, pace, balances, worth, transactions, recent, accounts,
            plannedTotals, upcoming, count, needsCategory, matches, widgetSetting, accountTotals
        )
        guard token == revision, !Task.isCancelled else { return }
        let storedDismissals = await readLocal(.accountInactivity)
        guard token == revision, !Task.isCancelled else { return }
        if inactivityToken == inactivityRevision, let values = storedDismissals?.objectValue {
            dismissedAccounts = values.compactMapValues(\.stringValue)
        }
        if !usesSharedUpcoming {
            let keys =
                (await readLocal(.upcomingDismissals))?.arrayValue?.compactMap(\.stringValue) ?? []
            guard token == revision, !Task.isCancelled else { return }
            if !usesSharedUpcoming, dismissalToken == upcomingDismissalRevision {
                dismissedUpcoming = Set(keys)
            }
        }
        guard token == revision, !Task.isCancelled else { return }
        isLoading = false
        isFetching = false
        if errors.isEmpty { fetchedAt = now() }
        await loadForecast()
    }

    private nonisolated static func result<T: Sendable>(_ load: @Sendable () async throws -> T) async
        -> HomeResult<T>
    {
        do { return .success(try await load()) } catch { return .failure(error.localizedDescription) }
    }
    private func publishAnswer<T: Sendable>(
        token: UUID, load: @Sendable () async throws -> T, apply: @MainActor (HomeResult<T>) -> Void
    ) async -> HomeResult<T> {
        let result = await Self.result(load)
        guard token == revision, !Task.isCancelled else { return result }
        apply(result)
        NativePerformance.event("HomeCardDataPublished")
        return result
    }
    private func assign<T>(_ result: HomeResult<T>, key: String, to value: inout T?) {
        switch result {
        case .success(let answer):
            value = answer
            errors.removeValue(forKey: key)
        case .failure(let error): errors[key] = error
        }
    }
    private func assignList<T>(_ result: HomeResult<[T]>, key: String, to value: inout [T]) {
        switch result {
        case .success(let answer):
            value = answer
            errors.removeValue(forKey: key)
        case .failure(let error): errors[key] = error
        }
    }
    /// Scan beyond excluded first pages; offsets advance over server rows, not selected rows.
    public nonisolated static func recent(service: any HomeService, exclusions: InsightExclusions, firstPage: HomeTransactionPage? = nil)
        async throws -> [OpenAPI.Transaction]
    {
        var result: [OpenAPI.Transaction] = []
        var offset = 0
        while result.count < 5 {
            try Task.checkCancellation()
            let page: HomeTransactionPage
            if offset == 0, let firstPage { page = firstPage }
            else { page = try await service.homeTransactions(offset: offset, limit: 50) }
            result += page.items.filter(exclusions.includes).prefix(5 - result.count)
            offset += 50
            if offset >= page.total || page.items.count < 50 { break }
        }
        return result
    }

    public func monthlyData(for graph: String) -> InsightMonthlySummary? {
        graphExclusions[graph] == false ? unfilteredMonthly : monthly
    }
    public func recentRows() -> [OpenAPI.Transaction] {
        Array((readsFilteredRecent ? filteredRecent : transactions).prefix(5))
    }
    /// True until the rows the recent card shows have answered once.
    public var isRecentPending: Bool { readsFilteredRecent ? !filteredRecentAnswered : !transactionsAnswered }
    private var readsFilteredRecent: Bool { hasExclusions && graphExclusions["recentTransactions"] != false }
    public func categorySlices(strings: any Localizing) -> [HomeCategorySlice] {
        let rows = transactions.filter {
            graphExclusions["categoryPie"] == false || exclusions.includes($0)
        }
        var groups: [CategoryID: [OpenAPI.Transaction]] = [:]
        var uncategorisedRows: [OpenAPI.Transaction] = []
        for row in rows {
            if let id = row.categoryId {
                groups[id, default: []].append(row)
            } else {
                uncategorisedRows.append(row)
            }
        }
        let sorted = groups.sorted {
            $0.value.count == $1.value.count ? $0.key < $1.key : $0.value.count > $1.value.count
        }
        let otherLabel = strings.t(.dashboardOther)
        let uncategorisedLabel = strings.t(.txPageFieldUncategorized)
        func capitalised(_ text: Substring) -> String { text.prefix(1) + text.dropFirst().lowercased() }
        let shown = sorted.prefix(5).map { id, rows in
            let name = rows.first?.categoryName ?? ""
            let short = capitalised(name.split(separator: ":", maxSplits: 1).last ?? Substring(name))
            return (id: id, rows: rows, name: name, short: short)
        }
        // A short name that two slices would share, or that reads as the collected rest, gets its
        // parents in front.
        let taken = Dictionary(
            grouping: shown.map { $0.short } + [otherLabel, uncategorisedLabel], by: { $0.lowercased() })
        var slices = shown.map { id, rows, name, short in
            let parts = name.split(separator: ":")
            let label = (taken[short.lowercased()]?.count ?? 0) > 1
                ? parts.map(capitalised).joined(separator: " › ") : short
            return HomeCategorySlice(
                id: String(id.rawValue), name: label, root: parts.first.map(String.init) ?? name, count: rows.count,
                destination: InsightsRoutes.drill(categoryIds: [id], label: name))
        }
        if !uncategorisedRows.isEmpty {
            let label = uncategorisedLabel
            slices.append(
                HomeCategorySlice(
                    id: "uncategorised", name: label, root: label, count: uncategorisedRows.count,
                    destination: InsightsRoutes.drill(uncategorised: true, label: label)))
        }
        let others = sorted.dropFirst(5)
        if !others.isEmpty {
            let label = otherLabel
            slices.append(
                HomeCategorySlice(
                    id: "other", name: label, root: label, count: others.reduce(0) { $0 + $1.value.count },
                    destination: InsightsRoutes.drill(categoryIds: others.map(\.key), label: label)))
        }
        return slices
    }
    /// The hero's Planned in: `rest_of_month.incoming`, zero while the totals load.
    public var plannedIncoming: Decimal { plannedTotals?.restOfMonth.incoming ?? 0 }
    /// The hero's Planned out: `rest_of_month.outgoing` (negative or zero).
    public var plannedOutgoing: Decimal { plannedTotals?.restOfMonth.outgoing ?? 0 }
    /// Catalog key of an account's type subtitle (`accounts.type.crypto_exchange`, never the Swift case name).
    public nonisolated static func accountTypeKey(_ account: OpenAPI.Account) -> String {
        "accounts.type.\(account.type.rawValue)"
    }
    /// `AccountsList`: the active accounts with the largest server-converted balance first. An
    /// account whose balance has an unconverted partition, or no balance, follows in list order.
    public var sortedAccounts: [OpenAPI.Account] {
        var converted: [AccountID: Decimal] = [:]
        for row in accountTotals?.accounts ?? [] where row.unconvertedCurrencies.isEmpty {
            converted[row.id] = row.convertedBalance
        }
        let rows = accounts.filter(\.isActive).map { account -> (OpenAPI.Account, Decimal?) in
            (account, account.computedBalance == nil ? nil : converted[account.id])
        }
        let known = rows.filter { $0.1 != nil }.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.id < rhs.0.id : (lhs.1 ?? 0) > (rhs.1 ?? 0)
        }
        let unknown = rows.filter { $0.1 == nil }.sorted { $0.0.id < $1.0.id }
        return (known + unknown).map(\.0)
    }
    public var upcomingRows: [OpenAPI.PlannedTransaction] {
        Array(
            upcoming.filter {
                !($0.isExecuted && !$0.isRecurring)
                    && !dismissedUpcoming.contains("\($0.id.rawValue):\($0.plannedDate)")
            }.sorted { ($0.plannedDate, $0.id) < ($1.plannedDate, $1.id) }.prefix(5))
    }
    /// The shell banner owns the source's shared query and occurrence storage in a native graph.
    public func useSharedUpcoming() {
        usesSharedUpcoming = true
        errors.removeValue(forKey: "upcoming")
    }
    public func applySharedUpcoming(_ rows: [OpenAPI.PlannedTransaction]) {
        useSharedUpcoming()
        upcoming = rows
    }
    /// Receipt-free mirror; only the shared banner owner persists occurrence dismissals.
    public func applyUpcomingDismissals(_ keys: [String]) {
        useSharedUpcoming()
        upcomingDismissalRevision = UUID()
        dismissedUpcoming = Set(keys)
    }
    public var staleAccounts: [HomeBankBalances.Account] {
        let cutoff = day(now().addingTimeInterval(-30 * 86_400))
        return Array(
            (balances?.accounts ?? []).filter {
                !$0.last_transaction.isEmpty && String($0.last_transaction.prefix(10)) < cutoff
                    && dismissedAccounts[String($0.id.rawValue)] != String($0.last_transaction.prefix(10))
            }.prefix(3))
    }
    public func dismissInactivity(_ account: HomeBankBalances.Account) async {
        inactivityRevision = UUID()
        dismissedAccounts[String(account.id.rawValue)] = String(account.last_transaction.prefix(10))
        await persistLocal(.accountInactivity, .object(dismissedAccounts.mapValues(JSONValue.string)))
    }
    public func restoreInactivity() async {
        inactivityRevision = UUID()
        dismissedAccounts = [:]
        await persistLocal(.accountInactivity, .object([:]))
    }
    private func persistLocal(_ key: NativeShellState.TextField, _ value: JSONValue) async {
        let previous = localWriteTask
        let write = writeLocal
        let task = Task {
            await previous?.value
            await write(key, value)
        }
        localWriteTask = task
        await task.value
    }
    /// Drain accepted inactivity writes before a restore replaces frontend storage.
    public func flushLocalStorage() async { await localWriteTask?.value }

    public func setWidget(_ id: String, visible: Bool) async {
        await updateWidgets { $0.set(id, visible: visible, page: "dashboard") }
    }
    public func allWidgets(visible: Bool) async {
        await updateWidgets { value in
            for widget in InsightWidget.home { value.set(widget.id, visible: visible, page: "dashboard") }
        }
    }
    public func resetWidgets() async { await updateWidgets { $0.reset(page: "dashboard") } }
    private func updateWidgets(_ change: (inout InsightWidgetVisibility) -> Void) async {
        guard widgetsLoaded, !widgetSavePending else { return }
        let old = widgets
        change(&widgets)
        widgetSavePending = true
        widgetRevision = UUID()
        widgetError = nil
        do {
            let saved = try await InsightWidgetVisibility.save(
                widgets, change: change, expected: widgetBaseline,
                read: { try await service.homeWidgetSetting() },
                write: { try await service.saveHomeWidgets($0, expected: $1) })
            widgetBaseline = saved.expected.json
            widgets = InsightWidgetVisibility(saved.value)
        } catch {
            widgets = old
            widgetError = error.localizedDescription
        }
        widgetRevision = UUID()
        widgetSavePending = false
    }
    public func loadForecast() async {
        forecastTask?.cancel()
        let token = UUID()
        forecastRevision = token
        let options = forecastOptions
        let exclusions = exclusions
        let currency = currency
        let service = service
        isForecastLoading = true
        forecastError = nil
        forecast = nil
        let task = Task { [weak self] in
            let result = await Self.result {
                try await service.homeForecast(currency: currency, exclusions: exclusions, options: options)
            }
            guard let self, self.forecastRevision == token, !Task.isCancelled else { return }
            switch result {
            case .success(let value): self.forecast = value
            case .failure(let error): self.forecastError = error
            }
            self.isForecastLoading = false
        }
        forecastTask = task
        await task.value
    }
    public var visibleMethods: Set<String> {
        selectedMethods ?? Set(forecast?.defaultMethod.map { [$0] } ?? [])
    }
    public func toggleMethod(_ id: String) {
        var next = visibleMethods
        if next.contains(id) { next.remove(id) } else { next.insert(id) }
        selectedMethods = next
    }
    public func loadDiagnostics() async {
        forecastOptions.diagnostics = true
        async let accuracy = Self.result { try await self.service.homeForecastAccuracy() }
        if forecastOptions.mode == .rolling { await loadForecast() }
        if case .success(let value) = await accuracy { forecastAccuracy = value }
    }
    public func invalidate() {
        fetchedAt = nil
        revision = UUID()
        inFlight?.cancel()
        inFlight = nil
        forecastRevision = UUID()
        forecastTask?.cancel()
    }
    private func day(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

private enum HomeResult<Value: Sendable>: Sendable {
    case success(Value)
    case failure(String)
}
