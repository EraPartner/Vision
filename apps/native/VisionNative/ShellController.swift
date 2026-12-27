import AppKit
import OSLog
import Observation
import PDFKit
import SwiftUI
import UniformTypeIdentifiers
import VisionBackend
import VisionNativeCore
import VisionNativeUI

/// Owns the window, menus, dock and the native shell (`ShellRootView`): the launch state, the
/// per-device storage behind the native screens, the backup and restore workflow, and the
/// main-process side of packaging/electron/main.ts.
@MainActor
final class ShellController: NSObject, NSWindowDelegate {
    /// "Vision Native" or "Vision Native Demo" (`APP_NAME`).
    static var appName: String { AppRuntime.variant.appName }

    private let supervisor = AppRuntime.supervisor
    private let logger = AppRuntime.shellLogger
    private let initialSettings: [String: JSONValue]
    private(set) var strings: ShellStrings
    private var palette: LaunchPalette
    private let launchModel: LaunchModel
    let menuController = MenuController()
    private let settingsTransport: APISettingsTransport
    private var settingsWriter: SettingsWriter
    private let backupService: BackupService
    /// The typed API client of native screens (`client.ts`).
    private(set) lazy var apiClient = makeAPIClient()
    private var dataSession = NativeDataSession()
    private var localStateSession = NativeLocalStateSession()
    /// The raw-state store behind the shell's per-device storage; `nil` until the backend is ready.
    private var nativeStorage: NativeShellStorage?
    /// The applied page zoom, kept across graph rebuilds.
    private var currentPageZoom: Double
    private var restoreFenceEntered = false
    private var restoreFenceOwner: UUID?
    private var restoredNativeGeneration: UUID?
    /// Accepted restore retains its source workflow until frontend state and the
    /// onboarding receipt are applied, then performs the source delayed reload.
    private var pendingRestoreReload: UUID?
    /// Fresh restore-only storage authority; old graph admission is already retired.
    private var restoredFrontendSession: NativeLocalStateSession?
    private var restoredCompletionDataSession: NativeDataSession?
    private var onboardingRestoreIntent: UUID?
    private var nativeSettingsRebuildTask: Task<Void, any Error>?
    private var manualReloadTask: Task<Bool, Never>?
    private var isPrintingCurrentPage = false
    /// The sidebar, route and settings state of the native navigation shell.
    private(set) lazy var shellModel = makeShellModel()
    /// `ALLOWED_RESTORE_PATHS`: only paths the restore picker returned may be restored.
    private(set) var restorePathAllowList = RestorePathAllowList()
    private(set) var window: NSWindow?
    var narrowSidebar = NarrowWindowSidebar()
    private let settingsWindow = SettingsWindowController()
    /// Edit › Undo of the main window, shared by its text fields and the data on its pages.
    private let undoHistory: WindowUndoHistory
    /// Has nothing to undo: a locked window changes no data.
    private let lockedUndoManager = UndoManager()
    /// The admin choice the Go menu was built with.
    private var menuShowsAdmin = false
    private var container: NSView?
    private var effectView: NSVisualEffectView?
    private var launchView: NSHostingView<LaunchStateView>?
    /// The SwiftUI shell (sidebar and detail).
    private var shellHost: NSView?
    /// The shell replaced the launch view. The host also stays hidden while the window is locked.
    private var isShellRevealed = false
    private var appLock: AppLockController?
    /// The backend base URL native requests use; `nil` until the runtime is ready.
    private(set) var appURL: URL?
    private var hasMadeShellModel = false
    /// One service-call log for the app's lifetime, across graph rebuilds (ADR-278).
    private let serviceCalls = ServiceCallLogModel()
    /// Feeds `serviceCalls` from the shared recorder; started with the first shell model.
    private var serviceCallFollower: Task<Void, Never>?
    /// Cold CSV, new-transaction and menu intents, retained across graph rebuilds so committed
    /// history and unconsumed intents survive (ADR-210, ADR-211).
    private let nativeIntents = NativeShellIntentCoordinator()
    /// The first native startup seeds a new session; later documents are reloads.
    private var nativeStartupResolved = false
    /// A new value per document start: a startup task acts only while its value is current.
    private var documentGeneration = UUID()
    /// Whether this graph's document may use the storage and run its startup.
    private var isDocumentReady = false
    private var launchTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    /// Electron's `notify`, for the launch and quit notices.
    private(set) lazy var notifier = SystemNotifier(appName: Self.appName, logger: logger)
    private(set) lazy var spotlight = SpotlightIndexer(
        service: Self.pickerService(client: apiClient), logger: logger)
    private(set) lazy var macSettings = MacSystemSettings(logger: logger)
    let menuBarItem = MenuBarItemController()
    let windowToolbar = WindowToolbarController()
    private let dayWatch = DayWatch()
    private let dailyBackup = DailyBackupScheduler()
    /// When a daily backup last failed, so a missing folder is reported once a day.
    private var dailyBackupFailure: Date?
    var reminderUpdate: Task<Void, Never>?
    /// The settings the reminders and Spotlight were last updated with.
    var systemSettings: NativeAppSettings?
    /// Set when a launch or Retry reaches the backend; the reveal that follows posts
    /// `app.running`, as `pollAndLoad` does once the application has loaded.
    private var frameSaveTask: Task<Void, Never>?
    private var languageRequest = 0
    private var accentObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var appearanceObserver: NSKeyValueObservation?
    private var nativeSettingsGeneration = UUID()
    private var settingsAppearanceTask: Task<Void, Never>?
    private var lastSettingsClockRefresh = Date.distantPast
    private var lastSettingsDisplayPixels: Double?
    private var lastSettingsDisplayBuiltIn: Bool?
    private var lastSettingsSystemIsDark: Bool?

    /// Every operation the app calls runs in-process (ADR-272, ADR-275); a request no
    /// operation serves fails as backend-unavailable.
    private static func routingTransport() -> RoutingAPITransport {
        RoutingAPITransport(backend: AppRuntime.routes)
    }

    private func makeAPIClient(session: NativeDataSession? = nil) -> APIClient {
        let transport = Self.routingTransport()
        let fenced = NativeSessionAPITransport(base: transport, session: session ?? dataSession)
        return APIClient(baseURL: { [weak self] in await self?.appURL }, transport: fenced)
    }

    /// The native shell service (ADR-275 phase 1): the shell's notifications and sidebar
    /// badges read through the in-process areas.
    static func shellService() -> BackendShellService {
        BackendShellService(dependencies: AppRuntime.appBackend)
    }

    /// The native planned-payments service (ADR-275 phase 1): the planned screens act
    /// through the in-process area.
    private static func plannedService() -> BackendPlannedService {
        BackendPlannedService(dependencies: AppRuntime.appBackend)
    }

    /// The native transactions service (ADR-275 phase 1): the transactions screen's pages,
    /// mutations, bulk actions and attachments act through the in-process areas.
    private static func transactionsService() -> BackendTransactionsService {
        BackendTransactionsService(dependencies: AppRuntime.appBackend)
    }

    /// The native recipients service (ADR-275 phase 1): the payees screens act through the
    /// in-process area.
    private static func recipientsService() -> BackendRecipientsService {
        BackendRecipientsService(dependencies: AppRuntime.appBackend)
    }

    /// The native categories service (ADR-275 phase 1): the categories screens act through
    /// the in-process area.
    private static func categoriesService() -> BackendCategoriesService {
        BackendCategoriesService(dependencies: AppRuntime.appBackend)
    }

    /// The native splits service (ADR-275 phase 1): the owes screens and the Split dialog
    /// act through the in-process area.
    private static func splitsService() -> BackendSplitsService {
        BackendSplitsService(database: AppRuntime.backendDatabase)
    }

    /// The native accounts service (ADR-275 phase 1): the accounts screens act through the
    /// in-process areas, sharing the routes' follow-ups and response caches.
    private static func accountsService() -> BackendAccountsService {
        BackendAccountsService(dependencies: AppRuntime.appBackend)
    }

    /// The native settings service (ADR-275 phase 1): the settings screens read and write
    /// through the in-process area, not the envelope.
    private static func settingsService() -> BackendSettingsService {
        BackendSettingsService(database: AppRuntime.backendDatabase)
    }

    /// The native exchange-rates service (ADR-275 phase 1).
    private static func exchangeRatesService() -> BackendExchangeRatesService {
        BackendExchangeRatesService(dependencies: AppRuntime.appBackend)
    }

    /// The native imports service (ADR-275 phase 1): the Import screen's uploads, parsers,
    /// review, commit, rollback and export act through the in-process areas.
    private static func importsService() -> BackendImportsService {
        BackendImportsService(dependencies: AppRuntime.appBackend)
    }

    /// The native reports service (ADR-275 phase 1): report documents come from the
    /// in-process reports area, behind its concurrency slots.
    private static func reportsService(
        language: @escaping @MainActor @Sendable () -> NativeLanguage
    ) -> BackendReportsService {
        BackendReportsService(
            dependencies: AppRuntime.appBackend,
            render: { try await NativeReportPDF.data(for: $0, language: language()) })
    }

    /// The native home service (ADR-275 phase 1): the Home screen reads through the
    /// in-process aggregation, forecast, figures, planned, transactions and settings areas.
    static func homeService() -> BackendHomeService {
        BackendHomeService(dependencies: AppRuntime.appBackend)
    }

    /// The native analysis service (ADR-275 phase 1): the analysis workbench and its
    /// monitors act through the in-process areas, with the AI proposal generator sharing
    /// the routes' model stack.
    private static func analysisService() -> BackendAnalysisService {
        BackendAnalysisService(dependencies: AppRuntime.appBackend)
    }

    /// The native research service (ADR-275 phase 1): the research, forecast, chart-builder
    /// and dossier screens act through the in-process areas, sharing the routes' research
    /// stack, market service and gated price fetchers.
    private static func researchService() -> BackendResearchService {
        BackendResearchService(dependencies: AppRuntime.appBackend)
    }

    /// The native portfolio service (ADR-275 phase 1): the portfolio, rebalance, net-worth
    /// and portfolio-tax screens act through the in-process areas, sharing the routes'
    /// gated price fetchers and quote refresher.
    private static func portfolioService() -> BackendPortfolioService {
        BackendPortfolioService(dependencies: AppRuntime.appBackend)
    }

    /// The native statistics service (ADR-275 phase 1): the Statistics screen, its saved
    /// charts and its digest read through the in-process areas.
    private static func statisticsScreens() -> StatisticsScreens {
        let service = Self.homeService()
        return StatisticsScreens(
            model: StatisticsModel(service: service),
            saved: SavedChartsModel(service: service),
            digest: StatisticsDigestModel(service: service))
    }

    /// The picker lists (ADR-275 phase 1): tags load and create through the native in-process
    /// service; the other lists still go through the generated client until their areas move.
    static func pickerService(client: APIClient) -> any PickerDataService {
        ShellPickerService(client: client, tags: NativeTagsService(database: AppRuntime.backendDatabase))
    }

