import Foundation

extension NativeShellModel {
    /// What the menu bar shows for this shell. The window adds what only it knows.
    ///
    /// - Parameters:
    ///   - acceptsInput: no restore, reload or launch holds the shell.
    ///   - openDialogs: how many dialogs, sheets and alerts cover the page.
    ///   - isEditingText: a text field or editor has the keyboard focus.
    ///   - canPrint: the page on screen has a print layout ready.
    public func menuContext(
        acceptsInput: Bool, openDialogs: Int, isEditingText: Bool, canPrint: Bool
    ) -> MenuContext {
        let isShown: Bool
        switch detail {
        case .native, .notFound: isShown = true
        case .loading, .unavailable: isShown = false
        }
        var context = MenuContext()
        context.isReady = acceptsInput && isShown && onboarding?.isPresented != true
        context.isCovered =
            openDialogs > 0 || isPresentingNativeOverlay || leaveConfirmation != nil || isSettingsFrontmost
        context.isEditingText = isEditingText
        context.path = path
        context.themeMode = nativeSettings?.themeMode
        context.isSidebarVisible = isSidebarVisible
        context.hidesBalances = settings.hideBalances
        context.canGoBack = canGoBack || destination.drilldown != nil
        context.canGoForward = canGoForward
        context.canFind = frontmostCommands.canFind(level: openDialogs)
        context.canPrint = canPrint
        context.canCreateReport = canCreateReport
        context.canCheckForUpdates = updates.map { !$0.isChecking } ?? false
        if case .transactions = destination {
            context.transactionActions = transactions.menuActions
            context.selectionIsExcluded = transactions.commandSelectionIsExcluded
        }
        return context
    }

    /// The commands of the window with the keyboard.
    public var frontmostCommands: NativeCommandTargets { isSettingsFrontmost ? settingsCommands : commands }

    /// File › Create Report… works on the pages with a printed report.
    public var canCreateReport: Bool { reports != nil && destination.hasReport }

    /// File › Create Report…: the report dialog of the page on screen.
    public func createReport() {
        guard canCreateReport else { return }
        presentReportLink()
    }

    /// File › Back Up Now: a backup to the chosen folder, with its result as a notice. Without
    /// a folder yet, Settings › Backup opens to pick one.
    public func backUpNow() async {
        guard let settingsBackup, settingsBackup.isAvailable, !settingsBackup.backupRunning else { return }
        let paneIsShown = { [weak self] in self?.settingsSection == Self.backupSection }
        if !paneIsShown() { await settingsBackup.load() }
        guard !settingsBackup.backupDir.isEmpty else {
            openNativeSettings(section: Self.backupSection)
            return
        }
        let source = UUID()
        let notices = notices
        let earlier = settingsBackup.didNotice
        settingsBackup.didNotice = { notices.publish($0, source: source) }
        let running = notices.publish(
            ScreenNotice(id: 0, kind: .info, key: "settings.backup.running"), source: source,
            lifetime: Self.backupNoticeLifetime)
        await settingsBackup.runBackup()
        notices.dismiss(running)
        settingsBackup.didNotice = earlier
        if !paneIsShown() { settingsBackup.didDisappear() }
    }

    private static let backupSection = "backup"
    /// Longer than a backup takes: the notice goes when the backup ends.
    private static let backupNoticeLifetime: TimeInterval = 3600
}
