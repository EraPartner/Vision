import Foundation
import Synchronization
import Testing
import VisionNativeTestSupport

@testable import VisionNativeCore

// The backup channels end to end against a fake runtime and real files.

actor FakeBackupSettings: BackupSettingsStore {
    private var values: [String: JSONValue]
    private var writesFail = false

    init(_ values: [String: JSONValue] = [:]) {
        self.values = values
    }

    func failWrites(_ on: Bool) { writesFail = on }

    func currentSettings() async -> [String: JSONValue] { values }

    func updateSettings(_ update: @Sendable (inout [String: JSONValue]) -> Void) async throws {
        if writesFail { throw FileSystemError.failed("settings.json", "unreadable") }
        update(&values)
    }
}

/// A Vision SQLite database file at `version`, as a snapshot or bare backup holds it.
func backupDatabase(_ version: Int = 3) -> [UInt8] {
    [UInt8](sqliteDatabase(userVersion: version, body: "backup snapshot"))
}

/// A boolean the test sets from a task and reads from another.
final class WaitFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Bool

    init(_ value: Bool) {
        self.value = value
    }

    var current: Bool { lock.withLock { value } }
    func set(_ next: Bool) { lock.withLock { value = next } }
}

struct FakeRuntimeFailure: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

actor FakeBackupRuntime: BackupRuntime {
    private(set) var calls: [String] = []
    private(set) var restoredDatabase: [UInt8]?
    private(set) var expectedSha256: String?
    private(set) var restoredAttachments: [String] = []
    /// The schema version of the database this runtime snapshots.
    private let version: Int
    /// The newest migration of the installed payload.
    private let packaged: Int
    private var startFailures: Int
    private var snapshotGate: (entered: Latch, release: Latch)?
    private var restoreGate: (entered: Latch, release: Latch)?
    private var startsBeforeFailing: Int?

    init(version: Int = 3, packaged: Int = 3, startFailures: Int = 0) {
        self.version = version
        self.packaged = packaged
        self.startFailures = startFailures
    }

    func holdSnapshot(entered: Latch, release: Latch) {
        snapshotGate = (entered, release)
    }

    func holdRestore(entered: Latch, release: Latch) {
        restoreGate = (entered, release)
    }

    /// Lets `count` backend starts succeed, then fails every later one.
    func failStarts(after count: Int) {
        startsBeforeFailing = count
    }

    func snapshotDatabase(to destination: String) async throws -> DatabaseFileReport {
        calls.append("snapshot")
        if let gate = snapshotGate {
            gate.entered.open()
            await gate.release.wait()
        }
        let data = backupDatabase(version)
        try writeBytes(destination, data)
        return DatabaseFileReport(
            file: destination, bytes: data.count, sha256: sha256Hex(Data(data)), sqliteVersion: "3.43.2",
            schemaVersion: version, pendingMigrations: 0)
    }

    func exportAttachments(to destination: String) async throws {
        calls.append("export")
        try BackupFiles.createDirectory(destination + "/tx-1")
        try writeBytes(destination + "/tx-1/receipt.txt", Array("receipt".utf8))
    }

    func stop() async throws {
        calls.append("stop")
    }

    func packagedMigrationVersion() async -> Int { packaged }

    func activateRestoredDatabase(_ path: String, expectedSchemaVersion: Int?, expectedSha256: String?) async throws
        -> DatabaseActivation
    {
        calls.append("activate:\(expectedSchemaVersion.map(String.init) ?? "-")")
        if let gate = restoreGate {
            gate.entered.open()
            await gate.release.wait()
        }
        let data = try readBytes(path)
        restoredDatabase = data
        self.expectedSha256 = expectedSha256
        let token = DatabaseSwitchToken(
            liveDirectory: "/data/database", previousDirectory: "/data/database.previous-1-aa",
            activatedDirectory: "/data/database.restore-1-aa", activatedAt: "2025-10-09T08:53:20.125Z")
        let report = DatabaseFileReport(
            file: path, bytes: data.count, sha256: sha256Hex(Data(data)), sqliteVersion: "3.43.2",
            schemaVersion: expectedSchemaVersion ?? 0, pendingMigrations: 0)
        return DatabaseActivation(switchToken: token, validation: report)
    }

    func replaceAttachments(from source: String) async throws -> DirectorySwitchToken {
        calls.append("replaceAttachments")
        let fingerprint = try DirectorySwitch.fingerprint(source)
        restoredAttachments = fingerprint.entries.map(\.path)
        return DirectorySwitchToken(
            count: fingerprint.count, digest: fingerprint.digest, entries: fingerprint.entries,
            previousDirectory: "/data/attachments.previous-x", destinationDirectory: "/data/attachments")
    }

    private func nextStart() throws {
        if let remaining = startsBeforeFailing {
            if remaining == 0 { throw FakeRuntimeFailure(message: "backend did not become ready") }
            startsBeforeFailing = remaining - 1
        }
        if startFailures > 0 {
            startFailures -= 1
            throw FakeRuntimeFailure(message: "backend did not become ready")
        }
    }

    func startBackend() async throws {
        calls.append("restart")
        try nextStart()
    }

    func startBackendAndWait() async throws {
        calls.append("start")
        try nextStart()
    }

    func finalizeDatabaseSwitch(_ token: DatabaseSwitchToken) async throws {
        calls.append("finalizeDatabase")
    }

    func rollbackDatabaseSwitch(_ token: JSONValue?) async throws {
        calls.append("rollbackDatabase:\(token?["previousDirectory"]?.stringValue.map(PathUtilities.basename) ?? "")")
    }

    func finalizeAttachmentSwitch(_ token: DirectorySwitchToken) async throws {
        calls.append("finalizeAttachments")
    }

    func rollbackAttachmentSwitch(_ token: DirectorySwitchToken) async throws {
        calls.append("rollbackAttachments")
    }
}

