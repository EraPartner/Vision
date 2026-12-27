public import Foundation
import Observation

@MainActor
@Observable
public final class SavedChartsModel {
    /// The highlighted points of the saved charts, by chart id, each observed on its own.
    public let points = ChartPoints()
    /// What a print repeats of the page's view state.
    public var printLocalState: NativeStatisticsPrintLocalState {
        get {
            var state = NativeStatisticsPrintLocalState()
            state.selection = points.selections
            state.rangeStart = points.rangeStarts
            return state
        }
        set {
            points.selections = newValue.selection
            points.rangeStarts = newValue.rangeStart
        }
    }
    public private(set) var charts: [OpenAPI.SavedChart] = []
    public private(set) var datasets: [SavedChartID: CustomChartDataset] = [:]
    public private(set) var errors: [SavedChartID: String] = [:]
    public private(set) var isLoading = true
    public private(set) var error: String?
    public private(set) var recipients: [OpenAPI.Recipient] = []
    public private(set) var tags: [OpenAPI.Tag] = []
    public var draft: CustomChartDraft?
    public private(set) var editingId: SavedChartID?
    public private(set) var preview: CustomChartDataset?
    public private(set) var previewError: String?
    public private(set) var isPreviewLoading = false
    public private(set) var isSaving = false
    public private(set) var saveError: String?
    public var pendingDelete: OpenAPI.SavedChart?
    /// The latest `useSavedCharts` notice, also published to the shell's notice center.
    public private(set) var notice: ScreenNotice?

    @ObservationIgnored private let service: any SavedChartsService
    @ObservationIgnored private var snapshot: StatisticsSnapshot?
    @ObservationIgnored private var currency = LedgerCurrency.eur
    @ObservationIgnored private var otherLabel = ""
    @ObservationIgnored private var previewRevision = UUID()
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var strings: (any Localizing)?
    @ObservationIgnored private var notices = NoticeCounter()

    /// The pivots fetched while the editor is open, so a new name or colour does not fetch them
    /// again.
    @ObservationIgnored private var previewPivots = SharedPivots()

