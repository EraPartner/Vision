public import Foundation
import Observation

/// The calls of the export card and the Setup and reference cards (apps/frontend/src/lib/api
/// imports.ts and info.ts, `requestBlob`), so tests can use a fake.
public protocol ImportExportService: Sendable {
    /// `requestBlob("/api/transactions/export/{csv|json}?…filters")`: the file's bytes.
    func exportTransactions(_ format: ExportFormat, filters: ExportFilters) async throws -> Data
    /// `useBankAccounts()` (`GET /api/info/banks`): the account labels the export filters on.
    func bankAccountLabels() async throws -> [String]
    /// `importRecipients(file, separator, encoding)`.
    func importRecipientsCSV(file: ImportFile, separator: String, encoding: String) async throws -> SimpleImportResult
    /// `importCategories(file, separator)`: the encoding is the web's default, UTF-8.
    func importCategoriesCSV(file: ImportFile, separator: String, encoding: String) async throws -> SimpleImportResult
}

/// The generated client's export and bank-label reads.
extension APIClient {
    public func exportTransactions(_ format: ExportFormat, filters: ExportFilters) async throws -> Data {
        switch format {
        case .csv:
            return try await download(
                OpenAPIOperations.ExportTransactionsCsv(
                    startDate: filters.startDate?.calendarDay, endDate: filters.endDate?.calendarDay,
                    bankAccounts: filters.bankAccountsParameter, categoryIds: filters.categoryIdsParameter))
        case .json:
            return try await download(
                OpenAPIOperations.ExportTransactionsJson(
                    startDate: filters.startDate?.calendarDay, endDate: filters.endDate?.calendarDay,
                    bankAccounts: filters.bankAccountsParameter, categoryIds: filters.categoryIdsParameter))
        }
    }

    public func bankAccountLabels() async throws -> [String] {
        try await send(OpenAPIOperations.GetInfoBanks()).items
    }
}

// MARK: - Export

/// The two export buttons.
public enum ExportFormat: String, CaseIterable, Sendable, Identifiable {
    case csv
    case json

    public var id: String { rawValue }

    /// `importPage.exportBtn` / `importPage.exportJsonBtn`.
    public var labelKey: String {
        switch self {
        case .csv: return "importPage.exportBtn"
        case .json: return "importPage.exportJsonBtn"
        }
    }

    /// The download name: `transactions_<today>.csv`, or `.ndjson` for JSON.
    public func fileName(today: PlannedDay) -> String {
        switch self {
        case .csv: return "transactions_\(today.ymd).csv"
        case .json: return "transactions_\(today.ymd).ndjson"
        }
    }
}

/// `ExportFilters` of `ExportCard`; empty fields include every record.
public struct ExportFilters: Equatable, Sendable {
    public var startDate: PlannedDay?
    public var endDate: PlannedDay?
    /// The account labels, in the order they were picked.
    public var bankAccounts: [String] = []
    /// The category ids, ascending (descendants of a picked parent included).
    public var categoryIds: [CategoryID] = []

    public init(
        startDate: PlannedDay? = nil, endDate: PlannedDay? = nil, bankAccounts: [String] = [],
        categoryIds: [CategoryID] = []
    ) {
        self.startDate = startDate
        self.endDate = endDate
        self.bankAccounts = bankAccounts
        self.categoryIds = categoryIds
    }

    /// `bank_accounts`, comma-joined; `nil` when none is picked.
    public var bankAccountsParameter: String? {
        bankAccounts.isEmpty ? nil : bankAccounts.joined(separator: ",")
    }

    /// `category_ids`, comma-joined; `nil` when none is picked.
    public var categoryIdsParameter: String? {
        categoryIds.isEmpty ? nil : categoryIds.map { String($0.rawValue) }.joined(separator: ",")
    }

    /// The query the web builds, in its order (only the set filters).
    public var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let startDate { items.append(URLQueryItem(name: "start_date", value: startDate.ymd)) }
        if let endDate { items.append(URLQueryItem(name: "end_date", value: endDate.ymd)) }
        if let bankAccountsParameter { items.append(URLQueryItem(name: "bank_accounts", value: bankAccountsParameter)) }
        if let categoryIdsParameter { items.append(URLQueryItem(name: "category_ids", value: categoryIdsParameter)) }
        return items
    }
}

