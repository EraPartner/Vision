import Darwin
public import Foundation

/// `settings.json` access for the backup device id (`RuntimeSupervisor` conforms).
public protocol BackupSettingsStore: Sendable {
    func currentSettings() async -> [String: JSONValue]
    func updateSettings(_ update: @Sendable (inout [String: JSONValue]) -> Void) async throws
}

/// Fixed facts the backup channels need.
public struct BackupContext: Sendable {
    /// The app's environment, for `VISION_BACKUP_PASSPHRASE`.
    public var environment: [String: String]
    /// `app.getVersion()`, written to `metadata.json`.
    public var appVersion: String
    /// `app.getPath("userData")`, part of the device id.
    public var userDataDirectory: String
    public var homeDirectory: String
    /// The folder name below iCloud Drive (`APP_NAME`).
    public var appName: String
    /// Parent of the temporary work directories; `nil` uses `NSTemporaryDirectory()`.
    public var temporaryDirectory: String?

    public init(
        environment: [String: String], appVersion: String, userDataDirectory: String, homeDirectory: String,
        appName: String, temporaryDirectory: String? = nil
    ) {
        self.environment = environment
        self.appVersion = appVersion
        self.userDataDirectory = userDataDirectory
        self.homeDirectory = homeDirectory
        self.appName = appName
        self.temporaryDirectory = temporaryDirectory
    }
}

/// Paths the restore file picker returned (`ALLOWED_RESTORE_PATHS`): `backup:is-encrypted`
/// and `backup:restore` accept no other path.
public struct RestorePathAllowList: Sendable {
    private var paths: Set<String> = []

    public init() {}

    /// Adds a picked path and returns it resolved (`path.resolve`).
    @discardableResult
    public mutating func add(_ path: String) -> String {
        let resolved = PathUtilities.normalize(path)
        paths.insert(resolved)
        return resolved
    }

    public func contains(_ resolvedPath: String) -> Bool {
        paths.contains(resolvedPath)
    }

    /// `pickedRestorePath` in `runtime/ipc-schemas.ts`: the resolved path when `path` is
    /// absolute and the restore picker returned it, otherwise `nil`. The native screens hold the
    /// picked path in the app process, but the host still refuses any other path.
    public func pickedPath(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let resolved = PathUtilities.normalize(path)
        return contains(resolved) ? resolved : nil
    }

    /// `hasAllowedRestoreExt`: `.visionbak`, `.visionbak.enc`, `.sqlite3` or `.enc`, any case.
    public static func hasAllowedExtension(_ path: String) -> Bool {
        let lower = path.lowercased()
        return allowedExtensions.contains { lower.hasSuffix(".\($0)") }
    }

    /// The restore picker's file types (`backup:select-file`).
    public static let allowedExtensions = ["visionbak.enc", "visionbak", "sqlite3", "enc"]
}

/// Runs blocking file and crypto work off the cooperative thread pool.
func runBlocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
        DispatchQueue.global(qos: .utility).async {
            continuation.resume(with: Result { try work() })
        }
    }
}

/// The main-process side of the backup channels (`backup:run`, `backup:restore`,
/// `backup:is-encrypted`, `backup:get-encryption-status`, `backup:set-passphrase`) and the
/// quit-time backup, following `packaging/electron/main.ts`, `backup/restore.ts` and
/// `backup/crypto.ts`. Dialogs stay with the app; this type has no AppKit dependency.
/// The quit-time backup's result, for the system notification.
public enum QuitBackupOutcome: Equatable, Sendable { case saved, failed }

/// Local evidence for the latest user backup. No passphrase, archive contents or raw errors.
public struct BackupHistory: Codable, Equatable, Sendable {
    public enum Verification: Codable, Equatable, Sendable {
        case matched(Date), changed, unavailable
    }
    public struct File: Codable, Equatable, Sendable {
        public let name: String
        public let completed: Date
        public let encrypted: Bool
        public let bytes: UInt64?
        fileprivate let checksum: String?
    }
    fileprivate let directory: String
    public fileprivate(set) var file: File?
    public fileprivate(set) var failure: Date?
    public fileprivate(set) var verification: Verification?
    public fileprivate(set) var unsaved = false