final class BackupClock: Sendable {
    private let time = Mutex(Date(timeIntervalSince1970: 1_760_000_000.125))
    var now: Date { time.withLock { $0 } }
    func advance(hours: Double) { time.withLock { $0 += hours * 3600 } }
}

struct BackupServiceFixture {
    let directory: String
    let runtime: FakeBackupRuntime
    let settings: FakeBackupSettings
    let store: InMemoryPassphraseStore
    let log: RecordingLog
    let clock = BackupClock()
    let service: BackupService

    init(
        environment: [String: String] = [:], runtime: FakeBackupRuntime = FakeBackupRuntime(),
        storedPassphrase: String? = nil, runtimeAvailable: Bool = true,
        maintenance: BackupMaintenanceHooks = BackupMaintenanceHooks()
    ) throws {
        let directory = try makeBackupScratchDirectory()
        try BackupFiles.createDirectory(directory + "/tmp")
        let settings = FakeBackupSettings()
        let store = InMemoryPassphraseStore(storedPassphrase)
        let log = RecordingLog()
        let provided: (any BackupRuntime)? = runtimeAvailable ? runtime : nil
        self.directory = directory
        self.runtime = runtime
        self.settings = settings
        self.store = store
        self.log = log
        service = BackupService(
            context: BackupContext(
                environment: environment, appVersion: "2.0.0", userDataDirectory: directory + "/userData",
                homeDirectory: directory, appName: "Vision Native", temporaryDirectory: directory + "/tmp"),
            settings: settings,
            runtimeProvider: { provided },
            passphraseStoreFactory: { _ in store },
            logger: log,
            now: { [clock] in clock.now },
            maintenance: maintenance)
    }

    var backups: String { directory + "/Backups" }

    func remove() {
        try? FileManager.default.removeItem(atPath: directory)
    }
}