/// `MultiCombobox`'s list rules: a click toggles an item, the picked items list first, and
/// the search keeps the items whose text contains it (any case).
public enum MultiSelection {
    /// `toggle(v)`: a picked value goes, another one is added at the end.
    public static func toggle<Value: Equatable>(_ value: Value, in selection: [Value]) -> [Value] {
        if selection.contains(value) { return selection.filter { $0 != value } }
        return selection + [value]
    }

    /// The listed items: the picked ones first, each group in the list's order, then the
    /// search filter.
    public static func ordered<Item, Value: Hashable>(
        _ items: [Item], selection: [Value], value: (Item) -> Value, searchText: (Item) -> String, search: String
    ) -> [Item] {
        let picked = Set(selection)
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let sorted = items.filter { picked.contains(value($0)) } + items.filter { !picked.contains(value($0)) }
        guard !query.isEmpty else { return sorted }
        return sorted.filter { searchText($0).lowercased().contains(query) }
    }

    /// `selectWithDescendants` of `CategoryMultiCombobox`: every node under a picked one is
    /// picked too, and the ids come back ascending.
    public static func withDescendants(_ ids: [CategoryID], nodes: [OpenAPI.CategoryNode]) -> [CategoryID] {
        var expanded = Set(ids)
        for node in nodes where node.pathIds.contains(where: { expanded.contains($0) }) {
            expanded.insert(node.id)
        }
        return expanded.sorted()
    }

    /// The selection without `id`, the nodes under it and the nodes above it (those stand for the
    /// whole branch); everything else stays picked.
    public static func withoutBranch(
        _ id: CategoryID, in selection: [CategoryID], nodes: [OpenAPI.CategoryNode]
    ) -> [CategoryID] {
        var removed: Set<CategoryID> = [id]
        for node in nodes {
            if node.id == id { removed.formUnion(node.pathIds) }
            if node.pathIds.contains(id) { removed.insert(node.id) }
        }
        return selection.filter { !removed.contains($0) }
    }
}

/// `ExportCard`: the filter panel (dates, bank accounts, categories) and Export CSV / Export
/// JSON. The file is fetched first, then handed to `save`, which the app answers with a
/// Save panel (`downloadBlob`'s name as the suggestion) and writes it.
@MainActor
@Observable
public final class TransactionExportModel {
    public var filters = ExportFilters()
    /// Show filters / Hide filters.
    public private(set) var showsFilters = false
    /// The export running (`exportingFormat`); both buttons wait for it.
    public private(set) var exportingFormat: ExportFormat?
    /// `useBankAccounts()`; empty until loaded.
    public private(set) var bankAccounts: [String] = []
    /// `useCategoryTree()`, every node; the picker lists the active ones.
    public private(set) var categories: [OpenAPI.CategoryNode] = []

    /// Saves the exported bytes under a suggested name: `true` once written, `false` when the
    /// user cancelled. The app target sets it (a Save panel); Core stays testable.
    @ObservationIgnored public var save: @MainActor (Data, String) async throws -> Bool = { _, _ in false }

    @ObservationIgnored private let service: any ImportExportService
    @ObservationIgnored private let pickers: any PickerDataService
    @ObservationIgnored private let importNotices: ImportNoticeCenter
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private var listsInFlight: Task<Void, Never>?
    @ObservationIgnored private var listsLoaded = false

    public init(
        service: any ImportExportService, pickers: any PickerDataService, importNotices: ImportNoticeCenter,
        now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = PlannedDates.local
    ) {
        self.service = service
        self.pickers = pickers
        self.importNotices = importNotices
        self.now = now
        self.calendar = calendar
    }

    public var isExporting: Bool { exportingFormat != nil }

    /// Show filters / Hide filters. The pickers' lists load when the panel first shows, as
    /// the web's comboboxes mount with it.
    public func toggleFilters() async {
        showsFilters.toggle()
        if showsFilters { await loadLists() }
    }

    /// The bank accounts and the category tree, once per visit; a list that fails stays
    /// empty and is read again the next time the filters open.
    public func loadLists() async {
        if listsLoaded { return }
        if let listsInFlight {
            await listsInFlight.value
            return
        }
        let service = service
        let pickers = pickers
        let task = Task {
            let log = DiagnosticLog.shared
            async let accounts = log.attempt("export accounts") { try await service.bankAccountLabels() }
            async let tree = log.attempt("export categories") { try await pickers.categories() }
            let (loadedAccounts, loadedCategories) = await (accounts, tree)
            self.bankAccounts = loadedAccounts ?? self.bankAccounts
            self.categories = loadedCategories ?? self.categories
            listsLoaded = loadedAccounts != nil && loadedCategories != nil
        }
        listsInFlight = task
        await task.value
        listsInFlight = nil
    }