    private func makeShellModel(initialLink: DestinationURL.Link = NativeNavigationHistory.home) -> NativeShellModel {
        hasMadeShellModel = true
        let client = apiClient
        let settingsGeneration = UUID()
        nativeSettingsGeneration = settingsGeneration
        let nativeSettings = NativeSettingsModel(service: Self.settingsService())
        nativeSettings.appDefaults = NativeSettingsDefaults.app(
            for: .autoupdatingCurrent, preferredLanguages: Locale.preferredLanguages)
        let settingsAI = NativeSettingsAIModel(service: client)
        let desktopSettings = makeNativeSettingsDesktopCallbacks(generation: settingsGeneration)
        let settingsBackup = NativeSettingsBackupModel(service: desktopSettings, historyService: backupService)
        let paletteRates = NativePaletteRates(load: { try await Self.exchangeRatesService().exchangeRates() })
        let commandPalette = NativeCommandPaletteModel(
            service: client,
            answers: NativeCommandPaletteAnswerProvider { [weak self] query, format, currency, decimals in
                guard let self else { throw APIError.backendUnavailable }
                return try await self.nativePaletteAnswer(
                    query: query, format: format, currency: currency, decimals: decimals, rates: paletteRates,
                    generation: settingsGeneration)
            },
            readRecents: { [weak self] in
                guard let self else { throw APIError.backendUnavailable }
                return try await self.nativeText(.paletteRecents, generation: settingsGeneration)
            },
            writeRecents: { [weak self] value in
                guard let self else { throw APIError.backendUnavailable }
                try await self.writeNativeText(value, field: .paletteRecents, generation: settingsGeneration)
            })
        let notifications = NativeShellNotificationsModel(
            service: Self.shellService(),
            storage: NativeShellNotificationStorage(
                read: { [weak self] key in
                    guard let self else { throw APIError.backendUnavailable }
                    return try await self.nativeText(key, generation: settingsGeneration)
                },
                write: { [weak self] key, value in
                    guard let self else { throw APIError.backendUnavailable }
                    try await self.writeNativeText(value, field: key, generation: settingsGeneration)
                }))
        let onboarding = NativeOnboardingModel(
            service: BackendOnboardingService(dependencies: AppRuntime.appBackend),
            persistence: nativeSettings.persistence,
            store: NativeOnboardingDraftCallbacks(
                read: { [weak self] in
                    guard let self else { throw APIError.backendUnavailable }
                    return try await self.nativeText(.onboardingDraft, generation: settingsGeneration)
                        .map { Data($0.utf8) }
                },
                write: { [weak self] data in
                    guard let self else { throw APIError.backendUnavailable }
                    try await self.writeNativeText(
                        String(decoding: data, as: UTF8.self), field: .onboardingDraft,
                        generation: settingsGeneration)
                },
                remove: { [weak self] in
                    guard let self else { throw APIError.backendUnavailable }
                    try await self.writeNativeText(nil, field: .onboardingDraft, generation: settingsGeneration)
                }), desktop: makeNativeSettingsDesktopCallbacks(generation: settingsGeneration, onboardingRestore: true)
        )
        onboarding.completeAfterRestore = { [weak self] in
            guard let self else { throw APIError.backendUnavailable }
            try await self.completeNativeOnboardingAfterRestore(generation: settingsGeneration)
        }
        let reportNoticeSource = UUID()
        let reports = NativeReportModel(
            service: Self.reportsService(language: { [weak self] in self?.strings.language ?? .en }),
            callbacks: NativeReportCallbacks(
                preferences: { [weak nativeSettings] in
                    guard let nativeSettings else { return .init() }
                    // The dialog's exclusion summary counts hidden categories from the settings
                    // tree; its first read loads that tree. The submit resolves the ids afresh.
                    if nativeSettings.categories.isEmpty {
                        Task { await nativeSettings.loadCategories() }
                    }
                    return .init(
                        currency: nativeSettings.defaultCurrencyCode,
                        exclusionScope: nativeSettings.dashboardString("exclusionScope", fallback: "everywhere"),
                        excludedCategoryIds: nativeSettings.reportExcludedCategoryIds,
                        excludedRecipientIds: nativeSettings.excludedRecipientIds)
                },
                exclusions: { [weak self, weak nativeSettings] in
                    guard let self, self.nativeSettingsGeneration == settingsGeneration else {
                        throw CancellationError()
                    }
                    // A debounced exclusion edit reaches the store before the report reads it.
                    await nativeSettings?.flush()
                    return try await client.homeExclusions(scope: "statistics")
                },
                theme: { [weak self] in
                    guard let self, self.nativeSettingsGeneration == settingsGeneration else {
                        throw CancellationError()
                    }
                    return self.nativeReportTheme()
                },
                taxContext: { [weak self] year in
                    guard let self, self.nativeSettingsGeneration == settingsGeneration else {
                        throw CancellationError()
                    }
                    return try await self.nativeTaxReportContext(year: year, generation: settingsGeneration)
                },
                save: { [weak self] data, name in
                    guard let self, self.nativeSettingsGeneration == settingsGeneration else { return false }
                    return try await self.saveExport(data, suggestedName: name)
                },
                print: { [weak self] data, name in
                    guard let self, self.nativeSettingsGeneration == settingsGeneration else { return false }
                    return self.printNativeReport(data, name: name)
                },
                close: { [weak self] in
                    guard let self, self.nativeSettingsGeneration == settingsGeneration else { return }
                    self.shellModel.closeReport()
                },
                notice: { [weak self] notice in
                    guard let self, self.nativeSettingsGeneration == settingsGeneration else { return }
                    self.shellModel.notices.publish(notice, source: reportNoticeSource)
                }))
        let settingsAbout = NativeSettingsAboutModel(
            service: makeNativeSettingsDesktopCallbacks(generation: settingsGeneration, restoreReload: false),
            version: AppRuntime.visionVersion
                ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            appName: Self.appName)
        // No keep-services callbacks: the Swift app runs no services to keep after quit
        // (ADR-272), so Settings hides the toggle.
        nativeSettings.clearRecurringLocalState = { [weak self] in
            await DiagnosticLog.shared.attempt("clear the dismissed recurring payments") {
                try await self?.writeNativeText(nil, field: .recurringDismissals, generation: settingsGeneration)
            }
        }
        nativeSettings.didChangeApp = { [weak self, weak settingsAI, weak commandPalette] raw in
            guard let self, self.nativeSettingsGeneration == settingsGeneration,
                let projected = try? JSONValue(encoding: raw)
            else { return }
            let settings = NativeAppSettings.migrate(projected)
            self.shellModel.apply(settings: settings)
            self.applyAppLock(settings.appLock)
            self.systemSettingsDidChange(settings)
            settingsAI?.configure(appRaw: raw)
            commandPalette?.configure(settings: settings)
            self.resolveNativeSettingsAppearance()
            if let language = NativeLanguage(rawValue: settings.language.rawValue) {
                Task { [weak self] in await self?.setLanguage(language) }
            }
        }
        nativeSettings.didChangeTheme = { [weak self] raw in
            guard let self, self.nativeSettingsGeneration == settingsGeneration else { return }
            self.resolveNativeSettingsAppearance()
        }
        nativeSettings.didAcknowledge = { [weak self] key, value in
            guard let self, self.nativeSettingsGeneration == settingsGeneration else { return }
            self.shellModel.nativeSettingsDidAcknowledge(key, value: value)
        }
        nativeSettings.didResetPreferences = { [weak self] in
            guard let self, self.nativeSettingsGeneration == settingsGeneration else { return }
            await self.shellModel.nativePreferencesDidReset()
        }
        settingsAbout.onRestartOnboarding = { [weak self, weak nativeSettings] in
            guard let self, let nativeSettings, self.nativeSettingsGeneration == settingsGeneration else {
                throw APIError.backendUnavailable
            }
            _ = try await nativeSettings.persistence.save(.onboardingComplete, value: .bool(false))
            try await self.writeNativeText(nil, field: .onboardingDraft, generation: settingsGeneration)
            self.shellModel.closeSettings()
            self.showWindow()
        }
        let systemIsDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // The rates page and the planned payments page share one rates cache, like the web's
        // shared query key.
        let rates = ExchangeRatesModel(service: Self.exchangeRatesService())
        let pickers = Self.pickerService(client: client)
        let importsService = Self.importsService()
        let imports = ImportsModel(
            service: importsService, exports: importsService, review: importsService, pickers: pickers)
        // `downloadBlob`: the export asks where to save, under the web's file name.
        imports.export.save = { [weak self] data, name in
            guard let self else { return false }
            return try await self.saveExport(data, suggestedName: name)
        }
        let transactionsClient = Self.transactionsService()
        let transactions = TransactionsModel(
            service: transactionsClient, attachments: transactionsClient, pickers: pickers,
            bulk: transactionsClient, splits: Self.splitsService())
        // The filter banner's and the bulk bar's exports and the attachment downloads ask
        // where to save.
        transactions.save = { [weak self] data, name in
            guard let self else { return false }
            return try await self.saveExport(data, suggestedName: name)
        }
        transactions.readText = { await ReceiptTextReader.lines(in: $0) }
        // `/owes`' Export CSV.
        transactions.owes.save = { [weak self] data, name in
            guard let self else { return false }
            return try await self.saveExport(data, suggestedName: name)
        }
        let taxService = Self.homeService()
        let tax = TaxScreens(
            computations: taxService, dashboard: taxService, settings: taxService,
            widgetService: taxService, deductionService: taxService,
            categories: Self.categoriesService())
        let analysis = AnalysisScreens(
            service: Self.analysisService(),
            sqlRead: { [weak self] in
                guard
                    let value = await self?.componentDocument(.analysisHistory, generation: settingsGeneration),
                    value != .null
                else {
                    return nil
                }
                return try? value.serialized()
            },
            sqlWrite: { [weak self] data in
                guard let value = try? JSONValue.parse(data) else { return }
                _ = await self?.componentDocument(.analysisHistory, value: value, generation: settingsGeneration)
            })
        let analysisMonitors = AnalysisMonitorsModel(service: Self.analysisService())
        let research = ResearchScreens(service: Self.researchService())
        let researchForecast = ResearchForecastScreens(service: Self.researchService())
        let researchCharts = ResearchChartBuilderModel(
            service: Self.researchService(),
            store: ResearchChartLayoutClosureStore(
                read: { [weak self] in
                    guard let self else { throw APIError.backendUnavailable }
                    return try await self.readChartLayouts(generation: settingsGeneration)
                },
                write: { [weak self] data in
                    await self?.writeChartLayouts(data, generation: settingsGeneration) ?? false
                }))
        // A share link opens the app itself (`DestinationURL`): nothing serves a page (ADR-272).
        researchCharts.shareOrigin = { DestinationURL.linkOrigin(scheme: AppRuntime.variant.urlScheme) }
        researchCharts.copyText = { value in
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(value, forType: .string) else {
                throw APIError.invalidRequest("Clipboard write failed")
            }
        }
        researchCharts.didReplaceDestination = { [weak self] destination in
            guard let self, self.shellModel.destination.isSameScreen(as: destination) else { return }
            self.shellModel.replace(with: destination)
        }
        let dossiers = ResearchDossiersModel(service: Self.researchService())
        dossiers.saveExport = { [weak self] data, name in
            guard let self else { return false }
            return try await self.saveExport(data, suggestedName: name)
        }
        dossiers.didMutate = { [weak self, weak analysisMonitors] in
            analysisMonitors?.invalidate()
            if self?.shellModel.path == "/analysis/monitors" { await analysisMonitors?.load(force: true) }
        }
        // The chat's turns and the research document uploads run natively (ADR-275 phase 3);
        // the other AI reads still use the client.
        let aiChat = AIChatScreens(
            client: client, turns: BackendAIChatTurns(dependencies: AppRuntime.appBackend),
            documents: BackendAIResearchDocumentUploads(dependencies: AppRuntime.appBackend))
        bindNativeSettingsAI(settingsAI, chat: aiChat)
        aiChat.chat.didReplaceDestination = { [weak self] destination in
            guard let self, self.shellModel.destination.isSameScreen(as: destination) else { return }
            self.shellModel.replace(with: destination)
        }
        aiChat.investigation.pickDocument = { [weak self] in
            guard let self else { return nil }
            return try await self.pickResearchDocument()
        }
        research.didMutatePortfolio = { [weak self] in await self?.shellModel.portfolioDataDidMutate() }
        analysis.workspace.saveExport = { [weak self] data, name in
            guard let self else { return false }
            return try await self.saveExport(data, suggestedName: name)
        }
        analysis.didMutate = { [weak self, weak analysisMonitors] in
            analysisMonitors?.invalidate()
            if self?.shellModel.path == "/analysis/monitors" { await analysisMonitors?.load(force: true) }
        }
        let portfolio = PortfolioScreens(service: Self.portfolioService())
        research.lookup.action.brokerContext = { [weak portfolio] investmentId in
            guard let portfolio else { return ResearchMarketBrokerContext(accounts: [], preferredBrokerId: nil) }
            if let investments = try? await Self.researchService().researchInvestments() {
                portfolio.editing.bindInvestments(investments)
            }
            await portfolio.editing.loadOptions()
            return ResearchMarketBrokerContext(
                accounts: portfolio.editing.brokers,
                preferredBrokerId: portfolio.editing.preferredBrokerId(investmentId: investmentId))
        }
        // The statement uploads go to the in-process backend directly (ADR-275 phase 3).
        let portfolioImports = PortfolioImportScreens(
            service: PortfolioImportClientService(
                client: client, uploads: BackendPortfolioImportUploads(dependencies: AppRuntime.appBackend)),
            store: PortfolioImportClosureSessionStore(
                read: { [weak self] key in
                    guard let value = await self?.portfolioSessionStorage(key: key, generation: settingsGeneration),
                        value != .null
                    else { return nil }
                    return try? value.serialized()
                },
                write: { [weak self] key, data in
                    guard let value = data.flatMap({ try? JSONValue.parse($0) }) ?? (data == nil ? .null : nil) else {
                        return
                    }
                    _ = await self?.portfolioSessionStorage(key: key, value: value, generation: settingsGeneration)
                }))
        portfolioImports.didMutate = { [weak self] in
            await self?.shellModel.portfolioImportDidMutate()
        }
        portfolioImports.navigateToReview = { [weak self] batchId in
            self?.shellModel.navigate(to: .portfolioImportReview(PortfolioImportBatchID(String(batchId.rawValue))))
        }
        tax.didInvalidate = { [weak portfolio] in portfolio?.tax.invalidate() }
        portfolio.tax.didSave = { [weak tax, weak portfolio] in
            tax?.invalidate()
            portfolio?.dataDidChange()
        }
        tax.save = { [weak self] data, name in
            guard let self else { return false }
            return try await self.saveExport(data, suggestedName: name)
        }
        tax.deductions.bindStorage(
            read: { [weak self] key in
                guard let value = await self?.componentDocument(key, generation: settingsGeneration) else {
                    return nil
                }
                return try? String(data: value.serialized(), encoding: .utf8)
            },
            write: { [weak self] key, raw in
                guard let value = try? JSONValue.parse(Data(raw.utf8)) else { return }
                _ = await self?.componentDocument(key, value: value, generation: settingsGeneration)
            })
        let model = NativeShellModel(
            strings: CatalogStrings(language: strings.language),
            theme: ThemeSelection.resolve(
                splashTheme: LaunchAppearance.theme(fromSettings: initialSettings), systemIsDark: systemIsDark),
            exchangeRates: rates,
            admin: AdminScreens.make(
                service: client, database: client,
                summary: { [reads = Self.shellService()] in try await reads.databaseSummary() }),
            planned: PlannedPaymentsModel(
                service: Self.plannedService(), editing: Self.plannedService(), pickers: pickers,
                rates: rates),
            imports: imports,
            transactions: transactions,
            // `/accounts` converts its subtotals with the same shared rates cache.
            accounts: AccountsModel(service: Self.accountsService(), rates: rates),
            categories: CategoriesModel(service: Self.categoriesService()),
            recipients: RecipientsModel(service: Self.recipientsService()),
            home: HomeModel(
                service: Self.homeService(),
                readLocal: { [weak self] key in
                    await self?.componentDocument(key, generation: settingsGeneration)
                },
                writeLocal: { [weak self] key, value in
                    _ = await self?.componentDocument(key, value: value, generation: settingsGeneration)
                }),
            statistics: Self.statisticsScreens(),
            tax: tax,
            portfolio: portfolio,
            portfolioImports: portfolioImports,
            analysis: analysis,
            analysisMonitors: analysisMonitors,
            research: research,
            researchForecast: researchForecast,
            researchChartBuilder: researchCharts,
            researchDossiers: dossiers,
            aiChat: aiChat,
            nativeSettings: nativeSettings,
            settingsAI: settingsAI,
            settingsBackup: settingsBackup,
            settingsAbout: settingsAbout,
            commandPalette: commandPalette,
            shellNotifications: notifications,
            onboarding: onboarding,
            reports: reports,
            // The typed section history owns navigation (ADR-278).
            initialLink: initialLink,
            nativeIntents: nativeIntents,
            hiddenSections: Self.loadHiddenSections(),
            loadSettings: {
                await nativeSettings.load()
                return try await MainActor.run {
                    guard nativeSettings.isLoaded else { throw APIError.backendUnavailable }
                    return NativeAppSettings.migrate(try JSONValue(encoding: nativeSettings.appRaw ?? .object([:])))
                }
            },
            saveHiddenSections: { Self.saveHiddenSections($0) },
            copyToClipboard: { value in
                NSPasteboard.general.clearContents()
                return NSPasteboard.general.setString(value, forType: .string)
            },
            onSidebarVisibilityChange: { [weak self] visible in
                UserDefaults.standard.set(!visible, forKey: Self.sidebarCollapsedKey)
                if visible { self?.makeRoomForSidebar() }
            })
        // `vision.sidebar.collapsed`: the sidebar comes back as it was left.
        if UserDefaults.standard.bool(forKey: Self.sidebarCollapsedKey) { model.setSidebarVisible(false) }
        narrowSidebar = NarrowWindowSidebar()
        fitSidebar(of: model)
        model.reloadPage = { [weak self] in self?.run(.reload) }
        model.openFiles = { [weak self] files in self?.openFiles(files) }
        model.system = macSettings
        model.sidebarBadges = NativeSidebarBadgesModel(service: Self.shellService())
        model.updates = makeUpdateModel(notices: model.notices)
        model.serviceCalls = serviceCalls
        if serviceCallFollower == nil {
            serviceCallFollower = Task { [serviceCalls] in await serviceCalls.follow(.shared) }
        }
        // The document start publishes readiness only after verifying this graph's generation.
        model.setPageZoom(currentPageZoom)
        model.home?.useSharedUpcoming()
        notifications.upcoming.didLoadUpcoming = { [weak self, weak model] rows in
            model?.home?.applySharedUpcoming(rows)
            guard let self, self.nativeSettingsGeneration == settingsGeneration else { return }
            self.updatePaymentReminders()
        }
        notifications.upcoming.didChangeDismissals = { [weak model] keys in
            model?.home?.applyUpcomingDismissals(keys)
        }
        if let rows = notifications.upcoming.upcoming { model.home?.applySharedUpcoming(rows) }
        model.home?.applyUpcomingDismissals(notifications.upcoming.dismissalKeys)
        notifications.upcoming.didChangeDockBadge = { [weak self] count in
            guard let self, self.nativeSettingsGeneration == settingsGeneration else { return }
            self.setDockBadge(count)
        }
        notifications.fx.didRefreshRates = { [weak model] in
            model?.exchangeRatesDidRefresh()
            if let model, model.path == "/admin/exchange-rates" { await model.exchangeRates.retry() }
        }
        model.exchangeRates.didRefreshRates = { [weak self, weak model, weak notifications] in
            guard let self, (try? self.requireNativeGeneration(settingsGeneration)) != nil else { return }
            model?.exchangeRatesDidRefresh()
            notifications?.fx.invalidate()
            await notifications?.fx.refreshIfStale()
        }
        onboarding.requestDashboardArrival = { [weak self] in
            guard let self, self.nativeSettingsGeneration == settingsGeneration else { return }
            Task { [weak self] in
                await DiagnosticLog.shared.attempt("clear the dashboard arrival") {
                    try await self?.clearDashboardArrival(generation: settingsGeneration)
                }
            }
        }
        // The steps of the graph this one replaces went with its models.
        undoHistory.removeAll()
        model.notices.undoRecorder = undoHistory
        model.notices.setHeld(.away, !NSApp.isActive)
        model.didFinishWork = { [weak self] in self?.workDidFinish($0) }
        observeNativeSettingsSession(model: model, generation: settingsGeneration)
        return model
    }

