public import Foundation
import Observation

/// The calls of the Review import page (apps/frontend/src/lib/api/imports.ts,
/// `useImportReviewData`), so tests can use a fake.
public protocol ImportReviewService: Sendable {
    /// `getImportPreview(batchId)`.
    func importPreview(batchId: ImportBatchID) async throws -> ImportPreview
    /// `overrideImportRow(batchId, rowId, recipientId)`; `nil` clears the override.
    func overrideImportRow(batchId: ImportBatchID, rowId: ImportStagingRowID, recipientId: RecipientID?) async throws
    /// `overrideImportRowCategory(batchId, rowId, categoryId)`; `nil` clears the override.
    func overrideImportRowCategory(batchId: ImportBatchID, rowId: ImportStagingRowID, categoryId: CategoryID?) async throws
    /// `updateRecipient(recipientId, { default_category_id })`.
    func setRecipientDefaultCategory(recipientId: RecipientID, categoryId: CategoryID) async throws
    /// `commitImportBatch(batchId)`.
    func commitImportBatch(batchId: ImportBatchID) async throws -> ImportCommitResult
    /// `rollbackImportBatch(batchId)`: a parked batch has committed nothing, so this only
    /// clears its staging rows.
    func discardImportBatch(batchId: ImportBatchID) async throws
    /// `useAccounts({ active: "all" })`: every account, for the new-account badges.
    func allAccounts() async throws -> [OpenAPI.Account]
}

extension APIClient: ImportReviewService {
    public func importPreview(batchId: ImportBatchID) async throws -> ImportPreview {
        try await send(ImportPreviewRequest(batchId: batchId))
    }

    public func overrideImportRow(batchId: ImportBatchID, rowId: ImportStagingRowID, recipientId: RecipientID?) async throws {
        _ = try await send(ImportRowOverrideRequest(batchId: batchId, rowId: rowId, recipientId: recipientId))
    }

    public func overrideImportRowCategory(batchId: ImportBatchID, rowId: ImportStagingRowID, categoryId: CategoryID?) async throws {
        _ = try await send(ImportRowCategoryOverrideRequest(batchId: batchId, rowId: rowId, categoryId: categoryId))
    }

    public func setRecipientDefaultCategory(recipientId: RecipientID, categoryId: CategoryID) async throws {
        _ = try await send(
            OpenAPIOperations.UpdateRecipient(
                id: recipientId, body: OpenAPI.RecipientUpdate(defaultCategoryId: .value(categoryId))))
    }

    public func commitImportBatch(batchId: ImportBatchID) async throws -> ImportCommitResult {
        try await send(ImportCommitRequest(batchId: batchId))
    }

    public func discardImportBatch(batchId: ImportBatchID) async throws {
        _ = try await send(OpenAPIOperations.DeleteImportBatch(id: batchId))
    }

    public func allAccounts() async throws -> [OpenAPI.Account] {
        try await send(OpenAPIOperations.GetAccounts(active: "all")).items
    }
}

// MARK: - Wire types

/// A staged import row as the preview and the override paths carry it: BIGSERIAL as text
/// (the generated `ImportRowID` is the numeric shape other payloads use).
public enum ImportStagingRowIDTag: IdentifierTag {}
public typealias ImportStagingRowID = StringIdentifier<ImportStagingRowIDTag>

/// One staged row of the preview (`ImportStagingRowSchema`): the BIGSERIAL id and the
/// NUMERIC amount arrive as text.
public struct ImportStagingRow: Decodable, Equatable, Sendable, Identifiable {
    public let id: ImportStagingRowID
    public let rowIndex: Int
    public let recipientRaw: String?
    /// The amount as the backend writes it (`"-4.50"`).
    public let amount: String?
    public let currency: CurrencyCode?
    /// `YYYY-MM-DD`.
    public let txDate: String?
    public let memo: String?
    /// The account label parsed from the CSV; absent on older servers.
    public let bankAccount: String?
    public let matchSource: String?
    public let matchSimilarity: Double?
    public let matchedPatternId: RecipientPatternID?
    public let userOverrideRecipientId: RecipientID?
    public let overrideCategoryId: CategoryID?
    /// The ledger already holds this row's import identity, so commit settles it as a
    /// duplicate (`already_imported`). Absent on older servers.
    public let alreadyImported: Bool?

