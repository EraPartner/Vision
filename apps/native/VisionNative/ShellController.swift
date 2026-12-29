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
    /// The settings the shell itself keeps: where backups go.
    private var shellSettings = NativeSettingsPersistence(service: ShellController.settingsService())
    private let backupService: BackupService
    /// What the current screens may read and write of `nativeStorage`; new screens get a new one.
    private var localState = ShellLocalState()
    /// The settings this Mac keeps outside the database; `nil` until the backend is ready.
    private var nativeStorage: NativeShellStorage?
    /// The applied page zoom, kept across graph rebuilds.
    private var currentPageZoom: Double
    private lazy var restores = RestoreCoordinator(
        backups: backupService, settings: Self.settingsService(), screens: self,
        strings: { [weak self] in self?.shellModel.strings ?? CatalogStrings(language: .en) })
    /// Loads the settings and the onboarding of the current screens and opens their first page.
    private var screensStart: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var isPrintingCurrentPage = false
    /// The sidebar, route and settings state of the native navigation shell.
    private(set) lazy var shellModel = makeShellModel()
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
    /// The runtime became ready once in this process.
    private var isRuntimeReady = false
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
    private var launchTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    /// Electron's `notify`, for the launch and quit notices.
    private(set) lazy var notifier = SystemNotifier(appName: Self.appName, logger: logger)
    private(set) lazy var spotlight = SpotlightIndexer(service: Self.pickerService(), logger: logger)
    private(set) lazy var macSettings = MacSystemSettings(logger: logger)
    let menuBarItem = MenuBarItemController()
    let windowToolbar = WindowToolbarController()
    private let dayWatch = DayWatch()
    private let dailyBackup = DailyBackupScheduler()
    /// Outlives the screens: "Decide later" holds through a reload.
    private lazy var backupQuestion = makeBackupQuestion()
    /// When a daily backup last failed, so a missing folder is reported once a day.
    private var dailyBackupFailure: Date?
    var reminderUpdate: Task<Void, Never>?
    /// The settings the reminders and Spotlight were last updated with.
    var systemSettings: NativeAppSettings?
    private var frameSaveTask: Task<Void, Never>?
    private var languageRequest = 0
    private var accentObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var appearanceObserver: NSKeyValueObservation?
    private var settingsAppearanceTask: Task<Void, Never>?
    private var lastSettingsClockRefresh = Date.distantPast
    private var lastSettingsDisplayPixels: Double?
    private var lastSettingsDisplayBuiltIn: Bool?
    private var lastSettingsSystemIsDark: Bool?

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

    /// The lists every form and filter picks from, and the command palette's search.
    static func pickerService() -> BackendPickerService {
        BackendPickerService(dependencies: AppRuntime.appBackend)
    }

    private func makeShellModel(initialLink: DestinationURL.Link = NativeNavigationHistory.home) -> NativeShellModel {
        hasMadeShellModel = true
        let local = ShellLocalState()
        localState = local
        let nativeSettings = NativeSettingsModel(service: Self.settingsService())
        nativeSettings.appDefaults = NativeSettingsDefaults.app(
            for: .autoupdatingCurrent, preferredLanguages: Locale.preferredLanguages)
        let aiChatService = BackendAIChatService(dependencies: AppRuntime.appBackend)
        let settingsAI = NativeSettingsAIModel(service: aiChatService)
        let desktopSettings = makeDesktopService(local: local)
        let settingsBackup = NativeSettingsBackupModel(service: desktopSettings, historyService: backupService)
        let paletteRates = NativePaletteRates(load: { try await Self.exchangeRatesService().exchangeRates() })
        let commandPalette = NativeCommandPaletteModel(
            service: Self.pickerService(),
            answers: NativeCommandPaletteAnswerProvider { [weak self] query, format, currency, decimals in
                guard let self else { throw DomainError.notReady }
                return try await self.nativePaletteAnswer(
                    query: query, format: format, currency: currency, decimals: decimals, rates: paletteRates,
                    local: local)
            },
            readRecents: { try await local.text(.paletteRecents) },
            writeRecents: { try await local.setText($0, for: .paletteRecents) })
        let notifications = NativeShellNotificationsModel(
            service: Self.shellService(),
            storage: NativeShellNotificationStorage(
                read: { try await local.text($0) }, write: { try await local.setText($1, for: $0) }))
        let onboarding = NativeOnboardingModel(
            service: BackendOnboardingService(dependencies: AppRuntime.appBackend),
            persistence: nativeSettings.persistence,
            store: NativeOnboardingDraftCallbacks(
                read: { try await local.text(.onboardingDraft).map { Data($0.utf8) } },
                write: { try await local.setText(String(decoding: $0, as: UTF8.self), for: .onboardingDraft) },
                remove: { try await local.setText(nil, for: .onboardingDraft) }),
            desktop: makeDesktopService(local: local, fromOnboarding: true))
        let reportNoticeSource = UUID()
        let reports = NativeReportModel(
            service: Self.reportsService(language: { [weak self] in self?.strings.language ?? .en }),
            callbacks: NativeReportCallbacks(
                preferences: { [weak nativeSettings] in
                    guard let nativeSettings else { return .init() }
                    // The dialog's exclusion summary counts hidden categories from the settings
                    // tree; its first read loads that tree. The submit resolves the ids afresh.
                    if nativeSettings.categories.isEmpty {
                        EventTask.start { await nativeSettings.loadCategories() }
                    }
                    return .init(
                        currency: nativeSettings.defaultCurrencyCode,
                        exclusionScope: nativeSettings.dashboardString("exclusionScope", fallback: "everywhere"),
                        excludedCategoryIds: nativeSettings.reportExcludedCategoryIds,
                        excludedRecipientIds: nativeSettings.excludedRecipientIds)
                },
                exclusions: { [weak self, weak nativeSettings] in
                    guard let self, self.localState === local else {
                        throw CancellationError()
                    }
                    // A debounced exclusion edit reaches the store before the report reads it.
                    await nativeSettings?.flush()
                    return try await Self.homeService().homeExclusions(scope: "statistics")
                },
                theme: { [weak self] in
                    guard let self, self.localState === local else {
                        throw CancellationError()
                    }
                    return self.nativeReportTheme()
                },
                taxContext: { [weak self] year in
                    guard let self, self.localState === local else {
                        throw CancellationError()
                    }
                    return try await self.nativeTaxReportContext(year: year, local: local)
                },
                save: { [weak self] data, name in
                    guard let self, self.localState === local else { return false }
                    return try await self.saveExport(data, suggestedName: name)
                },
                print: { [weak self] data, name in
                    guard let self, self.localState === local else { return false }
                    return self.printNativeReport(data, name: name)
                },
                close: { [weak self] in
                    guard let self, self.localState === local else { return }
                    self.shellModel.closeReport()
                },
                notice: { [weak self] notice in
                    guard let self, self.localState === local else { return }
                    self.shellModel.notices.publish(notice, source: reportNoticeSource)
                }))
        let settingsAbout = NativeSettingsAboutModel(
            service: makeDesktopService(local: local),
            version: AppRuntime.visionVersion
                ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            appName: Self.appName)
        nativeSettings.clearRecurringLocalState = {
            await DiagnosticLog.shared.attempt("clear the dismissed recurring payments") {
                try await local.setText(nil, for: .recurringDismissals)
            }
        }
        nativeSettings.didChangeApp = { [weak self, weak settingsAI, weak commandPalette] raw in
            guard let self, self.localState === local,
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
                EventTask.start { [weak self] in await self?.setLanguage(language) }
            }
        }
        nativeSettings.didChangeTheme = { [weak self] raw in
            guard let self, self.localState === local else { return }
            self.resolveNativeSettingsAppearance()
        }
        nativeSettings.didAcknowledge = { [weak self] key, value in
            guard let self, self.localState === local else { return }
            self.shellModel.nativeSettingsDidAcknowledge(key, value: value)
        }
        nativeSettings.didResetPreferences = { [weak self] in
            guard let self, self.localState === local else { return }
            await self.shellModel.nativePreferencesDidReset()
        }
        settingsAbout.onRestartOnboarding = { [weak self, weak nativeSettings] in
            guard let self, let nativeSettings, self.localState === local else {
                throw DomainError.notReady
            }
            _ = try await nativeSettings.persistence.save(.onboardingComplete, value: .bool(false))
            try await local.setText(nil, for: .onboardingDraft)
            self.shellModel.closeSettings()
            self.showWindow()
        }
        let systemIsDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        // The rates page and the planned payments page share one rates cache, like the web's
        // shared query key.
        let rates = ExchangeRatesModel(service: Self.exchangeRatesService())
        let pickers = Self.pickerService()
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
            sqlRead: {
                guard let value = await local.document(.analysisHistory), value != .null else { return nil }
                return try? value.serialized()
            },
            sqlWrite: { data in
                guard let value = try? JSONValue.parse(data) else { return }
                await local.setDocument(value, for: .analysisHistory)
            })
        let analysisMonitors = AnalysisMonitorsModel(service: Self.analysisService())
        let research = ResearchScreens(service: Self.researchService())
        let researchForecast = ResearchForecastScreens(service: Self.researchService())
        let researchCharts = ResearchChartBuilderModel(
            service: Self.researchService(),
            store: ResearchChartLayoutClosureStore(
                read: { try await local.chartLayouts() }, write: { await local.setChartLayouts($0) }))
        // A share link opens the app itself (`DestinationURL`): nothing serves a page (ADR-272).
        researchCharts.shareOrigin = { DestinationURL.linkOrigin(scheme: AppRuntime.variant.urlScheme) }
        researchCharts.copyText = { value in
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(value, forType: .string) else {
                throw DomainError.defect("Clipboard write failed")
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
            if self?.shellModel.path == NativeScreen.analysisMonitors.path { await analysisMonitors?.load(force: true) }
        }
        let aiChat = AIChatScreens(
            chat: AIChatModel(service: aiChatService),
            investigation: AIInvestigationModel(
                service: BackendAIInvestigationService(dependencies: AppRuntime.appBackend)))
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
            if self?.shellModel.path == NativeScreen.analysisMonitors.path { await analysisMonitors?.load(force: true) }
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
        let portfolioImports = PortfolioImportScreens(
            service: BackendPortfolioImportService(dependencies: AppRuntime.appBackend),
            store: PortfolioImportClosureSessionStore(
                read: { key in
                    guard let value = await local.sessionDocument(key: key), value != .null else { return nil }
                    return try? value.serialized()
                },
                write: { key, data in
                    guard let value = data.flatMap({ try? JSONValue.parse($0) }) ?? (data == nil ? .null : nil) else {
                        return
                    }
                    await local.setSessionDocument(value, key: key)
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
            read: { key in
                guard let value = await local.document(key) else { return nil }
                return try? String(data: value.serialized(), encoding: .utf8)
            },
            write: { key, raw in
                guard let value = try? JSONValue.parse(Data(raw.utf8)) else { return }
                await local.setDocument(value, for: key)
            })
        let adminService = BackendAdminService(dependencies: AppRuntime.appBackend)
        let texts = CatalogStrings(language: strings.language)
        DomainError.useTexts(of: texts)
        let model = NativeShellModel(
            strings: texts,
            theme: ThemeSelection.resolve(
                splashTheme: LaunchAppearance.theme(fromSettings: initialSettings), systemIsDark: systemIsDark),
            exchangeRates: rates,
            admin: AdminScreens.make(service: adminService, database: adminService),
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
                readLocal: { await local.document($0) },
                writeLocal: { await local.setDocument($1, for: $0) }),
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
            backupQuestion: backupQuestion,
            reports: reports,
            // The typed section history owns navigation (ADR-278).
            initialLink: initialLink,
            nativeIntents: nativeIntents,
            hiddenSections: Self.loadHiddenSections(),
            loadSettings: {
                await nativeSettings.load()
                return try await MainActor.run {
                    guard nativeSettings.isLoaded else { throw DomainError.notReady }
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
        model.follow(AppRuntime.appBackend.database.changes)
        narrowSidebar = NarrowWindowSidebar()
        fitSidebar(of: model)
        model.reloadPage = { [weak self] in self?.run(.reload) }
        model.openFiles = { [weak self] files in self?.openFiles(files) }
        model.isWindowLocked = { AppLock.shared.isLocked }
        model.system = macSettings
        model.sidebarBadges = NativeSidebarBadgesModel(service: Self.shellService())
        model.updates = makeUpdateModel(notices: model.notices)
        model.serviceCalls = serviceCalls
        if serviceCallFollower == nil {
            serviceCallFollower = Task { [serviceCalls] in await serviceCalls.follow(.shared) }
        }
        model.setPageZoom(currentPageZoom)
        model.home?.useSharedUpcoming()
        notifications.upcoming.didLoadUpcoming = { [weak self, weak model] rows in
            model?.home?.applySharedUpcoming(rows)
            guard let self, self.localState === local else { return }
            self.updatePaymentReminders()
        }
        notifications.upcoming.didChangeDismissals = { [weak model] keys in
            model?.home?.applyUpcomingDismissals(keys)
        }
        if let rows = notifications.upcoming.upcoming { model.home?.applySharedUpcoming(rows) }
        model.home?.applyUpcomingDismissals(notifications.upcoming.dismissalKeys)
        notifications.upcoming.didChangeDockBadge = { [weak self] count in
            guard let self, self.localState === local else { return }
            self.setDockBadge(count)
        }
        notifications.fx.didRefreshRates = { [weak model] in
            model?.exchangeRatesDidRefresh()
            if let model, model.path == NativeScreen.exchangeRates.path { await model.exchangeRates.retry() }
        }
        model.exchangeRates.didRefreshRates = { [weak self, weak model, weak notifications] in
            guard let self, self.localState === local else { return }
            model?.exchangeRatesDidRefresh()
            notifications?.fx.invalidate()
            await notifications?.fx.refreshIfStale()
        }
        onboarding.requestDashboardArrival = {
            EventTask.start {
                await DiagnosticLog.shared.attempt("clear the dashboard arrival") {
                    try await local.write { await $0.clearDashboardArrival() }
                }
            }
        }
        // The steps of the graph this one replaces went with its models.
        undoHistory.removeAll()
        model.notices.undoRecorder = undoHistory
        model.notices.setHeld(.away, !NSApp.isActive)
        model.didFinishWork = { [weak self] in self?.workDidFinish($0) }
        observeNativeSettingsSession(model: model, local: local)
        return model
    }

    /// Whether the screens that hold `local` are still the ones on show.
    private func requireCurrent(_ local: ShellLocalState) throws {
        guard localState === local else { throw CancellationError() }
    }

    /// The palette's inline answers, computed natively (ADR-211); rates come from the
    /// graph's shared 10-minute cache.
    private func nativePaletteAnswer(
        query: String, format: NumberFormat, currency: CurrencyCode, decimals: Int, rates: NativePaletteRates,
        local: ShellLocalState
    ) async throws -> NativeCommandPaletteAnswer? {
        try requireCurrent(local)
        let answer = await NativePaletteCalculator.answer(
            query: query, format: format, currency: currency, decimals: decimals, readRates: { await rates.read() })
        try requireCurrent(local)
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

    private func nativeTaxReportContext(year: Int, local: ShellLocalState) async throws -> TaxValue {
        try requireCurrent(local)
        // ADR-211: the overview and the native projection; no helper document is involved.
        let context = NativeTaxReportContextService(
            overview: { [service = Self.homeService()] in try await service.reportOverview(year: $0) },
            localize: { [weak self] key in self?.shellModel.strings.t(key) ?? key })
        let value = try await context.context(year: year)
        try requireCurrent(local)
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

    private func makeDesktopService(
        local: ShellLocalState, fromOnboarding: Bool = false
    ) -> NativeSettingsDesktopCallbacks {
        NativeSettingsDesktopCallbacks(
            loadBackupSettings: { [weak self] in
                guard let self else { throw DomainError.notReady }
                return await self.loadBackupSettings()
            },
            saveBackupSettings: { [weak self] value in
                guard let self else { throw DomainError.notReady }
                try await self.saveBackupSettings(value)
            },
            selectBackupDirectory: { [weak self] in await self?.selectBackupDirectory() },
            selectBackupFile: { [weak self] in await self?.selectRestoreFile() },
            backupEncryptionStatus: { [weak self] in await self?.backupEncryptionStatus() },
            setBackupPassphrase: { [weak self] value in await self?.setBackupPassphrase(value) },
            runBackup: { [weak self] directory async throws(BackupFailure) in
                guard let self else { throw BackupFailure(wrapping: DomainError.notReady) }
                return try await self.backupService.runBackup(
                    destination: directory, localState: await self.nativeStorage?.backupState())
            },
            isBackupEncrypted: { [backupService] path in await backupService.isEncrypted(path) },
            restoreBackup: { [weak self] path, passphrase async throws(BackupFailure) in
                guard let self, self.localState === local, let storage = self.nativeStorage else {
                    throw BackupFailure(wrapping: DomainError.notReady)
                }
                try await self.restores.restore(
                    path: path, passphrase: passphrase, localState: storage, endsOnboarding: fromOnboarding)
            },
            reloadScreens: { [weak self] in
                guard let self, self.localState === local, let reload = self.reloadScreens() else {
                    throw CancellationError()
                }
                await reload.value
            },
            readBackupReminder: { try await local.read { await $0.backupReminderDismissed() } },
            writeBackupReminder: { dismissed in
                try await local.write { try await $0.setBackupReminderDismissed(dismissed) }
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

    private func observeNativeSettingsSession(model: NativeShellModel, local: ShellLocalState) {
        withObservationTracking {
            _ = model.nativeSettings?.sessionTierOverride
            _ = model.nativeSettings?.isLoaded
        } onChange: { [weak self, weak model] in
            EventTask.start {
                guard let self, let model, self.localState === local else { return }
                self.resolveNativeSettingsAppearance()
                self.observeNativeSettingsSession(model: model, local: local)
            }
        }
    }

    /// The web app's theme keys, which only a restored backup can carry now; the settings model
    /// migrates them when the theme settings hold none.
    private func loadLegacyTheme(into settings: NativeSettingsModel, local: ShellLocalState) async {
        guard let stored = try? await local.read({ await $0.legacyTheme() }) else { return }
        var legacy: [String: TaxValue] = [:]
        if let mode = stored.mode, ["light", "dark"].contains(mode) { legacy["mode"] = .string(mode) }
        if let variant = stored.variant, ThemeVariant(rawValue: variant) != nil {
            legacy["variant"] = .string(variant)
        }
        settings.legacyTheme = legacy.isEmpty ? nil : .object(legacy)
        if settings.isLoaded { await settings.load(force: true) }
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
                EventTask.start {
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
                    self.shellModel.nativeSettings?.themeString("mode", fallback: "dark") == NativeSettingsModel.scheduledMode
                    && abs(Date().timeIntervalSince(self.lastSettingsClockRefresh)) >= 55
                if pixels != self.lastSettingsDisplayPixels || Self.isBuiltInDisplay(screen) != self.lastSettingsDisplayBuiltIn || dark != self.lastSettingsSystemIsDark || clockDue {
                    self.resolveNativeSettingsAppearance()
                }
            }
        }
    }

    // MARK: - Reload and restore

    /// No start, reload or restore holds the screens.
    private var screensTakeInput: Bool {
        shellModel.nativeDocumentState == .ready && !shellModel.isReloadingGraph
    }

    /// New screens over the same data, once the ones there have saved what they accepted; `nil`
    /// when the user stays with unsaved changes, or something else holds the screens.
    @discardableResult
    private func reloadScreens() -> Task<Void, Never>? {
        // The question runs the event loop, in which a restore can start.
        guard screensTakeInput, confirmQuitWithUnsavedChanges(), screensTakeInput else { return nil }
        let model = shellModel
        holdInput(of: model)
        let reload = Task { [weak self] in
            await model.onboarding?.flushAcceptedActions()
            await model.analysis?.workspace.flushAcceptedRuns()
            await model.portfolioImports?.session.flushAcceptedCommits()
            await model.nativeSettings?.flush()
            await self?.pauseScreens()
            await self?.replaceScreens()
        }
        reloadTask = reload
        return reload
    }

    /// Fences the screens' input while they are torn down for a reload or a restore: SwiftUI
    /// controls are disabled by the model, and any focused AppKit control gives up its focus.
    private func holdInput(of model: NativeShellModel) {
        model.isReloadingGraph = true
        window?.makeFirstResponder(nil)
    }

    /// The screens take no more input, what runs in them stops, and every write they accepted is
    /// done when it returns. A write that comes later waits in `localState`.
    private func pauseScreens() async {
        let model = shellModel
        holdInput(of: model)
        model.closePalette()
        model.closeShortcuts()
        await model.nativeSettings?.suspendForRestore()
        await shellSettings.suspendForRestore()
        if let streams = model.aiChat?.chat.streams {
            for id in streams.activeIDs { streams.stop(id: id) }
        }
        model.imports.cancelImport()
        model.portfolioImports?.advanced.cancel()
        await drainNativeLocalWrites(model)
        await localState.pause()
    }

    /// Ends the screens there are and shows new ones on the same page.
    private func replaceScreens() async {
        let old = shellModel
        screensStart?.cancel()
        await localState.end()
        await shellSettings.retireForReload()
        old.commandPalette?.retireForReload()
        old.shellNotifications?.didDisappear()
        old.onboarding?.didDisappear()
        old.reports?.retireForReload()
        old.nativeSettings?.retireForReload()
        old.analysis?.didDisappear()
        old.research?.didDisappear(screen: old.destination.screen)
        old.researchForecast?.didDisappear()
        old.researchChartBuilder?.didDisappear()
        old.researchDossiers?.didDisappear()
        old.aiChat?.didDisappear()
        old.settingsAI?.didDisappear()
        old.settingsBackup?.didDisappear()
        shellSettings = NativeSettingsPersistence(service: Self.settingsService())
        // After the last await: the new screens open where the old ones are now.
        let model = makeShellModel(initialLink: old.link)
        model.setFocusHidesBalances(old.isFocusHidingBalances)
        shellModel = model
        installShellHost(for: model, hidden: shellHost != nil && !isShellRevealed)
        startScreens()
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

    override init() {
        let settings = ShellController.readSettingsFile(AppRuntime.supervisor.settingsPath)
        let language = ShellStrings.resolveLanguage(
            requested: settings["nativeLanguage"], preferredLanguages: Locale.preferredLanguages)
        let catalog = CatalogStrings(language: language)
        let strings = catalog.shell
        let palette = LaunchAppearance.palette(theme: LaunchAppearance.theme(fromSettings: settings))
        initialSettings = settings
        currentPageZoom = PageZoom.persisted(settings[PageZoom.settingsKey])
        self.strings = strings
        undoHistory = WindowUndoHistory(strings: catalog)
        self.palette = palette
        launchModel = LaunchModel(appName: ShellController.appName, strings: strings, palette: palette)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        backupService = BackupService(
            context: BackupContext(
                environment: ProcessInfo.processInfo.environment,
                appVersion: AppRuntime.visionVersion
                    ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                    ?? "unknown",
                userDataDirectory: AppRuntime.variant.userDataDirectory(homeDirectory: home),
                homeDirectory: home,
                appName: ShellController.appName,
                asksAboutPlainBackups: AppRuntime.variant != .demo),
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
        case .ready:
            isRuntimeReady = true
            startShell()
        }
    }

    private func showLaunchView() {
        isShellRevealed = false
        updateShellVisibility()
        guard launchView == nil, let container else { return }
        let view = NSHostingView(rootView: LaunchStateView(model: launchModel))
        view.sizingOptions = []
        view.frame = container.bounds
        view.autoresizingMask = [.width, .height]
        // Over the shell, and under the lock's cover when the app is locked.
        container.addSubview(view, positioned: .above, relativeTo: shellHost ?? effectView)
        launchView = view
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
        EventTask.start {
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
        // Shown once at launch and after a failure: it is made again then, not kept for the session.
        launchView?.removeFromSuperview()
        launchView = nil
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
        return await backupService.runQuitBackup(stored: storedBackupSettings())
    }

    private func storedBackupSettings() async -> BackupSettingsValue? {
        let supervisor = self.supervisor
        return await BackupSettings.storedForQuit(
            service: isRuntimeReady ? Self.settingsService() : nil, mirror: { await supervisor.currentSettings() })
    }

    /// The backup of an app that stays open. It waits while the shell is busy or a page holds
    /// unsaved work; the next quiet moment looks again. A folder that stays out of reach is
    /// reported once a day.
    private func runDailyBackup() async {
        guard acceptsCommands, !shellModel.hasGuardedUnsavedChanges, await supervisor.backupRuntime() != nil else {
            return
        }
        guard let outcome = await backupService.runDailyBackup(stored: storedBackupSettings()) else { return }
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
        showLaunchView()
        let appLock = AppLockController(lock: .shared, model: launchModel) { [weak self] in
            self?.updateShellVisibility()
            // What was asked from outside while the window was locked.
            self?.shellModel.nativeIntentReadinessDidChange()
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
    private func startShell() {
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
            guard !Task.isCancelled else { return }
            if self.shellHost == nil { self.installShellHost(for: self.shellModel, hidden: true) }
            self.isShellRevealed = false
            self.updateShellVisibility()
            self.startScreens()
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
        // Directly over the vibrancy view: the launch view and the lock's cover stay above it.
        container?.addSubview(host, positioned: .above, relativeTo: effectView)
        shellHost = host
        settingsWindow.attach(model)
        window?.recalculateKeyViewLoop()
    }

    /// Opens this Mac's settings to the current screens, then loads the settings and the onboarding
    /// and opens the first page (StartupRedirect).
    private func startScreens() {
        guard let nativeStorage else { return }
        let local = localState
        let model = shellModel
        local.open(nativeStorage)
        model.setNativeDocumentState(.ready)
        model.isReloadingGraph = false
        screensStart?.cancel()
        screensStart = Task { [weak self] in await self?.runScreensStart(model: model, local: local) }
        revealShell()
    }

    /// Stops at the first step after the screens were replaced.
    private func runScreensStart(model: NativeShellModel, local: ShellLocalState) async {
        if let settings = model.nativeSettings {
            await loadLegacyTheme(into: settings, local: local)
            guard !Task.isCancelled else { return }
            await settings.load()
        }
        guard !Task.isCancelled else { return }
        await model.onboarding?.load()
        guard !Task.isCancelled else { return }
        resolveNativeSettingsAppearance()
        startNativeSettingsAppearanceWatch()
        // The shell owns StartupRedirect: capture its two raw values before tracking
        // overwrites them, then resolve once from the mirror or the loaded settings.
        let mirror = try? await local.text(.startupSection)
        let lastRoute = try? await local.text(.lastDestination)
        guard !Task.isCancelled else { return }
        var startup = NativeNavigationStartup(
            context: nativeStartupResolved ? .documentReload : .newSession,
            mirroredStartupSection: mirror, lastRoute: lastRoute)
        nativeStartupResolved = true
        applyNativeStartup(&startup, model: model)
        model.reloadSettings()
        // Queued cold and menu intents wait for document, settings and onboarding.
        model.nativeIntentReadinessDidChange()
        await model.settingsSettled()
        guard !Task.isCancelled else { return }
        applyNativeStartup(&startup, model: model)
        model.nativeIntentReadinessDidChange()
        persistNativeNavigation(model: model, local: local)
        adminModeDidChange(model.settings.adminMode)
        trackNativeNavigation(model: model, local: local)
        trackUnsavedChanges(model: model, local: local)
        updateShownPage()
        updateSystemIntegration()
        await model.askAboutBackups()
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
    private func persistNativeNavigation(model: NativeShellModel, local: ShellLocalState) {
        let route = DestinationURL.encode(model.link)
        let section = model.settingsLoaded ? model.settings.startupSection.rawValue : nil
        EventTask.start {
            await DiagnosticLog.shared.attempt("save the last page") {
                try await local.setText(route, for: .lastDestination)
                if let section { try await local.setText(section, for: .startupSection) }
            }
        }
    }

    private func trackNativeNavigation(model: NativeShellModel, local: ShellLocalState) {
        withObservationTracking {
            _ = model.link
            _ = model.settings.startupSection
        } onChange: { [weak self, weak model] in
            EventTask.start {
                guard let self, let model, self.localState === local else { return }
                self.persistNativeNavigation(model: model, local: local)
                self.updateShownPage()
                self.adminModeDidChange(model.settings.adminMode)
                self.trackNativeNavigation(model: model, local: local)
            }
        }
    }

    /// The dot in the close button, as in a document window with unsaved work.
    private func trackUnsavedChanges(model: NativeShellModel, local: ShellLocalState) {
        let isEdited = withObservationTracking {
            model.hasGuardedUnsavedChanges
        } onChange: { [weak self, weak model] in
            EventTask.start {
                guard let self, let model, self.localState === local else { return }
                self.trackUnsavedChanges(model: model, local: local)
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
        EventTask.start { [weak self] in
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
            return shellModel.openBackup(path: url.path)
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
        EventTask.start { [weak self] in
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
        screensTakeInput && shellModel.nativeSettings?.isSuspendedForRestore != true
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
        case NativeScreen.tax.path: (try? NativeTaxPrintSnapshot.capture(shell: shellModel)).map(PagePrintSnapshot.tax)
        case NativeScreen.statistics.path:
            (try? NativeStatisticsPrintSnapshot.capture(shell: shellModel)).map(PagePrintSnapshot.statistics)
        case NativeScreen.netWorth.path:
            (try? NativeNetWorthPrintSnapshot.capture(shell: shellModel)).map(PagePrintSnapshot.netWorth)
        default: nil  // lint:allow switch-default the other pages print as they look
        }
    }

    var canPrintCurrentPage: Bool {
        guard !isPrintingCurrentPage, screensTakeInput, !shellModel.isPresentingNativeOverlay else { return false }
        switch shellModel.printDisposition {
        case .nativePage: return capturePagePrintSnapshot() != nil
        case .unavailable: return false
        }
    }

    private func printCurrentPage() {
        guard canPrintCurrentPage else { return }
        guard let snapshot = capturePagePrintSnapshot() else { return }
        let local = localState
        let route = DestinationURL.encode(shellModel.link)
        isPrintingCurrentPage = true
        EventTask.start { [weak self] in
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
                guard self.localState === local, self.screensTakeInput,
                    DestinationURL.encode(self.shellModel.link) == route,
                    self.shellModel.printDisposition == .nativePage, !self.shellModel.isPresentingNativeOverlay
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
                guard self.localState === local else { return }
                self.shellModel.notices.publish(
                    .init(id: 0, kind: .error, key: "common.error", detail: error.localizedDescription), source: UUID())
            }
        }
    }

    func run(_ command: MenuCommand) {
        if command == .showApp { return showWindow() }
        guard !shellModel.isReloadingGraph, !AppLock.shared.isLocked else { return }
        switch command {
        case .print:
            printCurrentPage()
        case .transaction(let action):
            EventTask.start { [shellModel] in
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
            EventTask.start { [shellModel] in await shellModel.backUpNow() }
        case .checkForUpdates:
            EventTask.start { [shellModel] in await shellModel.updates?.checkNow() }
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
            if isRuntimeReady { reloadScreens() } else { launch() }
        case .resetZoom:
            applyPageZoom(1)
        case .zoomIn:
            applyPageZoom(PageZoom.zoomedIn(from: shellModel.pageZoom))
        case .zoomOut:
            applyPageZoom(PageZoom.zoomedOut(from: shellModel.pageZoom))
        case .importFromDevice, .pageSetup, .showApp, .hide, .hideOthers, .showAll, .quit, .closeWindow, .undo, .redo,
            .cut, .copy, .paste, .pasteAndMatchStyle, .delete, .selectAll, .text, .customizeToolbar, .toggleFullScreen,
            .minimize, .zoom, .bringAllToFront:
            // Standard items use AppKit's own actions (MenuController).
            break
        }
    }

    /// Applies a zoom step to the native screens and keeps it for the next launch.
    private func applyPageZoom(_ zoom: Double) {
        currentPageZoom = zoom
        shellModel.setPageZoom(zoom)
        let supervisor = supervisor
        EventTask.start {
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
            EventTask.start {
                await self.shellModel.dayDidChange()
                self.updateSystemIntegration()
            }
        }
    }

    private func observeAccentColor() {
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            EventTask.start { self?.resolveNativeSettingsAppearance() }
        }
        accentObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleColorPreferencesChangedNotification"), object: nil, queue: .main
        ) { [weak self] _ in
            EventTask.start { self?.accentColorDidChange() }
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            EventTask.start { self?.resolveNativeSettingsAppearance() }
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
        DomainError.useTexts(of: catalog)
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

    private func makeBackupQuestion() -> BackupQuestionModel {
        BackupQuestionModel(
            actions: BackupQuestionActions(
                question: { [weak self] in
                    guard let self else { return nil }
                    return await self.backupService.plainBackupQuestion(stored: await self.storedBackupSettings())
                },
                setPassphrase: { [backupService] in await backupService.setPassphrase($0) },
                saveSettings: { [weak self] value in
                    guard let self else { throw DomainError.notReady }
                    try await self.saveBackupSettings(value)
                },
                recordChoice: { [backupService] in try await backupService.recordPlainBackupChoice(made: true) }))
    }

    func saveBackupSettings(_ settings: BackupSettingsValue) async throws {
        let supervisor = self.supervisor
        try await BackupSettings.save(
            settings, to: isRuntimeReady ? shellSettings : nil,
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
            from: isRuntimeReady ? shellSettings : nil,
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

    func selectRestoreFile() async -> String? {
        let panel = NSOpenPanel()
        // The Restore button of the question that follows restores; this one only picks the file.
        panel.message = strings.t(.panelRestoreFileMessage)
        panel.prompt = strings.t(.panelRestoreFilePrompt)
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        // Vision backups (visionbak, visionbak.enc, sqlite3, enc) or all files, as a pop-up in the
        // accessory view; NSOpenPanel has no filter menu of its own. A UTType takes the last
        // extension only, so `enc` covers `visionbak.enc`.
        panel.allowedContentTypes = RestorableFile.extensions
            .filter { !$0.contains(".") }.compactMap { UTType(filenameExtension: $0) }
        panel.accessoryView = allFilesAccessory(for: panel)
        panel.isAccessoryViewDisclosed = true
        guard await runPanel(panel) == .OK, let url = panel.url else { return nil }
        return url.path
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
            throw DomainError.validation("Document exceeds the 5 MiB upload limit")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= maximumBytes else {
            throw DomainError.validation("Document exceeds the 5 MiB upload limit")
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
        // lint:allow string-literal-compare a level of the runtime log
        case "error": logger.error("\(message, privacy: .public)")
        // lint:allow string-literal-compare a level of the runtime log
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

extension ShellController: RestorableScreens {
    func pauseForRestore() async {
        // A reload that started while the backup was opened ends first.
        await reloadTask?.value
        await pauseScreens()
    }

    func resumeAfterFailedRestore() async {
        localState.resume()
        shellModel.nativeSettings?.resumeAfterFailedRestore()
        await shellSettings.resumeAfterFailedRestore()
        shellModel.isReloadingGraph = false
    }

    func replaceAfterRestore() async { await replaceScreens() }

    func show(_ notice: ScreenNotice, lifetime: TimeInterval) {
        shellModel.notices.publish(notice, source: UUID(), lifetime: lifetime)
    }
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
            guard let self else { return NativePreUpdateBackupResult(success: false, error: AuthoredTexts.shown("Vision is closing")) }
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
        } catch {
            return NativePreUpdateBackupResult(success: false, error: error.localizedDescription)
        }
        switch await backupService.runPreUpdateBackup(destination: directory) {
        case .success: return NativePreUpdateBackupResult(success: true)
        case .failure(let failure):
            return NativePreUpdateBackupResult(success: false, error: failure.localizedDescription)
        }
    }
}