    private func requireNativeGeneration(_ generation: UUID, allowRestored: Bool = false) throws {
        guard generation == nativeSettingsGeneration,
            allowRestored || restoredNativeGeneration != generation
        else { throw CancellationError() }
    }

    private func nativeText(_ field: NativeShellState.TextField, generation: UUID) async throws -> String? {
        try await readNativeSetting(generation: generation) { await $0.text(field) }
    }

    private func writeNativeText(
        _ value: String?, field: NativeShellState.TextField, generation: UUID, allowRestored: Bool = false
    ) async throws {
        try await writeNativeSetting(generation: generation, allowRestored: allowRestored) {
            try await $0.setText(value, for: field)
        }
    }

    /// One settings read between the local-state session's read checks of this graph.
    private func readNativeSetting<T: Sendable>(
        generation: UUID, _ read: @Sendable (NativeShellStorage) async -> T
    ) async throws -> T {
        try requireNativeGeneration(generation)
        let session = localStateSession
        try await session.checkRead()
        guard isDocumentReady, let storage = nativeStorage else { throw CancellationError() }
        let value = await read(storage)
        guard isDocumentReady else { throw CancellationError() }
        try requireNativeGeneration(generation)
        try await session.checkRead()
        return value
    }

    private func writeNativeSetting(
        generation: UUID, allowRestored: Bool = false, _ write: @Sendable (NativeShellStorage) async throws -> Void
    ) async throws {
        try requireNativeGeneration(generation, allowRestored: allowRestored)
        guard isDocumentReady, let storage = nativeStorage else { throw APIError.backendUnavailable }
        let session: NativeLocalStateSession?
        if allowRestored {
            // A restored backup's draft clear runs on the restore-only session; the old graph's
            // admission is already retired.
            guard pendingRestoreReload == generation, let restored = restoredFrontendSession else {
                throw CancellationError()
            }
            session = restored
        } else {
            session = nil
        }
        try await performStorageWrite(
            in: session,
            validate: {
                try requireNativeGeneration(generation, allowRestored: allowRestored)
                if allowRestored, pendingRestoreReload != generation { throw CancellationError() }
            }
        ) {
            do { try await write(storage) } catch { throw APIError.backendUnavailable }
        }
        try requireNativeGeneration(generation, allowRestored: allowRestored)
    }

    /// One storage mutation under the local-state session's write admission: a restore or reload
    /// waits for it, and a paused session refuses it. `validate` re-checks the graph once the
    /// admission is granted; the admission is released however `body` ends. The raw-state store's
    /// own completion is the physical completion the fences wait for.
    private func performStorageWrite<T>(
        in session: NativeLocalStateSession? = nil, validate: () throws -> Void = {},
        _ body: () async throws -> T
    ) async throws -> T {
        let session = session ?? localStateSession
        let token = try await session.beginWrite()
        do {
            try Task.checkCancellation()
            try validate()
            let result = try await body()
            await session.finishWrite(token)
            return result
        } catch {
            await session.finishWrite(token)
            throw error
        }
    }

    /// The backup's `{ keys }` over the backup registry, from the raw-state store.
    private func captureBackupState() async throws -> String? {
        guard isDocumentReady, let storage = nativeStorage else { throw APIError.backendUnavailable }
        do { return try await storage.backupStateJSON() } catch { throw APIError.backendUnavailable }
    }

    /// A restored backup's local values, written on the restore-only session.
    private func applyRestoredBackupState(_ state: JSONValue, generation: UUID) async throws {
        guard pendingRestoreReload == generation, generation == nativeSettingsGeneration, isDocumentReady,
            let storage = nativeStorage, let session = restoredFrontendSession
        else { throw CancellationError() }
        let applied = try await performStorageWrite(
            in: session,
            validate: {
                guard generation == nativeSettingsGeneration, pendingRestoreReload == generation else {
                    throw CancellationError()
                }
            }
        ) {
            await storage.restore(state)
        }
        guard applied else { throw APIError.backendUnavailable }
    }

    /// Onboarding completion resets the dashboard's arrival flag.
    private func clearDashboardArrival(generation: UUID) async throws {
        try requireNativeGeneration(generation)
        guard isDocumentReady, let storage = nativeStorage else { return }
        try await performStorageWrite(validate: { try requireNativeGeneration(generation) }) {
            await storage.clearDashboardArrival()
        }
    }

    /// The palette's inline answers, computed natively (ADR-211); rates come from the
    /// graph's shared 10-minute cache.
    private func nativePaletteAnswer(
        query: String, format: NumberFormat, currency: CurrencyCode, decimals: Int, rates: NativePaletteRates,
        generation: UUID
    ) async throws -> NativeCommandPaletteAnswer? {
        try requireNativeGeneration(generation)
        let answer = await NativePaletteCalculator.answer(
            query: query, format: format, currency: currency, decimals: decimals, readRates: { await rates.read() })
        try requireNativeGeneration(generation)
        return answer
    }

    private func nativeReportTheme() -> TaxValue {
        let theme = shellModel.theme
        let palette = theme.palette
        func hsl(_ color: HSLColor) -> TaxValue {
            func part(_ value: Double) -> String {
                String(format: "%g", locale: Locale(identifier: "en_US_POSIX"), value)
            }
            return .string("\(part(color.hue)) \(part(color.saturation))% \(part(color.lightness))%")
        }
        return .object([
            "mode": .string(theme.appearance.rawValue), "primary": hsl(theme.primary), "accent": hsl(palette.accent),
            "success": hsl(palette.success), "expense": hsl(palette.expense), "surface": hsl(palette.background),
            "text": hsl(palette.foreground), "muted": hsl(palette.mutedForeground), "border": hsl(palette.border),
            "chart1": hsl(palette.chart1), "chart2": hsl(palette.chart2), "chart3": hsl(palette.chart3),
            "chart4": hsl(palette.chart4), "chart5": hsl(palette.chart5), "chart6": hsl(palette.chart6),
            "chart7": hsl(palette.chart7), "chart8": hsl(palette.chart8),
        ])
    }

    private func nativeTaxReportContext(year: Int, generation: UUID) async throws -> TaxValue {
        try requireNativeGeneration(generation)
        // ADR-211: the overview and the native projection; no helper document is involved.
        let context = NativeTaxReportContextService(
            client: apiClient, localize: { [weak self] key in self?.shellModel.strings.t(key) ?? key })
        let value = try await context.context(year: year)
        try requireNativeGeneration(generation)
        return value
    }

    private func printNativeReport(_ data: Data, name: String) -> Bool {
        guard let document = PDFDocument(data: data),
            let operation = document.printOperation(
                for: NSPrintInfo.shared, scalingMode: .pageScaleDownToFit, autoRotate: true)
        else { return false }
        operation.jobTitle = name
        operation.showsPrintPanel = true
        operation.showsProgressPanel = true
        return operation.run()
    }

    private func completeNativeOnboardingAfterRestore(generation: UUID) async throws {
        guard onboardingRestoreIntent == generation, generation == nativeSettingsGeneration,
            let completionSession = restoredCompletionDataSession
        else { throw CancellationError() }
        let currentGeneration = generation
        let persistence = NativeSettingsPersistence(service: makeAPIClient(session: completionSession))
        let record = try await persistence.read(.onboardingComplete)
        guard onboardingRestoreIntent == generation, currentGeneration == nativeSettingsGeneration else {
            throw CancellationError()
        }
        if record.value != .bool(true) { _ = try await persistence.save(.onboardingComplete, value: .bool(true)) }
        guard onboardingRestoreIntent == generation, currentGeneration == nativeSettingsGeneration else {
            throw CancellationError()
        }
        // The source's draft clear is best effort after the acknowledged completion.
        await DiagnosticLog.shared.attempt("clear the onboarding draft") {
            try await writeNativeText(nil, field: .onboardingDraft, generation: currentGeneration, allowRestored: true)
        }
        onboardingRestoreIntent = nil
    }

