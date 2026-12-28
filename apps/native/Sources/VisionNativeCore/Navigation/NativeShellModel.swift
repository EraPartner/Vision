public import Foundation
import Observation

/// What the detail column shows for the current route.
public enum NativeShellDetail: Equatable, Sendable {
    case native(NativeScreen)
    case notFound
    case loading
    case unavailable
}

public enum NativeShellOverlayKind: String, Identifiable, Sendable {
    case palette, shortcuts, report, onboarding, backupQuestion
    public var id: String { rawValue }
}

/// A native screen's unsaved-changes hook (`useUnsavedChanges`): while it reports unsaved
/// changes, the shell asks before a navigation leaves the current path.
public struct NativeLeaveGuard: Sendable {
    /// Identifies the registration (the screen's route), so a screen removes only its own.
    public let id: String
    public let hasUnsavedChanges: @MainActor () -> Bool
    /// Leave and discard: drops the unsaved work before the navigation continues.
    public let discard: @MainActor () -> Void

    public init(
        id: String, hasUnsavedChanges: @escaping @MainActor () -> Bool, discard: @escaping @MainActor () -> Void
    ) {
        self.id = id
        self.hasUnsavedChanges = hasUnsavedChanges
        self.discard = discard
    }
}

/// The state behind the native shell: the route (owned by native history), the
/// `app_settings` native screens read, the theme and the sidebar.
///
/// Native history is the only route authority. A sidebar click, menu action or link asks the
/// history for a push or replace; the history applies the admin and legacy redirects and holds
/// a navigation while a native screen has unsaved changes (the Leave this page? alert).
@MainActor
@Observable
public final class NativeShellModel: Sendable {
    /// The destination and overlay on screen (ADR-278).
    public private(set) var link: DestinationURL.Link = NativeNavigationHistory.home
    public var destination: Destination { link.destination }
    /// The canonical path of the destination, without its state.
    public var path: String { DestinationURL.path(of: destination) }
    public private(set) var settings: NativeAppSettings = .defaults
    /// `false` until `app_settings` has been read once; native screens wait for it.
    public private(set) var settingsLoaded = false
    public private(set) var nativeDocumentState: NativeDocumentState = .loading
    private var initialSettingsLoadFailed = false
    public var isReloadingGraph = false
    public private(set) var pageZoom: Double = 1
    public func setPageZoom(_ factor: Double) {
        guard factor.isFinite else { return }
        pageZoom = min(PageZoom.maximumFactor, max(PageZoom.minimumFactor, factor))
    }
    /// A completed settings read also refreshes dashboard settings after the web dialog's
    /// 500 ms save debounce, even when the app-format fields themselves did not change.
    public private(set) var settingsRevision = 0
    public var strings: any Localizing { didSet { onboarding?.strings = strings } }
    public var theme: ThemeSelection
    public private(set) var isSidebarVisible = true
    public private(set) var hiddenSections: [NavSectionID: Bool]
    /// Native history: the route authority.
    public private(set) var nativeNavigation: NativeNavigationHistory
    /// The page titles of visits to one account, batch or other item, for the history menus.
    @ObservationIgnored private var visitTitles: [UUID: String] = [:]
    /// A Focus filter hides the balances while its Focus is on.
    public private(set) var isFocusHidingBalances = false
    /// `hideBalances` as the user set it, without the Focus.
    @ObservationIgnored private var savedHideBalances = false
    public var canGoBack: Bool { nativeNavigation.canGoBack }
    public var canGoForward: Bool { nativeNavigation.canGoForward }
    public let exchangeRates: ExchangeRatesModel
    public let notices: NativeNoticeCenter
    /// What the page on screen offers the menu bar.
    public let commands = NativeCommandTargets()
    /// What the Settings window offers it.
    public let settingsCommands = NativeCommandTargets()
    /// The Settings window has the keyboard, so the menu bar leaves the page alone and notices show
    /// there. The host keeps it.
    public var isSettingsFrontmost = false
    /// `/admin`, `/admin/db`, `/admin/db/:table`, `/admin/providers` and `/admin/endpoints`.
    public let admin: AdminScreens
    /// `/planned`.
    public let planned: PlannedPaymentsModel
    /// `/import`.
    public let imports: ImportsModel
    /// `/transactions`.
    public let transactions: TransactionsModel
    /// `/accounts` and `/accounts/:id`.
    public let accounts: AccountsModel
    /// `/categories`.
    public let categories: CategoriesModel
    /// `/recipients`.
    public let recipients: RecipientsModel
    /// `/`, Home; omitted by shell-only test fixtures and older callers.
    public let home: HomeModel?
    public let statistics: StatisticsScreens?
    public let tax: TaxScreens?
    public let portfolio: PortfolioScreens?
    public let portfolioImports: PortfolioImportScreens?
    public let analysis: AnalysisScreens?
    public let analysisMonitors: AnalysisMonitorsModel?
    public let research: ResearchScreens?
    public let researchForecast: ResearchForecastScreens?
    public let researchChartBuilder: ResearchChartBuilderModel?
    public let researchDossiers: ResearchDossiersModel?
    public let aiChat: AIChatScreens?
    public let nativeSettings: NativeSettingsModel?
    public let settingsAI: NativeSettingsAIModel?
    public let settingsBackup: NativeSettingsBackupModel?
    public let settingsAbout: NativeSettingsAboutModel?
    public let commandPalette: NativeCommandPaletteModel?
    public let shellNotifications: NativeShellNotificationsModel?
    /// `NavItemBadge` counts; the SDK supplies it, and the sidebar shows none without it.
    public var sidebarBadges: NativeSidebarBadgesModel?
    /// The shared update status: the sidebar's Settings dot and the About section read it.
    public var updates: NativeUpdateModel?
    /// The service-call log (ADR-278): its overlay shows only in admin mode; the topbar's refresh
    /// cue reads it always.
    public var serviceCalls: ServiceCallLogModel?

    /// Scroll offsets per native history visit, restored only on Back/Forward like the
    /// web table's history-entry scroll restoration.
    @ObservationIgnored private var scrollOffsets: [UUID: Double] = [:]

    /// The offset to restore for the current visit: only when it was reached by Back/Forward.
    public func restorableScrollOffset() -> Double? {
        guard nativeNavigation.lastCommitWasTraversal else { return nil }
        return scrollOffsets[nativeNavigation.entryID]
    }

    public func recordScrollOffset(_ offset: Double) {
        scrollOffsets[nativeNavigation.entryID] = max(0, offset)
    }

    /// The count beside a sidebar row, 0 when none is shown.
    public func badgeCount(_ badge: NavBadge) -> Int {
        sidebarBadges?.count(for: badge, plannedDue: shellNotifications?.upcoming.visibleUpcoming.count ?? 0) ?? 0
    }
    public let onboarding: NativeOnboardingModel?
    public let backupQuestion: BackupQuestionModel?
    public let reports: NativeReportModel?
    public private(set) var isPresentingShortcuts = false
    /// ErrorBoundary's Reload page: View › Reload for the current graph (set by the app).
    public var reloadPage: (@MainActor () -> Void)?
    /// The navigation the Leave this page? alert holds while it asks (`blocker.location`).
    public private(set) var leaveConfirmation: DestinationURL.Link?