    public init(service: any SavedChartsService) { self.service = service }
    public func attachNotices(_ center: NativeNoticeCenter) {
        notices.attach(center) { [weak self] in self?.clearNotice($0) }
    }
    public func clearNotice(_ id: Int) {
        if notice?.id == id { notice = nil }
    }
    public func appear(snapshot: StatisticsSnapshot, currency: CurrencyCode, strings: any Localizing) async {
        self.strings = strings
        if self.currency != currency || self.snapshot != snapshot {
            printLocalState = .init()
            datasets = [:]
            errors = [:]
        }
        if self.snapshot != snapshot { previewPivots = SharedPivots() }
        self.snapshot = snapshot
        self.currency = currency
        otherLabel = strings.t(.customChartOther)
        guard !isSaving else { return }
        let token = UUID()
        revision = token
        isLoading = charts.isEmpty
        do {
            let log = DiagnosticLog.shared
            async let charts = service.savedCharts()
            async let recipients = log.attempt("chart recipients") { try await service.customChartRecipients() }
            async let tags = log.attempt("chart tags") { try await service.customChartTags() }
            let loaded = try await charts
            let loadedRecipients = await recipients
            let loadedTags = await tags
            guard token == revision, !Task.isCancelled else { return }
            self.charts = loaded
            error = nil
            self.recipients = loadedRecipients ?? self.recipients
            self.tags = loadedTags ?? self.tags
            // Charts over the same ids, dates and bucket share one answer.
            let pivots = SharedPivots()
            for chart in loaded {
                guard token == revision, !Task.isCancelled else { return }
                do {
                    let data = try await dataset(draft: CustomChartDraft(chart: chart), pivots: pivots)
                    guard token == revision, !Task.isCancelled else { return }
                    datasets[chart.id] = data
                    errors.removeValue(forKey: chart.id)
                } catch {
                    guard token == revision, !Task.isCancelled else { return }
                    errors[chart.id] = error.localizedDescription
                }
            }
        } catch { if token == revision { self.error = error.localizedDescription } }
        if token == revision { isLoading = false }
    }
    func matchesPrintSnapshot(_ snapshot: StatisticsSnapshot, currency: CurrencyCode) -> Bool {
        !isLoading && self.snapshot == snapshot && self.currency == currency
            && charts.allSatisfy { datasets[$0.id] != nil || errors[$0.id] != nil }
    }
    /// The name of a chosen payee, category or tag that the picker no longer offers (merged,
    /// switched off, or without rows in the page's window), as the chart itself has it.
    public func seriesName(_ id: String) -> String? {
        let saved = editingId.flatMap { datasets[$0] }
        return [preview, saved].compactMap { $0?.entities.first { $0.id == id }?.name }.first { !$0.isEmpty }
    }
    public func begin(chart: OpenAPI.SavedChart? = nil) {
        guard !isSaving else { return }
        previewPivots = SharedPivots()
        editingId = chart?.id
        draft = chart.map(CustomChartDraft.init) ?? CustomChartDraft()
        preview = nil
        previewError = nil
        saveError = nil
    }
    public func close() {
        guard !isSaving else { return }
        previewRevision = UUID()
        previewTask?.cancel()
        previewPivots = SharedPivots()
        draft = nil
        editingId = nil
        preview = nil
    }
    public func refreshPreview() async {
        previewTask?.cancel()
        let token = UUID()
        previewRevision = token
        guard let draft else { return }
        isPreviewLoading = true
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(250))
                let data = try await self.dataset(draft: draft, pivots: self.previewPivots)
                guard self.previewRevision == token, !Task.isCancelled else { return }
                self.preview = data
                self.previewError = nil
                self.isPreviewLoading = false
            } catch {
                guard self.previewRevision == token, !Task.isCancelled else { return }
                self.previewError = error.localizedDescription
                self.isPreviewLoading = false
            }
        }
        previewTask = task
        await task.value
    }
    /// The pivot answers of one load, by what they were asked with.
    @MainActor
    private final class SharedPivots {
        struct Key: Hashable {
            let currency: CurrencyCode
            let bucket: OpenAPI.SavedChart.TimeBucket
            let start: String?
            let end: String?
            /// `nil` asks for every recipient or tag.
            let ids: [Int]?
        }
        var categories: [Key: StatisticsCategoryPivot] = [:]
        var recipients: [Key: CustomRecipientPivot] = [:]
        var tags: [Key: CustomTagPivot] = [:]

        static func key(_ draft: CustomChartDraft, currency: CurrencyCode, ids: [Int]?) -> Key {
            Key(
                currency: currency, bucket: draft.timeBucket, start: draft.dateRangeStart, end: draft.dateRangeEnd,
                ids: ids)
        }
    }
    /// The chart picks its categories itself, so they follow its dates only, as payees and tags do.
    private func categoryPivot(_ draft: CustomChartDraft, pivots: SharedPivots) async throws -> StatisticsCategoryPivot? {
        guard draft.allCategories || !draft.categoryIds.isEmpty else { return nil }
        let key = SharedPivots.key(draft, currency: currency, ids: nil)
        if let known = pivots.categories[key] { return known }
        let answer = try await service.customCategoryPivot(currency: key.currency, draft: draft)
        pivots.categories[key] = answer
        return answer
    }
    private func recipientPivot(_ draft: CustomChartDraft, pivots: SharedPivots) async throws -> CustomRecipientPivot? {
        guard draft.allRecipients || !draft.recipientIds.isEmpty else { return nil }
        let key = SharedPivots.key(
            draft, currency: currency, ids: draft.allRecipients ? nil : draft.recipientIds.map(\.rawValue))
        if let known = pivots.recipients[key] { return known }
        let answer = try await service.customRecipientPivot(currency: key.currency, draft: draft)
        pivots.recipients[key] = answer
        return answer
    }
    private func tagPivot(_ draft: CustomChartDraft, pivots: SharedPivots) async throws -> CustomTagPivot? {
        guard draft.allTags || !draft.tagIds.isEmpty else { return nil }
        let key = SharedPivots.key(
            draft, currency: currency, ids: draft.allTags ? nil : draft.tagIds.map(\.rawValue))
        if let known = pivots.tags[key] { return known }
        let answer = try await service.customTagPivot(currency: key.currency, draft: draft)
        pivots.tags[key] = answer
        return answer
    }
    private func dataset(draft: CustomChartDraft, pivots: SharedPivots) async throws -> CustomChartDataset {
        guard let snapshot else { throw APIError.backendUnavailable }
        async let categories = categoryPivot(draft, pivots: pivots)
        async let recipients = recipientPivot(draft, pivots: pivots)
        async let tags = tagPivot(draft, pivots: pivots)
        let statistics = try await categories.map { snapshot.with(pivot: $0) } ?? snapshot
        return try await CustomChartDataset(
            configuration: draft, statistics: statistics, recipients: recipients, tags: tags, otherLabel: otherLabel)
    }
    public func save() async {
        guard let draft, draft.canSave, !isSaving else { return }
        revision = UUID()
        isLoading = false
        isSaving = true
        saveError = nil
        let isUpdate = editingId != nil
        do {
            let saved = try await service.saveChart(id: editingId, draft: draft)
            if let index = charts.firstIndex(where: { $0.id == saved.id }) {
                charts[index] = saved
            } else {
                charts.append(saved)
            }
            isSaving = false
            close()
            datasets.removeValue(forKey: saved.id)
            errors.removeValue(forKey: saved.id)
            // The web update mutation invalidates silently; only a create notices success.
            if !isUpdate { post(.success, "charts.saved") }
        } catch {
            saveError = error.localizedDescription
            isSaving = false
            post(.error, isUpdate ? "charts.updateFailed" : "charts.saveFailed", detail: errorText(error))
        }
        if let snapshot, let strings { await appear(snapshot: snapshot, currency: currency, strings: strings) }
    }
    public func confirmDelete() async {
        guard let chart = pendingDelete else { return }
        pendingDelete = nil
        guard !isSaving else { return }
        revision = UUID()
        isLoading = false
        isSaving = true
        error = nil
        var mutationError: String?
        do {
            try await service.deleteSavedChart(id: chart.id)
            charts.removeAll { $0.id == chart.id }
            datasets.removeValue(forKey: chart.id)
            errors.removeValue(forKey: chart.id)
            post(.success, "charts.deleted")
        } catch {
            mutationError = error.localizedDescription
            post(.error, "charts.deleteFailed", detail: errorText(error))
        }
        isSaving = false
        if let snapshot, let strings { await appear(snapshot: snapshot, currency: currency, strings: strings) }
        if let mutationError { error = mutationError }
    }

    private func post(_ kind: ScreenNotice.Kind, _ key: String, detail: String? = nil) {
        notice = notices.make(kind, key, detail: detail)
    }
    /// `apiErrorToMessage`; before the first appear there are no strings, so the raw text stays.
    private func errorText(_ error: any Error) -> String {
        guard let strings else { return error.localizedDescription }
        return APIErrorMessage.text(APIError.wrapping(error), strings: strings)
    }
}