    /// The active categories the Categories picker lists.
    public var activeCategories: [OpenAPI.CategoryNode] { categories.filter { $0.isActive } }

    /// The Bank accounts face: `combobox.bankAccount.allSelected` or `.nSelected`.
    public func bankAccountsLabel(_ strings: any Localizing) -> String {
        filters.bankAccounts.isEmpty
            ? strings.t(.comboboxBankAccountAllSelected)
            : strings.t(.comboboxBankAccountNSelected, ["n": String(filters.bankAccounts.count)])
    }

    /// The Categories face: `combobox.categoryMulti.allSelected` or `.nSelected`.
    public func categoriesLabel(_ strings: any Localizing) -> String {
        filters.categoryIds.isEmpty
            ? strings.t(.comboboxCategoryMultiAllSelected)
            : strings.t(.comboboxCategoryMultiNSelected, ["n": String(filters.categoryIds.count)])
    }

    public func toggleBankAccount(_ label: String) {
        filters.bankAccounts = MultiSelection.toggle(label, in: filters.bankAccounts)
    }

    /// A category click: a picked category brings its descendants; one taken away takes its
    /// descendants and parents along, and its siblings stay.
    public func toggleCategory(_ id: CategoryID) {
        filters.categoryIds =
            filters.categoryIds.contains(id)
            ? MultiSelection.withoutBranch(id, in: filters.categoryIds, nodes: categories)
            : MultiSelection.withDescendants(MultiSelection.toggle(id, in: filters.categoryIds), nodes: categories)
    }

    /// Export CSV / Export JSON: the file with the filters, saved under
    /// `transactions_<today>.<csv|ndjson>`. Notices `importPage.toast.exportSuccess` once
    /// written, or `importPage.toast.exportFailed` with the reason.
    public func export(_ format: ExportFormat, strings: any Localizing) async {
        guard exportingFormat == nil else { return }
        exportingFormat = format
        defer { exportingFormat = nil }
        let name = format.fileName(today: PlannedDay(now(), calendar: calendar))
        do {
            let data = try await service.exportTransactions(format, filters: filters)
            if try await save(data, name) {
                importNotices.post(.success, "importPage.toast.exportSuccess")
            }
        } catch is CancellationError {
            return
        } catch {
            importNotices.post(.error, "importPage.toast.exportFailed", detail: ImportErrorText.text(error, strings: strings))
        }
    }

    /// The screen went away: the card's state resets like an unmounted component.
    public func reset() {
        filters = ExportFilters()
        showsFilters = false
        listsLoaded = false
    }
}

// MARK: - Payees and Categories from CSV

/// `POST /api/import/recipients` and `/categories` (`SimpleImportResultSchema`).
public struct SimpleImportResult: Decodable, Equatable, Sendable {
    public let totalProcessed: Int
    public let imported: Int
    public let skipped: Int
    public let errors: Int
    /// Payee rows whose bank account was not saved (Astra report 11 #21): counted apart from
    /// `imported`, as the payee itself was written.
    public let bankAccountErrors: Int

    public init(totalProcessed: Int, imported: Int, skipped: Int, errors: Int, bankAccountErrors: Int = 0) {
        self.totalProcessed = totalProcessed
        self.imported = imported
        self.skipped = skipped
        self.errors = errors
        self.bankAccountErrors = bankAccountErrors
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        totalProcessed = try container.decode(Int.self, forKey: .totalProcessed)
        imported = try container.decode(Int.self, forKey: .imported)
        skipped = try container.decode(Int.self, forKey: .skipped)
        errors = try container.decode(Int.self, forKey: .errors)
        bankAccountErrors = try container.decodeIfPresent(Int.self, forKey: .bankAccountErrors) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case totalProcessed = "total_processed"
        case bankAccountErrors = "bank_account_errors"
        case imported, skipped, errors
    }
}