    public init(
        id: ImportStagingRowID, rowIndex: Int = 0, recipientRaw: String? = nil, amount: String? = nil,
        currency: CurrencyCode? = nil, txDate: String? = nil, memo: String? = nil, bankAccount: String? = nil,
        matchSource: String? = nil, matchSimilarity: Double? = nil, matchedPatternId: RecipientPatternID? = nil,
        userOverrideRecipientId: RecipientID? = nil, overrideCategoryId: CategoryID? = nil,
        alreadyImported: Bool? = nil
    ) {
        self.id = id
        self.rowIndex = rowIndex
        self.recipientRaw = recipientRaw
        self.amount = amount
        self.currency = currency
        self.txDate = txDate
        self.memo = memo
        self.bankAccount = bankAccount
        self.matchSource = matchSource
        self.matchSimilarity = matchSimilarity
        self.matchedPatternId = matchedPatternId
        self.userOverrideRecipientId = userOverrideRecipientId
        self.overrideCategoryId = overrideCategoryId
        self.alreadyImported = alreadyImported
    }

    enum CodingKeys: String, CodingKey {
        case id
        case rowIndex = "row_index"
        case recipientRaw = "recipient_raw"
        case amount, currency
        case txDate = "tx_date"
        case memo
        case bankAccount = "bank_account"
        case matchSource = "match_source"
        case matchSimilarity = "match_similarity"
        case matchedPatternId = "matched_pattern_id"
        case userOverrideRecipientId = "user_override_recipient_id"
        case overrideCategoryId = "override_category_id"
        case alreadyImported = "already_imported"
    }

    /// `row.already_imported === true`: the row carries the Already imported badge.
    public var isAlreadyImported: Bool { alreadyImported == true }

    /// `Number(row.amount)`: zero when absent or unreadable.
    public var amountValue: Decimal {
        guard let amount else { return 0 }
        return Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")) ?? 0
    }

    /// `row.currency ?? "EUR"`.
    public var currencyCode: CurrencyCode { currency ?? .eur }

    public var matchKind: ImportMatchKind { ImportMatchKind(source: matchSource) }
}

/// One payee group of the preview.
public struct ImportPreviewGroup: Decodable, Equatable, Sendable {
    public let recipientId: RecipientID?
    public let recipientName: String?
    public let recipientDefaultCategoryId: CategoryID?
    public let recipientDefaultCategoryLabel: String?
    public let overrideCategoryId: CategoryID?
    public let currentCategoryId: CategoryID?
    public let currentCategoryLabel: String?
    public let matchedPatternId: RecipientPatternID?
    public let matchedPatternText: String?
    public let matchedPatternKind: String?
    public let rowCount: Int
    public let rows: [ImportStagingRow]

    public init(
        recipientId: RecipientID? = nil, recipientName: String? = nil, recipientDefaultCategoryId: CategoryID? = nil,
        recipientDefaultCategoryLabel: String? = nil, overrideCategoryId: CategoryID? = nil,
        currentCategoryId: CategoryID? = nil, currentCategoryLabel: String? = nil,
        matchedPatternId: RecipientPatternID? = nil, matchedPatternText: String? = nil,
        matchedPatternKind: String? = nil, rowCount: Int, rows: [ImportStagingRow]
    ) {
        self.recipientId = recipientId
        self.recipientName = recipientName
        self.recipientDefaultCategoryId = recipientDefaultCategoryId
        self.recipientDefaultCategoryLabel = recipientDefaultCategoryLabel
        self.overrideCategoryId = overrideCategoryId
        self.currentCategoryId = currentCategoryId
        self.currentCategoryLabel = currentCategoryLabel
        self.matchedPatternId = matchedPatternId
        self.matchedPatternText = matchedPatternText
        self.matchedPatternKind = matchedPatternKind
        self.rowCount = rowCount
        self.rows = rows
    }

    enum CodingKeys: String, CodingKey {
        case recipientId = "recipient_id"
        case recipientName = "recipient_name"
        case recipientDefaultCategoryId = "recipient_default_category_id"
        case recipientDefaultCategoryLabel = "recipient_default_category_label"
        case overrideCategoryId = "override_category_id"
        case currentCategoryId = "current_category_id"
        case currentCategoryLabel = "current_category_label"
        case matchedPatternId = "matched_pattern_id"
        case matchedPatternText = "matched_pattern_text"
        case matchedPatternKind = "matched_pattern_kind"
        case rowCount = "row_count"
        case rows
    }

