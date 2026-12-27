import Foundation

/// Where backups go, and whether quitting and each day make one.
public struct BackupSettingsValue: Equatable, Sendable {
    public var backupDir: String
    public var backupOnQuit: Bool
    /// Once a day while the app stays open. A setting saved before it existed follows `backupOnQuit`.
    public var backupDaily: Bool { dailyChoice ?? backupOnQuit }
    let dailyChoice: Bool?

    public init(backupDir: String, backupOnQuit: Bool, backupDaily: Bool? = nil) {
        self.backupDir = backupDir
        self.backupOnQuit = backupOnQuit
        dailyChoice = backupDaily
    }

    /// The stored setting; nil when the database holds none.
    init?(_ stored: TaxValue) {
        guard case .object = stored else { return nil }
        self.init(
            backupDir: stored["backupDir"]?.stringValue ?? "", backupOnQuit: stored["backupOnQuit"]?.boolValue == true,
            backupDaily: stored["backupDaily"]?.boolValue)
    }

    /// The copy in `settings.json`.
    public init(mirror: [String: JSONValue]) {
        self.init(
            backupDir: mirror["backupDir"]?.stringValue ?? "", backupOnQuit: mirror["backupOnQuit"] == .bool(true),
            backupDaily: mirror["backupDaily"]?.boolValue)
    }
}

/// The backup settings. The database holds them, and `settings.json` keeps a copy for a quit that
/// can no longer read the database. The caller passes no service or persistence while the backend
/// is not running.
public enum BackupSettings: Sendable {
    public static let key = SettingKey.backupSettings

    /// `resolveBackupSettingsWithDefaults`: the configured directory, else the iCloud Drive
    /// default (`defaultDirectory`, empty when iCloud Drive is absent). With a configured
    /// directory the toggle is the stored one; with only the default it is on.
    public static func resolved(_ stored: BackupSettingsValue?, defaultDirectory: String = "") -> BackupSettingsValue {
        let configured = (stored?.backupDir ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard configured.isEmpty else {
            return BackupSettingsValue(
                backupDir: configured, backupOnQuit: stored?.backupOnQuit == true, backupDaily: stored?.dailyChoice)
        }
        return BackupSettingsValue(
            backupDir: defaultDirectory, backupOnQuit: !defaultDirectory.isEmpty, backupDaily: stored?.dailyChoice)
    }

    /// The settings a quit backs up with, not resolved: the database's, else the copy.
    public static func storedForQuit(
        service: (any NativeSettingsService)?, mirror: @Sendable () async -> [String: JSONValue]
    ) async -> BackupSettingsValue {
        if let record = try? await service?.readNativeSetting(key), let stored = BackupSettingsValue(record.value) {
            return stored
        }
        return BackupSettingsValue(mirror: await mirror())
    }

    /// The database's settings, which also refresh the copy as they are stored; else the copy.
    public static func load(
        from persistence: NativeSettingsPersistence?, mirror: @Sendable (BackupSettingsValue) async -> Void,
        fallback: @Sendable () async -> [String: JSONValue], defaultDirectory: String = ""
    ) async -> BackupSettingsValue {
        if let record = try? await persistence?.read(key), let stored = BackupSettingsValue(record.value) {
            await mirror(stored)
            return resolved(stored, defaultDirectory: defaultDirectory)
        }
        return resolved(BackupSettingsValue(mirror: await fallback()), defaultDirectory: defaultDirectory)
    }

    public static func save(
        _ settings: BackupSettingsValue, to persistence: NativeSettingsPersistence?,
        mirror: @Sendable (BackupSettingsValue) async throws -> Void
    ) async throws {
        guard let persistence else { throw DomainError.notReady }
        _ = try await persistence.save(
            key,
            value: .object([
                "backupDir": .string(settings.backupDir), "backupOnQuit": .bool(settings.backupOnQuit),
                "backupDaily": .bool(settings.backupDaily),
            ]))
        try await mirror(settings)
    }
}