    private func makeNativeSettingsDesktopCallbacks(
        generation: UUID, restoreReload: Bool = true, onboardingRestore: Bool = false
    ) -> NativeSettingsDesktopCallbacks {
        NativeSettingsDesktopCallbacks(
            loadBackupSettings: { [weak self] in
                guard let self else { throw APIError.backendUnavailable }
                return await self.loadBackupSettings()
            },
            saveBackupSettings: { [weak self] value in
                guard let self else { throw APIError.backendUnavailable }
                try await self.saveBackupSettings(value)
            },
            selectBackupDirectory: { [weak self] in await self?.selectBackupDirectory() },
            selectBackupFile: { [weak self] in await self?.selectRestoreFile() },
            backupEncryptionStatus: { [weak self] in await self?.backupEncryptionStatus() },
            setBackupPassphrase: { [weak self] value in await self?.setBackupPassphrase(value) },
            captureFrontendState: { [weak self] in
                guard let self else { return nil }
                return try await self.captureBackupState()
            },
            runBackup: { [weak self] directory, state in
                await self?.runBackup(destination: directory, frontendStateJson: state)
            },
            isBackupEncrypted: { [weak self] path in await self?.isBackupEncrypted(path) ?? false },
            restoreBackup: { [weak self] path, passphrase in
                guard let self else { return nil }
                try self.requireNativeGeneration(generation)
                return await self.restoreNativeBackup(
                    path, passphrase: passphrase, onboardingRestore: onboardingRestore)
            },
            applyRestoredFrontendState: { [weak self] state in
                guard let self else { throw APIError.backendUnavailable }
                try await self.applyRestoredBackupState(state, generation: generation)
            },
            reloadFrontend: { [weak self] in
                guard let self else { throw APIError.backendUnavailable }
                guard generation == self.nativeSettingsGeneration else { throw CancellationError() }
                if restoreReload {
                    try await self.reloadNativeSettingsFrontend(expectedGeneration: generation, restoreReload: true)
                } else {
                    guard let reload = self.reloadCurrentGraph() else { throw CancellationError() }
                    guard await reload.value else { throw APIError.backendUnavailable }
                }
            },
            readBackupReminder: { [weak self] in
                guard let self else { return false }
                return try await self.readNativeSetting(generation: generation) { await $0.backupReminderDismissed() }
            },
            writeBackupReminder: { [weak self] dismissed in
                guard let self else { throw APIError.backendUnavailable }
                try await self.writeNativeSetting(generation: generation) {
                    try await $0.setBackupReminderDismissed(dismissed)
                }
            })
    }

    /// Receipt seeds update shared read lanes without triggering another provider request.
    private func bindNativeSettingsAI(_ settings: NativeSettingsAIModel, chat: AIChatScreens) {
        settings.didReceiveStatus = { [weak chat] receipt in
            chat?.chat.seedSharedStatus(receipt.value, fetchedAt: receipt.fetchedAt)
        }
        settings.didReceiveModels = { [weak chat] receipt in
            chat?.chat.seedSharedModels(receipt.value, fetchedAt: receipt.fetchedAt)
        }
        chat.chat.didReceiveStatus = { [weak settings] receipt in
            settings?.seedSharedStatus(receipt.value, fetchedAt: receipt.fetchedAt)
        }
        chat.chat.didReceiveModels = { [weak settings] receipt in
            settings?.seedSharedModels(receipt.value, fetchedAt: receipt.fetchedAt)
        }
        settings.didInvalidateSharedReads = { [weak chat] keys in
            chat?.chat.invalidateSharedAIReads(keys)
        }
        chat.chat.didInvalidateSharedReads = { [weak settings] keys in settings?.invalidateSharedAIReads(keys) }
    }

    private func observeNativeSettingsSession(model: NativeShellModel, generation: UUID) {
        withObservationTracking {
            _ = model.nativeSettings?.sessionTierOverride
            _ = model.nativeSettings?.isLoaded
        } onChange: { [weak self, weak model] in
            Task { @MainActor in
                guard let self, let model, generation == self.nativeSettingsGeneration else { return }
                self.resolveNativeSettingsAppearance()
                self.observeNativeSettingsSession(model: model, generation: generation)
            }
        }
    }

    /// The web app's theme keys, which only a restored backup can carry now; the settings model
    /// migrates them when the theme settings hold none.
    private func loadNativeSettingsLegacyTheme(document: UUID, storage: NativeShellStorage) async {
        guard let model = shellModel.nativeSettings else { return }
        let generation = nativeSettingsGeneration
        let stored = await storage.legacyTheme()
        guard generation == nativeSettingsGeneration, document == documentGeneration, !restoreFenceEntered,
            pendingRestoreReload == nil, restoredNativeGeneration == nil
        else { return }
        var legacy: [String: TaxValue] = [:]
        if let mode = stored.mode, ["light", "dark"].contains(mode) { legacy["mode"] = .string(mode) }
        if let variant = stored.variant, ThemeVariant(rawValue: variant) != nil {
            legacy["variant"] = .string(variant)
        }
        model.legacyTheme = legacy.isEmpty ? nil : .object(legacy)
        if model.isLoaded { await model.load(force: true) }
    }

    /// Electron's `app:display-is-internal` (`screen.getDisplayMatching(window).internal`): whether the
    /// window's screen is the Mac's built-in panel, nil when the display is unknown.
    private static func isBuiltInDisplay(_ screen: NSScreen?) -> Bool? {
        guard let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
    }

    private func resolveNativeSettingsAppearance() {
        // Reading `shellModel` builds the graph; appearance must not do that before launch has
        // built it (the accent observer runs at start).
        guard hasMadeShellModel, let settings = shellModel.nativeSettings, settings.isLoaded else { return }
        let screen = window?.screen ?? NSScreen.main
        let scale = screen?.backingScaleFactor ?? 1
        let pixels = Double((screen?.frame.width ?? 0) * (screen?.frame.height ?? 0) * scale * scale)
        let builtIn = Self.isBuiltInDisplay(screen)
        let systemDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let resolved = NativeSettingsAppearanceResolver.resolve(
            theme: settings.themeRaw, settings: shellModel.settings, systemIsDark: systemDark,
            physicalPixelCount: pixels, isBuiltInDisplay: builtIn, sessionTierOverride: settings.sessionTierOverride,
            previousAppearance: shellModel.theme.appearance)
        if settings.isLargeDisplay != resolved.isLargeDisplay { settings.isLargeDisplay = resolved.isLargeDisplay }
        var selection = resolved.theme
        if resolved.systemAccent, let hex = accentColor(), let tokens = AccentColor.themeTokens(hex: hex) {
            selection.systemAccentColor = tokens.color
            selection.systemAccentForegroundColor = tokens.foreground
        }
        let changed = selection != shellModel.theme
        shellModel.theme = selection
        // ElectronBridge's effect: vibrancy only on the effective 'enhanced' tier.
        setVibrancy(resolved.effectiveVisualEffects == .enhanced)
        lastSettingsClockRefresh = Date()
        lastSettingsDisplayPixels = pixels
        lastSettingsDisplayBuiltIn = builtIn
        lastSettingsSystemIsDark = systemDark
        if changed {
            let palette = selection.palette
            func components(_ color: HSLColor) -> String { "\(color.hue) \(color.saturation)% \(color.lightness)%" }
            if let splash = SplashTheme.parse(
                .object([
                    "mode": .string(selection.appearance.rawValue),
                    "background": .string(components(palette.primary)),
                    "foreground": .string(components(palette.primaryForeground)),
                    "surface": .string(components(palette.background)), "text": .string(components(palette.foreground)),
                ]))
            {
                self.palette = LaunchAppearance.palette(theme: splash)
                applyPalette()
                let supervisor = supervisor
                Task {
                    await DiagnosticLog.shared.attempt("save the launch colours") {
                        try await supervisor.updateSettings { $0[LaunchAppearance.splashThemeKey] = splash.jsonValue }
                    }
                }
            }
        }
    }

