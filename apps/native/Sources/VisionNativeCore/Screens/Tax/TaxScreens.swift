public import Foundation
import Observation

/// Coordinates year-scoped reads and structural settings edits. Monetary results remain server-owned.
@MainActor
@Observable
public final class TaxScreens {
    public let overview: TaxOverviewModel
    public let dashboard: TaxDashboardModel
    public let profile: TaxProfileModel
    public let actions: TaxActionsModel
    public let widgets: TaxWidgetsModel
    public let deductions: TaxDeductionsModel
    /// Memory-only current view state used by the loaded-page printer.
    public var printLocalState = NativeTaxPrintLocalState()
    public private(set) var exportError: String?
    public private(set) var profileOpenError: String?
    public private(set) var routeLoadError: String?
    /// Why the live tax year is still behind the calendar year; the pages keep showing the old one.
    public private(set) var liveYearError: String?
    public private(set) var isExporting = false
    @ObservationIgnored public var save: (@MainActor (Data, String) async throws -> Bool)?
    @ObservationIgnored public var didInvalidate: (@MainActor () -> Void)?
    @ObservationIgnored private let computations: any TaxComputationService
    @ObservationIgnored private let settings: any TaxSettingsService
    @ObservationIgnored private var currency = CurrencyCode.eur
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var routeRevision = UUID()
    @ObservationIgnored private var isOpeningProfile = false
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private var advanceTask: Task<Void, Never>?
    /// The calendar year the live household was last checked against.
    @ObservationIgnored private var advancedForYear: Int?

    public convenience init(client: APIClient, now: @escaping @Sendable () -> Date = { Date() }) {
        self.init(
            computations: client, dashboard: client, settings: client, widgetService: client,
            deductionService: client,
            categories: client, now: now)
    }

    /// The ADR-275 seam: every read and write goes through typed services, the shell wires
    /// to the in-process areas.
    public init(
        computations: any TaxComputationService, dashboard: any TaxDashboardService,
        settings: any TaxSettingsService, widgetService: any TaxWidgetSettingsService,
        deductionService: any TaxDeductionsService, categories: (any CategoriesService)? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.computations = computations
        self.settings = settings
        self.now = now
        let overview = TaxOverviewModel(service: computations)
        let dashboard = TaxDashboardModel(service: dashboard)
        self.overview = overview
        self.dashboard = dashboard
        profile = TaxProfileModel(
            service: computations, settings: settings, overview: overview, categories: categories)
        actions = TaxActionsModel(overview: overview, computations: computations, settings: settings)
        widgets = TaxWidgetsModel(service: widgetService)
        deductions = TaxDeductionsModel(service: deductionService)
        overview.onInvalidate = { [weak self, weak dashboard] in
            dashboard?.invalidate()
            self?.didInvalidate?()
        }
    }

    public func invalidate() {
        revision = UUID()
        routeRevision = UUID()
        routeLoadError = nil
        overview.invalidate()
        widgets.invalidate()
        deductions.invalidate()
    }

    /// The live household is the current income year (BelgianTaxProfileProvider): a new
    /// calendar year archives the previous one and saves the advanced live household, also when
    /// it starts while Vision is open. Concurrent callers share one attempt; a failure is retried on the next call.
    public func advanceLiveYearIfNeeded() async {
        if advancedForYear == TaxYearSelection.calendarYear(at: now()) { return }
        if let advanceTask {
            await advanceTask.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            let year = TaxYearSelection.calendarYear(at: now())
            do {
                let source = try await computations.taxOverview(year: nil)
                if let patch = try TaxYearMutation.advanceLiveYear(overview: source, to: year, at: now()) {
                    try await settings.saveTaxSettings(patch)
                    // Retire reads of the old live year without cancelling a pending route load.
                    revision = UUID()
                    overview.invalidate()
                    widgets.invalidate()
                    deductions.invalidate()
                }
                advancedForYear = year
                liveYearError = nil
            } catch {
                // Pages still load the stored live year; the next tax page visit retries.
                DiagnosticLog.shared.failure("tax live year", error)
                liveYearError = error.localizedDescription
            }
        }
        advanceTask = task
        await task.value
        advanceTask = nil
    }

    /// Adopt the requested year once the live household and stored snapshot years are known.
    /// Belgian tax is assessed in euros: the tax screens read and show every figure in EUR,
    /// whatever the reporting currency, so a euro amount is never labelled as another
    /// currency (Astra report 1, finding 6).
    public nonisolated static let currency: CurrencyCode = .eur