    /// The group's identity on the screen (`groupKey`): the recipient id, else the unresolved
    /// name and the first row's memo.
    public var key: String {
        if let recipientId { return String(recipientId.rawValue) }
        return "__unresolved__:\(recipientName ?? ""):\(rows.first?.memo ?? "")"
    }

    /// `dominantMatchSource`: new, then fuzzy, pattern and exact; else unresolved.
    public var dominantKind: ImportMatchKind {
        for kind in [ImportMatchKind.new, .fuzzy, .pattern, .exact] where rows.contains(where: { $0.matchSource == kind.rawValue }) {
            return kind
        }
        return .unresolved
    }

    /// No recipient yet, or a new payee will be created.
    public var isNew: Bool { recipientId == nil || dominantKind == .new }
}

/// `GET /api/import/batches/:id/preview` (`ImportPreviewSchema`).
public struct ImportPreview: Decodable, Equatable, Sendable {
    /// The batch as the preview answers it (a number).
    public let batchId: ImportBatchNumericID
    public let groups: [ImportPreviewGroup]
    /// Rows per match kind (`exact`, `fuzzy`, `pattern`, `new`, `unresolved`).
    public let totals: [String: Int]
    /// Rows commit settles as duplicates (`already_imported`); absent on older servers.
    public let alreadyImported: Int?
    /// Labels in the file that belong to an account with another name, because the account was
    /// merged or renamed (`known_account_labels`); absent when there are none.
    public let knownAccountLabels: [String]?

    public init(
        batchId: ImportBatchNumericID, groups: [ImportPreviewGroup], totals: [String: Int], alreadyImported: Int? = nil,
        knownAccountLabels: [String]? = nil
    ) {
        self.batchId = batchId
        self.groups = groups
        self.totals = totals
        self.alreadyImported = alreadyImported
        self.knownAccountLabels = knownAccountLabels
    }

    enum CodingKeys: String, CodingKey {
        case batchId = "batch_id"
        case groups, totals
        case alreadyImported = "already_imported"
        case knownAccountLabels = "known_account_labels"
    }

    /// `preview?.already_imported ?? 0`.
    public var alreadyImportedCount: Int { alreadyImported ?? 0 }

    /// Approve's count: `totalRows - alreadyImported`, the rows commit will actually add.
    public var approvableRows: Int { totalRows - alreadyImportedCount }

    /// The sum of the groups' row counts (the subtitle, Approve and Discard).
    public var totalRows: Int { groups.reduce(0) { $0 + $1.rowCount } }

    public var rows: [ImportStagingRow] { groups.flatMap(\.rows) }

    /// The staged rows' first and last `tx_date` (the receipt's link span).
    public var dateRange: (from: String, to: String)? {
        let dates = rows.compactMap(\.txDate).filter { !$0.isEmpty }.map { String($0.prefix(10)) }.sorted()
        guard let first = dates.first, let last = dates.last else { return nil }
        return (first, last)
    }
}

/// `POST /api/import/batches/:id/commit` (`ImportCsvResultSchema`): the counts the notices and
/// the receipt show.
public struct ImportCommitResult: Decodable, Equatable, Sendable {
    public let imported: Int
    public let duplicates: Int
    public let errors: Int
    /// Planned payments marked as paid by the imported rows.
    public let autoLinkedCount: Int?

    public init(imported: Int, duplicates: Int, errors: Int, autoLinkedCount: Int? = nil) {
        self.imported = imported
        self.duplicates = duplicates
        self.errors = errors
        self.autoLinkedCount = autoLinkedCount
    }

    enum CodingKeys: String, CodingKey {
        case imported, duplicates, errors
        case autoLinkedCount = "auto_linked_count"
    }
}

/// The badge kinds (`MATCH_KINDS`), in the legend's order.
public enum ImportMatchKind: String, CaseIterable, Sendable, Identifiable {
    case exact
    case fuzzy
    case pattern
    case new
    case unresolved

    public var id: String { rawValue }

    /// `match_source ?? "unresolved"`.
    public init(source: String?) {
        self = source.flatMap { ImportMatchKind(rawValue: $0) } ?? .unresolved
    }

    public var labelKey: String { "importReview.match.\(rawValue)" }
    public var legendKey: String { "importReview.legend.\(rawValue)" }
}

/// `GET /api/import/batches/{id}/preview`: the generated operation answers untyped JSON.
public struct ImportPreviewRequest: APIOperation {
    public typealias Response = ImportPreview
    public static let operationId = "previewImportBatch"
    public static let method = HTTPMethod.get
    public static let pathTemplate = "/api/import/batches/{id}/preview"