    /// A theme on a schedule changes with the clock, checked once a minute. The display and the
    /// system appearance report their changes; the check also catches a report that was missed.
    private func startNativeSettingsAppearanceWatch() {
        settingsAppearanceTask?.cancel()
        settingsAppearanceTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60), tolerance: .seconds(5)) } catch { return }
                guard let self else { return }
                let screen = self.window?.screen ?? NSScreen.main
                let scale = screen?.backingScaleFactor ?? 1
                let pixels = Double((screen?.frame.width ?? 0) * (screen?.frame.height ?? 0) * scale * scale)
                let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let clockDue =
                    self.shellModel.nativeSettings?.themeString("mode", fallback: "dark") == "schedule"
                    && abs(Date().timeIntervalSince(self.lastSettingsClockRefresh)) >= 55
                if pixels != self.lastSettingsDisplayPixels || Self.isBuiltInDisplay(screen) != self.lastSettingsDisplayBuiltIn || dark != self.lastSettingsSystemIsDark || clockDue {
                    self.resolveNativeSettingsAppearance()
                }
            }
        }
    }

    private func reloadNativeSettingsFrontend(
        expectedGeneration: UUID, restoreReload: Bool = false, manualReloadOwned: Bool = false
    ) async throws {
        guard expectedGeneration == nativeSettingsGeneration else { return }
        if manualReloadTask != nil, !manualReloadOwned { return }
        if let pendingRestoreReload {
            guard restoreReload, pendingRestoreReload == expectedGeneration else { return }
        }
        if let running = nativeSettingsRebuildTask {
            try await running.value
            return
        }
        guard nativeStorage != nil else { throw APIError.backendUnavailable }
        if let session = restoredCompletionDataSession {
            await session.suspendAndDrain()
            await session.retireForReload()
        }
        if let session = restoredFrontendSession {
            // Accepted restore writes drain before the session retires.
            await session.suspendAndDrain()
            await session.retireForReload()
        }
        documentChanged()
        try await rebuildNativeSettingsGraph(expectedGeneration: expectedGeneration)
        if pendingRestoreReload == expectedGeneration { pendingRestoreReload = nil }
        // A reload is the graph rebuild: the new graph is ready at once, and its document
        // establishes its own authority.
        nativeDocumentReady()
    }

    private func rebuildNativeSettingsGraph(expectedGeneration: UUID) async throws {
        if let running = nativeSettingsRebuildTask {
            try await running.value
            return
        }
        guard expectedGeneration == nativeSettingsGeneration else { return }
        let task = Task { [weak self] in
            guard let self else { throw APIError.backendUnavailable }
            try await self.performNativeSettingsGraphRebuild(expectedGeneration: expectedGeneration)
        }
        nativeSettingsRebuildTask = task
        defer { nativeSettingsRebuildTask = nil }
        try await task.value
    }

    private func performNativeSettingsGraphRebuild(expectedGeneration: UUID) async throws {
        guard expectedGeneration == nativeSettingsGeneration else { return }
        guard nativeStorage != nil else { throw APIError.backendUnavailable }
        let old = shellModel
        holdNativeGraphInput(old)
        await localStateSession.suspendAndDrain()
        await localStateSession.retireForReload()
        await drainNativeLocalWrites(old)
        old.commandPalette?.retireForReload()
        old.shellNotifications?.didDisappear()
        old.onboarding?.didDisappear()
        old.reports?.retireForReload()
        old.nativeSettings?.retireForReload()
        await settingsWriter.retireForReload()
        if let streams = old.aiChat?.chat.streams {
            for id in streams.activeIDs { streams.stop(id: id) }
        }
        await dataSession.retireForReload()
        old.analysis?.didDisappear()
        old.research?.didDisappear(screen: old.destination.screen)
        old.researchForecast?.didDisappear()
        old.researchChartBuilder?.didDisappear()
        old.researchDossiers?.didDisappear()
        old.aiChat?.didDisappear()
        old.settingsAI?.didDisappear()
        old.settingsBackup?.didDisappear()
        await apiClient.invalidateSharedAIReads(keys: [
            "ollama-status", "ollama-models", "provider-keys",
        ])
        onboardingRestoreIntent = nil
        restoredFrontendSession = nil
        restoredCompletionDataSession = nil
        dataSession = NativeDataSession()
        localStateSession = NativeLocalStateSession()
        apiClient = makeAPIClient()
        settingsWriter = SettingsWriter(transport: settingsTransport)
        // Capture after all teardown awaits. The initializer seeds location without
        // replaying navigation or starting route loads before document readiness.
        let model = makeShellModel(initialLink: old.link)
        holdNativeGraphInput(model)
        model.setFocusHidesBalances(old.isFocusHidingBalances)
        shellModel = model
        installShellHost(for: model, hidden: shellHost != nil && !isShellRevealed)
        if restoredNativeGeneration == expectedGeneration { restoredNativeGeneration = nil }
    }

    /// The sections the user hid (`SIDEBAR_HIDDEN_SECTIONS` of the web sidebar), per Mac.
    private static let hiddenSectionsKey = "nativeSidebarHiddenSections"
    private static let sidebarCollapsedKey = "nativeSidebarCollapsed"

    private static func loadHiddenSections() -> [NavSectionID: Bool]? {
        guard let stored = UserDefaults.standard.dictionary(forKey: hiddenSectionsKey) as? [String: Bool] else {
            return nil
        }
        var hidden: [NavSectionID: Bool] = [:]
        for (key, value) in stored {
            if let id = NavSectionID(rawValue: key) { hidden[id] = value }
        }
        return hidden
    }

    private static func saveHiddenSections(_ hidden: [NavSectionID: Bool]) {
        UserDefaults.standard.set(
            Dictionary(uniqueKeysWithValues: hidden.map { ($0.key.rawValue, $0.value) }), forKey: hiddenSectionsKey)
    }

    /// Home, Tax and Analysis documents (`NativeShellStorage.componentDocuments`).
    private func componentDocument(
        _ field: NativeShellState.TextField, value: JSONValue? = nil, generation: UUID? = nil
    ) async -> JSONValue? {
        if let generation, (try? requireNativeGeneration(generation)) == nil { return nil }
        guard isDocumentReady, let storage = nativeStorage else { return nil }
        let result: JSONValue?
        if value == nil {
            result = await storage.document(field, writing: nil)
        } else {
            result = try? await performStorageWrite(validate: {
                if let generation { try requireNativeGeneration(generation) }
            }) {
                await storage.document(field, writing: value)
            }
        }
        if let generation, (try? requireNativeGeneration(generation)) == nil { return nil }
        return result
    }

    private func readChartLayouts(generation: UUID) async throws -> Data? {
        try await chartLayoutStorage(writing: nil, generation: generation).map { Data($0.utf8) }
    }

    private func writeChartLayouts(_ data: Data, generation: UUID) async -> Bool {
        do {
            let value = try NativeShellStorage.chartLayoutValue(data)
            return try await chartLayoutStorage(writing: value, generation: generation) == value
        } catch { return false }
    }

    private func chartLayoutStorage(writing value: String?, generation: UUID) async throws -> String? {
        try requireNativeGeneration(generation)
        guard isDocumentReady, let storage = nativeStorage else { throw APIError.backendUnavailable }
        if let value {
            let stored = try await performStorageWrite(validate: { try requireNativeGeneration(generation) }) {
                try await storage.chartLayouts(writing: value)
            }
            try requireNativeGeneration(generation)
            return stored
        }
        let readSession = localStateSession
        try await readSession.checkRead()
        let stored = try await storage.chartLayouts(writing: nil)
        try requireNativeGeneration(generation)
        try await readSession.checkRead()
        return stored
    }

    /// Import checkpoints are session values and contain metadata only.
    private func portfolioSessionStorage(key: String, value: JSONValue? = nil, generation: UUID) async -> JSONValue? {
        guard (try? requireNativeGeneration(generation)) != nil else { return nil }
        guard isDocumentReady, let storage = nativeStorage else { return nil }
        let result: JSONValue?
        if value == nil {
            result = await storage.sessionDocument(key: key, writing: nil)
        } else {
            result = try? await performStorageWrite(validate: { try requireNativeGeneration(generation) }) {
                await storage.sessionDocument(key: key, writing: value)
            }
        }
        guard (try? requireNativeGeneration(generation)) != nil else { return nil }
        return result
    }

    override init() {
        let settings = ShellController.readSettingsFile(AppRuntime.supervisor.settingsPath)
        let language = ShellStrings.resolveLanguage(
            requested: settings["nativeLanguage"], preferredLanguages: Locale.preferredLanguages)
        let catalog = CatalogStrings(language: language)
        let strings = catalog.shell
        let palette = LaunchAppearance.palette(theme: LaunchAppearance.theme(fromSettings: settings))
        let transport = APISettingsTransport(transport: ShellController.routingTransport())
        initialSettings = settings
        currentPageZoom = PageZoom.persisted(settings[PageZoom.settingsKey])
        self.strings = strings
        undoHistory = WindowUndoHistory(strings: catalog)
        self.palette = palette
        launchModel = LaunchModel(appName: ShellController.appName, strings: strings, palette: palette)
        settingsTransport = transport
        settingsWriter = SettingsWriter(transport: transport)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        backupService = BackupService(
            context: BackupContext(
                environment: ProcessInfo.processInfo.environment,
                appVersion: AppRuntime.visionVersion
                    ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                    ?? "unknown",
                userDataDirectory: AppRuntime.variant.userDataDirectory(homeDirectory: home),
                homeDirectory: home,
                appName: ShellController.appName),
            settings: AppRuntime.supervisor,
            runtimeProvider: { await AppRuntime.supervisor.backupRuntime() },
            passphraseStoreFactory: { [service = AppRuntime.variant.backupPassphraseService] account in
                KeychainPassphraseStore(account: account, service: service)
            },
            logger: OSLogRuntimeLog(logger: AppRuntime.shellLogger))
        super.init()
        launchModel.onRetry = { [weak self] in self?.launch() }
        launchModel.onOpenLogs = { [weak self] in
            DiagnosticLog.shared.attempt("open the logs") { try self?.openLogs() }
        }
    }

    /// `readSavedWindowBounds`: a synchronous read before the window exists.
    private static func readSettingsFile(_ path: String) -> [String: JSONValue] {
        guard let data = FileManager.default.contents(atPath: path),
            let fields = (try? JSONValue.parse(data))?.objectValue
        else {
            return [:]
        }
        return fields
    }

    // MARK: - Launch

    func start() {
        NSWindow.allowsAutomaticWindowTabbing = false
        AppLock.shared.start(
            mode: initialSettings[AppLock.settingsKey]?.stringValue.flatMap(AppLockMode.init(rawValue:)) ?? .off)
        notifier.showPlannedPayments = { [weak self] in
            self?.openLink(DestinationURL.encode(.init(.plannedPayments(showAll: false))))
        }
        notifier.open = { [weak self] in self?.openLink($0) }
        notifier.start()
        createWindow()
        installMenus()
        NSApp.servicesProvider = self
        menuBarItem.shell = self
        observeAccentColor()
        observeDay()
        dailyBackup.start { [weak self] in await self?.runDailyBackup() }
        launch()
    }

    /// Shows the launch state and resolves the runtime; the launch screen's Try again calls it again.
    func launch() {
        launchTask?.cancel()
        startTask?.cancel()
        launchModel.state = .checking
        launchModel.statusKey = LaunchAppearance.statusKey(for: .idle)
        showLaunchView()
        launchTask = Task { [weak self] in
            let statusTask = Task {
                while !Task.isCancelled {
                    let phase = await AppRuntime.supervisor.phase
                    self?.launchModel.statusKey = LaunchAppearance.statusKey(for: phase)
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            let state = await ShellResolver.resolve(strings: self?.strings)
            statusTask.cancel()
            guard !Task.isCancelled else { return }
            self?.apply(state)
        }
    }

    private func apply(_ state: ShellState) {
        launchModel.state = state
        switch state {
        case .checking, .unavailable:
            showLaunchView()
        case .ready(let url):
            appURL = url
            startShell(url: url)
        }
    }

    private func showLaunchView() {
        isShellRevealed = false
        updateShellVisibility()
        launchView?.isHidden = false
    }

    private func updateShellVisibility() {
        shellHost?.isHidden = !isShellRevealed || AppLock.shared.isLocked
        settingsWindow.setContentHidden(AppLock.shared.isLocked)
    }

    /// The saved lock setting, mirrored to `settings.json` so that the next launch starts locked.
    private func applyAppLock(_ mode: AppLockMode) {
        guard mode != AppLock.shared.mode else { return }
        AppLock.shared.apply(mode: mode)
        let supervisor = supervisor
        Task {
            do { try await supervisor.updateSettings { $0[AppLock.settingsKey] = .string(mode.rawValue) } } catch {
                AppRuntime.shellLogger.warning("app lock save failed (non-fatal)")
            }
        }
    }

    private func revealShell() {
        guard shellHost != nil, !isShellRevealed, nativeStorage != nil, case .ready = launchModel.state else {
            return
        }
        isShellRevealed = true
        updateShellVisibility()
        launchView?.isHidden = true
    }

    /// Stops the debounced frame save and writes the current frame, drains the debounced
    /// settings writes, the tax profile and the local values (so the last edit is not lost and
    /// the backup sees it) and then runs the quit-time backup when it is enabled; the shutdown
    /// task awaits both before the runtime stops, within the 45-second quit timeout.
    func prepareForQuit() async {
        frameSaveTask?.cancel()
        await saveFrame()
        await shellModel.nativeSettings?.flush()
        // A tax profile edit still inside its 500 ms debounce, and the local values (palette
        // recents, Home layout, chart layouts, dismissals) still being written, reach the store
        // before the services stop, as they do before a reload.
        _ = await shellModel.tax?.profile.flush()
        await drainNativeLocalWrites(shellModel)
        switch await runQuitBackup() {
        case .saved?: await notifier.post(strings.t("backup.done", fallback: "Backup saved."), askIfNeeded: false)
        case .failed?:
            await notifier.post(
                strings.t("backup.failed", fallback: "Backup failed. Check the backup folder."), askIfNeeded: false)
        case nil: break
        }
        // `await nativeMaintenanceDone`: a running backup or restore finishes before the
        // services stop.
        await backupService.waitForMaintenance()
    }

    /// Quit while a native screen holds unsaved changes shows the Leave this page? alert
    /// (`unsavedChanges.*`); `true` (Leave and discard) lets the app quit, Stay on page
    /// (the default button) cancels it.
    func confirmQuitWithUnsavedChanges() -> Bool {
        guard shellHost != nil, shellModel.hasGuardedUnsavedChanges else { return true }
        let strings = shellModel.strings
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = strings.t("unsavedChanges.title")
        alert.informativeText = strings.t("unsavedChanges.description")
        let stay = alert.addButton(withTitle: strings.t("unsavedChanges.stay"))
        let leave = alert.addButton(withTitle: strings.t("unsavedChanges.leave"))
        stay.keyEquivalent = "\r"
        leave.keyEquivalent = ""
        leave.hasDestructiveAction = true
        showWindow()
        return alert.runModal() == .alertSecondButtonReturn
    }

    /// The `will-quit` backup: the database setting (else the `settings.json` mirror),
    /// resolved with the iCloud Drive default. Skipped when the runtime never became ready.
    private func runQuitBackup() async -> QuitBackupOutcome? {
        guard await supervisor.backupRuntime() != nil else { return nil }
        return await backupService.runQuitBackup(rawSettings: rawBackupSettings())
    }

    private func rawBackupSettings() async -> JSONValue {
        let supervisor = self.supervisor
        return await BackupSettings.rawForQuit(
            baseURL: appURL, transport: settingsTransport, fallback: { await supervisor.currentSettings() })
    }

    /// The backup of an app that stays open. It waits while the shell is busy or a page holds
    /// unsaved work; the next quiet moment looks again. A folder that stays out of reach is
    /// reported once a day.
    private func runDailyBackup() async {
        guard acceptsCommands, !shellModel.hasGuardedUnsavedChanges, await supervisor.backupRuntime() != nil else {
            return
        }
        guard let outcome = await backupService.runDailyBackup(rawSettings: rawBackupSettings()) else { return }
        await shellModel.settingsBackup?.refreshHistory()
        switch outcome {
        case .saved: dailyBackupFailure = nil
        case .failed:
            if let dailyBackupFailure, PlannedDates.local.isDateInToday(dailyBackupFailure) { return }
            dailyBackupFailure = Date()
            await notifier.post(
                strings.t("backup.failed", fallback: "Backup failed. Check the backup folder."), askIfNeeded: false)
        }
    }

    // MARK: - Window

    private func createWindow() {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: WindowFrame.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = Self.appName
        // The page runs up under the toolbar and draws its own title there (`NativeTopbar`).
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = WindowFrame.minimumSize
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.tabbingMode = .disallowed
        // The SwiftUI shell sits inside a plain container view, outside the window's key view
        // loop; without a recalculated loop Tab never leaves a text field (UI audit #61).
        window.autorecalculatesKeyViewLoop = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = .hsl(palette.base)
        window.delegate = self
        windowToolbar.shell = self
        windowToolbar.attach(to: window)

        let container = PageSwipeView(frame: NSRect(origin: .zero, size: WindowFrame.defaultSize))
        container.canGo = { [weak self] side in self?.canTurnPage(side) ?? false }
        container.go = { [weak self] side in self?.run(side.command) }
        container.autoresizingMask = [.width, .height]
        // Electron's `setVibrancy("under-window")`, shown only on the "enhanced" visual-effects tier.
        let effectView = NSVisualEffectView(frame: container.bounds)
        effectView.autoresizingMask = [.width, .height]
        effectView.material = .underWindowBackground
        effectView.blendingMode = .behindWindow
        effectView.state = .followsWindowActiveState
        effectView.appearance = Self.vibrancyAppearance(palette)
        effectView.isHidden = true
        container.addSubview(effectView)
        let launchView = NSHostingView(rootView: LaunchStateView(model: launchModel))
        launchView.sizingOptions = []
        launchView.frame = container.bounds
        launchView.autoresizingMask = [.width, .height]
        container.addSubview(launchView)
        window.contentView = container

        let screens = NSScreen.screens.map { (frame: $0.frame, visibleFrame: $0.visibleFrame) }
        let primaryHeight = Double(NSScreen.screens.first?.frame.height ?? 0)
        if let frame = WindowFrame.initialFrame(
            settings: initialSettings, primaryScreenHeight: primaryHeight, screens: screens)
        {
            window.setFrame(frame, display: false)
        } else {
            window.setFrame(NSRect(origin: .zero, size: WindowFrame.defaultSize), display: false)
            window.center()
        }

        self.window = window
        self.container = container
        self.effectView = effectView
        self.launchView = launchView
        let appLock = AppLockController(lock: .shared, model: launchModel) { [weak self] in
            self?.updateShellVisibility()
        }
        self.appLock = appLock
        window.makeKeyAndOrderFront(nil)
        fitSidebar(of: shellModel)
        appLock.attach(window: window, container: container)
        NSApp.activate()
    }

    // MARK: - Native document

    /// Opens the raw-state store, builds the host and marks the graph's document ready. A store
    /// that exists but cannot be read shows the unavailable state; a missing file is the first
    /// launch and starts empty.
    private func startShell(url: URL) {
        startTask?.cancel()
        startTask = Task { [weak self] in
            guard let self else { return }
            do {
                if self.nativeStorage == nil { self.nativeStorage = try self.openNativeStorage() }
            } catch {
                self.logger.error("[shell] storage unavailable: \(String(describing: error), privacy: .public)")
                self.apply(.unavailable(self.strings.t("app.errorPageMessage")))
                return
            }
            guard !Task.isCancelled, self.appURL == url else { return }
            if self.shellHost == nil { self.installShellHost(for: self.shellModel, hidden: true) }
            self.isShellRevealed = false
            self.updateShellVisibility()
            self.nativeDocumentReady()
            self.logger.log("[shell] document ready")
        }
    }

    private func openNativeStorage() throws -> NativeShellStorage {
        let store = try NativeShellStateStore(persistenceURL: URL(fileURLWithPath: supervisor.rawStatePath))
        return NativeShellStorage(store: store)
    }

    /// Replaces the SwiftUI shell with one for `model`, below the launch view.
    private func installShellHost(for model: NativeShellModel, hidden: Bool) {
        shellHost?.removeFromSuperview()
        let host = ShellHostingView(rootView: ShellRootView(model: model))
        host.sizingOptions = []
        // The window has its own title and toolbar; SwiftUI must not add either.
        host.sceneBridgingOptions = []
        host.onSplitView = { [weak self] split in self?.windowToolbar.show(beside: split) }
        host.frame = container?.bounds ?? .zero
        host.autoresizingMask = [.width, .height]
        isShellRevealed = !hidden
        host.isHidden = hidden || AppLock.shared.isLocked
        container?.addSubview(host, positioned: .below, relativeTo: launchView)
        shellHost = host
        settingsWindow.attach(model)
        window?.recalculateKeyViewLoop()
    }

    /// The previous document, if any, no longer holds authority: its startup task and its
    /// storage access stop at their next check.
    private func documentChanged() {
        documentGeneration = UUID()
        isDocumentReady = false
    }

    /// A fresh document token for this graph, the display state, then the shared startup
    /// (settings, onboarding, StartupRedirect).
    private func nativeDocumentReady() {
        documentChanged()
        shellModel.setNativeDocumentState(.ready)
        startNativeDocument()
    }

    private func startNativeDocument() {
        isDocumentReady = true
        let document = documentGeneration
        let documentSettingsGeneration = nativeSettingsGeneration
        Task { [weak self] in
            guard let self, document == self.documentGeneration,
                documentSettingsGeneration == self.nativeSettingsGeneration, let storage = self.nativeStorage
            else { return }
            // A restore applies its backup state and acknowledges onboarding before its own
            // reload, and a reload owns its full drain; neither starts the document here.
            guard !self.restoreFenceEntered, self.pendingRestoreReload != documentSettingsGeneration,
                self.manualReloadTask == nil, self.nativeSettingsRebuildTask == nil
            else { return }
            // A restored graph that was retired without its reload is rebuilt first.
            if self.restoredNativeGeneration == documentSettingsGeneration {
                do { try await self.rebuildNativeSettingsGraph(expectedGeneration: documentSettingsGeneration) } catch {
                    return
                }
                self.shellModel.setNativeDocumentState(.ready)
            }
            let generation = self.nativeSettingsGeneration
            let model = self.shellModel
            let isCurrentStartup = {
                document == self.documentGeneration
                    && generation == self.nativeSettingsGeneration && model === self.shellModel
                    && !self.restoreFenceEntered && self.pendingRestoreReload == nil
                    && self.restoredNativeGeneration == nil && self.manualReloadTask == nil
                    && self.nativeSettingsRebuildTask == nil
            }
            guard isCurrentStartup() else { return }
            model.isReloadingGraph = false
            await self.loadNativeSettingsLegacyTheme(document: document, storage: storage)
            guard isCurrentStartup() else { return }
            await model.nativeSettings?.load()
            guard isCurrentStartup() else { return }
            await model.onboarding?.load()
            guard isCurrentStartup() else { return }
            self.resolveNativeSettingsAppearance()
            self.startNativeSettingsAppearanceWatch()
            // The shell owns StartupRedirect: capture its two raw values before tracking
            // overwrites them, then resolve once from the mirror or the loaded settings.
            let mirror = try? await self.nativeText(.startupSection, generation: generation)
            let lastRoute = try? await self.nativeText(.lastDestination, generation: generation)
            guard isCurrentStartup() else { return }
            var startup = NativeNavigationStartup(
                context: self.nativeStartupResolved ? .documentReload : .newSession,
                mirroredStartupSection: mirror ?? nil, lastRoute: lastRoute ?? nil)
            self.nativeStartupResolved = true
            self.applyNativeStartup(&startup, model: model)
            model.reloadSettings()
            // Queued cold and menu intents wait for document, settings and onboarding.
            model.nativeIntentReadinessDidChange()
            await model.settingsSettled()
            guard isCurrentStartup() else { return }
            self.applyNativeStartup(&startup, model: model)
            model.nativeIntentReadinessDidChange()
            self.persistNativeNavigation(model: model, generation: generation)
            self.adminModeDidChange(model.settings.adminMode)
            self.trackNativeNavigation(model: model, generation: generation)
            self.trackUnsavedChanges(model: model, generation: generation)
            self.updateShownPage()
            self.updateSystemIntegration()
        }
        revealShell()
    }

    // MARK: - Perf run hooks (PerfRun.swift)

    /// The shell is on screen and showing a native page, not the launch state or the loading page.
    var perfShellIsReady: Bool {
        guard let host = shellHost, !host.isHidden, case .native = shellModel.detail else { return false }
        return true
    }

    var perfRoutePath: String { shellModel.path }

    /// The Go menu's navigation: the same intent path as `run(.action(.navigate(_)))`.
    func perfNavigate(to path: String) {
        _ = shellModel.acceptNativeMenuAction(.navigate(path))
    }

    func showWindow() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // macOS convention kept from Electron: closing hides the window, so the shell keeps
        // its route and a dock click shows it again at once.
        sender.orderOut(nil)
        return false
    }

    func windowDidResize(_ notification: Notification) {
        // Not while the window is being made: the shell model is built on first use.
        if window != nil { fitSidebar(of: shellModel) }
        scheduleFrameSave()
    }

    func windowDidMove(_ notification: Notification) {
        scheduleFrameSave()
    }

    // The appearance depends on the display, not on where the window stands on it.
    func windowDidChangeScreen(_ notification: Notification) {
        resolveNativeSettingsAppearance()
    }

    func windowDidChangeBackingProperties(_ notification: Notification) {
        resolveNativeSettingsAppearance()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        scheduleFrameSave()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        shellModel.isSettingsFrontmost = false
    }

    private func scheduleFrameSave() {
        frameSaveTask?.cancel()
        frameSaveTask = Task { [weak self] in
            try? await Task.sleep(for: WindowFrame.saveDebounce)
            guard !Task.isCancelled else { return }
            await self?.saveFrame()
        }
    }

    private func saveFrame() async {
        // A full-screen window records its restored frame on exit instead.
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        let primaryHeight = Double(NSScreen.screens.first?.frame.height ?? 0)
        let value = WindowFrame.json(WindowFrame.flipped(window.frame, primaryScreenHeight: primaryHeight))
        do {
            try await supervisor.updateSettings { $0[WindowFrame.settingsKey] = value }
        } catch {
            logger.warning("window-bounds save failed (non-fatal): \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Native navigation startup (ADR-211)

    private func applyNativeStartup(_ startup: inout NativeNavigationStartup, model: NativeShellModel) {
        guard !startup.hasResolved else { return }
        let current = DestinationURL.encode(model.link)
        let settings: NativeNavigationStartup.Settings =
            model.settingsLoaded ? .loaded(startupSection: model.settings.startupSection) : .loading
        switch startup.evaluate(currentLocation: current, settings: settings) {
        case .seedNewSession(let target), .replaceCurrentEntry(let target):
            // Selections are raw stored text; the codec admits them, and refuses a link it
            // cannot decode.
            guard let next = DestinationURL.decode(target), next != model.link else { return }
            model.replace(with: next)
        case .waitingForSettings, .unchanged:
            break
        }
    }

    /// StartupRedirect's mirror of the hydrated startup section and the current page.
    private func persistNativeNavigation(model: NativeShellModel, generation: UUID) {
        let route = DestinationURL.encode(model.link)
        let section = model.settingsLoaded ? model.settings.startupSection.rawValue : nil
        Task { [weak self] in
            await DiagnosticLog.shared.attempt("save the last page") {
                try await self?.writeNativeText(route, field: .lastDestination, generation: generation)
                if let section {
                    try await self?.writeNativeText(section, field: .startupSection, generation: generation)
                }
            }
        }
    }

    private func trackNativeNavigation(model: NativeShellModel, generation: UUID) {
        withObservationTracking {
            _ = model.link
            _ = model.settings.startupSection
        } onChange: { [weak self, weak model] in
            Task { @MainActor in
                guard let self, let model, generation == self.nativeSettingsGeneration else { return }
                self.persistNativeNavigation(model: model, generation: generation)
                self.updateShownPage()
                self.adminModeDidChange(model.settings.adminMode)
                self.trackNativeNavigation(model: model, generation: generation)
            }
        }
    }

    /// The dot in the close button, as in a document window with unsaved work.
    private func trackUnsavedChanges(model: NativeShellModel, generation: UUID) {
        let isEdited = withObservationTracking {
            model.hasGuardedUnsavedChanges
        } onChange: { [weak self, weak model] in
            Task { @MainActor in
                guard let self, let model, generation == self.nativeSettingsGeneration else { return }
                self.trackUnsavedChanges(model: model, generation: generation)
            }
        }
        window?.isDocumentEdited = isEdited
    }

    // MARK: - Opening files

    /// Files from Finder's Open With, a drop on the Dock icon, File › Open… and Open Recent. Each
    /// goes to its page once the shell is ready, so a cold launch does not lose it, and nothing is
    /// imported or restored before the user confirms it there.
    /// The import card takes one CSV: the first that can be read, and a notice names the others.
    func openFiles(_ urls: [URL]) {
        Task { [weak self] in
            var opened: String?
            var waiting: [String] = []
            var refused: [String] = []
            for url in urls {
                let name = url.lastPathComponent
                let kind = OpenedFileKind(path: url.path)
                if kind == .bankExport, opened != nil {
                    waiting.append(name)
                    continue
                }
                guard let self else { return }
                guard let kind, await self.open(url, as: kind) else {
                    refused.append(name)
                    continue
                }
                if kind == .bankExport { opened = name }
                NSDocumentController.shared.noteNewRecentDocumentURL(url)
            }
            guard let self else { return }
            if !refused.isEmpty { self.showWindow() }
            self.shellModel.reportUnopenedFiles(opened: opened, waiting: waiting, refused: refused)
        }
    }

    private func open(_ url: URL, as kind: OpenedFileKind) async -> Bool {
        switch kind {
        case .bankExport:
            guard let data = await ShellController.readCSV(url) else { return false }
            showWindow()
            return shellModel.openImportFile(
                ImportFile(name: url.lastPathComponent, data: data, mimeType: "text/csv"))
        case .statement:
            guard let file = await PortfolioImportFile.read(url) else { return false }
            showWindow()
            return shellModel.openStatement(file)
        case .backup:
            guard FileManager.default.isReadableFile(atPath: url.path) else { return false }
            showWindow()
            return shellModel.openBackup(path: restorePathAllowList.add(url.path))
        case .receipt:
            let files = await AttachmentIntake.readAll([url])
            guard !files.isEmpty else { return false }
            showWindow()
            return shellModel.newTransaction(from: files)
        }
    }

    /// File › Open….
    private func openDocument() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = strings.t(.menuOpenMessage)
        panel.allowedContentTypes = OpenedFileKind.fileExtensions.compactMap { UTType(filenameExtension: $0) }
        Task { [weak self] in
            guard let self, await self.runPanel(panel) == .OK else { return }
            self.openFiles(panel.urls)
        }
    }

    /// A share link (`vision://open/research/charts?chart=…`) opens its route through the Go
    /// menu's intent path, so a screen's unsaved-changes guard can hold it. Any other link is
    /// ignored.
    func openDeepLink(_ url: URL) {
        guard let link = DestinationURL.decode(url: url, scheme: AppRuntime.variant.urlScheme) else {
            logger.warning("[shell] ignored a link the app does not handle")
            return
        }
        showWindow()
        _ = shellModel.acceptNativeMenuAction(.navigate(DestinationURL.encode(link)))
    }

    private nonisolated static func readCSV(_ url: URL) async -> Data? {
        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard
            CSVHandoff.accepts(
                path: url.path, isRegularFile: values?.isRegularFile == true, size: values?.fileSize),
            let data = try? Data(contentsOf: url)
        else {
            return nil
        }
        return data
    }

    // MARK: - Menus

    private func installMenus() {
        menuController.shell = self
        NSApp.mainMenu = menuController.makeMenu(
            title: "Main Menu",
            entries: ApplicationMenu.build(appName: Self.appName, strings: strings, adminMode: menuShowsAdmin))
    }

    /// The Go menu lists the Admin pages in admin mode only, as the sidebar does.
    private func adminModeDidChange(_ adminMode: Bool) {
        guard adminMode != menuShowsAdmin else { return }
        menuShowsAdmin = adminMode
        installMenus()
    }

    /// What the menu bar can do right now.
    var menuContext: MenuContext {
        shellModel.menuContext(
            acceptsInput: acceptsCommands,
            openDialogs: VisionModalRegistry.shared.openCount + (window?.attachedSheet == nil ? 0 : 1),
            isEditingText: NSApp.keyWindow?.firstResponder is NSText, canPrint: canPrintCurrentPage)
    }

    /// No launch, reload or restore holds the shell.
    private var acceptsCommands: Bool {
        isDocumentReady && !restoreFenceEntered && pendingRestoreReload == nil && restoredNativeGeneration == nil
            && !shellModel.isReloadingGraph && shellModel.nativeSettings?.isSuspendedForRestore != true
    }

    /// The window's responders, its text fields included, undo through the app's history.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        AppLock.shared.isLocked ? lockedUndoManager : undoHistory.manager
    }

    func dockMenu() -> NSMenu {
        menuController.makeMenu(title: "", entries: ApplicationMenu.dock(strings: strings))
    }

    private enum PagePrintSnapshot {
        case tax(NativeTaxPrintSnapshot)
        case statistics(NativeStatisticsPrintSnapshot)
        case netWorth(NativeNetWorthPrintSnapshot)
    }

    private func capturePagePrintSnapshot() -> PagePrintSnapshot? {
        guard shellModel.printDisposition == .nativePage else { return nil }
        return switch shellModel.path {
        case "/tax": (try? NativeTaxPrintSnapshot.capture(shell: shellModel)).map(PagePrintSnapshot.tax)
        case "/statistics":
            (try? NativeStatisticsPrintSnapshot.capture(shell: shellModel)).map(PagePrintSnapshot.statistics)
        case "/portfolio/net-worth":
            (try? NativeNetWorthPrintSnapshot.capture(shell: shellModel)).map(PagePrintSnapshot.netWorth)
        default: nil
        }
    }

    var canPrintCurrentPage: Bool {
        guard !isPrintingCurrentPage, !restoreFenceEntered, pendingRestoreReload == nil,
            restoredNativeGeneration == nil, shellModel.nativeSettings?.isSuspendedForRestore != true,
            !shellModel.isReloadingGraph, !shellModel.isPresentingNativeOverlay, isDocumentReady
        else { return false }
        switch shellModel.printDisposition {
        case .nativePage: return capturePagePrintSnapshot() != nil
        case .unavailable: return false
        }
    }

    private func printCurrentPage() {
        guard canPrintCurrentPage else { return }
        guard let snapshot = capturePagePrintSnapshot() else { return }
        let generation = nativeSettingsGeneration
        let route = DestinationURL.encode(shellModel.link)
        isPrintingCurrentPage = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isPrintingCurrentPage = false }
            do {
                let title: String
                let buildBlocks: @MainActor (CGFloat) -> [NSView]
                switch snapshot {
                case .tax(let snapshot):
                    let presentation = try await NativeTaxPrintPresentation.prepare(snapshot)
                    title = snapshot.strings.t("tax.page.title") + " · " + String(snapshot.year)
                    buildBlocks = { width in
                        NativeTaxPrintDocument.printBlocks(presentation: presentation, width: width)
                    }
                case .statistics(let snapshot):
                    let presentation = NativeStatisticsPrintPresentation.prepare(snapshot)
                    title = snapshot.strings.t("statsPage.title")
                    buildBlocks = { width in
                        NativeStatisticsPrintDocument.printBlocks(presentation: presentation, width: width)
                    }
                case .netWorth(let snapshot):
                    let presentation = NativeNetWorthPrintPresentation.prepare(snapshot)
                    title = snapshot.strings.t("networth.title")
                    buildBlocks = { width in
                        NativeNetWorthPrintDocument.printBlocks(presentation: presentation, width: width)
                    }
                }
                try self.requireNativeGeneration(generation)
                guard DestinationURL.encode(self.shellModel.link) == route, !self.restoreFenceEntered,
                    self.shellModel.printDisposition == .nativePage,
                    self.pendingRestoreReload == nil, !self.shellModel.isPresentingNativeOverlay,
                    !self.shellModel.isReloadingGraph, self.shellModel.nativeSettings?.isSuspendedForRestore != true
                else { return }
                let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
                let pages = NativePagePrintPagesView(printInfo: info, buildBlocks: buildBlocks)
                let operation = NSPrintOperation(view: pages, printInfo: info)
                operation.jobTitle = title
                operation.showsPrintPanel = true
                operation.showsProgressPanel = true
                operation.run()
            } catch is CancellationError {
                return
            } catch {
                guard (try? self.requireNativeGeneration(generation)) != nil else { return }
                self.shellModel.notices.publish(
                    .init(id: 0, kind: .error, key: "common.error", detail: error.localizedDescription), source: UUID())
            }
        }
    }

    /// Fences the graph's input while it is torn down for a reload or a restore: SwiftUI controls
    /// are disabled by the model, and any focused AppKit control gives up its keyboard focus.
    private func holdNativeGraphInput(_ model: NativeShellModel) {
        model.isReloadingGraph = true
        window?.makeFirstResponder(nil)
    }

    @discardableResult
    private func reloadCurrentGraph() -> Task<Bool, Never>? {
        guard appURL != nil, nativeStorage != nil, manualReloadTask == nil,
            nativeSettingsRebuildTask == nil, !restoreFenceEntered, pendingRestoreReload == nil,
            restoredNativeGeneration == nil, shellModel.nativeSettings?.isSuspendedForRestore != true,
            confirmQuitWithUnsavedChanges()
        else { return nil }
        // The modal leave confirmation can service asynchronous restore requests.
        guard manualReloadTask == nil, nativeSettingsRebuildTask == nil, !restoreFenceEntered,
            pendingRestoreReload == nil, restoredNativeGeneration == nil,
            shellModel.nativeSettings?.isSuspendedForRestore != true
        else { return nil }
        let generation = nativeSettingsGeneration
        let model = shellModel
        holdNativeGraphInput(model)
        manualReloadTask = Task { [weak self] in
            guard let self else { return false }
            defer { self.manualReloadTask = nil }
            await model.onboarding?.flushAcceptedActions()
            await model.analysis?.workspace.flushAcceptedRuns()
            await model.portfolioImports?.session.flushAcceptedCommits()
            await model.nativeSettings?.flush()
            await model.nativeSettings?.suspendForRestore()
            await self.settingsWriter.suspendAndDrain()
            model.closePalette()
            model.closeShortcuts()
            await self.drainNativeLocalWrites(model)
            if let streams = model.aiChat?.chat.streams {
                for id in streams.activeIDs { streams.stop(id: id) }
            }
            model.imports.cancelImport()
            model.portfolioImports?.advanced.cancel()
            await self.dataSession.suspendAndDrain()
            await self.drainNativeLocalWrites(model)
            do {
                try await self.reloadNativeSettingsFrontend(expectedGeneration: generation, manualReloadOwned: true)
                return true
            } catch {
                guard generation == self.nativeSettingsGeneration else { return false }
                await self.localStateSession.resumeAfterFailedRestore()
                model.nativeSettings?.resumeAfterFailedRestore()
                await self.settingsWriter.resumeAfterFailedRestore()
                await self.dataSession.resumeAfterFailedRestore()
                model.isReloadingGraph = false
                self.logger.error("native reload failed: \(error.localizedDescription, privacy: .public)")
                return false
            }
        }
        return manualReloadTask
    }

    func run(_ command: MenuCommand) {
        if command == .showApp { return showWindow() }
        guard !shellModel.isReloadingGraph, !AppLock.shared.isLocked else { return }
        switch command {
        case .print:
            printCurrentPage()
        case .transaction(let action):
            Task { [shellModel] in
                await shellModel.transactions.perform(action) { text in
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            }
        case .back:
            shellModel.sectionBack()
        case .forward:
            shellModel.goForward()
        case .find:
            shellModel.frontmostCommands.find(level: VisionModalRegistry.shared.openCount)
        case .open:
            openDocument()
        case .createReport:
            shellModel.createReport()
        case .backUpNow:
            Task { [shellModel] in await shellModel.backUpNow() }
        case .checkForUpdates:
            Task { [shellModel] in await shellModel.updates?.checkNow() }
        case .action(let action):
            // The page answers these, also when they are chosen from the Settings window, the Dock
            // or the menu bar icon while the main window is closed.
            if action.action.showsPage, shellModel.isSettingsFrontmost || window?.isVisible != true {
                showWindow()
            }
            // Native owners take every menu action; navigation goes through the shell, so a
            // native screen's unsaved-changes guard can hold it.
            if !shellModel.acceptNativeMenuAction(action) {
                logger.warning("[shell] menu action \(action.action.rawValue, privacy: .public) has no native owner")
            }
        case .openExternal(let link):
            if let url = ShellLinks.trustedExternalURL(URL(string: link)) { NSWorkspace.shared.open(url) }
        case .about:
            showAboutPanel()
        case .reload:
            if appURL != nil { reloadCurrentGraph() } else { launch() }
        case .resetZoom:
            applyPageZoom(1)
        case .zoomIn:
            applyPageZoom(PageZoom.zoomedIn(from: shellModel.pageZoom))
        case .zoomOut:
            applyPageZoom(PageZoom.zoomedOut(from: shellModel.pageZoom))
        default:
            // Standard items use AppKit's own actions (MenuController).
            break
        }
    }

    /// Applies a zoom step to the native screens and keeps it for the next launch.
    private func applyPageZoom(_ zoom: Double) {
        currentPageZoom = zoom
        shellModel.setPageZoom(zoom)
        let supervisor = supervisor
        Task {
            do { try await supervisor.updateSettings { $0[PageZoom.settingsKey] = .double(zoom) } } catch {
                AppRuntime.shellLogger.warning("page zoom save failed (non-fatal)")
            }
        }
    }

    private func showAboutPanel() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let year = PlannedDates.local.component(.year, from: Date())
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: Self.appName,
            .applicationVersion: version,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): "© \(year) Vision · AGPL-3.0",
        ])
        NSApp.activate()
    }

    // MARK: - Appearance

    private func applyPalette() {
        window?.backgroundColor = .hsl(palette.base)
        effectView?.appearance = Self.vibrancyAppearance(palette)
        launchModel.palette = palette
    }

    /// The vibrancy follows the shell theme, not the macOS appearance.
    private static func vibrancyAppearance(_ palette: LaunchPalette) -> NSAppearance? {
        NSAppearance(named: palette.isLight ? .aqua : .darkAqua)
    }

    /// What is due, late or spent "today" follows the clock while the app stays open.
    private func observeDay() {
        dayWatch.start { [weak self] in
            guard let self else { return }
            Task {
                await self.shellModel.dayDidChange()
                self.updateSystemIntegration()
            }
        }
    }

    private func observeAccentColor() {
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.resolveNativeSettingsAppearance() }
        }
        accentObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleColorPreferencesChangedNotification"), object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.accentColorDidChange() }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.resolveNativeSettingsAppearance() }
        }
    }

    private func accentColorDidChange() {
        resolveNativeSettingsAppearance()
    }

    func setDockBadge(_ count: Int) {
        NSApp.dockTile.badgeLabel = DockBadge.label(for: count)
    }

    /// `app:set-language`: a request for the active language still supersedes an older one
    /// that is loading.
    private func setLanguage(_ language: NativeLanguage) async {
        languageRequest += 1
        let request = languageRequest
        if strings.language == language { return }
        let catalog = CatalogStrings(language: language)
        strings = catalog.shell
        launchModel.strings = strings
        shellModel.strings = catalog
        shellModel.onboarding?.strings = shellModel.strings
        undoHistory.strings = catalog
        do {
            try await supervisor.updateSettings { $0["nativeLanguage"] = .string(language.rawValue) }
        } catch {
            logger.warning("nativeLanguage save failed (non-fatal): \(error.localizedDescription, privacy: .public)")
        }
        guard request == languageRequest else { return }
        // macOS draws the Open and Save panels, the Services menu and the like in the language the
        // app started with, so they follow at the next start.
        UserDefaults.standard.set(
            ShellStrings.preferredLanguages(Locale.preferredLanguages, first: language), forKey: "AppleLanguages")
        installMenus()
        windowToolbar.reload()
        updateShownPage()
        updateSystemIntegration()
    }

    /// The window's material shows through only on the "enhanced" visual-effects tier.
    private func setVibrancy(_ enabled: Bool) {
        effectView?.isHidden = !enabled
    }

    private func accentColor() -> String? {
        guard let color = NSColor.controlAccentColor.usingColorSpace(.sRGB) else { return nil }
        return AccentColor.hex(
            red: Double(color.redComponent), green: Double(color.greenComponent), blue: Double(color.blueComponent),
            alpha: Double(color.alphaComponent))
    }

    func saveBackupSettings(_ settings: BackupSettingsValue) async throws {
        let supervisor = self.supervisor
        try await BackupSettings.save(
            settings, baseURL: appURL, writer: settingsWriter,
            mirror: { value in
                try await supervisor.updateSettings {
                    $0["backupDir"] = .string(value.backupDir)
                    $0["backupOnQuit"] = .bool(value.backupOnQuit)
                    $0["backupDaily"] = .bool(value.backupDaily)
                }
            })
    }

    func loadBackupSettings() async -> BackupSettingsValue {
        let supervisor = self.supervisor
        return await BackupSettings.load(
            baseURL: appURL, transport: settingsTransport, writer: settingsWriter,
            mirror: { value in
                await DiagnosticLog.shared.attempt("mirror the backup settings") {
                    try await supervisor.updateSettings {
                        $0["backupDir"] = .string(value.backupDir)
                        $0["backupOnQuit"] = .bool(value.backupOnQuit)
                        $0["backupDaily"] = .bool(value.backupDaily)
                    }
                }
            },
            fallback: { await supervisor.currentSettings() },
            defaultDirectory: backupService.defaultICloudBackupDirectory)
    }

    // MARK: - Backup and restore

    func runBackup(destination: String, frontendStateJson: String?) async -> JSONValue {
        await backupService.runBackup(destination: destination, frontendStateJson: frontendStateJson)
    }

    /// `backup:select-dir`: a folder picker starting in iCloud Drive (else Documents).
    func selectBackupDirectory() async -> String? {
        let panel = NSOpenPanel()
        panel.message = strings.t(.panelBackupFolderMessage)
        panel.prompt = strings.t(.panelBackupFolderPrompt)
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let start = backupService.pickerDefaultDirectory
        if FileManager.default.fileExists(atPath: start) {
            panel.directoryURL = URL(fileURLWithPath: start, isDirectory: true)
        }
        guard await runPanel(panel) == .OK, let url = panel.url else { return nil }
        return url.path
    }

    /// `backup:select-file`: the chosen file joins the restore allow-list.
    func selectRestoreFile() async -> String? {
        let panel = NSOpenPanel()
        // The Restore button of the question that follows restores; this one only picks the file.
        panel.message = strings.t(.panelRestoreFileMessage)
        panel.prompt = strings.t(.panelRestoreFilePrompt)
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        // Vision backups (visionbak, visionbak.enc, sqlite3, enc) or all files, as a pop-up in the
        // accessory view; NSOpenPanel has no filter menu of its own. A UTType takes the last extension only, so `enc` covers `visionbak.enc`.
        panel.allowedContentTypes = RestorePathAllowList.allowedExtensions
            .filter { !$0.contains(".") }.compactMap { UTType(filenameExtension: $0) }
        panel.accessoryView = allFilesAccessory(for: panel)
        panel.isAccessoryViewDisclosed = true
        guard await runPanel(panel) == .OK, let url = panel.url else { return nil }
        return restorePathAllowList.add(url.path)
    }

    /// A "Show: Vision backups / All files" pop-up.
    private func allFilesAccessory(for panel: NSOpenPanel) -> NSView {
        let label = NSTextField(labelWithString: strings.t(.panelFileFilterLabel))
        let popUp = NSPopUpButton(frame: .zero, pullsDown: false)
        popUp.addItems(withTitles: [strings.t(.panelFileFilterBackups), strings.t(.panelFileFilterAll)])
        let types = panel.allowedContentTypes
        popUp.target = FileTypeFilterTarget.shared
        popUp.action = #selector(FileTypeFilterTarget.changed(_:))
        FileTypeFilterTarget.shared.attach(panel: panel, types: types)
        let stack = NSStackView(views: [label, popUp])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        return stack
    }

    /// A sheet on the window when it is visible, else an app-modal panel.
    private func runPanel(_ panel: NSSavePanel) async -> NSApplication.ModalResponse {
        // Settings › Backup picks its folder and file from the Settings window.
        let front = shellModel.isSettingsFrontmost ? settingsWindow.window : window
        guard let front, front.isVisible else { return panel.runModal() }
        return await withCheckedContinuation {
            (continuation: CheckedContinuation<NSApplication.ModalResponse, Never>) in
            panel.beginSheetModal(for: front) { response in continuation.resume(returning: response) }
        }
    }

    func isBackupEncrypted(_ path: String) async -> Bool {
        // `backup:is-encrypted`: only a path the restore picker returned.
        guard let picked = restorePathAllowList.pickedPath(path) else { return false }
        return await backupService.isEncrypted(picked)
    }

    /// The restore: the localized confirmation, then the restore, which stops and restarts the
    /// backend itself. Native Settings owns the reload that follows.
    private func restoreNativeBackup(
        _ path: String, passphrase: String?, onboardingRestore: Bool
    ) async -> JSONValue {
        guard !restoreFenceEntered, pendingRestoreReload == nil, !shellModel.isReloadingGraph else {
            return .object(["success": .bool(false), "error": .string("A restore is already in progress")])
        }
        // `ALLOWED_RESTORE_PATHS` and `hasAllowedRestoreExt`: only a file the restore picker returned,
        // with a backup extension, is restored.
        guard let picked = restorePathAllowList.pickedPath(path) else {
            return .object([
                "success": .bool(false), "error": .string("Restore path was not selected via the file picker"),
            ])
        }
        guard RestorePathAllowList.hasAllowedExtension(picked) else {
            return .object(["success": .bool(false), "error": .string("Unsupported backup file extension")])
        }
        let operation = UUID()
        let fileName = (picked as NSString).lastPathComponent
        let result = await backupService.restore(
            path: picked, passphrase: passphrase,
            confirm: { [weak self] in
                await self?.confirmAndSuspendForRestore(fileName: fileName, operation: operation) ?? false
            })
        if restoreFenceEntered, restoreFenceOwner == operation {
            if result["success"] == .bool(true) {
                restoredNativeGeneration = nativeSettingsGeneration
                pendingRestoreReload = nativeSettingsGeneration
                restoredFrontendSession = NativeLocalStateSession()
                restoredCompletionDataSession = NativeDataSession()
                await localStateSession.retireForReload()
                if onboardingRestore, shellModel.onboarding?.isPresented == true {
                    onboardingRestoreIntent = nativeSettingsGeneration
                }
                shellModel.commandPalette?.retireForReload()
                shellModel.shellNotifications?.didDisappear()
                shellModel.reports?.retireForReload()
                shellModel.nativeSettings?.retireForReload()
                await settingsWriter.retireForReload()
                await dataSession.retireForReload()
            } else {
                await localStateSession.resumeAfterFailedRestore()
                shellModel.nativeSettings?.resumeAfterFailedRestore()
                await settingsWriter.resumeAfterFailedRestore()
                await dataSession.resumeAfterFailedRestore()
            }
            restoreFenceEntered = false
            restoreFenceOwner = nil
        }
        return result
    }

    private func confirmAndSuspendForRestore(fileName: String, operation: UUID) async -> Bool {
        guard !restoreFenceEntered, pendingRestoreReload == nil, !shellModel.isReloadingGraph,
            await confirmRestore(fileName: fileName), !restoreFenceEntered, pendingRestoreReload == nil,
            !shellModel.isReloadingGraph
        else { return false }
        restoreFenceEntered = true
        restoreFenceOwner = operation
        await shellModel.nativeSettings?.suspendForRestore()
        await settingsWriter.suspendAndDrain()
        shellModel.closePalette()
        shellModel.closeShortcuts()
        await drainNativeLocalWrites(shellModel)
        await localStateSession.suspendAndDrain()
        if let streams = shellModel.aiChat?.chat.streams {
            for id in streams.activeIDs { streams.stop(id: id) }
        }
        shellModel.imports.cancelImport()
        shellModel.portfolioImports?.advanced.cancel()
        await dataSession.suspendAndDrain()
        // Late mutation receipts wait at the paused local session. A failed
        // restore resumes them; success retires them before frontend state changes.
        return true
    }

    private func drainNativeLocalWrites(_ model: NativeShellModel) async {
        // A transaction delete still held for its Undo window reaches the server.
        await model.transactions.flushDeferredDeletes()
        TransactionAttachmentsModel.removePreviewCopies()
        await model.commandPalette?.flushRecents()
        await model.onboarding?.flushDraft()
        await model.shellNotifications?.flushStorage()
        await model.home?.flushLocalStorage()
        await model.researchChartBuilder?.flushStorage()
        await model.analysis?.workspace.flushHistory()
        await model.portfolioImports?.session.flushCheckpoint()
    }

    private func confirmRestore(fileName: String) async -> Bool {
        await confirm(
            RestoreConfirmation(
                title: strings.t("settings.restore.title", fallback: "Restore Backup"),
                message: strings.t(
                    "settings.restore.warning",
                    fallback: "This will permanently replace all current data and cannot be undone."),
                detail: fileName,
                confirmLabel: strings.t("settings.restore.runNow", fallback: "Restore"),
                cancelLabel: strings.t("settings.restore.cancelButton", fallback: "Cancel")))
    }

    /// A warning alert, as a sheet when the window is visible; Cancel is the default
    /// button (`defaultId: 1, cancelId: 1`).
    private func confirm(_ confirmation: RestoreConfirmation) async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = confirmation.title
        alert.informativeText = [confirmation.message, confirmation.detail].compactMap { $0 }.joined(separator: "\n\n")
        let accept = alert.addButton(withTitle: confirmation.confirmLabel)
        let cancel = alert.addButton(withTitle: confirmation.cancelLabel)
        accept.keyEquivalent = ""
        cancel.keyEquivalent = "\r"
        showWindow()
        let response: NSApplication.ModalResponse
        if let window, window.isVisible {
            response = await withCheckedContinuation {
                (continuation: CheckedContinuation<NSApplication.ModalResponse, Never>) in
                alert.beginSheetModal(for: window) { continuation.resume(returning: $0) }
            }
        } else {
            response = alert.runModal()
        }
        return response == .alertFirstButtonReturn
    }

    /// The export card's file: a Save panel with the suggested name, then the bytes are
    /// written. `false` when the user cancels.
    private func saveExport(_ data: Data, suggestedName: String) async throws -> Bool {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = suggestedName
        let fileExtension = (suggestedName as NSString).pathExtension
        if let type = UTType(filenameExtension: fileExtension) { panel.allowedContentTypes = [type] }
        guard await runPanel(panel) == .OK, let url = panel.url else { return false }
        try await Self.write(data, to: url)
        return true
    }

    /// Files are written and read off the main actor, so a slow disk or share does not stop the UI.
    private nonisolated static func write(_ data: Data, to url: URL) async throws {
        try data.write(to: url, options: .atomic)
    }

    private func pickResearchDocument() async throws -> AIResearchDocumentFile? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.plainText, .html] + [UTType(filenameExtension: "md")].compactMap { $0 }
        guard await runPanel(panel) == .OK, let url = panel.url else { return nil }
        return try await Self.readResearchDocument(url)
    }

    private nonisolated static func readResearchDocument(_ url: URL) async throws -> AIResearchDocumentFile {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        let maximumBytes = 5 * 1024 * 1024
        guard (values.fileSize ?? 0) <= maximumBytes else {
            throw APIError.invalidRequest("Document exceeds the 5 MiB upload limit")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= maximumBytes else {
            throw APIError.invalidRequest("Document exceeds the 5 MiB upload limit")
        }
        return AIResearchDocumentFile(
            name: url.lastPathComponent, contentType: values.contentType?.preferredMIMEType ?? "text/plain", data: data)
    }

    func backupEncryptionStatus() async -> PassphraseStatus {
        await backupService.encryptionStatus()
    }

    func setBackupPassphrase(_ passphrase: String) async -> PassphraseUpdateResult {
        await backupService.setPassphrase(passphrase)
    }

    func openLogs() throws -> String {
        let path = supervisor.logsDirectory
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        guard NSWorkspace.shared.open(URL(fileURLWithPath: path, isDirectory: true)) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: path])
        }
        return path
    }
}