    @ObservationIgnored private let loadSettings: @Sendable () async throws -> NativeAppSettings
    @ObservationIgnored private let saveHiddenSections: @MainActor ([NavSectionID: Bool]) -> Void
    @ObservationIgnored private let copyToClipboard: @MainActor (String) -> Bool
    @ObservationIgnored private let clipboardNoticeSource = UUID()
    @ObservationIgnored private var clipboardNoticeID = 0
    @ObservationIgnored private let onSidebarVisibilityChange: @MainActor (Bool) -> Void
    @ObservationIgnored private var settingsTask: Task<Void, Never>?
    @ObservationIgnored private var shortcuts = NativeShortcuts()
    /// Observed: the window's close button shows a dot while the guard reports unsaved changes.
    private var leaveGuard: NativeLeaveGuard?
    @ObservationIgnored private let priceNoticeSource = UUID()
    @ObservationIgnored private let nativeIntents: NativeShellIntentCoordinator
    @ObservationIgnored private var nativeIntentLease: NativeShellIntentCoordinator.Lease
    /// The section the Settings window shows, one of `DestinationURL.settingsSections`; `nil` while
    /// it is closed (ADR-294).
    public private(set) var settingsSection: String?
    /// The host's Settings window: `true` on every request to show it, also when it is open behind
    /// another window, and `false` when it closes.
    @ObservationIgnored public var onSettingsPresentation: @MainActor (Bool) -> Void = { _ in }
    /// Files dropped on the window go where File › Open… sends them.
    @ObservationIgnored public var openFiles: @MainActor ([URL]) -> Void = { _ in }
    /// Whether the lock screen covers the window (ADR-285). What Finder, a link, Spotlight or a
    /// shortcut asks for then waits; the host calls `nativeIntentReadinessDidChange()` on unlock.
    @ObservationIgnored public var isWindowLocked: @MainActor () -> Bool = { false }
    /// Work the user may have turned away from ended.
    @ObservationIgnored public var didFinishWork: @MainActor (FinishedWork) -> Void = { _ in }
    /// What macOS keeps about the app, for Settings; `nil` without a host app.
    @ObservationIgnored public weak var system: (any SystemSettingsBridge)?
    @ObservationIgnored private var nativeIntentConsumer: NativeScreen?
    @ObservationIgnored private var dataFollower: ShellDataFollower?

    /// - Parameters:
    ///   - hiddenSections: the stored section choices; `nil` uses the `defaultHidden` flags.
    ///   - initialLink: where a new history starts. A history kept by `nativeIntents` goes first.
    ///   - nativeIntents: the session's intent coordinator, kept across graph rebuilds; `nil`
    ///     gives this graph its own.
    ///   - onSidebarVisibilityChange: the sidebar was shown or hidden.
    public init(
        strings: any Localizing,
        theme: ThemeSelection,
        notices noticeCenter: NativeNoticeCenter? = nil,
        exchangeRates: ExchangeRatesModel,
        admin: AdminScreens,
        planned: PlannedPaymentsModel,
        imports: ImportsModel,
        transactions: TransactionsModel,
        accounts: AccountsModel,
        categories: CategoriesModel,
        recipients: RecipientsModel,
        home: HomeModel? = nil,
        statistics: StatisticsScreens? = nil,
        tax: TaxScreens? = nil,
        portfolio: PortfolioScreens? = nil,
        portfolioImports: PortfolioImportScreens? = nil,
        analysis: AnalysisScreens? = nil,
        analysisMonitors: AnalysisMonitorsModel? = nil,
        research: ResearchScreens? = nil,
        researchForecast: ResearchForecastScreens? = nil,
        researchChartBuilder: ResearchChartBuilderModel? = nil,
        researchDossiers: ResearchDossiersModel? = nil,
        aiChat: AIChatScreens? = nil,
        nativeSettings: NativeSettingsModel? = nil,
        settingsAI: NativeSettingsAIModel? = nil,
        settingsBackup: NativeSettingsBackupModel? = nil,
        settingsAbout: NativeSettingsAboutModel? = nil,
        commandPalette: NativeCommandPaletteModel? = nil,
        shellNotifications: NativeShellNotificationsModel? = nil,
        onboarding: NativeOnboardingModel? = nil,
        backupQuestion: BackupQuestionModel? = nil,
        reports: NativeReportModel? = nil,
        initialLink: DestinationURL.Link = NativeNavigationHistory.home,
        nativeIntents: NativeShellIntentCoordinator? = nil,
        hiddenSections: [NavSectionID: Bool]? = nil,
        loadSettings: @escaping @Sendable () async throws -> NativeAppSettings,
        saveHiddenSections: @escaping @MainActor ([NavSectionID: Bool]) -> Void = { _ in },
        copyToClipboard: @escaping @MainActor (String) -> Bool = { _ in false },
        onSidebarVisibilityChange: @escaping @MainActor (Bool) -> Void = { _ in }
    ) {
        self.strings = strings
        self.theme = theme
        self.exchangeRates = exchangeRates
        self.notices = noticeCenter ?? NativeNoticeCenter()
        self.admin = admin
        self.planned = planned
        self.imports = imports
        self.transactions = transactions
        self.accounts = accounts
        self.categories = categories
        self.recipients = recipients
        self.home = home
        self.statistics = statistics
        self.tax = tax
        self.portfolio = portfolio
        self.portfolioImports = portfolioImports
        self.analysis = analysis
        self.analysisMonitors = analysisMonitors
        self.research = research
        self.researchForecast = researchForecast
        self.researchChartBuilder = researchChartBuilder
        self.researchDossiers = researchDossiers
        self.aiChat = aiChat
        self.nativeSettings = nativeSettings
        self.settingsAI = settingsAI
        self.settingsBackup = settingsBackup
        self.settingsAbout = settingsAbout
        self.commandPalette = commandPalette
        self.shellNotifications = shellNotifications
        self.onboarding = onboarding
        self.backupQuestion = backupQuestion
        self.reports = reports
        let coordinator = nativeIntents ?? NativeShellIntentCoordinator()
        var initial = initialLink
        initial.settingsSection = nil
        let attachment = coordinator.attach(initialHistory: NativeNavigationHistory(initial: initial))
        self.nativeIntents = coordinator
        self.nativeIntentLease = attachment.lease
        self.nativeNavigation = attachment.history
        self.link = attachment.history.link
        self.settingsSection = attachment.settingsSection ?? initialLink.settingsSection
        self.hiddenSections = hiddenSections ?? Self.defaultHiddenSections
        self.loadSettings = loadSettings
        self.saveHiddenSections = saveHiddenSections
        self.copyToClipboard = copyToClipboard
        self.onSidebarVisibilityChange = onSidebarVisibilityChange
        commandPalette?.onAction = { [weak self] action in self?.activatePaletteAction(action) }
        shellNotifications?.fx.attachNotices(notices)
        onboarding?.attachNotices(notices)
        onboarding?.strings = strings
        onboarding?.navigate = { [weak self] path in self?.navigate(to: path) }
        onboarding?.openSettings = { [weak self] section in self?.openNativeSettings(section: section) }
        onboarding?.didComplete = { [weak self] in
            self?.nativeIntentReadinessDidChange()
            // After the page or the settings that the last step opens.
            EventTask.start { [weak self] in await self?.askAboutBackups() }
        }
        backupQuestion?.didAnswer = { [weak self] in await self?.settingsBackup?.reload() }
        onboarding?.didMutateCategories = { [weak self] in
            self?.markStale([.categories])
            self?.settingsRevision &+= 1
        }
        onboarding?.didMutateImports = { [weak self] in await self?.bankImportDidMutate() }
        imports.didMutateData = { [weak self] in await self?.bankImportDidMutate() }
        imports.didEndImport = { [weak self] in self?.nativeIntentReadinessDidChange() }
        imports.didFinishImport = { [weak self] in self?.didFinishWork(.statementImport) }
        aiChat?.chat.streams.didAnswer = { [weak self] in self?.didFinishWork(.answer($0)) }
        aiChat?.investigation.didEnd = { [weak self] in self?.didFinishWork(.investigation) }
        transactions.attach(self)
        accounts.attach(self)
        categories.attach(self)
        recipients.attach(self)
        transactions.attachNotices(notices)
        statistics?.saved.attachNotices(notices)
        recipients.attachNotices(notices)
        categories.attachNotices(notices)
        planned.attachNotices(notices)
        researchChartBuilder?.attachNotices(notices)
        aiChat?.chat.attachNotices(notices)
        accounts.attachNotices(notices)
        owes.attachNotices(notices)
        exchangeRates.attachNotices(notices)
        imports.importNotices.attachNotices(notices)
        imports.importNotices.navigateTo = { [weak self] in self?.navigate(to: $0) }
        admin.providers.attachNotices(notices)
        admin.database.attachNotices(notices)
        portfolio?.editing.attachNotices(notices)
        portfolio?.netWorth.attachNotices(notices)
        portfolio?.rebalance.attachNotices(notices)
        portfolio?.tax.attachNotices(notices)
        portfolio?.model.didPriceRefresh = { [weak self] in self?.publishPriceRefresh($0) }
        portfolio?.netWorth.didPriceRefresh = { [weak self] in self?.publishPriceRefresh($0) }
        research?.watchlist.attachNotices(notices)
        research?.watchlistAdd.attachNotices(notices)
        research?.lookup.action.attachNotices(notices)
    }