@Suite struct BackupServiceTests {
    @Test func quitReceiptSurvivesRelaunchAndDetectsSameSizeChangesAndMissingFiles() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let destination = fixture.backups
        let outcome = await fixture.service.runQuitBackup(
            stored: BackupSettingsValue(backupDir: destination, backupOnQuit: true))
        #expect(outcome == .saved)
        // A fresh service reads the persisted receipt. Its unavailable runtime lets a subsequent
        // failure exercise the same folder without modifying the successful backup.
        let reopened = BackupService(
            context: BackupContext(
                environment: [:], appVersion: "2.0.0", userDataDirectory: fixture.directory + "/userData",
                homeDirectory: fixture.directory, appName: "Vision Native"),
            settings: fixture.settings, runtimeProvider: { nil }, logger: fixture.log)
        let stored = await reopened.backupHistory(directory: destination)
        let file = try #require(stored.file)
        let path = destination + "/" + file.name
        #expect(!file.encrypted)
        #expect(file.bytes == BackupFiles.size(path))
        #expect(stored.verification == nil)
        let checked = await reopened.verifyLastBackup(directory: destination)
        guard case .matched = checked.verification else {
            Issue.record("Expected original bundle to match")
            return
        }
        await #expect(throws: BackupFailure.self) {
            _ = try await reopened.runBackup(destination: destination, localState: nil)
        }
        let failed = await reopened.backupHistory(directory: destination)
        #expect(failed.failure != nil)
        #expect(failed.file == file)
        #expect(await reopened.backupHistory(directory: destination + "/other").file == nil)
        var changed = try readBytes(path)
        changed[0] ^= 1
        try Data(changed).write(to: URL(fileURLWithPath: path))
        #expect(await reopened.verifyLastBackup(directory: destination).verification == .changed)
        try FileManager.default.removeItem(atPath: path)
        #expect(await reopened.verifyLastBackup(directory: destination).verification == .unavailable)
    }

    /// Without the device id nobody knows whether a passphrase is stored: nothing is encrypted
    /// with it, cleared from it or written without it.
    @Test func anUnknownDeviceIdNeverMeansNoPassphrase() async throws {
        let fixture = try BackupServiceFixture(storedPassphrase: "synthetic secret")
        defer { fixture.remove() }
        await fixture.settings.failWrites(true)
        await #expect(throws: FileSystemError.self) { try await fixture.service.encryptingPassphrase() }
        #expect(await !fixture.service.setPassphrase("").success)
        #expect(fixture.store.contains())
        await fixture.settings.failWrites(false)
        #expect(try await fixture.service.encryptingPassphrase() == "synthetic secret")
    }

    @Test func writesAPlainBundleWithAWarningWithoutAPassphrase() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let localState: JSONValue = .object(["keys": .object(["vision.language": .string("nl")])])
        let result = try await fixture.service.runBackup(destination: fixture.backups, localState: localState)
        let deviceId = try await fixture.service.deviceId()
        let expected = fixture.backups + "/vision_backup_\(deviceId)_2025-10-09_08-53-20.visionbak"
        #expect(
            result
                == BackupReceipt(file: expected, warning: "Backup encryption skipped: no passphrase configured."))
        let stored = await fixture.settings.currentSettings()
        #expect(stored["backupDeviceId"] == .string(deviceId))

        let opened = try BackupBundle.open(expected, passphrase: nil, temporaryParent: fixture.directory)
        defer { opened.cleanup() }
        #expect(opened.metadata["schemaVersion"] == .int(3))
        #expect(opened.metadata["databaseSha256"] == .string(sha256Hex(Data(backupDatabase()))))
        #expect(try readBytes(opened.databasePath) == backupDatabase())
        #expect(opened.metadata["appVersion"] == .string("2.0.0"))
        #expect(opened.metadata["deviceId"] == .string(deviceId))
        #expect(opened.frontendState == localState)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.directory + "/tmp")
        #expect(leftovers.isEmpty)
    }

    @Test func anEncryptedBackupRestoresWithTheEnvironmentPassphrase() async throws {
        let fixture = try BackupServiceFixture(environment: ["VISION_BACKUP_PASSPHRASE": "env secret"])
        defer { fixture.remove() }
        let localState: JSONValue = .object(["keys": .object([:])])
        let result = try await fixture.service.runBackup(destination: fixture.backups, localState: localState)
        #expect(result.encrypted && result.warning == nil)
        let file = result.file
        #expect(file.hasSuffix(".visionbak.enc"))
        let encrypted = await fixture.service.isEncrypted(file)
        #expect(encrypted)
        let receipt = await fixture.service.backupHistory(directory: fixture.backups)
        #expect(receipt.file?.encrypted == true)
        #expect(receipt.file?.bytes == BackupFiles.size(file))

        let restored = try await fixture.service.restore(path: file, passphrase: nil, willReplace: {})
        #expect(restored == RestoredBackup(file: file, localState: localState))
        let calls = await fixture.runtime.calls
        #expect(
            calls == [
                "stop", "snapshot", "export", "start", "activate:3", "replaceAttachments", "start",
                "finalizeDatabase", "finalizeAttachments",
            ])
        // The bundle's metadata becomes the activation's expectations.
        #expect(await fixture.runtime.restoredDatabase == backupDatabase())
        #expect(await fixture.runtime.expectedSha256 == sha256Hex(Data(backupDatabase())))
        let attachments = await fixture.runtime.restoredAttachments
        #expect(attachments == ["tx-1/receipt.txt"])

        // A wrong passphrase ends before anything is asked to stand still for the change.
        let replaced = StringBox()
        await #expect(throws: BackupPassphrase.invalid) {
            _ = try await fixture.service.restore(
                path: file, passphrase: "not it", willReplace: { replaced.append("replace") })
        }
        #expect(replaced.values.isEmpty)
    }

    @Test func anEncryptedBundleWithoutAnyPassphraseNeedsOne() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let path = try BackupFixture.path()
        await #expect(throws: BackupPassphrase.required) {
            _ = try await fixture.service.restore(path: path, passphrase: nil, willReplace: {})
        }
        let calls = await fixture.runtime.calls
        #expect(calls.isEmpty)
    }

    @Test func theVision102FixtureIsRefusedByItsFormat() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let path = try BackupFixture.path()
        // The fixture decrypts, but a format 1 bundle holds a PostgreSQL dump (ADR-263/265).
        await #expect(
            throws: BackupFailure("This backup uses backup format 1, which this version of Vision cannot restore.")
        ) {
            _ = try await fixture.service.restore(
                path: path, passphrase: BackupFixture.passphrase, willReplace: {})
        }
        let calls = await fixture.runtime.calls
        #expect(calls.isEmpty)
    }

    @Test func aBundleFromANewerSchemaIsRefused() async throws {
        let fixture = try BackupServiceFixture(runtime: FakeBackupRuntime(version: 4, packaged: 4))
        defer { fixture.remove() }
        let file = try await fixture.service.runBackup(destination: fixture.backups, localState: nil).file

        let older = try BackupServiceFixture(runtime: FakeBackupRuntime(packaged: 3))
        defer { older.remove() }
        await #expect(
            throws: BackupFailure(
                "This bundle was created on schema version 4 but this Vision install is at 3. Update Vision to a newer version and retry.",
                reason: .newerVersion)
        ) {
            _ = try await older.service.restore(path: file, passphrase: nil, willReplace: {})
        }
        let calls = await older.runtime.calls
        #expect(calls.isEmpty)

        // An older bundle restores and the backend migrates it on start.
        let newer = try BackupServiceFixture(runtime: FakeBackupRuntime(packaged: 5))
        defer { newer.remove() }
        _ = try await newer.service.restore(path: file, passphrase: nil, willReplace: {})
        #expect(await newer.runtime.restoredDatabase == backupDatabase(4))
    }

    @Test func aBackendThatDoesNotStartRollsBackBothSwitches() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let file = try await fixture.service.runBackup(destination: fixture.backups, localState: nil).file
        await fixture.runtime.failStarts(after: 0)
        await #expect(throws: BackupFailure("backend did not become ready")) {
            _ = try await fixture.service.restore(path: file, passphrase: nil, willReplace: {})
        }
        let calls = await fixture.runtime.calls
        #expect(
            Array(calls.dropFirst(4)) == [
                "activate:3", "replaceAttachments", "start", "rollbackAttachments",
                "rollbackDatabase:database.previous-1-aa", "restart",
            ])
        #expect(fixture.log.lines.contains { $0.contains("restore rollback failed: backend did not become ready") })
    }

    @Test func aBareSqliteDatabaseRestoresWithoutMetadataExpectations() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let path = fixture.directory + "/vision.sqlite3"
        try writeBytes(path, backupDatabase(2))
        let encrypted = await fixture.service.isEncrypted(path)
        #expect(!encrypted)
        let result = try await fixture.service.restore(path: path, passphrase: nil, willReplace: {})
        #expect(result == RestoredBackup(file: path))
        let calls = await fixture.runtime.calls
        #expect(calls == ["activate:-", "start", "finalizeDatabase"])
        #expect(await fixture.runtime.restoredDatabase == backupDatabase(2))
    }

    @Test func anEncryptedBareDatabaseIsDecryptedFirst() async throws {
        let fixture = try BackupServiceFixture(environment: ["VISION_BACKUP_PASSPHRASE": "env secret"])
        defer { fixture.remove() }
        let plain = fixture.directory + "/plain.sqlite3"
        try writeBytes(plain, backupDatabase())
        let path = fixture.directory + "/vision.sqlite3.enc"
        try EncryptedFile.encryptV2(
            source: plain, destination: path, passphrase: "env secret", magic: EncryptedBackupFile.magicV2)
        #expect(await fixture.service.isEncrypted(path))
        let result = try await fixture.service.restore(path: path, passphrase: nil, willReplace: {})
        #expect(result == RestoredBackup(file: path))
        #expect(await fixture.runtime.restoredDatabase == backupDatabase())
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: fixture.directory + "/tmp")
        #expect(leftovers.isEmpty)
    }

    @Test func aFileThatIsNotADatabaseIsUnrecognized() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let path = fixture.directory + "/legacy.sqlite3"
        try writeBytes(path, Array("CREATE TABLE public.notes (id int);\n".utf8))
        await #expect(
            throws: BackupFailure(
                "This file is not a Vision backup. Choose a .visionbak backup or a Vision SQLite database file.")
        ) {
            _ = try await fixture.service.restore(path: path, passphrase: nil, willReplace: {})
        }
        let calls = await fixture.runtime.calls
        #expect(calls.isEmpty)
    }

    @Test func aBareDatabaseFromANewerSchemaIsRefused() async throws {
        let fixture = try BackupServiceFixture(runtime: FakeBackupRuntime(packaged: 3))
        defer { fixture.remove() }
        let path = fixture.directory + "/vision.sqlite3"
        try writeBytes(path, backupDatabase(4))
        let error = await #expect(throws: BackupFailure.self) {
            _ = try await fixture.service.restore(path: path, passphrase: nil, willReplace: {})
        }
        #expect(error?.reason == .newerVersion)
        #expect(error?.message.hasPrefix("This backup was created on schema version 4") == true)
        let calls = await fixture.runtime.calls
        #expect(calls.isEmpty)
    }

    @Test func aRetiredV1LegacyBackupIsRefusedByName() async throws {
        let fixture = try BackupServiceFixture(environment: ["VISION_BACKUP_PASSPHRASE": "env secret"])
        defer { fixture.remove() }
        let path = fixture.directory + "/old.sqlite3.enc"
        try writeBytes(path, Array("VISIONENC1".utf8) + [UInt8](repeating: 0x5A, count: 32))
        await #expect(throws: BackupFailure(EncryptedFile.retiredV1Message)) {
            _ = try await fixture.service.restore(path: path, passphrase: nil, willReplace: {})
        }
        let calls = await fixture.runtime.calls
        #expect(calls.isEmpty)
    }

    @Test func missingFilesAndOtherKindsOfFileDoNothing() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        await #expect(throws: BackupFailure("Backup file not found")) {
            _ = try await fixture.service.restore(
                path: fixture.directory + "/none.visionbak", passphrase: nil, willReplace: {})
        }
        let path = fixture.directory + "/legacy.sql"
        try writeBytes(path, Array("SELECT 1;\n".utf8))
        await #expect(throws: BackupFailure("Unsupported backup file extension")) {
            _ = try await fixture.service.restore(path: path, passphrase: nil, willReplace: {})
        }
        let calls = await fixture.runtime.calls
        #expect(calls.isEmpty)
    }

    @Test func backupsNeedTheRuntime() async throws {
        let fixture = try BackupServiceFixture(runtimeAvailable: false)
        defer { fixture.remove() }
        await #expect(throws: BackupFailure("Vision backup and restore require the native runtime")) {
            _ = try await fixture.service.runBackup(destination: fixture.backups, localState: nil)
        }
    }

    @Test func oneBackupRunsAtATimeAndTheQuitBackupWaitsForIt() async throws {
        let runtime = FakeBackupRuntime()
        let entered = Latch()
        let release = Latch()
        await runtime.holdSnapshot(entered: entered, release: release)
        let fixture = try BackupServiceFixture(runtime: runtime)
        defer { fixture.remove() }
        let service = fixture.service
        let destination = fixture.backups

        let first = Task { try await service.runBackup(destination: destination, localState: nil) }
        await entered.wait()
        await #expect(throws: BackupFailure("A backup is already in progress")) {
            _ = try await service.runBackup(destination: destination, localState: nil)
        }

        let quit = Task {
            await service.runQuitBackup(stored: BackupSettingsValue(backupDir: destination, backupOnQuit: true))
        }
        // Release the first backup only once the quit backup is waiting for it.
        let log = fixture.log
        #expect(await becomesTrue { log.lines.contains { $0.contains("quit: waiting") } })
        release.open()
        _ = try await first.value
        _ = await quit.value
        let calls = await runtime.calls
        #expect(calls.filter { $0 == "snapshot" }.count == 1)
    }

    @Test func aPreUpdateBackupTakesItsTurnAndLeavesNoHistory() async throws {
        let runtime = FakeBackupRuntime()
        let entered = Latch()
        let release = Latch()
        await runtime.holdSnapshot(entered: entered, release: release)
        let fixture = try BackupServiceFixture(runtime: runtime)
        defer { fixture.remove() }
        let service = fixture.service
        let destination = fixture.backups
        let update = Task { await service.runPreUpdateBackup(destination: destination) }
        await entered.wait()
        await #expect(throws: BackupFailure("A backup is already in progress")) {
            _ = try await service.runBackup(destination: destination, localState: nil)
        }
        release.open()
        _ = try await update.value.get()
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination).count == 1)
        #expect(await service.backupHistory(directory: destination).file == nil)
    }

    @Test func theQuitBackupFollowsTheEffectiveSettings() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let disabled = await fixture.service.runQuitBackup(
            stored: BackupSettingsValue(backupDir: fixture.backups, backupOnQuit: false))
        let unset = await fixture.service.runQuitBackup(stored: nil)
        #expect(disabled == nil && unset == nil)
        let before = await fixture.runtime.calls
        #expect(before.isEmpty)

        let outcome = await fixture.service.runQuitBackup(
            stored: BackupSettingsValue(backupDir: fixture.backups, backupOnQuit: true))
        #expect(outcome == .saved)
        let written = try FileManager.default.contentsOfDirectory(atPath: fixture.backups)
        #expect(written.count == 1)
        #expect(fixture.log.lines.contains { $0.contains("quit backup saved") })
    }

    @Test func aDailyBackupWaitsUntilTheLastOneIsADayOld() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let on = BackupSettingsValue(backupDir: fixture.backups, backupOnQuit: false, backupDaily: true)
        let off = BackupSettingsValue(backupDir: fixture.backups, backupOnQuit: true, backupDaily: false)
        #expect(await fixture.service.runDailyBackup(stored: off) == nil)
        #expect(await fixture.service.runDailyBackup(stored: on) == .saved)
        fixture.clock.advance(hours: 6)
        #expect(await fixture.service.runDailyBackup(stored: on) == nil)
        fixture.clock.advance(hours: 15)
        #expect(await fixture.service.runDailyBackup(stored: on) == .saved)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.backups).count == 2)
    }

    /// iCloud Drive as `BackupDevice.defaultICloudBackupDirectory` looks for it.
    private func makeICloudDrive(_ fixture: BackupServiceFixture) throws -> String {
        let root = fixture.directory + "/Library/Mobile Documents/com~apple~CloudDocs"
        try BackupFiles.createDirectory(root)
        return root + "/Vision Native/Backups"
    }

    @Test func theICloudDefaultWritesNothingUnencryptedBeforeTheAnswer() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let folder = try makeICloudDrive(fixture)
        #expect(
            await fixture.service.plainBackupQuestion(stored: nil) == PlainBackupQuestion(folder: folder, isWaiting: true))
        #expect(await fixture.service.runQuitBackup(stored: nil) == nil)
        #expect(
            await fixture.service.runDailyBackup(
                stored: BackupSettingsValue(backupDir: "", backupOnQuit: false, backupDaily: true)) == nil)
        #expect(!BackupFiles.isDirectory(folder))

        try await fixture.service.recordPlainBackupChoice(made: true)
        #expect(await fixture.service.plainBackupQuestion(stored: nil) == nil)
        #expect(await fixture.service.runQuitBackup(stored: nil) == .saved)
    }

    @Test func aFolderThatHoldsOrWasChosenForBackupsKeepsThemUntilTheAnswer() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let folder = try makeICloudDrive(fixture)
        _ = try await fixture.service.runBackup(destination: folder, localState: nil)
        #expect(
            await fixture.service.plainBackupQuestion(stored: nil) == PlainBackupQuestion(folder: folder, isWaiting: false))
        #expect(await fixture.service.runQuitBackup(stored: nil) == .saved)

        let chosen = BackupSettingsValue(backupDir: fixture.backups, backupOnQuit: true)
        #expect(
            await fixture.service.plainBackupQuestion(stored: chosen)
                == PlainBackupQuestion(folder: fixture.backups, isWaiting: false))
        #expect(await fixture.service.runQuitBackup(stored: chosen) == .saved)
    }

    @Test func nothingIsAskedWithoutAutomaticBackupsOrWithAPassphrase() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let off = BackupSettingsValue(backupDir: fixture.backups, backupOnQuit: false)
        let on = BackupSettingsValue(backupDir: fixture.backups, backupOnQuit: true)
        // No iCloud Drive means no default folder either.
        #expect(await fixture.service.plainBackupQuestion(stored: nil) == nil)
        #expect(await fixture.service.plainBackupQuestion(stored: off) == nil)
        #expect(await fixture.service.plainBackupQuestion(stored: on) != nil)

        #expect(await fixture.service.setPassphrase("secret").success)
        #expect(await fixture.service.plainBackupQuestion(stored: on) == nil)
        // A passphrase the Keychain lost is asked about; one the user removed is not.
        try fixture.store.delete()
        #expect(await fixture.service.plainBackupQuestion(stored: on) != nil)
        #expect(await fixture.service.setPassphrase("").success)
        #expect(await fixture.service.plainBackupQuestion(stored: on) == nil)

        let environment = try BackupServiceFixture(environment: [BackupPassphrase.environmentKey: "secret"])
        defer { environment.remove() }
        #expect(await environment.service.plainBackupQuestion(stored: on) == nil)
    }

    @Test func thePassphraseChannelsUseTheStore() async throws {
        let fixture = try BackupServiceFixture()
        defer { fixture.remove() }
        let initial = await fixture.service.encryptionStatus()
        #expect(initial == PassphraseStatus(hasEnvPassphrase: false, hasStoredPassphrase: false, secureStorageAvailable: true))
        let update = await fixture.service.setPassphrase("  stored secret \n")
        #expect(update == PassphraseUpdateResult(success: true, available: true))
        #expect(fixture.store.stored == "stored secret")
        let resolved = await fixture.service.passphrase()
        #expect(resolved == "stored secret")
        let after = await fixture.service.encryptionStatus()
        #expect(after.hasStoredPassphrase)
        let cleared = await fixture.service.setPassphrase("   ")
        #expect(cleared.success)
        #expect(fixture.store.stored == nil)
    }

    @Test func passphraseHandlerTrimsBOMAndClearsWhitespaceOnlyInput() async {
        let store = InMemoryPassphraseStore("previous synthetic password")
        let service = BackupService(
            context: BackupContext(
                environment: [:], appVersion: "test", userDataDirectory: "/synthetic", homeDirectory: "/synthetic",
                appName: "Synthetic"),
            settings: FakeBackupSettings(["backupDeviceId": .string("synthetic-device")]),
            runtimeProvider: { nil }, passphraseStoreFactory: { _ in store }, logger: RecordingLog())
        let raw = "\u{FEFF}\u{00A0}synthetic password\u{3000}\u{FEFF}"
        #expect(await service.setPassphrase(raw) == PassphraseUpdateResult(success: true, available: true))
        #expect(raw == "\u{FEFF}\u{00A0}synthetic password\u{3000}\u{FEFF}")
        #expect(await service.passphrase() == "synthetic password")
        #expect(await service.encryptionStatus().hasStoredPassphrase)

        #expect(await service.setPassphrase("\u{FEFF}\u{2028}\u{FEFF}").success)
        #expect(store.stored == nil)
        #expect(await service.passphrase() == nil)
        #expect(!(await service.encryptionStatus()).hasStoredPassphrase)
    }

    @Test func passphraseHandlerPreservesNELAsPasswordContent() async {
        let store = InMemoryPassphraseStore()
        let service = BackupService(
            context: BackupContext(
                environment: [:], appVersion: "test", userDataDirectory: "/synthetic", homeDirectory: "/synthetic",
                appName: "Synthetic"),
            settings: FakeBackupSettings(["backupDeviceId": .string("synthetic-device")]),
            runtimeProvider: { nil }, passphraseStoreFactory: { _ in store }, logger: RecordingLog())
        #expect(await service.setPassphrase("\u{FEFF}\u{0085}synthetic\u{0085}\u{FEFF}").success)
        #expect(await service.passphrase() == "\u{0085}synthetic\u{0085}")

        #expect(await service.setPassphrase(" \u{0085} ").success)
        #expect(store.stored == "\u{0085}")
        #expect(await service.encryptionStatus().hasStoredPassphrase)
    }

    @Test func backupsWaitForARunningRestore() async throws {
        let runtime = FakeBackupRuntime()
        let fixture = try BackupServiceFixture(runtime: runtime)
        defer { fixture.remove() }
        let file = try await fixture.service.runBackup(destination: fixture.backups, localState: nil).file

        let entered = Latch()
        let release = Latch()
        await runtime.holdRestore(entered: entered, release: release)
        let service = fixture.service
        let restore = Task { try await service.restore(path: file, passphrase: nil, willReplace: {}) }
        await entered.wait()

        await #expect(throws: BackupFailure("A restore is in progress")) {
            _ = try await service.runBackup(destination: fixture.backups, localState: nil)
        }
        await #expect(throws: BackupFailure("A restore is already in progress")) {
            _ = try await service.restore(path: file, passphrase: nil, willReplace: {})
        }
        await service.runQuitBackup(
            stored: BackupSettingsValue(backupDir: fixture.backups, backupOnQuit: true))
        #expect(fixture.log.lines.contains { $0.contains("a restore is in progress; skipping the quit backup") })

        release.open()
        _ = try await restore.value
        let calls = await runtime.calls
        #expect(calls.filter { $0 == "snapshot" }.count == 1)
        _ = try await service.runBackup(destination: fixture.backups, localState: nil)
    }
}