/// The two `SimpleImportCard`s of Setup and reference.
public enum SimpleCSVImportKind: String, Sendable, CaseIterable {
    /// Payees from CSV (`RecipientsImportCard`): separator and encoding.
    case recipients
    /// Categories from CSV (`CategoriesImportCard`): separator only.
    case categories

    public var titleKey: String {
        switch self {
        case .recipients: return "importPage.recipientsImport"
        case .categories: return "importPage.categoriesImport"
        }
    }

    public var descriptionKey: String {
        switch self {
        case .recipients: return "importPage.recipientsImportDesc"
        case .categories: return "importPage.categoriesImportDesc"
        }
    }

    public var importKey: String {
        switch self {
        case .recipients: return "importPage.importRecipientsBtn"
        case .categories: return "importPage.importCategoriesBtn"
        }
    }

    public var importingKey: String {
        switch self {
        case .recipients: return "importPage.importingRecipients"
        case .categories: return "importPage.importingCategories"
        }
    }

    public var failedKey: String {
        switch self {
        case .recipients: return "importPage.toast.recipientsImportFailed"
        case .categories: return "importPage.toast.categoriesImportFailed"
        }
    }

    /// `showEncoding`: only the payee import has the Encoding select.
    public var showsEncoding: Bool { self == .recipients }
}

/// `SimpleImportCard`: a separator (and for payees an encoding), a compact dropzone, the
/// result line and the import button.
@MainActor
@Observable
public final class SimpleCSVImportModel {
    public let kind: SimpleCSVImportKind
    public private(set) var file: ImportFile?
    public var separator = ","
    public var encoding = "utf-8"
    public private(set) var isImporting = false
    /// The result line of the last import; a new file clears it.
    public private(set) var result: SimpleImportResult?
    @ObservationIgnored public var didMutateData: @MainActor () async -> Void = {}

    @ObservationIgnored private let service: any ImportExportService
    @ObservationIgnored private let importNotices: ImportNoticeCenter

    public init(kind: SimpleCSVImportKind, service: any ImportExportService, importNotices: ImportNoticeCenter) {
        self.kind = kind
        self.service = service
        self.importNotices = importNotices
    }

    /// The compact dropzone's drop or Open panel choice: a file that is not a CSV is refused
    /// with `importPage.toast.noFile`; a new file clears the last result.
    public func chooseFile(_ next: ImportFile) {
        guard next.isCSV else {
            importNotices.post(.error, "importPage.toast.noFile")
            return
        }
        file = next
        result = nil
    }

    /// A dropped or picked file that could not be read (a folder, unreadable, or above
    /// `CSVHandoff.maximumBytes`): refused with the reason.
    public func fileUnreadable(_ failure: ImportFile.ReadFailure) {
        importNotices.post(.error, failure.messageKey, failure.messageValues)
    }

    /// Remove: the file and the last result go.
    public func removeFile() {
        file = nil
        result = nil
    }

    public var canImport: Bool { file != nil && !isImporting }

    /// Import payees / Import categories: the result line and a notice, then the file clears;
    /// a failure notices the card's failure key with the reason.
    public func startImport(strings: any Localizing) async {
        guard let file else {
            importNotices.post(.error, "importPage.toast.noFileSel")
            return
        }
        guard !isImporting else { return }
        isImporting = true
        result = nil
        defer { isImporting = false }
        do {
            let data: SimpleImportResult
            switch kind {
            case .recipients:
                data = try await service.importRecipientsCSV(file: file, separator: separator, encoding: encoding)
            case .categories:
                data = try await service.importCategoriesCSV(file: file, separator: separator, encoding: "utf-8")
            }
            result = data
            switch kind {
            case .recipients:
                importNotices.post(
                    .success, "importPage.recipientsResult",
                    ["n": String(data.imported), "e": String(data.skipped), "x": String(data.errors)])
            case .categories:
                importNotices.post(
                    .success, "importPage.toast.importSuccess",
                    ["n": String(data.imported), "dups": String(data.skipped), "total": String(data.totalProcessed)])
            }
            // A file chosen while this one imported stays for the next import.
            if self.file == file { self.file = nil }
            await didMutateData()
        } catch is CancellationError {
            return
        } catch {
            importNotices.post(.error, kind.failedKey, detail: ImportErrorText.text(error, strings: strings))
        }
    }

    /// The screen went away: the card resets like an unmounted component.
    public func reset() {
        file = nil
        separator = ","
        encoding = "utf-8"
        result = nil
    }
}
