import Foundation
import Testing

@testable import VisionNativeCore

/// The settings table with one writer: a save must name the value it replaces.
private actor SettingsTable: NativeSettingsService {
    private var values: [String: TaxValue]
    private(set) var saves = 0

    init(_ values: [String: TaxValue] = [:]) { self.values = values }

    private func baseline(_ key: SettingKey) -> TaxValue {
        guard let value = values[key.rawValue] else { return .object(["exists": .bool(false)]) }
        return .object(["exists": .bool(true), "value": value])
    }

    func value(_ key: SettingKey) -> TaxValue? { values[key.rawValue] }

    func readNativeSettings() async throws -> NativeSettingsSnapshot { .init(settings: values, expected: [:]) }

    func readNativeSetting(_ key: SettingKey) async throws -> NativeSettingsRecord {
        .init(key: key.rawValue, value: values[key.rawValue] ?? .null, expected: baseline(key))
    }

    func saveNativeSetting(_ key: SettingKey, value: TaxValue, expected: TaxValue) async throws
        -> NativeSettingsRecord
    {
        saves += 1
        guard expected == baseline(key) else { throw DomainError.conflict("Setting changed since it was loaded") }
        values[key.rawValue] = value
        return .init(key: key.rawValue, value: value, expected: baseline(key))
    }

    func nativeSettingsCategories() async throws -> [OpenAPI.CategoryNode] { [] }
    func nativeSettingsRecipients() async throws -> [OpenAPI.Recipient] { [] }
}

private actor MirrorRecorder {
    var values: [BackupSettingsValue] = []
    func record(_ value: BackupSettingsValue) { values.append(value) }
}

@Suite struct BackupSettingsTests {
    private static func stored(_ directory: String, onQuit: Bool) -> [String: TaxValue] {
        ["backup_settings": .object(["backupDir": .string(directory), "backupOnQuit": .bool(onQuit)])]
    }

    @Test func loadReadsTheDatabaseAndKeepsTheCopyAsStored() async {
        let table = SettingsTable(Self.stored("  /Volumes/B  ", onQuit: true))
        let mirror = MirrorRecorder()
        let settings = await BackupSettings.load(
            from: NativeSettingsPersistence(service: table), mirror: { await mirror.record($0) }, fallback: { [:] })
        #expect(settings == BackupSettingsValue(backupDir: "/Volumes/B", backupOnQuit: true))
        #expect(await mirror.values == [BackupSettingsValue(backupDir: "  /Volumes/B  ", backupOnQuit: true)])
    }

    /// The backend is not running, or the database holds no setting yet.
    @Test(arguments: [nil, SettingsTable()])
    private func loadFallsBackToTheSettingsFile(table: SettingsTable?) async {
        let persistence = table.map { NativeSettingsPersistence(service: $0) }
        let settings = await BackupSettings.load(
            from: persistence, mirror: { _ in },
            fallback: { ["backupDir": .string("/Volumes/B"), "backupOnQuit": .bool(true)] })
        #expect(settings == BackupSettingsValue(backupDir: "/Volumes/B", backupOnQuit: true))
        // No stored value, no directory and no iCloud Drive: the toggle is off.
        let empty = await BackupSettings.load(
            from: persistence, mirror: { _ in }, fallback: { ["backupOnQuit": .bool(true)] })
        #expect(empty == BackupSettingsValue(backupDir: "", backupOnQuit: false))
    }

    /// Without a configured directory the iCloud Drive default is used and backing up on quit is
    /// on, whatever the stored toggle says.
    @Test func theICloudDriveDefaultFillsAnUnsetDirectory() async {
        let iCloud = "/Users/me/Library/Mobile Documents/com~apple~CloudDocs/Vision Native/Backups"
        #expect(
            BackupSettings.resolved(.init(backupDir: "", backupOnQuit: false), defaultDirectory: iCloud)
                == BackupSettingsValue(backupDir: iCloud, backupOnQuit: true))
        let configured = BackupSettingsValue(backupDir: "/Volumes/B", backupOnQuit: false)
        #expect(BackupSettings.resolved(configured, defaultDirectory: iCloud) == configured)
        #expect(BackupSettings.resolved(nil) == BackupSettingsValue(backupDir: "", backupOnQuit: false))
        let loaded = await BackupSettings.load(
            from: nil, mirror: { _ in }, fallback: { [:] }, defaultDirectory: iCloud)
        #expect(loaded == BackupSettingsValue(backupDir: iCloud, backupOnQuit: true))
    }

    /// A setting saved before the daily backup existed.
    @Test func theDailyBackupFollowsTheOneAtQuitUntilItIsSetByItself() throws {
        let earlier = BackupSettingsValue(
            mirror: ["backupDir": .string("/Volumes/B"), "backupOnQuit": .bool(true)])
        #expect(BackupSettings.resolved(earlier).backupDaily)
        let chosen = BackupSettingsValue(
            mirror: ["backupDir": .string("/Volumes/B"), "backupOnQuit": .bool(true), "backupDaily": .bool(false)])
        #expect(BackupSettings.resolved(chosen).backupOnQuit && !BackupSettings.resolved(chosen).backupDaily)
    }

    @Test func theQuitPathReadsTheDatabaseElseTheCopy() async {
        let stored = await BackupSettings.storedForQuit(
            service: SettingsTable(Self.stored("/Volumes/B", onQuit: true)), mirror: { [:] })
        #expect(stored == BackupSettingsValue(backupDir: "/Volumes/B", backupOnQuit: true))
        let mirror = await BackupSettings.storedForQuit(
            service: nil, mirror: { ["backupDir": .string("/Volumes/C")] })
        #expect(mirror == BackupSettingsValue(backupDir: "/Volumes/C", backupOnQuit: false))
    }

    @Test func aSaveReplacesOnlyWhatWasLoaded() async throws {
        let table = SettingsTable()
        let persistence = NativeSettingsPersistence(service: table)
        let mirror = MirrorRecorder()
        let value = BackupSettingsValue(backupDir: "/Volumes/B", backupOnQuit: false)
        // Nothing was loaded, so the database could hold a value the user never saw.
        await #expect(throws: DomainError.self) {
            try await BackupSettings.save(
                value, to: NativeSettingsPersistence(service: table), mirror: { await mirror.record($0) })
        }
        _ = await BackupSettings.load(from: persistence, mirror: { _ in }, fallback: { [:] })
        try await BackupSettings.save(value, to: persistence, mirror: { await mirror.record($0) })
        #expect(
            await table.value(.backupSettings)
                == .object([
                    "backupDir": .string("/Volumes/B"), "backupOnQuit": .bool(false), "backupDaily": .bool(false),
                ]))
        // Another window changed it since: the save is refused and the copy stays.
        let other = NativeSettingsPersistence(service: table)
        _ = try await other.read(.backupSettings)
        try await BackupSettings.save(.init(backupDir: "/other", backupOnQuit: true), to: other, mirror: { _ in })
        await #expect(throws: DomainError.conflict("Setting changed since it was loaded")) {
            try await BackupSettings.save(value, to: persistence, mirror: { await mirror.record($0) })
        }
        #expect(await mirror.values == [value])
        #expect(await table.value(.backupSettings)?["backupDir"] == .string("/other"))
    }

    @Test func aSaveNeedsTheBackend() async {
        await #expect(throws: DomainError.notReady) {
            try await BackupSettings.save(.init(backupDir: "", backupOnQuit: false), to: nil, mirror: { _ in })
        }
    }
}