/// Native maintenance around a backup (main.ts `withBackupSnapshot`, `beginNativeMaintenance`
/// and `await nativeMaintenanceDone`).
@Suite struct BackupMaintenanceTests {
    @Test func theAppHooksSurroundTheQuiescentCapture() async throws {
        let runtime = FakeBackupRuntime()
        let events = StringBox()
        let fixture = try BackupServiceFixture(
            runtime: runtime,
            maintenance: BackupMaintenanceHooks(
                willBeginSnapshot: {
                    let count = await runtime.calls.count
                    events.append("begin:\(count)")
                },
                didEndSnapshot: {
                    let count = await runtime.calls.count
                    events.append("end:\(count)")
                }))
        defer { fixture.remove() }
        _ = try await fixture.service.runBackup(destination: fixture.backups, localState: nil)
        #expect(events.values == ["begin:0", "end:4"])
        let calls = await runtime.calls
        #expect(calls == ["stop", "snapshot", "export", "start"])
    }

    @Test func aRestoreIsRefusedWhileABackupSnapshotRuns() async throws {
        let runtime = FakeBackupRuntime()
        let entered = Latch()
        let release = Latch()
        await runtime.holdSnapshot(entered: entered, release: release)
        let fixture = try BackupServiceFixture(runtime: runtime)
        defer { fixture.remove() }
        let service = fixture.service
        let destination = fixture.backups
        let path = fixture.directory + "/vision.sqlite3"
        try writeBytes(path, backupDatabase())

        let backup = Task { try await service.runBackup(destination: destination, localState: nil) }
        await entered.wait()
        let replaced = StringBox()
        await #expect(throws: BackupFailure("A native backup, restore or update is already in progress")) {
            _ = try await service.restore(
                path: path, passphrase: nil, willReplace: { replaced.append("replace") })
        }
        #expect(replaced.values.isEmpty)