    /// `DEFAULT_HIDDEN` of useSidebarPreferences.
    public static var defaultHiddenSections: [NavSectionID: Bool] {
        var hidden: [NavSectionID: Bool] = [:]
        for section in NavigationRegistry.sections where section.defaultHidden { hidden[section.id] = true }
        return hidden
    }

    // MARK: Route


    private var isPresentingReportLink: Bool { link.showsReport }

    /// The native screen for the destination, or the startup and unavailable states. A
    /// native screen is shown once the host marked the document ready and `app_settings` has
    /// been read (its formats and default currency); an admin screen only while it says admin
    /// mode is on (the history redirects the destination otherwise).
    public var detail: NativeShellDetail {
        guard nativeDocumentState != .failed, !initialSettingsLoadFailed else { return .unavailable }
        guard nativeDocumentState == .ready, settingsLoaded, !isReloadingGraph else { return .loading }
        guard !isPresentingReportLink || reports != nil else { return .unavailable }
        return nativeScreenDetail(destination.screen)
    }

    /// The SDK must also apply its existing overlay, restore and operation fences.
    /// In particular a cached native snapshot must not print while native startup is pending.
    public var printDisposition: NativeShellPrintDisposition {
        switch detail {
        case .native: return .nativePage
        case .notFound, .loading, .unavailable: return .unavailable
        }
    }

    /// Called only by the native document owner after its independent document/generation
    /// checks. This display state neither authenticates a document nor releases SDK gates.
    public func setNativeDocumentState(_ state: NativeDocumentState) {
        nativeDocumentState = state
    }

    public var canRetryInitialSettings: Bool {
        initialSettingsLoadFailed && nativeDocumentState == .ready
    }

    /// The screen, unless the model it needs was not supplied (shell-only test fixtures), which
    /// shows the unavailable state.
    private func nativeScreenDetail(_ screen: NativeScreen) -> NativeShellDetail {
        if screen.requiresAdmin && !settings.adminMode { return .unavailable }
        if screen == .home && home == nil { return .unavailable }
        if screen == .statistics && statistics == nil { return .unavailable }
        if screen == .tax && tax == nil { return .unavailable }
        if screen.isPortfolioSection && portfolio == nil { return .unavailable }
        if screen == .portfolioTax && tax == nil { return .unavailable }
        if screen == .portfolioImport && portfolioImports == nil { return .unavailable }
        if case .portfolioImportReview = screen, portfolioImports == nil { return .unavailable }
        if screen == .analysis && analysis == nil { return .unavailable }
        if screen == .analysisMonitors && analysisMonitors == nil { return .unavailable }
        if screen == .researchForecast && researchForecast == nil { return .unavailable }
        if screen == .researchChartBuilder && researchChartBuilder == nil { return .unavailable }
        if screen == .researchDossiers && researchDossiers == nil { return .unavailable }
        if screen == .aiChat && aiChat == nil { return .unavailable }
        if [
            .researchHome, .researchMarkets, .researchMarketLookup, .researchWatchlist, .researchCompare,
        ].contains(
            screen),
            research == nil
        {
            return .unavailable
        }
        return .native(screen)
    }

    public var sections: [NavSection] {
        NavigationRegistry.visibleSections(adminMode: settings.adminMode)
    }

    /// The URL of the sidebar row to highlight.
    public var selectedItemURL: String? {
        NavigationRegistry.matchItem(path: path)?.url
    }

    /// Global overlays cover the native view of the route they are shown over.
    public func isTemporarilyCovered(_ path: String) -> Bool {
        self.path == path && isPresentingNativeOverlay
    }

    private func applyRouteChange(_ nextLink: DestinationURL.Link) {
        let next = nextLink.destination
        let nextPath = DestinationURL.path(of: next)
        let pathChanged = !next.isSameScreen(as: destination)
        if nextPath != TransactionsScreen.path {
            nativeIntents.cancelNewTransaction(for: nativeIntentLease)
        }
        if pathChanged {
            if let changed = dataFollower?.endVisit() { markStale(changed) }
            nativeIntentConsumer = nil
            reports?.didLeavePage()
            let leaving = destination.screen
            if leaving == .transactions { transactions.didLeavePage() }
            if leaving == .statistics { statistics?.model.didLeavePage() }
            if leaving == .analysis { analysis?.didDisappear() }
            research?.didDisappear(screen: leaving)
            if leaving == .researchForecast { researchForecast?.didDisappear() }
            if leaving == .researchChartBuilder { researchChartBuilder?.didDisappear() }
            if leaving == .researchDossiers { researchDossiers?.didDisappear() }
            if leaving == .aiChat { aiChat?.didDisappear() }
            if leaving == .researchMarketLookup { removeLeaveGuard(id: path) }
        }
        link = nextLink
        if let reports {
            if nextLink.showsReport, let type = Self.reportType(for: next) {
                if !reports.isPresented { reports.configure(type: type, origin: DestinationURL.encode(next)) }
            } else if reports.isPresented {
                reports.didDisappear()
            }
        }
        if pathChanged { leaveConfirmation = nil }
        if case .tableEditor(let table) = nextLink.destination { admin.database.routeDidChange(table: table) }
        else { admin.database.routeDidChange(table: nil) }
        if let section = NavigationRegistry.matchSection(path: nextPath), hiddenSections[section] == true {
            // Landing inside a hidden section shows it for good, like the web sidebar.
            setSection(section, expanded: true)
        }
        // Another page may have changed `app_settings` (admin mode, formats).
        if pathChanged { reloadSettings() }
        let entering = next.screen
        if pathChanged && entering == .home { home?.invalidate() }
        if pathChanged && entering == .statistics { statistics?.model.invalidate() }
        if pathChanged && entering == .tax { tax?.invalidate() }
        if pathChanged && entering == .portfolioTax { tax?.invalidate() }
        if pathChanged && (nextPath == NativeScreen.portfolio.path || nextPath.hasPrefix("/portfolio/")) {
            portfolio?.invalidate()
        }
        if pathChanged && nextPath.hasPrefix(NativeScreen.portfolioImport.path) { portfolioImports?.invalidate() }
        if pathChanged && entering == .analysis { analysis?.invalidate() }
        if pathChanged && entering == .analysisMonitors { analysisMonitors?.invalidate() }
    }

