public import Foundation

/// The screens a restore runs under: the app's window, or a test's.
@MainActor public protocol RestorableScreens: AnyObject {
    /// The screens take no more input, and every write they accepted is done.
    func pauseForRestore() async
    /// The data did not change: the same screens go on.
    func resumeAfterFailedRestore() async
    /// New screens over the restored data; the old ones read and write nothing any more.
    func replaceAfterRestore() async
    /// Shown on the screens that are there now.
    func show(_ notice: ScreenNotice, lifetime: TimeInterval)
}

/// One restore, from the chosen file to the screens over its data, as one sequence:
///
/// 1. `BackupService` opens the file and checks it. A wrong passphrase ends here, and the screens
///    never notice.
/// 2. The screens pause, and the database and the attachments change.
/// 3. The settings this Mac keeps outside the database follow. A restore from the onboarding also
///    ends the onboarding.
/// 4. New screens take over and say what happened.
///
/// A failure in step 2 leaves the old data and the same screens. After it the data is the
/// backup's, so the new screens come in any case; what went wrong in step 3 is a notice on them.
@MainActor public final class RestoreCoordinator: Sendable {
    private let backups: BackupService
    private let settings: any NativeSettingsService
    private let strings: @MainActor () -> any Localizing
    private weak var screens: (any RestorableScreens)?
    private var hasPaused = false
    public private(set) var isRunning = false

    public init(
        backups: BackupService, settings: any NativeSettingsService, screens: any RestorableScreens,
        strings: @escaping @MainActor () -> any Localizing
    ) {
        self.backups = backups
        self.settings = settings
        self.screens = screens
        self.strings = strings
    }

    public func restore(
        path: String, passphrase: String?, localState: NativeShellStorage, endsOnboarding: Bool
    ) async throws(BackupFailure) {
        guard !isRunning else { throw BackupFailure("A restore is already in progress") }
        isRunning = true
        hasPaused = false
        defer { isRunning = false }
        let restored: RestoredBackup
        do {
            restored = try await backups.restore(path: path, passphrase: passphrase) { await self.pauseScreens() }
        } catch {
            if hasPaused { await screens?.resumeAfterFailedRestore() }
            throw error
        }
        var notices = [
            ScreenNotice(
                id: 1, kind: .success, key: "settings.restore.success",
                detail: strings().t(
                    .settingsRestoreSuccessDesc, ["file": PathUtilities.basename(restored.file)]))
        ]
        if let state = restored.localState, !(await localState.restore(state)) {
            notices.append(ScreenNotice(id: 2, kind: .error, key: "settings.restore.localStateFailed"))
        }
        if endsOnboarding, !(await endOnboarding(localState)) {
            notices.append(ScreenNotice(id: 3, kind: .error, key: "onboarding.persist.failed"))
        }
        await screens?.replaceAfterRestore()
        for notice in notices { screens?.show(notice, lifetime: 8) }
    }

    private func pauseScreens() async {
        hasPaused = true
        await screens?.pauseForRestore()
    }

    /// Whoever restores a backup has data, whatever the backup says about the onboarding.
    private func endOnboarding(_ localState: NativeShellStorage) async -> Bool {
        let persistence = NativeSettingsPersistence(service: settings)
        do {
            let stored = try await persistence.read(.onboardingComplete)
            if stored.value != .bool(true) { _ = try await persistence.save(.onboardingComplete, value: .bool(true)) }
        } catch {
            return false
        }
        // A draft that stays is overwritten by the next onboarding.
        await DiagnosticLog.shared.attempt("clear the onboarding draft") {
            try await localState.setText(nil, for: .onboardingDraft)
        }
        return true
    }
}