        // The quit waits for the running snapshot before the services stop.
        let waited = WaitFlag(false)
        let quit = Task {
            await service.waitForMaintenance()
            waited.set(true)
        }
        // lint:allow test-sleep a check that the quit does not go on while the work runs
        try await Task.sleep(for: .milliseconds(50))
        #expect(!waited.current)
        release.open()
        _ = try await backup.value
        await quit.value
        #expect(waited.current)
        let calls = await runtime.calls
        #expect(!calls.contains { $0.hasPrefix("activate") })
    }

    @Test func theQuitWaitsForARunningRestore() async throws {
        let runtime = FakeBackupRuntime()
        let fixture = try BackupServiceFixture(runtime: runtime)
        defer { fixture.remove() }
        let path = fixture.directory + "/vision.sqlite3"
        try writeBytes(path, backupDatabase())
        let entered = Latch()
        let release = Latch()
        await runtime.holdRestore(entered: entered, release: release)
        let service = fixture.service
        let restore = Task { try await service.restore(path: path, passphrase: nil, willReplace: {}) }
        await entered.wait()

        let waited = WaitFlag(false)
        let quit = Task {
            await service.waitForMaintenance()
            waited.set(true)
        }
        // lint:allow test-sleep a check that the quit does not go on while the work runs
        try await Task.sleep(for: .milliseconds(50))
        #expect(!waited.current)
        release.open()
        _ = try await restore.value
        await quit.value
        #expect(waited.current)
        // Nothing running: the wait returns at once.
        await service.waitForMaintenance()
    }
}
