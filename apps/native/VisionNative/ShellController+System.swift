import AppKit
import CoreSpotlight
import VisionNativeCore
import VisionNativeUI

/// Where the rest of macOS meets the app (ADR-294): payment reminders, Spotlight, the Services
/// menu, and the page on screen as a user activity.
extension ShellController {
    static let pageActivityType = (Bundle.main.bundleIdentifier ?? "com.vaultvoyager.vision-native") + ".page"
    private static let linkKey = "link"

    /// The settings or the data behind the reminders and the index may have changed.
    func updateSystemIntegration() {
        updatePaymentReminders()
        updateSpotlight()
        guard shellModel.settingsLoaded else { return }
        menuBarItem.setShown(shellModel.settings.menuBarItem)
    }

    /// `app_settings` changed. The first ones a launch loads are used once the shell is ready.
    func systemSettingsDidChange(_ settings: NativeAppSettings) {
        let previous = systemSettings
        systemSettings = settings
        if let previous, previous != settings { updateSystemIntegration() }
    }

    /// A result the user waited for came while another app was in front.
    func workDidFinish(_ work: FinishedWork) {
        guard !NSApp.isActive else { return }
        NSApp.requestUserAttention(.informationalRequest)
        notifier.announce(work, text: strings.t(work.textKey))
    }

    /// While another app is in front, notices wait. News that brought the user back is old then.
    func activationDidChange(isActive: Bool) {
        shellModel.notices.setHeld(.away, !isActive)
        if isActive { notifier.clearFinishedWork() }
    }

    func updateSpotlight() {
        guard shellModel.settingsLoaded else { return }
        spotlight.update(isOn: shellModel.settings.spotlightIndex, strings: strings)
    }

    func updatePaymentReminders() {
        guard shellModel.settingsLoaded else { return }
        let settings = shellModel.settings
        guard settings.paymentReminders != .off else {
            notifier.schedule([], strings: strings, keepsSnoozed: false)
            return
        }
        reminderUpdate?.cancel()
        let catalog = shellModel.strings
        // lint:allow fire-and-forget-task held, and cancelled by the next update
        reminderUpdate = Task { [weak self] in
            let window = PaymentReminders.window(now: Date(), timeZone: .current)
            guard
                let payments = try? await Self.shellService().notificationUpcoming(
                    start: window.start, end: window.end), let self, !Task.isCancelled
            else { return }
            let reminders = PaymentReminders.plan(
                payments, settings: settings, strings: catalog, now: Date(), timeZone: .current)
            self.notifier.schedule(reminders, strings: self.strings, keepsSnoozed: true)
        }
    }

    // MARK: - A narrow window

    /// Folds the sidebar to its icons in a window tiled to half of a small screen.
    func fitSidebar(of model: NativeShellModel) {
        guard let window,
            let visible = narrowSidebar.change(width: window.frame.width, isVisible: model.isSidebarVisible)
        else { return }
        model.fitSidebar(visible: visible)
    }

    /// The sidebar was opened by hand in a narrow window, which grows for it, as Finder's does.
    func makeRoomForSidebar() {
        guard let window, !window.styleMask.contains(.fullScreen),
            window.frame.width < NarrowWindowSidebar.openWidth, let area = window.screen?.visibleFrame
        else { return }
        var frame = window.frame
        frame.size.width = NarrowWindowSidebar.openWidth
        window.setFrame(WindowFrame.clamp(frame, to: area), display: true)
    }

    // MARK: - Swipes and side buttons

    func canTurnPage(_ side: PageSwipeView.Side) -> Bool {
        window?.attachedSheet == nil && !AppLock.shared.isLocked
            && ApplicationMenu.state(of: side.command, in: menuContext).isEnabled
    }

    // MARK: - Focus

    /// Vision's Focus filter went on or off. A reminder on the lock screen follows it.
    func focusDidChange(hidesBalances: Bool) {
        guard shellModel.isFocusHidingBalances != hidesBalances else { return }
        shellModel.setFocusHidesBalances(hidesBalances)
        updatePaymentReminders()
    }

    /// The Focus that was on before Vision started. Without one macOS throws and nothing changes.
    func readFocusFilter() {
        // lint:allow fire-and-forget-task one read at launch, and nothing waits for it
        Task { [weak self] in
            guard let filter = try? await HideBalancesFocusFilter.current else { return }
            self?.focusDidChange(hidesBalances: filter.hidesBalances)
        }
    }

    // MARK: - The menu bar icon

    var appDisplayName: String { Self.appName }

    func menuBarMenu() -> NSMenu {
        menuController.makeMenu(
            title: "",
            entries: MenuBarMenu.entries(
                appName: Self.appName, strings: shellModel.strings,
                payments: shellModel.shellNotifications?.upcoming.upcoming, settings: shellModel.settings,
                isLocked: AppLock.shared.isLocked || !menuContext.isReady, now: Date(), calendar: PlannedDates.local))
    }