    /// A sidebar click, a menu or shortcut navigation, or another native link: pushes a history
    /// entry. While a native screen has unsaved changes, a navigation to another path waits on
    /// the Leave this page? alert instead (`useBlocker`).
    public func navigate(to destination: Destination) {
        requestNativeNavigation(.push(DestinationURL.Link(destination)))
    }

    /// The current entry is replaced (Review import's Commit and Discard, a screen's own state).
    /// Open overlays stay open.
    public func replace(with destination: Destination) {
        requestNativeNavigation(.replace(link.replacing(destination)))
    }

    /// A decoded link replaces the current entry (startup restore), overlay included.
    public func replace(with next: DestinationURL.Link) {
        requestNativeNavigation(.replace(next))
    }

    /// Transitional: a link a screen still spells as text; one the codec refuses is ignored.
    public func navigate(to url: String) {
        guard let next = DestinationURL.decode(url) else { return }
        requestNativeNavigation(.push(next))
    }

    /// Transitional: `replace(with:)` for a link spelled as text.
    public func replace(with url: String) {
        guard let next = DestinationURL.decode(url) else { return }
        requestNativeNavigation(.replace(next))
    }

    /// The report overlay owns PDF rendering and report serialization.
    public func openStatisticsReport() {
        guard case .statistics = destination else { return }
        presentReportLink()
    }

    public func openTaxReport() {
        guard case .tax = destination else { return }
        presentReportLink()
    }

    public func openPortfolioReport() {
        if case .portfolio = destination { return presentReportLink() }
        if case .portfolioHoldings = destination { presentReportLink() }
    }

    func presentReportLink() {
        var next = link
        next.showsReport = true
        requestNativeNavigation(.replace(next))
    }

    public func goBack() { requestNativeNavigation(.traverse(-1)) }
    public func goForward() { requestNativeNavigation(.traverse(1)) }

    /// Back or Forward to a visit chosen from a history menu.
    public func goToVisit(_ delta: Int) { requestNativeNavigation(.traverse(delta)) }