/// Applies the restore picker's file-type pop-up: index 0 keeps the backup types, index 1
/// allows every file.
@MainActor
final class FileTypeFilterTarget: NSObject {
    static let shared = FileTypeFilterTarget()
    private weak var panel: NSOpenPanel?
    private var types: [UTType] = []

    func attach(panel: NSOpenPanel, types: [UTType]) {
        self.panel = panel
        self.types = types
    }

    @objc func changed(_ sender: NSPopUpButton) {
        panel?.allowedContentTypes = sender.indexOfSelectedItem == 1 ? [] : types
    }
}

/// Backup log lines go to the unified log next to the shell's own.
struct OSLogRuntimeLog: RuntimeLogging {
    let logger: Logger

    func log(_ level: String, _ message: String) {
        switch level {
        case "error": logger.error("\(message, privacy: .public)")
        case "warn": logger.warning("\(message, privacy: .public)")
        default: logger.info("\(message, privacy: .public)")
        }
    }
}

extension NSColor {
    static func hsl(_ color: HSLColor, alpha: Double = 1) -> NSColor {
        let rgb = color.rgb
        return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: alpha)
    }
}

/// A warning dialog with Cancel as the default button (`defaultId: 1, cancelId: 1`).
private struct RestoreConfirmation {
    var title: String
    var message: String
    var detail: String?
    var confirmLabel: String
    var cancelLabel: String
}