    /// Only read a file created by our writer. A replacement link or pipe must never be followed.
    fileprivate static func fingerprint(directory: String, name: String) throws -> (bytes: UInt64, hex: String) {
        guard name.hasPrefix("vision_backup_"), !name.contains("/"), !name.utf8.contains(0),
            name.hasSuffix(".visionbak") || name.hasSuffix(".visionbak.enc")
        else { throw BackupFailure("Unknown backup filename") }
        let path = PathUtilities.join(directory, name)
        let descriptor = Darwin.open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw BackupFailure("Cannot read backup") }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else {
            throw BackupFailure("Invalid backup file")
        }
        let digest = try DirectorySwitch.sha256(handle)
        var current = stat()
        guard lstat(path, &current) == 0, current.st_ino == info.st_ino, current.st_dev == info.st_dev,
            current.st_size == info.st_size, digest.bytes == UInt64(info.st_size),
            current.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
            current.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec
        else { throw BackupFailure("Backup changed during verification") }
        return digest
    }
}

public actor BackupService {
    private let context: BackupContext
    private let settings: any BackupSettingsStore
    private let runtimeProvider: @Sendable () async -> (any BackupRuntime)?
    private let passphraseStoreFactory: @Sendable (String) -> (any PassphraseStore)?
    private let logger: any RuntimeLogging
    private let now: @Sendable () -> Date
    /// `backupInFlight`: the running backup, which a quit-time backup waits for.
    private var backupTask: Task<JSONValue, Never>?
    /// A restore is switching the database and attachments; backups wait until it ends.
    private var restoreInFlight = false
    /// Quit-time callers waiting for a running backup or restore (`nativeMaintenanceDone`).
    private var maintenanceWaiters: [CheckedContinuation<Void, Never>] = []
    private let maintenance: BackupMaintenanceHooks
    private var recentHistory: [BackupHistory]?

    public init(
        context: BackupContext,
        settings: any BackupSettingsStore,
        runtimeProvider: @escaping @Sendable () async -> (any BackupRuntime)?,
        passphraseStoreFactory: @escaping @Sendable (String) -> (any PassphraseStore)? = {
            KeychainPassphraseStore(account: $0)
        },
        logger: any RuntimeLogging,
        now: @escaping @Sendable () -> Date = { Date() },
        maintenance: BackupMaintenanceHooks = BackupMaintenanceHooks()
    ) {
        self.maintenance = maintenance
        self.context = context
        self.settings = settings
        self.runtimeProvider = runtimeProvider
        self.passphraseStoreFactory = passphraseStoreFactory
        self.logger = logger
        self.now = now
    }

    // MARK: - Settings and passphrase

    /// `getDefaultICloudBackupDir`.
    public nonisolated var defaultICloudBackupDirectory: String {
        BackupDevice.defaultICloudBackupDirectory(
            homeDirectory: context.homeDirectory, appName: context.appName, fileExists: BackupFiles.isDirectory)
    }

    /// The folder picker's starting directory: iCloud Drive, else Documents.
    public nonisolated var pickerDefaultDirectory: String {
        let iCloud = defaultICloudBackupDirectory
        return iCloud.isEmpty ? PathUtilities.join(context.homeDirectory, "Documents") : iCloud
    }

    /// `getBackupDeviceId`.
    public func deviceId() async throws -> String {
        let store = settings
        return try await BackupDevice.resolveDeviceId(
            settings: await store.currentSettings(), userData: context.userDataDirectory,
            persist: { id in try await store.updateSettings { $0["backupDeviceId"] = .string(id) } })
    }

    private func passphraseStore() async throws -> (any PassphraseStore)? {
        passphraseStoreFactory(try await deviceId())
    }

    /// `getBackupPassphrase`.
    public func passphrase() async -> String? {
        if let value = context.environment[BackupPassphrase.environmentKey], !value.isEmpty { return value }
        let store = await DiagnosticLog.shared.attempt("backup passphrase") { try await passphraseStore() }
        return BackupPassphrase.resolve(environment: [:], store: store ?? nil)
    }

    /// The passphrase a new backup is encrypted with, `nil` when none is configured. Throws
    /// when one is stored but cannot be read (Astra report 1, finding 24), or when the device id
    /// that names it cannot be.
    func encryptingPassphrase() async throws -> String? {
        let store = try await passphraseStore()
        if let secret = BackupPassphrase.resolve(environment: context.environment, store: store) { return secret }
        if BackupPassphrase.isStoredButUnreadable(store: store) {
            throw BackupFailure(BackupPassphrase.unreadableMessage)
        }
        return nil
    }

    /// `backup:get-encryption-status`.
    public func encryptionStatus() async -> PassphraseStatus {
        let store = await DiagnosticLog.shared.attempt("backup encryption status") { try await passphraseStore() }
        return BackupPassphrase.status(environment: context.environment, store: store ?? nil)
    }

    /// `backup:set-passphrase` (the handler trims the value).
    public func setPassphrase(_ passphrase: String) async -> PassphraseUpdateResult {
        do {
            return BackupPassphrase.set(Self.trimPassphrase(passphrase), store: try await passphraseStore())
        } catch {
            return PassphraseUpdateResult(success: false, available: true, error: backupErrorString(error))
        }
    }

    private static func trimPassphrase(_ value: String) -> String {
        // Match the Electron handler's String.trim(): BOM is whitespace; NEL is not.
        let whitespace = CharacterSet(
            charactersIn:
                "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D} \u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
        )
        return value.trimmingCharacters(in: whitespace)
    }

    // MARK: - Backup

    private func requireRuntime() async throws -> any BackupRuntime {
        guard let runtime = await runtimeProvider() else {
            throw BackupFailure("Vision backup and restore require the native runtime")
        }
        return runtime
    }

    /// `backup:run`: one backup at a time, and none while a restore runs.
    public func runBackup(destination: String, frontendStateJson: String?) async -> JSONValue {
        if backupTask != nil {
            return .object(["success": .bool(false), "error": .string("A backup is already in progress")])
        }
        if restoreInFlight {
            return .object(["success": .bool(false), "error": .string("A restore is in progress")])
        }
        let task = Task {
            await keepingAwake("Backup") {
                await self.backupResult(destination: destination, frontendStateJson: frontendStateJson)
            }
        }
        backupTask = task
        let result = await task.value
        backupTask = nil
        resumeMaintenanceWaiters()
        return result
    }

    /// `await nativeMaintenanceDone` before the quit stops the services: returns once no
    /// backup or restore is running.
    public func waitForMaintenance() async {
        while backupTask != nil || restoreInFlight {
            await withCheckedContinuation { maintenanceWaiters.append($0) }
        }
    }

    private func resumeMaintenanceWaiters() {
        guard backupTask == nil, !restoreInFlight else { return }
        let waiters = maintenanceWaiters
        maintenanceWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private static let maintenanceConflict = "A native backup, restore or update is already in progress"

    /// `withBackupSnapshot` in `main.ts`: the maintenance hooks run, the capture runs inside
    /// `QuiescentSnapshot`, and the closing hook runs afterwards, also when the capture or
    /// the restart failed.
    private func withBackupSnapshot<T: Sendable>(
        _ runtime: any BackupRuntime, _ capture: @Sendable () async throws -> T
    ) async throws -> T {
        let snapshotRuntime = BackupSnapshotRuntime(runtime: runtime)
        await maintenance.willBeginSnapshot()
        do {
            let value = try await QuiescentSnapshot.capture(snapshotRuntime, capture)
            await maintenance.didEndSnapshot()
            return value
        } catch {
            await maintenance.didEndSnapshot()
            throw error
        }
    }

    private func backupResult(destination: String, frontendStateJson: String?) async -> JSONValue {
        let result: JSONValue
        do {
            result = try await runBundleBackup(destination: destination, frontendStateJson: frontendStateJson)
        } catch {
            result = .object(["success": .bool(false), "error": .string(backupErrorString(error))])
        }
        // A receipt write failure must not turn a successfully created backup into a failed one.
        if !destination.isEmpty {
            var history = await backupHistory(directory: destination)
            if let path = result["file"]?.stringValue, let encrypted = result["encrypted"]?.boolValue {
                let name = PathUtilities.basename(path)
                let completed = now()
                let digest = try? await runBlocking {
                    try BackupHistory.fingerprint(directory: destination, name: name)
                }
                history.file = .init(
                    name: name, completed: completed, encrypted: encrypted, bytes: digest?.bytes, checksum: digest?.hex)
                history.verification = digest == nil ? .unavailable : nil
                history.failure = nil
            } else {
                history.failure = now()
            }
            await persistHistory(history)
        }
        return result
    }

    public func backupHistory(directory: String) async -> BackupHistory {
        if recentHistory == nil {
            let stored = await settings.currentSettings()["nativeBackupHistory"]
            if recentHistory == nil { recentHistory = (try? stored?.decode([BackupHistory].self)) ?? [] }
        }
        return recentHistory?.first { $0.directory == directory } ?? BackupHistory(directory: directory)
    }

    private func persistHistory(_ entry: BackupHistory) async {
        var entries = recentHistory ?? []
        entries.removeAll { $0.directory == entry.directory }
        entries.insert(entry, at: 0)
        entries = Array(entries.prefix(8))
        for index in entries.indices { entries[index].unsaved = false }
        recentHistory = entries
        do {
            let raw = try JSONValue.parse(JSONEncoder().encode(entries))
            try await settings.updateSettings { $0["nativeBackupHistory"] = raw }
        } catch {
            if recentHistory == entries { recentHistory?[0].unsaved = true }
            logger.log("warn", "[backup] Could not save backup history")
        }
    }

    /// A byte comparison is not a restore drill. Reading a cloud file is an explicit user action.
    public func verifyLastBackup(directory: String) async -> BackupHistory {
        let history = await backupHistory(directory: directory)
        guard let file = history.file, let expected = file.checksum else { return history }
        let actual = try? await runBlocking {
            try BackupHistory.fingerprint(directory: directory, name: file.name)
        }
        var current = await backupHistory(directory: directory)
        guard current.file == file else { return current }
        if let actual {
            current.verification = actual.hex == expected && actual.bytes == file.bytes ? .matched(now()) : .changed
        } else {
            current.verification = .unavailable
        }
        await persistHistory(current)
        return await backupHistory(directory: directory)
    }

    /// `runBundleBackup`: a verified database snapshot and the attachments into a private
    /// work directory (captured while the backend is stopped, ADR-207), the bundle built there,
    /// then either encrypted into `destination` (v2, when a passphrase is configured) or moved
    /// there as is, then retention. Private: `runBackup` keeps a second backup or a restore out.
    private func runBundleBackup(destination: String, frontendStateJson: String?) async throws -> JSONValue {
        guard !destination.isEmpty else { throw BackupFailure("No backup directory configured") }
        let runtime = try await requireRuntime()
        let deviceId = try await deviceId()
        // Read before the backend stops: a stored passphrase the Keychain will not hand over
        // fails the backup instead of writing it unencrypted.
        let secret = try await encryptingPassphrase()
        let work = try BackupFiles.makeTemporaryDirectory(prefix: "vision_bak_", in: context.temporaryDirectory)
        defer { BackupFiles.remove(work) }
        let databasePath = PathUtilities.join(work, BackupBundle.databaseMember)
        let attachments = PathUtilities.join(work, "attachments")
        // The database snapshot and the attachments come from one quiescent interval;
        // compression and encryption follow the restart.
        let report = try await withBackupSnapshot(runtime) { @Sendable () async throws -> DatabaseFileReport in
            let report = try await runtime.snapshotDatabase(to: databasePath)
            try await runtime.exportAttachments(to: attachments)
            return report
        }
        var frontendState: JSONValue?
        if let frontendStateJson, !frontendStateJson.isEmpty {
            // Invalid optional UI state does not invalidate the database backup.
            frontendState = try? JSONValue.parse(Data(frontendStateJson.utf8))
        }
        let appVersion = context.appVersion
        let date = now()
        let state = frontendState
        // With a passphrase the plain archive is built in the private work directory and
        // only its encrypted form reaches `destination`.
        let bundleDirectory = secret == nil ? destination : work
        let bundlePath = try await runBlocking {
            try BackupBundle.create(
                destinationDirectory: bundleDirectory, deviceId: deviceId, appVersion: appVersion,
                databasePath: databasePath, database: BundleDatabaseInfo(report: report),
                attachmentsDirectory: attachments, frontendState: state, now: date)
        }
        var finalPath = bundlePath
        var encrypted = false
        var warning: String?
        if let secret {
            finalPath = try await runBlocking {
                try BackupBundle.encrypt(bundlePath, passphrase: secret, destinationDirectory: destination)
            }
            encrypted = true
        } else {
            warning = "Backup encryption skipped: no passphrase configured."
        }
        let cleanupDate = now()
        let removed = try await runBlocking {
            BackupRetention.cleanup(directory: destination, deviceId: deviceId, now: cleanupDate)
        }
        var result: [String: JSONValue] = [
            "success": .bool(true), "file": .string(finalPath), "encrypted": .bool(encrypted),
            "cleanupRemoved": .int(removed),
        ]
        if let warning { result["warning"] = .string(warning) }
        return .object(result)
    }

    /// The `will-quit` backup: when the effective settings (with the iCloud Drive default)
    /// enable it, a bundle without frontend state. A backup already running is awaited
    /// instead of starting a second one. Failures are logged; the caller's quit timeout
    /// bounds the whole step. The outcome drives Electron's `backup.done` / `backup.failed`
    /// notification; `nil` means no quit backup ran.
    @discardableResult
    public func runQuitBackup(rawSettings: JSONValue?) async -> QuitBackupOutcome? {
        if restoreInFlight {
            logger.log("warn", "[backup] quit: a restore is in progress; skipping the quit backup")
            return nil
        }
        if let running = backupTask {
            logger.log("log", "[backup] quit: waiting for the backup already in progress")
            _ = await running.value
            return nil
        }
        let effective = BackupSettings.resolved(rawSettings, defaultDirectory: defaultICloudBackupDirectory)
        guard effective.backupOnQuit, !effective.backupDir.isEmpty else { return nil }
        let result = await runBackup(destination: effective.backupDir, frontendStateJson: nil)
        if result["success"] == .bool(true) {
            if let warning = result["warning"]?.stringValue { logger.log("warn", "[backup] \(warning)") }
            logger.log("log", "[backup] quit backup saved: \(result["file"]?.stringValue ?? "")")
            return .saved
        } else {
            logger.log("error", "[backup] Backup on quit failed: \(result["error"]?.stringValue ?? "unknown error")")
            return .failed
        }
    }

    /// A day's backup counts for this long, so one made a little earlier every day still comes daily.
    static let dailyInterval: TimeInterval = 20 * 3600

    /// The backup of an app that stays open for days, where quitting never makes one: when the
    /// effective settings ask for it and the newest one in the folder is about a day old. `nil`
    /// means nothing was due.
    public func runDailyBackup(rawSettings: JSONValue?) async -> QuitBackupOutcome? {
        let effective = BackupSettings.resolved(rawSettings, defaultDirectory: defaultICloudBackupDirectory)
        guard effective.backupDaily, !effective.backupDir.isEmpty, !restoreInFlight, backupTask == nil else {
            return nil
        }
        let last = await backupHistory(directory: effective.backupDir).file?.completed
        // A clock that was ahead must not hold the next backup back.
        if let last, (0..<Self.dailyInterval).contains(now().timeIntervalSince(last)) { return nil }
        guard !restoreInFlight, backupTask == nil else { return nil }
        let result = await runBackup(destination: effective.backupDir, frontendStateJson: nil)
        guard result["success"] == .bool(true) else {
            logger.log("error", "[backup] Daily backup failed: \(result["error"]?.stringValue ?? "unknown error")")
            return .failed
        }
        logger.log("log", "[backup] daily backup saved: \(result["file"]?.stringValue ?? "")")
        return .saved
    }

    // MARK: - Restore

    /// `backup:is-encrypted` for a picked path.
    public nonisolated func isEncrypted(_ path: String) async -> Bool {
        let encrypted = try? await runBlocking { () -> Bool in
            guard BackupFiles.exists(path) else { return false }
            if path.hasSuffix(".visionbak") || path.hasSuffix(".visionbak.enc") {
                return BackupBundle.isEncrypted(path)
            }
            return EncryptedBackupFile.isEncrypted(path)
        }
        return encrypted ?? false
    }

    /// `backup:restore` for a picked path: the confirmation, then the bundle restore or,
    /// for a bare (optionally encrypted) SQLite database file, `runRestore`. Errors resolve as `{ success: false, error: String(err) }`.
    public func restore(path: String, passphrase: String?, confirm: @Sendable () async -> Bool) async -> JSONValue {
        guard BackupFiles.exists(path) else {
            return .object(["success": .bool(false), "error": .string("Backup file not found")])
        }
        // `beginNativeMaintenance`: a restore never overlaps a running backup snapshot.
        guard backupTask == nil else {
            return .object(["success": .bool(false), "error": .string(Self.maintenanceConflict)])
        }
        guard await confirm() else {
            return .object(["success": .bool(false), "error": .string("Restore cancelled by user")])
        }
        guard !restoreInFlight else {
            return .object(["success": .bool(false), "error": .string("A restore is already in progress")])
        }
        guard backupTask == nil else {
            return .object(["success": .bool(false), "error": .string(Self.maintenanceConflict)])
        }
        restoreInFlight = true
        defer {
            restoreInFlight = false
            resumeMaintenanceWaiters()
        }
        let lower = path.lowercased()
        let isBundle = lower.hasSuffix(".visionbak") || lower.hasSuffix(".visionbak.enc")
        do {
            return try await keepingAwake("Restore") {
                isBundle
                    ? try await runBundleRestore(path, passphrase: passphrase)
                    : try await runRestore(path, passphrase: passphrase)
            }
        } catch {
            logger.log("error", "[backup] restore failed: \(backupErrorMessage(error))")
            return .object(["success": .bool(false), "error": .string(backupErrorString(error))])
        }
    }

    /// The texts to try for a typed passphrase: as typed, then trimmed as `setPassphrase` stores it.
    static func passphraseCandidates(_ typed: String) -> [String] {
        let trimmed = trimPassphrase(typed)
        return trimmed.isEmpty || trimmed == typed ? [typed] : [typed, trimmed]
    }

    /// The requested passphrase's candidates, else the stored passphrase.
    private func restorePassphrases(_ requested: String?) async throws -> [String] {
        if let requested, !requested.isEmpty { return Self.passphraseCandidates(requested) }
        guard let stored = await passphrase() else { throw BackupFailure(BackupPassphrase.required) }
        return [stored]
    }

    /// `body` with each passphrase until one opens the backup.
    private static func trying<Value: Sendable>(
        _ passphrases: [String], _ body: @escaping @Sendable (String) throws -> Value
    ) async throws -> Value {
        for passphrase in passphrases.dropLast() {
            do {
                return try await runBlocking { try body(passphrase) }
            } catch {
                guard isWrongPassphrase(error) else { throw error }
            }
        }
        guard let last = passphrases.last else { throw BackupFailure(BackupPassphrase.required) }
        return try await runBlocking { try body(last) }
    }

    private static func isWrongPassphrase(_ error: any Error) -> Bool {
        let message = backupErrorMessage(error)
        return message == BackupPassphrase.invalid
            || PathUtilities.contains(message, invalidPassphrasePattern, caseInsensitive: true)
    }

    private static let invalidPassphrasePattern =
        #"bad decrypt|wrong final block|unable to authenticate|missing metadata\.json|missing db\.sqlite3|end of central directory|not a zip file"#

    /// `runBundleRestore`.
    public func runBundleRestore(_ bundlePath: String, passphrase requested: String?) async throws -> JSONValue {
        guard !bundlePath.isEmpty else { throw BackupFailure("No backup file specified") }
        guard BackupFiles.exists(bundlePath) else { throw BackupFailure("File not found: \(bundlePath)") }
        let encrypted = BackupBundle.isEncrypted(bundlePath)
        let secrets = encrypted ? try await restorePassphrases(requested) : []
        let opened: OpenedBundle
        do {
            let parent = context.temporaryDirectory
            if encrypted {
                opened = try await Self.trying(secrets) {
                    try BackupBundle.open(bundlePath, passphrase: $0, temporaryParent: parent)
                }
            } else {
                opened = try await runBlocking {
                    try BackupBundle.open(bundlePath, passphrase: nil, temporaryParent: parent)
                }
            }
        } catch {
            if encrypted, Self.isWrongPassphrase(error) { throw BackupFailure(BackupPassphrase.invalid) }
            throw error
        }
        defer { opened.cleanup() }
        let runtime = try await requireRuntime()
        // metadata.json is untrusted bundle content. Activation verifies the database itself
        // and refuses it unless it matches what the metadata recorded.
        let declaredVersion = BackupRestore.metadataSchemaVersion(opened.metadata)
        if let declaredVersion {
            let current = await runtime.packagedMigrationVersion()
            try BackupRestore.assertSchemaCompatible(declaredVersion, current: current, noun: "bundle")
        }
        let logger = self.logger
        let warning = try await BackupRestore.restoreBundle(
            runtime, databasePath: opened.databasePath, attachmentsDirectory: opened.attachmentsDirectory,
            expectedSchemaVersion: declaredVersion, expectedSha256: BackupRestore.metadataSha256(opened.metadata),
            log: { logger.log("error", "[backup] \($0)") })
        var result: [String: JSONValue] = [
            "success": .bool(true), "file": .string(bundlePath), "frontendState": opened.frontendState ?? .null,
        ]
        if let warning { result["warning"] = .string(warning) }
        return .object(result)
    }

    /// `runRestore`: a bare Vision SQLite database file (for example a pre-migration copy the
    /// backend wrote), optionally encrypted. Any other file is refused (`BACKUP_UNRECOGNIZED`).
    public func runRestore(_ filePath: String, passphrase requested: String?) async throws -> JSONValue {
        guard !filePath.isEmpty else { throw BackupFailure("No backup file specified") }
        guard BackupFiles.exists(filePath) else { throw BackupFailure("File not found: \(filePath)") }
        var source = filePath
        var temporary: String?
        defer { if let temporary { BackupFiles.remove(temporary) } }
        if EncryptedBackupFile.isEncrypted(filePath) {
            let secrets = try await restorePassphrases(requested)
            let directory = try BackupFiles.makeTemporaryDirectory(
                prefix: "vision_restore_", in: context.temporaryDirectory)
            temporary = directory
            let destination = PathUtilities.join(
                directory,
                "vision_restore_\(epochMilliseconds(now()))_\(ProcessInfo.processInfo.processIdentifier).sqlite3")
            try await Self.trying(secrets) {
                try EncryptedFile.decrypt(
                    encryptedPath: filePath, destinationPath: destination, passphrase: $0,
                    format: EncryptedBackupFile.format)
            }
            source = destination
        }
        let restoreSource = source
        let fileSystem = LocalFileSystem()
        guard DatabaseStatistics.isDatabaseFile(restoreSource, fileSystem: fileSystem) else {
            throw NativeRuntimeError(
                "BACKUP_UNRECOGNIZED",
                "This file is not a Vision backup. Choose a .visionbak backup or a Vision SQLite database file.")
        }
        let runtime = try await requireRuntime()
        if let header = try? DatabaseStatistics.parseHeader(
            try fileSystem.readHead(restoreSource, length: DatabaseStatistics.headerBytes))
        {
            let current = await runtime.packagedMigrationVersion()
            try BackupRestore.assertSchemaCompatible(header.userVersion, current: current)
        }
        let logger = self.logger
        try await BackupRestore.restoreDatabase(
            runtime, source: restoreSource, log: { logger.log("error", "[backup] \($0)") })
        return .object(["success": .bool(true), "file": .string(filePath)])
    }
}
