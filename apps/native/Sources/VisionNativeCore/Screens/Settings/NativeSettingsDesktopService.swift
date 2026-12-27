public import Foundation

/// What the settings and the onboarding ask of the app around them. A cancelled picker is nil.
@MainActor public protocol NativeSettingsDesktopService {
    var isAvailable: Bool { get }
    func loadBackupSettings() async throws -> BackupSettingsValue
    func saveBackupSettings(_ settings: BackupSettingsValue) async throws
    func selectBackupDirectory() async throws -> String?
    func selectBackupFile() async throws -> String?
    func backupEncryptionStatus() async throws -> PassphraseStatus?
    func setBackupPassphrase(_ passphrase: String) async throws -> PassphraseUpdateResult?
    /// The database, the attachments and this Mac's settings.
    func runBackup(directory: String) async throws(BackupFailure) -> BackupReceipt
    func isBackupEncrypted(path: String) async throws -> Bool
    /// Returns with new screens in place of the ones that asked (`RestoreCoordinator`).
    func restoreBackup(path: String, passphrase: String?) async throws(BackupFailure)
    func reloadScreens() async throws
    func readBackupReminder() async throws -> Bool
    func writeBackupReminder(dismissed: Bool) async throws
}
@MainActor public struct NativeSettingsDesktopCallbacks: NativeSettingsDesktopService, Sendable {
    public let isAvailable: Bool
    private let readSettings: () async throws -> BackupSettingsValue
    private let writeSettings: (BackupSettingsValue) async throws -> Void
    private let chooseDirectory: () async throws -> String?
    private let chooseFile: () async throws -> String?
    private let readEncryption: () async throws -> PassphraseStatus?
    private let writePassphrase: (String) async throws -> PassphraseUpdateResult?
    private let backup: (String) async throws(BackupFailure) -> BackupReceipt
    private let encrypted: (String) async throws -> Bool
    private let restore: (String, String?) async throws(BackupFailure) -> Void
    private let reload: () async throws -> Void
    private let readReminder: () async throws -> Bool
    private let writeReminder: (Bool) async throws -> Void
    public init(
        isAvailable: Bool = true,
        loadBackupSettings: @escaping () async throws -> BackupSettingsValue,
        saveBackupSettings: @escaping (BackupSettingsValue) async throws -> Void,
        selectBackupDirectory: @escaping () async throws -> String?,
        selectBackupFile: @escaping () async throws -> String?,
        backupEncryptionStatus: @escaping () async throws -> PassphraseStatus?,
        setBackupPassphrase: @escaping (String) async throws -> PassphraseUpdateResult?,
        runBackup: @escaping (String) async throws(BackupFailure) -> BackupReceipt,
        isBackupEncrypted: @escaping (String) async throws -> Bool,
        restoreBackup: @escaping (String, String?) async throws(BackupFailure) -> Void,
        reloadScreens: @escaping () async throws -> Void,
        readBackupReminder: @escaping () async throws -> Bool,
        writeBackupReminder: @escaping (Bool) async throws -> Void
    ) {
        self.isAvailable = isAvailable
        readSettings = loadBackupSettings
        writeSettings = saveBackupSettings
        chooseDirectory = selectBackupDirectory
        chooseFile = selectBackupFile
        readEncryption = backupEncryptionStatus
        writePassphrase = setBackupPassphrase
        backup = runBackup
        encrypted = isBackupEncrypted
        restore = restoreBackup
        reload = reloadScreens
        readReminder = readBackupReminder
        writeReminder = writeBackupReminder
    }
    public func loadBackupSettings() async throws -> BackupSettingsValue { try await readSettings() }
    public func saveBackupSettings(_ settings: BackupSettingsValue) async throws { try await writeSettings(settings) }
    public func selectBackupDirectory() async throws -> String? { try await chooseDirectory() }
    public func selectBackupFile() async throws -> String? { try await chooseFile() }
    public func backupEncryptionStatus() async throws -> PassphraseStatus? { try await readEncryption() }
    public func setBackupPassphrase(_ passphrase: String) async throws -> PassphraseUpdateResult? {
        try await writePassphrase(passphrase)
    }
    public func runBackup(directory: String) async throws(BackupFailure) -> BackupReceipt {
        try await backup(directory)
    }
    public func isBackupEncrypted(path: String) async throws -> Bool { try await encrypted(path) }
    public func restoreBackup(path: String, passphrase: String?) async throws(BackupFailure) {
        try await restore(path, passphrase)
    }
    public func reloadScreens() async throws { try await reload() }
    public func readBackupReminder() async throws -> Bool { try await readReminder() }
    public func writeBackupReminder(dismissed: Bool) async throws { try await writeReminder(dismissed) }
}

public enum NativeSettingsBackupNotice: Sendable {
    public static func lifetime(_ notice: ScreenNotice) -> TimeInterval {
        switch NativeTextKey(rawValue: notice.key) {
        case .settingsBackupPassphraseReminderTitle: return 10
        case .settingsRestoreSchemaMismatch: return 12
        default: return 4  // lint:allow switch-default the texts of the app
        }
    }
    public static func duration(_ notice: ScreenNotice) -> Duration { .seconds(lifetime(notice)) }
    public static func detail(_ notice: ScreenNotice, strings: any Localizing) -> String? {
        switch NativeTextKey(rawValue: notice.key) {
        case .settingsBackupSuccess: return strings.t(.settingsBackupSuccessDesc, notice.variables)
        case .settingsBackupPassphraseReminderTitle: return strings.t(.settingsBackupPassphraseReminderDesc)
        default: return notice.detail  // lint:allow switch-default the texts of the app
        }
    }
}