    public let batchId: ImportBatchID

    public init(batchId: ImportBatchID) {
        self.batchId = batchId
    }

    public var path: String { "/api/import/batches/\(APIPath.segment(batchId.rawValue))/preview" }
}

/// `POST /api/import/batches/{id}/commit`, typed.
public struct ImportCommitRequest: APIOperation {
    public typealias Response = ImportCommitResult
    public static let operationId = "commitImportBatch"
    public static let method = HTTPMethod.post
    public static let pathTemplate = "/api/import/batches/{id}/commit"

    public let batchId: ImportBatchID

    public init(batchId: ImportBatchID) {
        self.batchId = batchId
    }

    public var path: String { "/api/import/batches/\(APIPath.segment(batchId.rawValue))/commit" }
}

/// `POST /api/import/batches/{id}/rows/{rowId}/override` with `{ recipient_id }`: the web
/// sends an explicit `null` to clear, which the generated body (absent keys) drops.
public struct ImportRowOverrideRequest: APIOperation {
    public typealias Response = JSONValue
    public static let operationId = "overrideImportRow"
    public static let method = HTTPMethod.post
    public static let pathTemplate = "/api/import/batches/{id}/rows/{rowId}/override"

    public let batchId: ImportBatchID
    public let rowId: ImportStagingRowID
    public let recipientId: RecipientID?

    public init(batchId: ImportBatchID, rowId: ImportStagingRowID, recipientId: RecipientID?) {
        self.batchId = batchId
        self.rowId = rowId
        self.recipientId = recipientId
    }

    public var path: String {
        "/api/import/batches/\(APIPath.segment(batchId.rawValue))/rows/\(APIPath.segment(rowId.rawValue))/override"
    }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(NullableIdBody(key: "recipient_id", value: recipientId))
    }
}

/// `POST /api/import/batches/{id}/rows/{rowId}/category-override` with `{ category_id }`,
/// `null` included.
public struct ImportRowCategoryOverrideRequest: APIOperation {
    public typealias Response = JSONValue
    public static let operationId = "overrideImportRowCategory"
    public static let method = HTTPMethod.post
    public static let pathTemplate = "/api/import/batches/{id}/rows/{rowId}/category-override"

    public let batchId: ImportBatchID
    public let rowId: ImportStagingRowID
    public let categoryId: CategoryID?

    public init(batchId: ImportBatchID, rowId: ImportStagingRowID, categoryId: CategoryID?) {
        self.batchId = batchId
        self.rowId = rowId
        self.categoryId = categoryId
    }

    public var path: String {
        "/api/import/batches/\(APIPath.segment(batchId.rawValue))/rows/\(APIPath.segment(rowId.rawValue))/category-override"
    }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(NullableIdBody(key: "category_id", value: categoryId))
    }
}

/// `{ "<key>": <id or null> }`.
struct NullableIdBody<Tag: IdentifierTag>: Encodable {
    let key: String
    let value: IntIdentifier<Tag>?

    struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        if let value {
            try container.encode(value, forKey: Key(stringValue: key))
        } else {
            try container.encodeNil(forKey: Key(stringValue: key))
        }
    }
}

// MARK: - Page state

/// One payee group's local state (`GroupState`): the picked payee and category, the
/// Save as default checkbox and the saves in flight.
public struct ImportReviewGroupState: Equatable, Sendable {
    public var recipientId: RecipientID?
    public var recipientName: String?
    public var categoryId: CategoryID?
    public var categoryLabel: String?
    public var persistAsDefault: Bool
    public var recipientSaving = false
    public var categorySaving = false

    /// `groupStateFor`: the group's own values; the checkbox starts on when the payee has no
    /// default category.
    public init(group: ImportPreviewGroup) {
        recipientId = group.recipientId
        recipientName = group.recipientName
        categoryId = group.currentCategoryId
        categoryLabel = group.currentCategoryLabel
        persistAsDefault = group.recipientDefaultCategoryId == nil
    }

    public var isSaving: Bool { recipientSaving || categorySaving }
}

/// One line of the Accounts card (`AccountDisclosureEntry`).
public struct ImportAccountDisclosure: Equatable, Sendable, Identifiable {
    /// The normalized label; empty for rows without one.
    public let key: String
    /// The label as the CSV first spelled it.
    public let label: String
    public let count: Int
    /// No existing account has or had this label: the commit creates one.
    public let isNew: Bool