extension ShellController {
    /// The in-app updater (`packaging/electron/updater.ts`): the GitHub latest-release check,
    /// the pre-update backup into `<userData>/pre-update-backups` (`update:pre-update-backup`),
    /// and the release page for the install, since the Swift app runs as a `source` build.
    fileprivate func makeUpdateModel(notices: NativeNoticeCenter) -> NativeUpdateModel {
        let updates = NativeUpdateModel(
            checker: .live(
                currentVersion: AppRuntime.visionVersion, isDemo: AppRuntime.variant == .demo, appName: Self.appName))
        let source = UUID()
        updates.didNotice = { notice in _ = notices.publish(notice, source: source) }
        updates.openURL = { url in NSWorkspace.shared.open(url) }
        updates.preUpdateBackup = { [weak self] in
            guard let self else { return NativePreUpdateBackupResult(success: false, error: "Vision is closing") }
            return await self.runPreUpdateBackup()
        }
        return updates
    }

    private func runPreUpdateBackup() async -> NativePreUpdateBackupResult {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let directory = PathUtilities.join(
            AppRuntime.variant.userDataDirectory(homeDirectory: home), "pre-update-backups")
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            let result = await backupService.runBackup(destination: directory, frontendStateJson: nil)
            return NativePreUpdateBackupResult(
                success: result["success"] == .bool(true), error: result["error"]?.stringValue)
        } catch {
            return NativePreUpdateBackupResult(success: false, error: error.localizedDescription)
        }
    }
}