    /// The page on screen shows this title. A page of the sidebar keeps its own name in the menus.
    public func pageTitleDidChange(_ title: String?) {
        let known = Set(nativeNavigation.visitIDs)
        visitTitles = visitTitles.filter { known.contains($0.key) }
        visitTitles[nativeNavigation.entryID] = title.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The menu of the Back or Forward button, the nearest visit first.
    public func historyItems(_ direction: NativeNavigationHistory.Direction) -> [NativeHistoryItem] {
        nativeNavigation.visits(direction).prefix(Self.historyMenuLimit).map { visit in
            let path = DestinationURL.path(of: visit.link.destination)
            let item = NavigationRegistry.matchItem(path: path)
            let ownTitle = item?.url == path ? nil : visitTitles[visit.id]
            return NativeHistoryItem(
                delta: visit.delta, title: ownTitle ?? item.map { strings.t($0.titleKey) } ?? path,
                symbol: item?.symbol)
        }
    }

    private static let historyMenuLimit = 15

    /// The detail column's navigation stack path: the drill-down shown over its section root.
    public var drilldownPath: [Destination.Drilldown] { destination.drilldown.map { [$0] } ?? [] }

    /// The stack's own back: Back when the previous visit is this drill-down's section root,
    /// otherwise the section root replaces the drill-down.
    public func popDrilldown() {
        guard destination.drilldown != nil else { return }
        let root = destination.sectionRoot
        if let previous = nativeNavigation.previousDestination, previous.isSameScreen(as: root) {
            goBack()
        } else {
            requestNativeNavigation(.replace(link.replacing(root)))
        }
    }

    /// ⌘[ pops a drill-down, else returns to the previous destination; ⌘] re-applies one Back
    /// undid (ADR-278).
    public func sectionBack() {
        if destination.drilldown != nil { popDrilldown() } else { goBack() }
    }

    private var nativeAdminMode: Bool? { settingsLoaded ? settings.adminMode : nil }

    private func requestNativeNavigation(_ request: NativeNavigationHistory.Intent) {
        let (intent, section) = Self.withoutSettings(request)
        if let section {
            openNativeSettings(section: section)
            // A link to a section of the page on screen only opens the window.
            if case .push(link) = intent { return }
        }
        var history = nativeNavigation
        let outcome = history.request(intent, adminMode: nativeAdminMode, hasUnsavedChanges: hasGuardedUnsavedChanges)
        nativeNavigation = history
        applyNativeNavigation(outcome)
    }

    /// Settings is a window beside the page, so a link that names a section is two requests.
    private static func withoutSettings(
        _ intent: NativeNavigationHistory.Intent
    ) -> (intent: NativeNavigationHistory.Intent, section: String?) {
        switch intent {
        case .push(var next):
            let section = next.settingsSection
            next.settingsSection = nil
            return (.push(next), section)
        case .replace(var next):
            let section = next.settingsSection
            next.settingsSection = nil
            return (.replace(next), section)
        case .traverse: return (intent, nil)
        }
    }

    private func applyNativeNavigation(_ outcome: NativeNavigationHistory.Outcome) {
        nativeIntents.checkpoint(nativeNavigation, for: nativeIntentLease)
        switch outcome {
        case .committed(let next):
            leaveConfirmation = nil
            applyRouteChange(next)
        case .blocked(let next):
            leaveConfirmation = next
        case .waitingForSettings:
            leaveConfirmation = nil
        case .unchanged:
            if nativeNavigation.pending == nil { leaveConfirmation = nil }
        }
    }

    func openNativeSettings(section: String) {
        setSettingsSection(DestinationURL.settingsSections.contains(section) ? section : "general")
        onSettingsPresentation(true)
    }

    private func setSettingsSection(_ section: String?) {
        if settingsSection != section { settingsSection = section }
        nativeIntents.checkpoint(settingsSection: section, for: nativeIntentLease)
    }

    /// A CSV opened from Finder or the dock, or dropped on a native screen: the native import
    /// card gets the file (pre-filled, not started, within the handoff's 30 seconds) once the
    /// document, settings and onboarding are ready, and the shell moves to `/import`. Returns
    /// `false` when this graph has been replaced.
    public func openImportFile(_ file: ImportFile) -> Bool {
        enqueueNativeIntent(.openCSV(file))
    }

    /// Names the files a Finder or Dock open did not bring to the import card: those after the
    /// first, and those that are no readable CSV file.
    public func reportUnopenedFiles(opened: String?, waiting: [String], refused: [String]) {
        if let opened, !waiting.isEmpty {
            notices.publish(
                .init(
                    id: 0, kind: .info, key: "importPage.toast.oneFile",
                    variables: ["file": opened, "others": waiting.joined(separator: ", ")]),
                source: UUID())
        }
        if !refused.isEmpty {
            notices.publish(
                .init(
                    id: 0, kind: .error, key: "importPage.toast.cannotOpen",
                    variables: ["files": refused.joined(separator: ", ")]),
                source: UUID())
        }
    }

    /// An Excel statement opened from Finder or File › Open…: the portfolio import gets it once
    /// the shell is there. Returns `false` when this graph has been replaced.
    public func openStatement(_ file: PortfolioImportFile) -> Bool {
        enqueueNativeIntent(.openStatement(file))
    }

    /// A backup opened from Finder or File › Open…: Settings › Backup with the file chosen.
    /// Nothing is restored until Restore there is confirmed.
    public func openBackup(path: String) -> Bool {
        guard let settingsBackup, settingsBackup.isAvailable else { return false }
        settingsBackup.chooseRestoreFile(path)
        return enqueueNativeIntent(.openSettings(section: "backup"))
    }

    /// ⌘N, the dock menu's New transaction and the `N` shortcut: the Add transaction sheet
    /// opens on the native `/transactions` screen, at once when it is already shown, otherwise
    /// once the shell arrives there. Returns `false` when this graph has been replaced.
    public func newTransaction() -> Bool {
        enqueueNativeIntent(.newTransaction)
    }

    /// Receipts opened from Finder, dropped on the window, pasted or scanned: Add transaction
    /// opens with them, or takes them when it is already open. Returns `false` when this graph has
    /// been replaced.
    @discardableResult
    public func newTransaction(from receipts: [AttachmentUpload]) -> Bool {
        guard transactions.isAddPresented else { return enqueueNativeIntent(.newTransactionFrom(receipts)) }
        // lint:allow fire-and-forget-task ends with the reading; the form keeps the files
        Task { await transactions.addReceipts(receipts) }
        return true
    }

    /// Menu admission: each menu or dock action runs through its native owner. Invalid
    /// payloads of known commands are ignored, as in ElectronBridge; `MenuAction.Kind` admits no
    /// unknown action.
    @discardableResult
    public func acceptNativeMenuAction(_ action: MenuAction) -> Bool {
        guard hasCurrentNativeIntentLease else { return false }
        let intent: NativeShellIntentCoordinator.Intent
        switch action.action {
        case .newTransaction: intent = .newTransaction
        case .openSettings:
            guard nativeSettings != nil else { return false }
            intent = .openSettings(section: "general")
        case .closeSettings:
            guard nativeSettings != nil else { return false }
            intent = .closeSettings
        case .setTheme:
            guard nativeSettings != nil else { return false }
            guard let mode = action.payload, ApplicationMenu.themeModes.contains(where: { $0.id == mode })
            else {
                return true
            }
            intent = .setTheme(mode)
        case .navigate:
            guard let raw = action.payload, let next = DestinationURL.decode(raw) else {
                return true
            }
            intent = .navigate(next, replace: false)
        case .toggleSidebar: intent = .toggleSidebar
        case .toggleBalances:
            guard let nativeSettings, nativeSettings.isLoaded else { return false }
            setBalancesHidden(!settings.hideBalances)
            return true
        case .openPalette:
            guard commandPalette != nil else { return false }
            intent = .openPalette
        case .openShortcuts:
            guard commandPalette != nil else { return false }
            intent = .openShortcuts
        }
        return enqueueNativeIntent(intent)
    }

    private var hasCurrentNativeIntentLease: Bool {
        nativeIntents.isCurrent(nativeIntentLease)
    }

    private var nativeIntentReadiness: NativeShellIntentCoordinator.Readiness {
        .init(
            document: nativeDocumentState == .ready,
            settings: settingsLoaded && (nativeSettings?.isLoaded ?? true),
            onboarding: (onboarding?.isLoaded ?? true) && onboarding?.isPresented != true,
            acceptingInput: !isReloadingGraph && nativeSettings?.isSuspendedForRestore != true && !isWindowLocked())
    }

    private func enqueueNativeIntent(_ intent: NativeShellIntentCoordinator.Intent) -> Bool {
        guard hasCurrentNativeIntentLease else { return false }
        nativeIntents.enqueue(intent)
        nativeIntentReadinessDidChange()
        return true
    }

    /// The host calls this after document/settings/onboarding/input readiness changes.
    /// It must retain its independent document and generation checks before opening gates.
    public func nativeIntentReadinessDidChange() {
        let readiness = nativeIntentReadiness
        nativeIntents.drain(for: nativeIntentLease, readiness: readiness) { [self] intent in
            switch intent {
            case .openCSV: navigate(to: .importExport)
            case .openStatement: navigate(to: .portfolioImport)
            case .newTransaction, .newTransactionFrom: navigate(to: .transactions(.init()))
            case .navigate(let next, let replace):
                requestNativeNavigation(replace ? .replace(next) : .push(next))
            case .openSettings(let section): openNativeSettings(section: section)
            case .closeSettings: closeSettings()
            case .setTheme(let mode): nativeSettings?.updateTheme(["mode": .string(mode)])
            case .toggleSidebar: toggleSidebar()
            case .openPalette: openPalette()
            case .openShortcuts: openShortcuts()
            case .traverse(let delta): requestNativeNavigation(.traverse(delta))
            }
            switch intent {
            case .openCSV, .openStatement:
                if let pending = nativeNavigation.pending {
                    nativeIntents.preserveBlockedColdNavigation(pending, newTransaction: false, for: nativeIntentLease)
                }
            case .newTransaction, .newTransactionFrom:
                if let pending = nativeNavigation.pending {
                    nativeIntents.preserveBlockedColdNavigation(pending, newTransaction: true, for: nativeIntentLease)
                }
            case .navigate, .openSettings, .closeSettings, .setTheme, .toggleSidebar, .openPalette, .openShortcuts,
                .traverse:
                break
            }
        }
        guard readiness.isReady, nativeIntents.isCurrent(nativeIntentLease), let nativeIntentConsumer,
            detail == .native(nativeIntentConsumer), !isPresentingNativeOverlay
        else { return }
        if nativeIntentConsumer == .importExport, imports.isImporting {
            nativeIntents.holdCSV(for: nativeIntentLease)
        } else if nativeIntentConsumer == .importExport,
            let file = nativeIntents.consumeCSV(for: nativeIntentLease, consumerReady: true)
        {
            imports.chooseFile(file)
        }
        if nativeIntentConsumer == .portfolioImport, let session = portfolioImports?.session {
            let files = nativeIntents.consumeStatements(for: nativeIntentLease, consumerReady: true)
            // The page may still be reading its saved statements, which come first.
            // lint:allow fire-and-forget-task the import session outlives the page and keeps the files
            if !files.isEmpty { Task { await session.load(); await session.addFiles(files) } }
        }
        if nativeIntentConsumer == .transactions,
            nativeIntents.consumeNewTransaction(for: nativeIntentLease, consumerReady: true)
        {
            let receipts = nativeIntents.consumeReceipts(for: nativeIntentLease)
            transactions.requestAdd(isFresh: !receipts.isEmpty)
            // lint:allow fire-and-forget-task ends with the reading; the form keeps the files
            if !receipts.isEmpty { Task { await transactions.addReceipts(receipts) } }
        }
    }

    /// The mounted native destination acknowledges readiness only for its current route.
    /// A replacement graph must establish its own consumer readiness before delivery.
    public func nativeIntentConsumerDidBecomeReady(for screen: NativeScreen) {
        guard hasCurrentNativeIntentLease, detail == .native(screen) else { return }
        nativeIntentConsumer = screen
        nativeIntentReadinessDidChange()
    }

    /// `/owes`.
    public var owes: OwesModel { transactions.owes }

    private func publishPriceRefresh(_ receipt: PortfolioPriceRefreshReceipt) {
        let kind: ScreenNotice.Kind
        let key: String
        let variables: [String: String]
        let detail: String?
        if let error = receipt.error {
            kind = .error
            key = "portfolio.refreshPricesFailedTitle"
            variables = [:]
            detail = receipt.offline ? strings.t(.portfolioRefreshPricesOffline) : error
        } else if let result = receipt.result {
            kind = result.staleCount > 0 ? .warning : .success
            key = "portfolio.refreshedPrices"
            variables = ["n": String(result.total ?? 0)]
            detail =
                result.staleCount > 0
                ? strings.t(
                    "portfolio.refreshedPricesStale",
                    ["n": String(result.staleCount), "total": String(result.total ?? 0)])
                : nil
        } else {
            return
        }
        notices.publish(
            .init(id: 0, kind: kind, key: key, variables: variables, detail: detail),
            source: priceNoticeSource, replacementKey: .portfolioRefreshPrices)
    }

    /// A bank, recipient or category import, or a rollback of one: every list it can change.
    private func bankImportDidMutate() async {
        markStale([.ledger, .splits, .accounts, .categories, .recipients, .planned])
        await readScreenInFront()
    }

    /// Import cash and trades can become durable after the user has opened another screen.
    public func portfolioImportDidMutate() async { await portfolioDataDidMutate() }

    /// A portfolio, import or research write outdates what the other wealth screens read.
    public func portfolioDataDidMutate() async {
        markStale([.ledger, .accounts, .portfolio])
        await readScreenInFront()
    }

    // MARK: - What the screens read

    /// Follows the changes of the database this shell shows (ADR-296): an answer that was read
    /// before a write is read again when its screen opens next, and the screen in front is read
    /// again after a change that did not come from it.
    public func follow(_ changes: DataChanges) { follow(changes, timing: .init()) }

    func follow(_ changes: DataChanges, timing: ShellDataFollower.Timing) {
        dataFollower = ShellDataFollower(
            changes, timing: timing,
            changed: { [weak self] in self?.refreshAroundTheScreen($0) },
            refresh: { [weak self] in await self?.refreshScreenInFront(changed: $0) })
    }

    /// The data each screen shows. The one place that says so: a write names the data it changed,
    /// never the screens.
    static func areas(shownBy screen: NativeScreen) -> Set<DataArea> {
        let ledger: Set<DataArea> = [.ledger, .accounts, .categories, .recipients]
        let holdings: Set<DataArea> = [.portfolio, .priceHistory, .exchangeRates]
        switch screen {
        case .home: return ledger.union(holdings).union([.planned, .splits])
        case .statistics: return ledger.union([.exchangeRates, .savedCharts])
        case .transactions: return ledger.union([.splits])
        case .owes: return [.splits, .ledger, .recipients, .exchangeRates]
        case .accounts, .accountDetail: return ledger.union(holdings).union([.planned])
        case .categories: return [.categories, .recipients, .ledger]
        case .recipients: return [.recipients, .categories, .ledger]
        case .plannedPayments: return ledger.union([.planned, .exchangeRates])
        case .tax: return ledger.union(holdings)
        case .portfolio, .portfolioHoldings, .rebalance, .netWorth, .portfolioTax:
            return holdings.union([.accounts, .ledger, .inflation])
        case .researchForecast, .researchMarkets, .researchMarketLookup: return holdings
        case .analysis: return ledger.union(holdings).union([.splits, .planned, .analysis])
        case .analysisMonitors: return [.analysis]
        case .exchangeRates: return [.exchangeRates]
        case .importExport, .importReview, .portfolioImport, .portfolioImportReview: return [.imports, .accounts]
        case .researchHome, .researchWatchlist, .researchCompare, .researchChartBuilder, .researchDossiers, .aiChat,
            .adminOverview, .databaseMaintenance, .tableEditor, .providerHealth, .endpointLiveness:
            return []
        }
    }

    /// Every cached answer read from one of `changed` is read again when its screen opens next.
    /// The import, analysis and research screens read everything again whenever they open.
    func markStale(_ changed: Set<DataArea>) {
        guard !changed.isEmpty else { return }
        func shown(by screen: NativeScreen) -> Bool { !Self.areas(shownBy: screen).isDisjoint(with: changed) }
        if shown(by: .home) { home?.invalidate() }
        if shown(by: .statistics) { statistics?.model.invalidate() }
        if shown(by: .transactions) { transactions.invalidate() }
        if shown(by: .owes) { owes.invalidate() }
        if shown(by: .accounts) { accounts.invalidate() }
        if shown(by: .categories) { categories.invalidate() }
        if shown(by: .recipients) { recipients.invalidate() }
        if shown(by: .plannedPayments) { planned.invalidate() }
        if shown(by: .tax) { tax?.invalidate() }
        if shown(by: .portfolio) { portfolio?.dataDidChange() }
        if shown(by: .researchForecast) { researchForecast?.portfolioDataDidChange() }
        if shown(by: .researchMarkets) { research?.portfolioDataDidChange() }
        if shown(by: .analysisMonitors) { analysisMonitors?.invalidate() }
        if shown(by: .exchangeRates) { exchangeRates.invalidate() }
    }

    /// The sidebar's counts and the upcoming-payments banner stand beside every screen, and the
    /// dialogs that open over any of them pick from the shared lists.
    private func refreshAroundTheScreen(_ changed: Set<DataArea>) {
        if !changed.isDisjoint(with: [.accounts, .categories, .recipients]) {
            transactions.pickers.reset()
            planned.pickers.reset()
        }
        if changed.contains(.planned), let upcoming = shellNotifications?.upcoming {
            upcoming.invalidate()
            Task { await upcoming.load() }  // lint:allow fire-and-forget-task one read, joined by later ones
        }
        if let sidebarBadges { Task { await sidebarBadges.refresh(after: changed) } }  // lint:allow fire-and-forget-task as above
    }

    /// Something behind the screen in front changed what it shows. A screen with unsaved work is
    /// left alone.
    private func refreshScreenInFront(changed: Set<DataArea>) async {
        guard case .native(let screen) = detail, !hasGuardedUnsavedChanges,
            !Self.areas(shownBy: screen).isDisjoint(with: changed)
        else { return }
        await readScreenInFront()
    }

    /// Midnight passed, also while the Mac slept, or the clock or the time zone changed: what
    /// counts from today is read again. An open form keeps what was typed in it.
    public func dayDidChange() async {
        home?.invalidate()
        statistics?.model.invalidate()
        planned.invalidate()
        // The menu bar icon, the Dock badge and Home's reminder show this list.
        await shellNotifications?.load()
        guard detail == .native(.home) || detail == .native(.statistics) || detail == .native(.plannedPayments)
        else { return }
        await readScreenInFront()
    }

    /// Reads the screen in front again. Open editors keep what the user typed, and lists keep their
    /// place: the models merge the fresh answer under them.
    private func readScreenInFront() async {
        let current = link
        let currentSettings = settings
        guard case .native(let screen) = detail else { return }
        switch screen {
        case .home:
            guard case .home(let forecast) = current.destination else { return }
            await home?.appear(settings: currentSettings, forecast: forecast, force: true)
        case .statistics:
            guard case .statistics(let tab, let window) = current.destination else { return }
            await statistics?.model.appear(settings: currentSettings, tab: tab, window: window, force: true)
            if link == current { await statistics?.digest.load(force: true) }
        case .transactions: await transactions.refreshLoadedRows()
        case .owes: await owes.loadSummary(force: true)
        case .accounts, .accountDetail: await accounts.refreshShownAccounts()
        case .categories: await categories.load(force: true)
        case .recipients: await recipients.refreshFirstPage()
        case .plannedPayments: await planned.refreshShownList()
        case .analysisMonitors: await analysisMonitors?.load(force: true)
        case .exchangeRates: await exchangeRates.retry()
        // These load again by themselves when `PortfolioScreens.dataRevision` moves.
        case .portfolio, .portfolioHoldings, .netWorth, .portfolioTax: portfolio?.pricesDidArrive()
        case .tax:
            guard case .tax(let year) = current.destination else { return }
            _ = await tax?.loadYear(requested: year, currency: TaxScreens.currency, force: true)
        case .researchForecast:
            researchForecast?.configure(settings: currentSettings)
            await researchForecast?.load(force: true)
        case .rebalance, .portfolioImport, .portfolioImportReview, .analysis, .researchHome, .researchMarkets,
            .researchMarketLookup, .researchWatchlist, .researchCompare, .researchChartBuilder, .researchDossiers,
            .aiChat, .adminOverview, .databaseMaintenance, .tableEditor, .providerHealth, .endpointLiveness,
            .importExport, .importReview:
            break
        }
    }

    /// A native screen with unsaved work registers its hook while it is shown.
    public func setLeaveGuard(_ hook: NativeLeaveGuard) {
        leaveGuard = hook
    }

    /// Quit asks first while the registered screen reports unsaved changes.
    public var hasGuardedUnsavedChanges: Bool { leaveGuard?.hasUnsavedChanges() ?? false }

    /// The screen went away; a newer registration stays.
    public func removeLeaveGuard(id: String) {
        if leaveGuard?.id == id { leaveGuard = nil }
    }

    /// Stay on page (`blocker.reset`): the navigation is cancelled.
    public func stayOnPage() {
        nativeNavigation.cancelPending()
        nativeIntents.cancelNewTransaction(for: nativeIntentLease)
        nativeIntents.checkpoint(nativeNavigation, for: nativeIntentLease)
        leaveConfirmation = nil
    }

    /// Leave and discard (`blocker.proceed`): the unsaved work is dropped and the navigation
    /// continues.
    public func leavePage() {
        guard leaveConfirmation != nil else { return }
        var history = nativeNavigation
        leaveGuard?.discard()
        let outcome = history.confirmPending(adminMode: nativeAdminMode)
        nativeNavigation = history
        applyNativeNavigation(outcome)
    }

    public func openSettings() {
        openNativeSettings(section: "general")
    }

    public var isPresentingNativeSettings: Bool { nativeSettings != nil && settingsSection != nil }
    public func selectSettingsSection(_ section: String) {
        guard isPresentingNativeSettings, DestinationURL.settingsSections.contains(section) else { return }
        setSettingsSection(section)
    }
    public func closeSettings() {
        guard settingsSection != nil else { return }
        setSettingsSection(nil)
        onSettingsPresentation(false)
        EventTask.start { [weak self] in await self?.askAboutBackups() }
    }

    /// The question about unencrypted automatic backups, after the first start and not over the
    /// settings, which can answer it too.
    public func askAboutBackups() async {
        guard onboarding.map({ $0.isLoaded && !$0.isPresented }) ?? true, !isPresentingNativeSettings else { return }
        await backupQuestion?.ask()
    }

    public var nativeOverlayKind: NativeShellOverlayKind? {
        if commandPalette?.isOpen == true { return .palette }
        if isPresentingShortcuts { return .shortcuts }
        if reports?.isPresented == true { return .report }
        if onboarding?.isPresented == true { return .onboarding }
        if backupQuestion?.isPresented == true { return .backupQuestion }
        return nil
    }
    public var isPresentingNativeOverlay: Bool { nativeOverlayKind != nil }
    public func openPalette() {
        guard !isReloadingGraph, nativeSettings?.isSuspendedForRestore != true else { return }
        guard let commandPalette else { return }
        commandPalette.configure(settings: settings)
        commandPalette.open()
    }
    public func closePalette() { commandPalette?.close() }
    public func openShortcuts() {
        guard !isReloadingGraph, nativeSettings?.isSuspendedForRestore != true else { return }
        if commandPalette != nil { isPresentingShortcuts = true }
    }
    public func closeShortcuts() { isPresentingShortcuts = false }
    public func closeReport() {
        reports?.didDisappear()
        if isPresentingReportLink {
            var next = link
            next.showsReport = false
            requestNativeNavigation(.replace(next))
        }
    }
    public func closeNativeOverlay() async {
        switch nativeOverlayKind {
        case .palette: closePalette()
        case .shortcuts: closeShortcuts()
        case .report: reports?.close()
        case .onboarding: await onboarding?.finish()
        case .backupQuestion: backupQuestion?.postpone()
        case nil: break
        }
    }
    public func activatePaletteAction(_ action: NativeCommandPaletteAction) {
        guard !isReloadingGraph, nativeSettings?.isSuspendedForRestore != true else { return }
        switch action {
        case .navigate(let destination): navigate(to: destination)
        case .newTransaction:
            if !newTransaction() { navigate(to: TransactionsScreen.newTransactionLink) }
        case .theme(let mode): nativeSettings?.updateTheme(["mode": .string(mode)])
        case .settings: openSettings()
        case .shortcuts: openShortcuts()
        case .copy(let value):
            if copyToClipboard(value) {
                clipboardNoticeID += 1
                notices.publish(
                    .init(id: clipboardNoticeID, kind: .success, key: "commandPalette.copied"),
                    source: clipboardNoticeSource)
            }
        }
    }
    private static func reportType(for destination: Destination) -> NativeReportType? {
        if case .statistics = destination { return .financial }
        if case .tax = destination { return .tax }
        if destination.hasReport { return .portfolio }
        return nil
    }

    /// ⌘[ and ⌘]: Back and Forward through the section history.
    private static let historyKeys: [String: Int] = ["[": -1, "]": 1]

    /// A key press on a native screen. Returns `false` when the key is not a shortcut. While a
    /// dialog is open, the shortcuts that leave the page do nothing: they would drop what was
    /// typed in it.
    public func handleKey(
        _ key: String, command: Bool = false, control: Bool = false, option: Bool = false, shift: Bool = false,
        typing: Bool = false, dialogOpen: Bool = VisionModalRegistry.shared.isOpen, now: Date = Date()
    ) -> Bool {
        guard !isReloadingGraph else { return true }
        if dialogOpen, Self.historyKeys[key] != nil || (!command && !control) { return false }
        if command, !control, !option, !shift, let delta = Self.historyKeys[key] {
            if delta < 0 { sectionBack() } else { goForward() }
            return true
        }
        switch shortcuts.handle(
            key: key, command: command, control: control, option: option, shift: shift, path: path,
            typing: typing, now: now)
        {
        case .ignored:
            return false
        case .consumed:
            return true
        case .navigate(let url):
            if url == TransactionsScreen.newTransactionLink, newTransaction() { return true }
            navigate(to: url)
            return true
        case .openPalette:
            openPalette()
            return true
        case .openShortcuts:
            openShortcuts()
            return true
        case .toggleSidebar:
            toggleSidebar()
            return true
        }
    }

    /// View › Toggle Sidebar (`toggle-sidebar`) acts on the native sidebar.
    public func toggleSidebar() {
        setSidebarVisible(!isSidebarVisible)
    }

    public func setSidebarVisible(_ visible: Bool) {
        guard visible != isSidebarVisible else { return }
        isSidebarVisible = visible
        onSidebarVisibilityChange(visible)
    }

    /// The window became too narrow for the sidebar, or wide enough again: not the user's choice,
    /// so it is not saved.
    public func fitSidebar(visible: Bool) { isSidebarVisible = visible }

    // MARK: Sections

    /// A collapsible section is open unless hidden, and always while it holds the active page.
    public func isSectionExpanded(_ section: NavSection) -> Bool {
        guard section.collapsible else { return true }
        if hiddenSections[section.id] != true { return true }
        return section.items.contains { $0.isActive(path: path) }
    }

    public func setSection(_ id: NavSectionID, expanded: Bool) {
        hiddenSections[id] = !expanded
        saveHiddenSections(hiddenSections)
    }

    // MARK: Settings

    /// Applies `app_settings`: formats, admin mode and the colorblind skin.
    public func apply(settings loaded: NativeAppSettings) {
        savedHideBalances = loaded.hideBalances
        var next = loaded
        next.hideBalances = loaded.hideBalances || isFocusHidingBalances
        let firstSettingsLoad = !settingsLoaded
        // Display formats and language do not change financial query data. Retire
        // currency-dependent snapshots only when their data dependency changes.
        if settingsLoaded, next.defaultCurrency != settings.defaultCurrency {
            home?.invalidate()
            statistics?.model.invalidate()
            tax?.invalidate()
            portfolio?.invalidate()
            portfolioImports?.invalidate()
            analysis?.invalidate()
            analysisMonitors?.invalidate()
        }
        // Before `settings`, whose change redraws the amounts.
        BalancePrivacy.setHidden(next.hideBalances)
        settings = next
        // The shell's own requests (update checks, logos, news thumbnails) read these switches.
        NetworkAccess.shared.apply(next.network)
        settingsLoaded = true
        initialSettingsLoadFailed = false
        settingsRevision &+= 1
        theme.colorblindGainLoss = next.colorblindGainLoss
        commandPalette?.configure(settings: next)
        onboarding?.strings = strings
        var history = nativeNavigation
        let outcome = history.settingsDidLoad(adminMode: next.adminMode, hasUnsavedChanges: hasGuardedUnsavedChanges)
        nativeNavigation = history
        applyNativeNavigation(outcome)
        if firstSettingsLoad, outcome == .unchanged { applyRouteChange(history.link) }
        // BelgianTaxProfileProvider wraps the whole web app, so the live tax year advances
        // after startup whichever page opens first.
        if firstSettingsLoad, let tax { EventTask.start { await tax.advanceLiveYearIfNeeded() } }
    }

    /// View › Hide Balances, its toolbar button and its shortcut: the user's own choice, which also
    /// ends what a Focus asked for.
    public func setBalancesHidden(_ hidden: Bool) {
        if !hidden { isFocusHidingBalances = false }
        nativeSettings?.updateApp(["hideBalances": .bool(hidden)])
        updateHiddenBalances()
    }

    /// A Focus with Vision's filter went on or off (ADR-294). The saved setting stays as it is, so
    /// the end of the Focus gives back what the user had.
    public func setFocusHidesBalances(_ hides: Bool) {
        isFocusHidingBalances = hides
        updateHiddenBalances()
    }

    private func updateHiddenBalances() {
        let hidden = savedHideBalances || isFocusHidingBalances
        guard settings.hideBalances != hidden else { return }
        BalancePrivacy.setHidden(hidden)
        settings.hideBalances = hidden
    }

    /// Reads `app_settings` again; another page may have changed them. A newer request
    /// replaces a pending one, and a failure keeps the last known settings.
    public func reloadSettings() {
        settingsTask?.cancel()
        initialSettingsLoadFailed = false
        let load = loadSettings
        let revision = settingsRevision
        settingsTask = Task { [weak self] in
            do {
                let loaded = try await load()
                guard !Task.isCancelled, let self, self.settingsRevision == revision else { return }
                let first = !self.settingsLoaded
                self.apply(settings: loaded)
                if first { self.prefetchHome() }
            } catch {
                guard !Task.isCancelled, let self, self.settingsRevision == revision else { return }
                self.initialSettingsLoadFailed = !self.settingsLoaded
            }
        }
    }

    /// The first settings answer starts Home's fetch at once instead of when the screen's first layout
    /// runs its `.task`; the screen's own call then joins the request in flight.
    private func prefetchHome() {
        guard case .home(let forecast) = destination, let home else { return }
        let settings = settings
        EventTask.start { await home.appear(settings: settings, forecast: forecast) }
    }

    /// Server-owned projections read persisted Settings. Retire only their actual
    /// dependencies after acknowledgement; presentation-only edits keep cached data.
    public func nativeSettingsDidAcknowledge(_ key: SettingKey, value: TaxValue) {
        switch key {
        case .dashboardSettings, .includeTransfers:
            home?.invalidate()
            statistics?.model.invalidate()
            settingsRevision &+= 1
        case .costBasisMethod:
            portfolio?.dataDidChange()
            settingsRevision &+= 1
        case .brokerageCashCategoryIds:
            portfolioImports?.invalidate()
            portfolio?.tax.invalidate()
            settingsRevision &+= 1
        case .appSettings, .themeSettings, .backupSettings, .servicesSettings, .widgetVisibility, .onboardingComplete,
            .rebalancePlans, .dismissedRecurringPatterns, .belgianTaxProfile, .belgianTaxProfileSnapshotsV1,
            .belgianTaxProfileSnapshotMetaV1, .belgianTaxHouseholdV2, .belgianTaxHouseholdSnapshotsV2,
            .portfolioTaxAdjustmentsV1, .portfolioTaxClassificationsV1, .fxFullHistoryRepairDone:
            break
        }
    }

    public func nativePreferencesDidReset() async {
        home?.invalidate()
        statistics?.model.invalidate()
        portfolio?.invalidate()
        analysis?.invalidate()
        analysisMonitors?.invalidate()
        settingsRevision &+= 1
    }

    public func exchangeRatesDidRefresh() {
        markStale([.exchangeRates])
        settingsRevision &+= 1
    }

    /// Waits for the pending settings request, for tests.
    public func settingsSettled() async {
        await settingsTask?.value
    }
}