    /// Loads the year the screen shows for `requested` and returns it, for the screen to mirror;
    /// `nil` when a newer request took over or the live year is unavailable.
    public func loadYear(requested: Int?, currency: CurrencyCode, force: Bool = false) async -> Int? {
        let token = UUID()
        routeRevision = token
        routeLoadError = nil
        await advanceLiveYearIfNeeded()
        guard token == routeRevision, !Task.isCancelled else { return nil }
        let fallbackYear = overview.overview?.year
        // Retire the prior route's reads before waiting for the live-year authority request.
        // That probe may fail, and an older historical response must still remain obsolete.
        revision = UUID()
        overview.invalidate()
        deductions.invalidate()
        do {
            let source = try await computations.taxOverview(year: nil)
            guard token == routeRevision, !Task.isCancelled else { return nil }
            guard source.year == source.liveYear else { throw APIError.invalidRequest("Live tax year is unavailable") }
            let selected = TaxYearSelection.selectedYear(
                requested: requested, liveYear: source.liveYear,
                snapshotYears: Set(source.householdSnapshots.keys.compactMap(Int.init)), fallbackYear: fallbackYear)
            await load(year: selected, currency: currency, force: force)
            guard token == routeRevision, !Task.isCancelled else { return nil }
            return selected
        } catch {
            if token == routeRevision, !Task.isCancelled { routeLoadError = error.localizedDescription }
            return nil
        }
    }

    public func load(year: Int? = nil, currency: CurrencyCode, force: Bool = false) async {
        let token = UUID()
        revision = token
        self.currency = currency
        if force { overview.invalidate() }
        await overview.load(year: year, force: force)
        guard token == revision, !Task.isCancelled, overview.error == nil,
            let source = overview.overview, source.year == (year ?? source.liveYear)
        else { return }
        async let dashboardLoad: Void = dashboard.load(year: source.year, currency: currency, force: force)
        async let widgetsLoad: Void = widgets.load()
        // The web cards always edit the live household, including from a historical overview.
        async let deductionsLoad: Void = deductions.load(year: source.liveYear, force: force)
        _ = await (dashboardLoad, widgetsLoad, deductionsLoad)
    }

    public func openLiveProfile(initialStep: TaxProfileStep = .household) async {
        guard !profile.isPresented, !isOpeningProfile, !actions.isSaving else { return }
        isOpeningProfile = true
        profileOpenError = nil
        defer { isOpeningProfile = false }
        do {
            let live = try await computations.taxOverview(year: nil)
            guard !Task.isCancelled else { return }
            guard live.year == live.liveYear else {
                throw APIError.contract(
                    APIContractError(
                        endpoint: "/api/belgian-tax/overview",
                        issues: ["year: does not match the live profile year"]))
            }
            profile.begin(overview: live, initialStep: initialStep)
        } catch { profileOpenError = error.localizedDescription }
    }

    /// The editor can target the live profile while the overview remains on a past year.
    public func unfileProfileYear() async -> Bool {
        guard profile.isPresented, !profile.isSaving, !profile.hasPendingChanges else { return false }
        do {
            let source = try await computations.taxOverview(year: profile.year)
            guard source.year == profile.year else { throw APIError.invalidRequest("Wrong tax profile year") }
            guard await actions.perform(.unfile, source: source) else {
                profile.reportActionError(actions.error)
                return false
            }
            let refreshed = try await computations.taxOverview(year: profile.year)
            profile.didUnfile(overview: refreshed)
            return !profile.isFiled
        } catch {
            profileOpenError = error.localizedDescription
            profile.reportActionError(error.localizedDescription)
            return false
        }
    }

    @discardableResult public func applyDeduction(_ application: TaxDeductionApplication) async throws -> Bool {
        guard !profile.isPresented, !actions.isSaving, let source = overview.overview else { return false }
        let patch = try application.patch(overview: source)
        do {
            try await settings.saveTaxSettings(patch)
        } catch {
            await overview.refreshAfterWrite()
            throw error
        }
        await overview.refreshAfterWrite()
        if let updated = overview.overview, overview.error == nil {
            await dashboard.load(year: updated.year, currency: currency, force: true)
        }
        return true
    }

    public func exportYearCsv() async {
        guard !isExporting, !actions.isSaving, let source = overview.overview, overview.error == nil else { return }
        isExporting = true
        exportError = nil
        defer { isExporting = false }
        do {
            await dashboard.load(year: source.year, currency: currency)
            guard let data = dashboard.data, data.year == source.year, data.currency == currency,
                overview.overview == source, dashboard.error == nil
            else { throw APIError.invalidRequest("Tax year data is unavailable for export") }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let file = try TaxYearCSV.make(
                overview: source, profile: data.exportProfile, currency: currency,
                generatedAt: formatter.string(from: Date()))
            guard let save else { throw APIError.invalidRequest("Tax CSV saving is unavailable") }
            _ = try await save(file.data, file.filename)
        } catch { exportError = error.localizedDescription }
    }
}