    /// `true` when the menu may have something new to show.
    func refreshUpcomingPayments() async -> Bool {
        guard !AppLock.shared.isLocked, let upcoming = shellModel.shellNotifications?.upcoming else { return false }
        await upcoming.refreshIfStale()
        return true
    }

    func menuBarItemWasRemoved() {
        guard shellModel.settings.menuBarItem else { return }
        shellModel.nativeSettings?.updateApp(["menuBarItem": .bool(false)])
    }

    // MARK: - The page on screen

    /// Names the page for the Window menu, Mission Control and VoiceOver, and as a user activity
    /// for Siri ("remind me about this") and Quick Note links. The activity never leaves this Mac:
    /// no Handoff, no search, no public index.
    func updateShownPage() {
        guard let window else { return }
        let link = DestinationURL.encode(shellModel.link)
        let title = NavigationRegistry.matchItem(path: shellModel.path).map { strings.t($0.titleKey) } ?? Self.appName
        let activity = NSUserActivity(activityType: Self.pageActivityType)
        activity.title = title
        activity.userInfo = [Self.linkKey: link]
        activity.requiredUserInfoKeys = [Self.linkKey]
        activity.targetContentIdentifier = link
        activity.isEligibleForHandoff = false
        activity.isEligibleForSearch = false
        activity.isEligibleForPublicIndexing = false
        window.title = title
        window.userActivity = activity
        activity.becomeCurrent()
        windowToolbar.validate()
    }

    /// A Spotlight result or a page activity: both carry a link the app wrote itself.
    func open(_ activity: NSUserActivity) -> Bool {
        let link: String?
        switch activity.activityType {
        case CSSearchableItemActionType:
            link = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String
        case Self.pageActivityType:
            link = activity.userInfo?[Self.linkKey] as? String
        default:  // lint:allow switch-default activity types are strings
            link = nil
        }
        guard let link, DestinationURL.decode(link) != nil else { return false }
        return openLink(link)
    }

    /// Opens an in-app link and brings the window forward. Before the shell is ready the link waits.
    @discardableResult func openLink(_ link: String) -> Bool {
        showWindow()
        return shellModel.acceptNativeMenuAction(.navigate(link))
    }

    // MARK: - Services

    /// Services › Search in Vision, for text selected in any app.
    @objc(searchInVision:userData:error:)
    func searchInVision(
        _ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty
        else { return }
        searchTransactions(text)
    }

    /// Services › New Transaction in Vision, for pictures and PDFs selected in Finder.
    @objc(newTransactionInVision:userData:error:)
    func newTransactionInVision(
        _ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        let files = AttachmentIntake.files(on: pasteboard, name: strings.t(.txPagePastedFile))
        guard !files.isEmpty else { return }
        showWindow()
        shellModel.newTransaction(from: files)
    }

    /// The Transactions list searched for `text`.
    func searchTransactions(_ text: String) {
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        openLink(DestinationURL.encode(.init(.transactions(.init(search: String(words.prefix(200)))))))
    }
}

// MARK: - Shortcuts

extension ShellController {
    /// A shortcut can start Vision. It waits until the database and the settings are there.
    func waitUntilReady() async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while !menuContext.isReady || !shellModel.settingsLoaded {
            guard ContinuousClock.now < deadline else { throw VisionIntentError.notReady }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    /// A locked Vision tells a shortcut nothing and changes nothing for it.
    func waitUntilUnlocked() async throws {
        try await waitUntilReady()
        guard !AppLock.shared.isLocked else { throw VisionIntentError.locked }
    }

    func accountsForIntents() async throws -> [OpenAPI.Account] {
        try await waitUntilUnlocked()
        return try await Self.pickerService(client: apiClient).accounts()
    }

    /// The active payees whose name holds `text`; the first ones by name without a text.
    func payeesForIntents(matching text: String) async throws -> [OpenAPI.Recipient] {
        try await waitUntilUnlocked()
        let search = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = try await Self.pickerService(client: apiClient)
            .recipients(search: search.isEmpty ? nil : search, limit: 50)
        return found.filter(\.isActive)
    }

    func payeesForIntents(_ ids: [RecipientID]) async throws -> [OpenAPI.Recipient] {
        try await waitUntilUnlocked()
        let pickers = Self.pickerService(client: apiClient)
        var found: [OpenAPI.Recipient] = []
        // A payee that is gone is left out; the shortcut then asks for another one.
        for id in ids { if let payee = try? await pickers.recipient(id: id) { found.append(payee) } }
        return found
    }
}

extension PageSwipeView.Side {
    var command: MenuCommand {
        switch self {
        case .back: .back
        case .forward: .forward
        }
    }
}