    public var id: String { key.isEmpty ? "__unspecified__" : key }
    public var isUnspecified: Bool { key.isEmpty }

    /// Account identity ignores case and surrounding whitespace (`lower(btrim(name))`).
    public static func normalize(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The staged rows per account label, most rows first; `isNew` only once the accounts
    /// have loaded. `knownLabels` belong to an account with another name.
    public static func entries(
        rows: [ImportStagingRow], accounts: [OpenAPI.Account]?, knownLabels: [String] = []
    ) -> [ImportAccountDisclosure] {
        var order: [String] = []
        var buckets: [String: (label: String, count: Int)] = [:]
        for row in rows {
            let label = (row.bankAccount ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let key = normalize(label)
            if let bucket = buckets[key] {
                buckets[key] = (bucket.label, bucket.count + 1)
            } else {
                buckets[key] = (label, 1)
                order.append(key)
            }
        }
        let existing = Set((accounts ?? []).map { normalize($0.name) } + knownLabels.map(normalize))
        let entries = order.compactMap { key -> ImportAccountDisclosure? in
            guard let bucket = buckets[key] else { return nil }
            return ImportAccountDisclosure(
                key: key, label: bucket.label, count: bucket.count,
                isNew: !key.isEmpty && accounts != nil && !existing.contains(key))
        }
        return entries.sorted { left, right in
            if left.count != right.count { return left.count > right.count }
            return left.label.localizedCompare(right.label) == .orderedAscending
        }
    }
}

/// Where the review page sends the shell.
public enum ImportReviewNavigation: Equatable, Sendable {
    /// Back to import (a push).
    case push(String)
    /// After Commit or Discard (`replace: true`).
    case replace(String)
}

/// `ImportReviewPage`: the preview of a parked batch, per-group payee and category changes
/// (one request per staged row), Discard with its confirm, and Commit, which hands the
/// receipt to `/import`.
@MainActor
@Observable
public final class ImportReviewModel {
    /// The route of the new-accounts notice's action.
    public nonisolated static let accountsRoute = "/accounts"
    /// How long the new-accounts notice stays (10 s).
    public nonisolated static let newAccountsDuration: Duration = .seconds(10)

    public private(set) var batchId: ImportBatchID?
    public private(set) var preview: ImportPreview?
    /// The preview failed to load; the screen shows the error state with Retry.
    public private(set) var error: APIError?
    public private(set) var isFetching = false
    /// `useAccounts({ active: "all" })`; `nil` until loaded.
    public private(set) var accounts: [OpenAPI.Account]?
    /// The groups with a change on its way, by `ImportPreviewGroup.key`: what the user picked, until
    /// the preview is read again. A payee change moves the rows to another group, so nothing stays
    /// here afterwards (the group's payee is the one the import books).
    public private(set) var groupStates: [String: ImportReviewGroupState] = [:]
    /// Save as the payee's default, where the user switched it.
    private var persistDefaults: [String: Bool] = [:]
    /// The open accordion items (all start collapsed).
    public private(set) var expandedGroups: Set<String> = []
    public private(set) var isCommitting = false
    public private(set) var isDiscarding = false
    /// useImportReviewData's edit queue: edits run one after another, commit waits for them,
    /// and a failed edit blocks commit until the saved edits are reviewed.
    public private(set) var pendingEdits = 0
    public private(set) var editFailures: Set<String> = []
    public var isSavingEdits: Bool { pendingEdits > 0 }
    public var hasEditErrors: Bool { !editFailures.isEmpty }
    @ObservationIgnored private var editTail: Task<Void, Never>?
    /// The Discard this import? alert is up.
    public private(set) var isDiscardConfirmationPresented = false
    /// A navigation the view performs, then calls `didHandleNavigation()`.
    public private(set) var navigationRequest: ImportReviewNavigation?
    /// The payee and category picker lists.
    public let pickers: PickerDataModel

    /// The commit's receipt for `/import` (`importCommitReceipt`).
    @ObservationIgnored public var onCommitted: @MainActor (ImportCommitReceipt) -> Void = { _ in }
    /// Commit or Discard changed Import history (`invalidateQueries(batchesAll)`).
    @ObservationIgnored public var onHistoryChanged: @MainActor () -> Void = {}
    /// The commit wrote transactions, recipients and planned links that other screens show.
    @ObservationIgnored public var didMutateData: @MainActor () async -> Void = {}

    @ObservationIgnored private let service: any ImportReviewService
    @ObservationIgnored private let importNotices: ImportNoticeCenter
    @ObservationIgnored private var loading: (batchId: ImportBatchID, task: Task<Void, Never>)?

    public init(service: any ImportReviewService, pickers: any PickerDataService, importNotices: ImportNoticeCenter) {
        self.service = service
        self.pickers = PickerDataModel(service: pickers)
        self.importNotices = importNotices
    }

    // MARK: Lifecycle

    /// The screen showed for a batch: the preview, the accounts and the picker lists load.
    /// Another batch starts from a clean page.
    public func appear(batchId rawBatchId: ImportBatchNumericID) async {
        let batchId = ImportBatchID(numeric: rawBatchId)
        if self.batchId != batchId {
            self.batchId = batchId
            preview = nil
            error = nil
            accounts = nil
            groupStates = [:]
            persistDefaults = [:]
            expandedGroups = []
            editFailures = []
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.load() }
            group.addTask { await self.loadAccounts() }
            group.addTask { await self.pickers.load() }
        }
    }

    /// The screen went away: its local state resets like an unmounted page; the preview stays
    /// cached for the next visit.
    public func disappear() {
        groupStates = [:]
        persistDefaults = [:]
        expandedGroups = []
        isDiscardConfirmationPresented = false
        pickers.reset()
    }

    /// The preview, one request per batch at a time; a second caller awaits the first.
    /// `force` (after overrides) waits for a request already running, which may have started
    /// before the overrides landed, then fetches again; a fetch another forced caller started
    /// after that one ended is fresh enough to join.
    public func load(force: Bool = false) async {
        guard let batchId else { return }
        if let running = loading, running.batchId == batchId {
            await running.task.value
            if !force { return }
            if let newer = loading, newer.batchId == batchId, newer.task != running.task {
                await newer.task.value
                return
            }
        }
        let service = service
        let task = Task {
            self.isFetching = true
            do {
                let next = try await service.importPreview(batchId: batchId)
                if self.batchId == batchId {
                    self.preview = next
                    self.error = nil
                }
            } catch is CancellationError {
            } catch {
                if self.batchId == batchId { self.error = APIError.wrapping(error) }
            }
            self.isFetching = false
        }
        loading = (batchId, task)
        await task.value
        if loading?.task == task { loading = nil }
    }

    /// Retry on the error state.
    public func retry() async {
        await load()
    }

    private func loadAccounts() async {
        if let list = try? await service.allAccounts() { accounts = list }
    }

    /// The loader shows until the first answer.
    public var isLoading: Bool { preview == nil && error == nil }

    /// The error state (`error || !preview`).
    public var showsError: Bool { error != nil }

    public func didHandleNavigation() {
        navigationRequest = nil
    }

    /// Back to import (header or error state): a push; the batch stays parked.
    public func goBack() {
        navigationRequest = .push(ImportRoutes.path)
    }

    // MARK: Derived

    public var totalRows: Int { preview?.totalRows ?? 0 }

    /// `preview.already_imported ?? 0`.
    public var alreadyImportedCount: Int { preview?.alreadyImportedCount ?? 0 }

    public var accountDisclosure: [ImportAccountDisclosure] {
        let input = DisclosureInput(preview: preview, accounts: accounts)
        return disclosureMemo.output(for: input) {
            ImportAccountDisclosure.entries(
                rows: input.preview?.rows ?? [], accounts: input.accounts,
                knownLabels: input.preview?.knownAccountLabels ?? [])
        }
    }
    private struct DisclosureInput: Equatable {
        let preview: ImportPreview?
        let accounts: [OpenAPI.Account]?
    }
    @ObservationIgnored private let disclosureMemo = ChartDerivedMemo<DisclosureInput, [ImportAccountDisclosure]>()
    /// How often the staged rows were counted per account, for tests.
    var disclosureBuilds: Int { disclosureMemo.builds }

    public var newAccountCount: Int { accountDisclosure.filter(\.isNew).count }

    public var isBusy: Bool { isCommitting || isDiscarding || isSavingEdits }

    private func edit(_ key: String, _ work: @escaping @MainActor () async throws -> Void) async throws {
        guard !isCommitting else { throw APIError.invalidRequest("Import review edits are being committed") }
        pendingEdits += 1
        let previous = editTail
        let batch = batchId
        let operation = Task { @MainActor [weak self] () throws -> Void in
            await previous?.value
            guard let self else { return }
            defer { self.pendingEdits -= 1 }
            do {
                try await work()
                self.editFailures.remove(key)
            } catch {
                if self.batchId == batch { self.editFailures.insert(key) }
                throw error
            }
        }
        editTail = Task { _ = try? await operation.value }  // lint:allow discarded-error the caller gets the error from `operation`
        try await operation.value
    }

    /// `updateRows`: every row's override settles, the persisted preview is read again, then
    /// the first failure is reported.
    private func updateRows(
        _ rowIds: [ImportStagingRowID], _ write: @escaping @Sendable (ImportStagingRowID) async throws -> Void
    ) async throws {
        var failure: (any Error)?
        await withTaskGroup(of: (any Error)?.self) { tasks in
            for rowId in rowIds {
                tasks.addTask {
                    do {
                        try await write(rowId)
                        return nil
                    } catch { return error }
                }
            }
            for await error in tasks { if failure == nil, let error { failure = error } }
        }
        await load(force: true)
        if let failure { throw failure }
    }

    /// Review saved edits: wait for queued edits, read the persisted preview and clear the
    /// local overrides and failures.
    public func reviewSavedEdits() async {
        await editTail?.value
        await load(force: true)
        editFailures = []
        groupStates = [:]
        persistDefaults = [:]
    }

    public func state(for group: ImportPreviewGroup) -> ImportReviewGroupState {
        var state = groupStates[group.key] ?? ImportReviewGroupState(group: group)
        if let on = persistDefaults[group.key] { state.persistAsDefault = on }
        return state
    }

    /// The group's heading: its payee, `importReview.newRecipient` for a new one without a
    /// name, else `importReview.unresolved`.
    public func heading(for group: ImportPreviewGroup, strings: any Localizing) -> String {
        let name = state(for: group).recipientName ?? group.recipientName
        if group.isNew && name == nil { return strings.t(.importReviewNewRecipient) }
        return name ?? strings.t(.importReviewUnresolved)
    }

    public func isExpanded(_ group: ImportPreviewGroup) -> Bool {
        expandedGroups.contains(group.key)
    }

    public func setExpanded(_ group: ImportPreviewGroup, _ expanded: Bool) {
        if expanded {
            expandedGroups.insert(group.key)
        } else {
            expandedGroups.remove(group.key)
        }
    }

    private func update(_ group: ImportPreviewGroup, _ change: (inout ImportReviewGroupState) -> Void) {
        var next = state(for: group)
        change(&next)
        groupStates[group.key] = next
    }

    /// A saved change is in the preview that was just read again: the local state goes, unless
    /// another change of the group is still on its way.
    private func settle(_ group: ImportPreviewGroup, _ change: (inout ImportReviewGroupState) -> Void) {
        guard groupStates[group.key] != nil else { return }
        update(group, change)
        if let state = groupStates[group.key], !state.recipientSaving, !state.categorySaving {
            groupStates[group.key] = nil
        }
    }

    // MARK: Payee

    /// A payee pick (or No payee): one override per staged row, then the preview again. A
    /// failure notices and drops the group's local state. Clearing removes the override, so the
    /// group then shows the payee the import found, which the commit books.
    public func setRecipient(
        _ recipientId: RecipientID?, name: String?, for group: ImportPreviewGroup, strings: any Localizing
    ) async
    {
        guard let batchId else { return }
        update(group) { state in
            state.recipientId = recipientId
            state.recipientName = name
            state.recipientSaving = true
        }
        let service = service
        let rowIds = group.rows.map(\.id)
        do {
            try await edit("recipient:" + rowIds.map(\.rawValue).joined(separator: ",")) { [weak self] in
                try await self?.updateRows(rowIds) {
                    try await service.overrideImportRow(batchId: batchId, rowId: $0, recipientId: recipientId)
                }
            }
            settle(group) { $0.recipientSaving = false }
        } catch {
            importNotices.post(.error, "importReview.toast.overrideFailed", detail: ImportErrorText.text(error, strings: strings))
            groupStates[group.key] = nil
        }
    }

    // MARK: Category

    /// A category pick (or No category): one override per staged row; with Save as default
    /// on and a payee, a picked category also becomes the payee's default. Clearing removes the
    /// override, so the group then shows the payee's default, which the commit books.
    public func setCategory(
        _ categoryId: CategoryID?, label: String?, for group: ImportPreviewGroup, strings: any Localizing
    ) async
    {
        guard let batchId else { return }
        let before = state(for: group)
        update(group) { state in
            state.categoryId = categoryId
            state.categoryLabel = label
            state.categorySaving = true
        }
        let service = service
        let rowIds = group.rows.map(\.id)
        do {
            try await edit("category:" + rowIds.map(\.rawValue).joined(separator: ",")) { [weak self] in
                try await self?.updateRows(rowIds) {
                    try await service.overrideImportRowCategory(batchId: batchId, rowId: $0, categoryId: categoryId)
                }
            }
        } catch {
            importNotices.post(
                .error, "importReview.toast.categoryOverrideFailed", detail: ImportErrorText.text(error, strings: strings))
            groupStates[group.key] = nil
            return
        }
        settle(group) { $0.categorySaving = false }
        if before.persistAsDefault, let recipientId = before.recipientId, let categoryId {
            do {
                try await edit("default:\(recipientId.rawValue)") {
                    try await service.setRecipientDefaultCategory(recipientId: recipientId, categoryId: categoryId)
                }
            } catch {
                importNotices.post(
                    .error, "importReview.toast.persistDefaultFailed", detail: ImportErrorText.text(error, strings: strings))
            }
        }
    }

    /// Save as the payee's default: only remembered for the next category pick.
    public func setPersistDefault(_ on: Bool, for group: ImportPreviewGroup) {
        persistDefaults[group.key] = on
    }

    // MARK: Discard

    public func requestDiscard() {
        guard !isBusy else { return }
        isDiscardConfirmationPresented = true
    }

    /// The alert's Cancel or Escape: the batch stays parked.
    public func cancelDiscard() {
        isDiscardConfirmationPresented = false
    }

    /// Discard import: the staged rows go, Import history refreshes and the screen returns to
    /// `/import` (replacing this entry).
    public func confirmDiscard(strings: any Localizing) async {
        guard isDiscardConfirmationPresented, let batchId else { return }
        isDiscardConfirmationPresented = false
        isDiscarding = true
        defer { isDiscarding = false }
        do {
            try await service.discardImportBatch(batchId: batchId)
            importNotices.post(.success, "importReview.toast.discarded")
            onHistoryChanged()
            forget(batchId)
            navigationRequest = .replace(ImportRoutes.path)
        } catch {
            importNotices.post(.error, "importReview.toast.discardFailed", detail: ImportErrorText.text(error, strings: strings))
        }
    }

    // MARK: Commit

    /// Import {n} rows: the batch commits; the notices follow (counts, planned payments paid,
    /// new accounts with Review accounts), and `/import` shows the receipt.
    public func commit(strings: any Localizing) async {
        guard let batchId, !isCommitting, !isDiscarding else { return }
        let range = preview?.dateRange
        let newAccounts = newAccountCount
        isCommitting = true
        defer { isCommitting = false }
        do {
            // Queued edits land first; a failed one must be reviewed before committing.
            await editTail?.value
            guard editFailures.isEmpty else { throw APIError.invalidRequest(strings.t(.importReviewEditsFailed)) }
            let result = try await service.commitImportBatch(batchId: batchId)
            importNotices.post(
                .success, "importReview.toast.success",
                [
                    "imported": String(result.imported), "duplicates": String(result.duplicates),
                    "errors": String(result.errors),
                ])
            if let linked = result.autoLinkedCount, linked > 0 {
                importNotices.post(.success, "importReview.toast.autoLinked", ["n": String(linked)])
            }
            if newAccounts > 0 {
                importNotices.post(
                    .success, "importReview.toast.newAccounts", ["n": String(newAccounts)],
                    action: ImportNoticeCenter.Action(
                        titleKey: "importReview.toast.reviewAccounts", route: Self.accountsRoute,
                        duration: Self.newAccountsDuration))
            }
            onHistoryChanged()
            if let receipt = ImportCommitReceipt(
                imported: result.imported, duplicates: result.duplicates, errors: result.errors,
                dateFrom: range?.from, dateTo: range?.to)
            {
                onCommitted(receipt)
            }
            forget(batchId)
            navigationRequest = .replace(ImportRoutes.path)
            await didMutateData()
        } catch {
            importNotices.post(.error, "importReview.toast.commitFailed", detail: ImportErrorText.text(error, strings: strings))
        }
    }

    /// A committed or discarded batch is not reviewed again.
    private func forget(_ id: ImportBatchID) {
        guard batchId == id else { return }
        editFailures = []
        groupStates = [:]
        persistDefaults = [:]
        expandedGroups = []
    }
}
