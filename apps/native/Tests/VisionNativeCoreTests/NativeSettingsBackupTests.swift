import Foundation
import Testing

@testable import VisionNativeCore

@Suite("Native settings backup host contracts and receipt scopes") @MainActor
struct NativeSettingsBackupTests {
    @Test func theOnboardingRestoreReadsNoBackupPreferences() async {
        let host = BackupDesktopFixture()
        let model = NativeSettingsBackupModel(service: host)
        model.activateRestoreOnly()
        model.activateRestoreOnly()
        await model.startRestore(file: "/synthetic/onboarding.visionbak")
        #expect(host.preferenceReads.isEmpty)
        #expect(host.restoreCalls.count == 1 && model.pendingRestoreFile == nil)
        #expect(!model.restoreRunning && model.notices.isEmpty)
    }
    @Test func unreadSettingsNeverPersistDefaultsAndLateReadCannotPublishAfterLeave() async throws {
        let host = BackupDesktopFixture()
        host.settingsFails = true
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        #expect(!model.loaded)
        model.setBackupOnQuit(true)
        await model.flushSettings()
        #expect(host.savedSettings.isEmpty)
        host.settingsFails = false
        model.didDisappear()
        host.pauseSettings = true
        let loading = Task { await model.load() }
        await host.waitForSettingsRead()
        model.didDisappear()
        host.releaseSettingsRead()
        await loading.value
        #expect(!model.loaded && model.backupDir.isEmpty)
        #expect(host.savedSettings.isEmpty)
    }
    @Test func pickerCancellationPreservesSelectionAndQuitWritesSerializeConcreteLatestValues() async throws {
        let host = BackupDesktopFixture()
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        await model.browseDirectory()
        #expect(model.backupDir == "/synthetic/backups")
        #expect(host.savedSettings.isEmpty)
        host.directoryPick = "/synthetic/chosen"
        await model.browseDirectory()
        await model.flushSettings()
        #expect(
            host.savedSettings.last == .init(backupDir: "/synthetic/chosen", backupOnQuit: false, backupDaily: false))
        host.pauseSave = true
        model.setBackupOnQuit(true)
        await host.waitForSave()
        model.setBackupOnQuit(false)
        host.releaseSave()
        await model.flushSettings()
        #expect(host.savedSettings.suffix(2).map(\.backupOnQuit) == [true, false])
        #expect(host.savedSettings.last?.backupDir == "/synthetic/chosen")
        model.setBackupDaily(true)
        await model.flushSettings()
        #expect(
            host.savedSettings.last
                == .init(backupDir: "/synthetic/chosen", backupOnQuit: false, backupDaily: true))
        host.filePick = "/synthetic/kept.visionbak"
        await model.selectRestoreFile()
        host.filePick = nil
        await model.selectRestoreFile()
        #expect(model.restoreFile == "/synthetic/kept.visionbak")
    }
    @Test func manualBackupHistoryTracksFailuresOnlyForTheCurrentFolder() async throws {
        let host = BackupDesktopFixture()
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        await model.runBackup()
        let completed = try #require(model.lastManualSuccess)
        host.backupFailure = BackupFailure("Synthetic failure")
        await model.runBackup()
        #expect(model.lastManualSuccess == completed)
        #expect(model.lastManualFailure != nil)
        host.directoryPick = "/synthetic/other"
        await model.browseDirectory()
        await model.flushSettings()
        #expect(model.lastManualSuccess == nil)
        #expect(model.lastManualFailure == nil)
    }

    @Test func aBackupReportsItsFileItsWarningAndTheCleanup() async throws {
        let host = BackupDesktopFixture()
        host.backupReceipt = .init(
            file: "/synthetic/result.visionbak", removedBackups: 2, warning: "Synthetic warning")
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        await model.runBackup()
        #expect(host.backupCalls == ["/synthetic/backups"])
        #expect(
            model.notices.map(\.key) == [
                "settings.backup.success", "Synthetic warning", "settings.backup.cleanupRemoved",
            ])
        #expect(model.notices.first?.variables["file"] == "/synthetic/result.visionbak")
        #expect(model.notices.last?.variables["count"] == "2")
        host.backupFailure = BackupFailure("Synthetic failure")
        await model.runBackup()
        #expect(model.notices.last?.key == "settings.backup.failed")
        #expect(model.notices.last?.detail == "Synthetic failure")
        #expect(!model.backupRunning)
    }
    @Test func encryptionStatusPrecedenceAndRawPassphraseSaveClearAndReminderMatchSource() async throws {
        let host = BackupDesktopFixture()
        host.encryption = .init(hasEnvPassphrase: true, hasStoredPassphrase: true, secureStorageAvailable: true)
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        #expect(model.passphraseStatusKey == "settings.backup.passphrase.statusEnv")
        await model.dismissReminder()
        #expect(!model.showsReminder)
        model.backupPassphrase = "  synthetic fixture password  "
        await model.savePassphrase()
        #expect(host.passphrases == ["  synthetic fixture password  "])
        #expect(model.backupPassphrase.isEmpty)
        #expect(model.showsReminder)
        #expect(host.reminderWrites == [true, false])
        await model.clearPassphrase()
        #expect(host.passphrases.last == "")
        #expect(model.notices.last?.key == "settings.backup.passphrase.cleared")
    }
    /// A23-6: the button asks first and offers nothing when no passphrase is saved.
    @Test func clearingTheSavedPassphraseAsksFirst() async throws {
        let host = BackupDesktopFixture()
        host.encryption = .init(hasEnvPassphrase: false, hasStoredPassphrase: true, secureStorageAvailable: true)
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        #expect(model.canClearPassphrase)
        model.requestClearPassphrase()
        #expect(model.isClearPassphrasePresented)
        #expect(host.passphrases.isEmpty)
        model.didDisappear()
        #expect(!model.isClearPassphrasePresented)
        host.encryption = .init(hasEnvPassphrase: false, hasStoredPassphrase: false, secureStorageAvailable: true)
        await model.load()
        model.requestClearPassphrase()
        #expect(!model.canClearPassphrase && !model.isClearPassphrasePresented)
    }
    @Test func sourceEcmascriptTrimClassifiesBomAndNelWithoutChangingPasswordBytes() async throws {
        let host = BackupDesktopFixture()
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        model.backupPassphrase = "\u{FEFF}"
        await model.savePassphrase()
        #expect(host.passphrases.last == "\u{FEFF}")
        #expect(model.notices.last?.key == "settings.backup.passphrase.cleared")
        model.backupPassphrase = "\u{0085}"
        await model.savePassphrase()
        #expect(host.passphrases.last == "\u{0085}")
        #expect(
            model.notices.suffix(2).map(\.key) == [
                "settings.backup.passphrase.saved", "settings.backup.passphrase.reminderTitle",
            ])
    }
    @Test func unavailableOrFailedPassphraseReceiptKeepsDraftAndUnknownStatusDisablesWrites() async throws {
        let host = BackupDesktopFixture()
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        model.backupPassphrase = "synthetic unsaved"
        host.passphraseReceipt = .init(success: false, available: true, error: "Synthetic failure")
        await model.savePassphrase()
        #expect(model.backupPassphrase == "synthetic unsaved")
        #expect(model.notices.last?.key == "settings.backup.passphrase.saveFailed")
        host.passphraseReceipt = nil
        await model.savePassphrase()
        #expect(model.notices.last?.key == "settings.backup.passphrase.unavailable")
        model.didDisappear()
        host.encryption = nil
        await model.load()
        let writes = host.passphrases.count
        await model.clearPassphrase()
        #expect(host.passphrases.count == writes)
        #expect(model.passphraseStatusKey == "settings.backup.passphrase.statusUnknown")
    }
    @Test func lateReminderReadCannotUndoUserDismissal() async throws {
        let host = BackupDesktopFixture()
        host.pauseReminder = true
        let model = NativeSettingsBackupModel(service: host)
        let loading = Task { await model.load() }
        await host.waitForReminderRead()
        await model.dismissReminder()
        host.releaseReminderRead()
        await loading.value
        #expect(model.reminderDismissed)
        #expect(host.reminderWrites == [true])
    }
    @Test func restoreConfirmationCancellationNeverCallsProbeOrRestoreAndRetainsPickedFile() async throws {
        let host = BackupDesktopFixture()
        host.filePick = "/synthetic/picked.enc"
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        await model.selectRestoreFile()
        model.requestRestoreConfirmation()
        model.cancelRestoreConfirmation()
        await model.confirmRestore()
        #expect(host.probedFiles.isEmpty && host.restoreCalls.isEmpty)
        #expect(model.restoreFile == "/synthetic/picked.enc")
    }
    @Test func anEncryptedBackupAsksForItsPassphraseUntilOneOpensIt() async throws {
        let host = BackupDesktopFixture()
        host.encrypted = true
        host.restoreFailures = [BackupPassphrase.invalid, nil]
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        await model.startRestore(file: "/synthetic/restored.enc")
        #expect(model.restorePassphrasePresented && host.restoreCalls.isEmpty)
        model.restorePassphrase = "wrong fixture"
        await model.submitRestorePassphrase()
        #expect(model.restorePassphrasePresented && model.restorePassphrase.isEmpty)
        #expect(model.notices.last?.key == "settings.restore.passphraseInvalid")
        model.restorePassphrase = "correct fixture"
        await model.submitRestorePassphrase()
        #expect(host.restoreCalls.map(\.passphrase) == ["wrong fixture", "correct fixture"])
        #expect(!model.restorePassphrasePresented && !model.restoreRunning)
    }
    @Test func aFileThatOnlyTurnsOutEncryptedStillAsksForItsPassphrase() async throws {
        let host = BackupDesktopFixture()
        host.probeFails = true
        host.restoreFailures = [BackupPassphrase.required]
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        await model.startRestore(file: "/synthetic/defensive.enc")
        #expect(host.restoreCalls.count == 1)
        #expect(model.pendingRestoreFile == "/synthetic/defensive.enc")
        #expect(model.notices.isEmpty)
        model.cancelRestorePassphrase()
        #expect(!model.restoreRunning && !model.restorePassphrasePresented)
    }
    @Test func aFailedRestoreSaysWhyAndCanBeTriedAgain() async throws {
        let host = BackupDesktopFixture()
        host.restoreFailures = [
            BackupFailure("Synthetic schema is newer", reason: .newerVersion), BackupFailure("Synthetic failure"), nil,
        ]
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        await model.startRestore(file: "/synthetic/newer.visionbak")
        let notice = try #require(model.notices.last)
        #expect(notice.key == "settings.restore.schemaMismatch")
        #expect(notice.detail == "Synthetic schema is newer")
        #expect(NativeSettingsBackupNotice.lifetime(notice) == 12)
        #expect(!model.restoreRunning)
        await model.startRestore(file: "/synthetic/broken.visionbak")
        #expect(model.notices.last?.key == "settings.restore.failed")
        #expect(model.notices.last?.detail == "Synthetic failure")
        let shown = model.notices.count
        await model.startRestore(file: "/synthetic/good.visionbak")
        #expect(host.restoreCalls.count == 3 && model.notices.count == shown)
    }
    @Test func aRestoreThatEndsLateLeavesTheNewPromptAlone() async throws {
        let host = BackupDesktopFixture()
        host.pauseRestore = true
        let model = NativeSettingsBackupModel(service: host)
        await model.load()
        let restoring = Task { await model.startRestore(file: "/synthetic/old.visionbak") }
        await host.waitForRestore()
        model.didDisappear()
        await model.load()
        host.encrypted = true
        await model.startRestore(file: "/synthetic/new.enc")
        model.restorePassphrase = "new pending fixture"
        host.releaseRestore()
        await restoring.value
        #expect(model.pendingRestoreFile == "/synthetic/new.enc")
        #expect(model.restorePassphrase == "new pending fixture" && model.restoreRunning)
    }
    @Test func noticesDescribeThemselvesInTheLanguageOfTheInterface() throws {
        let strings = BackupFixtureStrings()
        let saved = ScreenNotice(
            id: 1, kind: .success, key: "settings.backup.success", variables: ["file": "synthetic.enc"])
        #expect(
            NativeSettingsBackupNotice.detail(saved, strings: strings)
                == "settings.backup.successDesc|file=synthetic.enc")
        #expect(NativeSettingsBackupNotice.lifetime(saved) == 4)
        #expect(
            NativeSettingsBackupNotice.lifetime(
                .init(id: 2, kind: .info, key: "settings.backup.passphrase.reminderTitle")) == 10)
        let failed = ScreenNotice(id: 3, kind: .error, key: "settings.restore.failed", detail: "Synthetic failure")
        #expect(NativeSettingsBackupNotice.detail(failed, strings: strings) == "Synthetic failure")
    }
    @Test func aboutUsesSourceIdentityLinksAndRestartReloadSurvivesClosingSettings() async throws {
        let host = BackupDesktopFixture()
        let model = NativeSettingsAboutModel(service: host, version: "synthetic.1", reloadDelay: .milliseconds(1))
        #expect(model.appName == "Vision" && model.license == "AGPL-3.0-only")
        #expect(
            [NativeSettingsAboutModel.repositoryURL, NativeSettingsAboutModel.documentationURL].map(\.absoluteString) == [
                "https://github.com/EraPartner/Vision", "https://github.com/EraPartner/Vision/tree/main/docs",
            ])
        var restartCalls = 0
        model.onRestartOnboarding = { restartCalls += 1 }
        await model.restartOnboarding()
        #expect(restartCalls == 1)
        #expect(model.notices.last?.key == "settings.app.onboardingRestarted")
        for _ in 0..<1000 {
            if host.reloads == 1 { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect(host.reloads == 1)
    }
}
private struct BackupFixtureStrings: Localizing {
    let language: NativeLanguage = .en
    func t(_ key: String, _ variables: [String: String]) -> String {
        key + variables.keys.sorted().map { "|" + $0 + "=" + variables[$0]! }.joined()
    }
}
@MainActor private final class BackupDesktopFixture: NativeSettingsDesktopService {
    var preferenceReads: [String] = []
    var isAvailable = true
    var settings = BackupSettingsValue(backupDir: "/synthetic/backups", backupOnQuit: false)
    var settingsFails = false
    var savedSettings: [BackupSettingsValue] = []
    var directoryPick: String?
    var filePick: String?
    var encryption: PassphraseStatus? = .init(
        hasEnvPassphrase: false, hasStoredPassphrase: false, secureStorageAvailable: true)
    var passphraseReceipt: PassphraseUpdateResult? = .init(success: true, available: true)
    var passphrases: [String] = []
    var backupReceipt = BackupReceipt(file: "synthetic.visionbak")
    var backupFailure: BackupFailure?
    var backupCalls: [String] = []
    var encrypted = false
    var probeFails = false
    var probedFiles: [String] = []
    /// What the next restores end with; `nil` is a success, as is a restore past the end.
    var restoreFailures: [BackupFailure?] = []
    var restoreCalls: [(file: String, passphrase: String?)] = []
    var reloads = 0
    var reminderDismissed = false
    var reminderWrites: [Bool] = []
    var pauseSettings = false
    var pauseReminder = false
    var pauseSave = false
    var pauseRestore = false
    private var settingsGate: CheckedContinuation<Void, Never>?
    private var settingsWaiter: CheckedContinuation<Void, Never>?
    private var reminderGate: CheckedContinuation<Void, Never>?
    private var reminderWaiter: CheckedContinuation<Void, Never>?
    private var saveGate: CheckedContinuation<Void, Never>?
    private var saveWaiter: CheckedContinuation<Void, Never>?
    private var restoreGate: CheckedContinuation<Void, Never>?
    private var restoreWaiter: CheckedContinuation<Void, Never>?
    func waitForSettingsRead() async {
        if settingsGate == nil { await withCheckedContinuation { settingsWaiter = $0 } }
    }
    func releaseSettingsRead() {
        settingsGate?.resume()
        settingsGate = nil
    }
    func waitForReminderRead() async {
        if reminderGate == nil { await withCheckedContinuation { reminderWaiter = $0 } }
    }
    func releaseReminderRead() {
        reminderGate?.resume()
        reminderGate = nil
    }
    func waitForSave() async { if saveGate == nil { await withCheckedContinuation { saveWaiter = $0 } } }
    func releaseSave() {
        saveGate?.resume()
        saveGate = nil
    }
    func waitForRestore() async { if restoreGate == nil { await withCheckedContinuation { restoreWaiter = $0 } } }
    func releaseRestore() {
        restoreGate?.resume()
        restoreGate = nil
    }
    func loadBackupSettings() async throws -> BackupSettingsValue {
        preferenceReads.append("settings")
        let snapshot = settings
        if pauseSettings {
            pauseSettings = false
            await withCheckedContinuation {
                settingsGate = $0
                settingsWaiter?.resume()
                settingsWaiter = nil
            }
        }
        if settingsFails { throw DomainError.unavailable("Synthetic settings failure") }
        return snapshot
    }
    func saveBackupSettings(_ settings: BackupSettingsValue) async throws {
        savedSettings.append(settings)
        if pauseSave {
            pauseSave = false
            await withCheckedContinuation {
                saveGate = $0
                saveWaiter?.resume()
                saveWaiter = nil
            }
        }
        self.settings = settings
    }
    func selectBackupDirectory() async throws -> String? { directoryPick }
    func selectBackupFile() async throws -> String? { filePick }
    func backupEncryptionStatus() async throws -> PassphraseStatus? {
        preferenceReads.append("status")
        return encryption
    }
    func setBackupPassphrase(_ passphrase: String) async throws -> PassphraseUpdateResult? {
        passphrases.append(passphrase)
        return passphraseReceipt
    }
    func runBackup(directory: String) async throws(BackupFailure) -> BackupReceipt {
        backupCalls.append(directory)
        if let backupFailure { throw backupFailure }
        return backupReceipt
    }
    func isBackupEncrypted(path: String) async throws -> Bool {
        probedFiles.append(path)
        if probeFails { throw DomainError.unavailable("Synthetic probe failure") }
        return encrypted
    }
    func restoreBackup(path: String, passphrase: String?) async throws(BackupFailure) {
        restoreCalls.append((path, passphrase))
        let failure = restoreFailures.isEmpty ? nil : restoreFailures.removeFirst()
        if pauseRestore {
            pauseRestore = false
            await withCheckedContinuation {
                restoreGate = $0
                restoreWaiter?.resume()
                restoreWaiter = nil
            }
        }
        if let failure { throw failure }
    }
    func reloadScreens() async throws { reloads += 1 }
    func readBackupReminder() async throws -> Bool {
        preferenceReads.append("reminder")
        let snapshot = reminderDismissed
        if pauseReminder {
            pauseReminder = false
            await withCheckedContinuation {
                reminderGate = $0
                reminderWaiter?.resume()
                reminderWaiter = nil
            }
        }
        return snapshot
    }
    func writeBackupReminder(dismissed: Bool) async throws {
        reminderWrites.append(dismissed)
        reminderDismissed = dismissed
    }
}
