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
    /// Whether the app asks once if automatic backups may stay unencrypted. The Demo does not.
    public var asksAboutPlainBackups: Bool

    public init(
        environment: [String: String], appVersion: String, userDataDirectory: String, homeDirectory: String,
        appName: String, temporaryDirectory: String? = nil, asksAboutPlainBackups: Bool = true
    ) {
        self.environment = environment
        self.appVersion = appVersion
        self.userDataDirectory = userDataDirectory
        self.homeDirectory = homeDirectory
        self.appName = appName
        self.temporaryDirectory = temporaryDirectory
        self.asksAboutPlainBackups = asksAboutPlainBackups
    }
}

/// The files a restore reads, by name; `BackupService.restore` then looks at the content.
public enum RestorableFile: Sendable {
    /// Any case; the restore picker offers the same ones.
    public static let extensions = ["visionbak.enc", "visionbak", "sqlite3", "enc"]

    public static func hasKnownExtension(_ path: String) -> Bool {
        let lower = path.lowercased()
        return extensions.contains { lower.hasSuffix(".\($0)") }
    }
}

/// Runs blocking file and crypto work off the cooperative thread pool.
func runBlocking<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
        DispatchQueue.global(qos: .utility).async {
            continuation.resume(with: Result { try work() })
        }
    }
}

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

/// A finished backup.
public struct BackupReceipt: Equatable, Sendable {
    public let file: String
    public let encrypted: Bool
    /// Older backups the retention rule removed from the folder.
    public let removedBackups: Int
    /// What the user should know although the backup succeeded.
    public let warning: String?

    public init(file: String, encrypted: Bool = false, removedBackups: Int = 0, warning: String? = nil) {
        self.file = file
        self.encrypted = encrypted
        self.removedBackups = removedBackups
        self.warning = warning
    }
}

/// A finished restore: the database and the attachments are the backup's now.
public struct RestoredBackup: Equatable, Sendable {
    public let file: String
    /// The settings this Mac keeps outside the database, as the backup carried them.
    public let localState: JSONValue?

    public init(file: String, localState: JSONValue? = nil) {
        self.file = file
        self.localState = localState
    }
}

/// Backups and restores of the database file, the attachments and this Mac's settings. One runs
/// at a time. Dialogs stay with the app; this type has no AppKit dependency.
public actor BackupService: Sendable {
    private let context: BackupContext
    private let settings: any BackupSettingsStore
    private let runtimeProvider: @Sendable () async -> (any BackupRuntime)?
    private let passphraseStoreFactory: @Sendable (String) -> (any PassphraseStore)?
    private let logger: any RuntimeLogging
    private let now: @Sendable () -> Date
    /// `backupInFlight`: the running backup, which a quit-time backup waits for.
    private var backupTask: Task<Result<BackupReceipt, BackupFailure>, Never>?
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
            let value = Self.trimPassphrase(passphrase)
            let result = BackupPassphrase.set(value, store: try await passphraseStore())
            // Whoever removes the passphrase accepts unencrypted backups. With one, the question
            // comes back if the Keychain ever loses it.
            if result.success {
                await DiagnosticLog.shared.attempt("record the choice for unencrypted backups") {
                    try await recordPlainBackupChoice(made: value.isEmpty)
                }
            }
            return result
        } catch {
            return PassphraseUpdateResult(success: false, available: true, error: BackupFailure(wrapping: error).message)
        }
    }

    // MARK: - The question about unencrypted automatic backups (ADR-306)

    /// `settings.json`: the user chose what happens to automatic backups without a passphrase.
    /// This Mac's own, like the passphrase: a backup does not carry it to another Mac.
    static let plainBackupChoiceKey = "plainBackupChoiceMade"

    /// The question to ask, or nil: automatic backups are off or encrypted, or the user chose.
    public func plainBackupQuestion(stored: BackupSettingsValue?) async -> PlainBackupQuestion? {
        guard context.asksAboutPlainBackups else { return nil }
        let effective = BackupSettings.resolved(stored, defaultDirectory: defaultICloudBackupDirectory)
        guard !effective.backupDir.isEmpty, effective.backupOnQuit || effective.backupDaily,
            await settings.currentSettings()[Self.plainBackupChoiceKey] != .bool(true)
        else { return nil }
        let status = await encryptionStatus()
        guard !status.hasEnvPassphrase, !status.hasStoredPassphrase else { return nil }
        let isChosen = !(stored?.backupDir ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let isWaiting = isChosen ? false : await !hasBackups(in: effective.backupDir)
        return PlainBackupQuestion(folder: effective.backupDir, isWaiting: isWaiting)
    }

    public func recordPlainBackupChoice(made: Bool) async throws {
        try await settings.updateSettings { $0[Self.plainBackupChoiceKey] = made ? .bool(true) : nil }
    }

    /// Whether this Mac has put a backup there before.
    private func hasBackups(in directory: String) async -> Bool {
        guard let device = try? await deviceId() else { return true }
        let names = try? await runBlocking { try FileManager.default.contentsOfDirectory(atPath: directory) }
        return names?.contains { $0.hasPrefix("vision_backup_\(device)_") } ?? false
    }

    /// Nobody chose the iCloud Drive default, so its first unencrypted backup waits for the answer.
    private func waitsForPlainBackupChoice(_ stored: BackupSettingsValue?) async -> Bool {
        guard await plainBackupQuestion(stored: stored)?.isWaiting == true else { return false }
        logger.log("log", "[backup] no automatic backup until the user chooses whether it is encrypted")
        return true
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

    /// One backup at a time, and none while a restore runs. `localState` is what
    /// `NativeShellStorage.backupState` holds.
    public func runBackup(
        destination: String, localState: JSONValue?
    ) async throws(BackupFailure) -> BackupReceipt {
        try await runExclusively { await self.backupResult(destination: destination, localState: localState) }.get()
    }

    /// The backup before an update, which the backup history leaves out. It answers with a `Result`:
    /// the compiler of Xcode 26.6 crashed on the release build of a caller that caught this typed
    /// error together with the error of another call.
    public func runPreUpdateBackup(destination: String) async -> Result<BackupReceipt, BackupFailure> {
        await runExclusively { await self.bundleResult(destination: destination, localState: nil) }
    }

    private func runExclusively(
        _ backup: @escaping @Sendable () async -> Result<BackupReceipt, BackupFailure>
    ) async -> Result<BackupReceipt, BackupFailure> {
        guard backupTask == nil else { return .failure(BackupFailure("A backup is already in progress")) }
        guard !restoreInFlight else { return .failure(BackupFailure("A restore is in progress")) }
        let task = Task { await keepingAwake("Backup") { await backup() } }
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

    private func bundleResult(
        destination: String, localState: JSONValue?
    ) async -> Result<BackupReceipt, BackupFailure> {
        do {
            return .success(try await runBundleBackup(destination: destination, localState: localState))
        } catch {
            return .failure(BackupFailure(wrapping: error))
        }
    }

    private func backupResult(
        destination: String, localState: JSONValue?
    ) async -> Result<BackupReceipt, BackupFailure> {
        let result = await bundleResult(destination: destination, localState: localState)
        // A receipt write failure must not turn a successfully created backup into a failed one.
        if !destination.isEmpty {
            var history = await backupHistory(directory: destination)
            switch result {
            case .success(let receipt):
                let name = PathUtilities.basename(receipt.file)
                let completed = now()
                let digest = try? await runBlocking {
                    try BackupHistory.fingerprint(directory: destination, name: name)
                }
                history.file = .init(
                    name: name, completed: completed, encrypted: receipt.encrypted, bytes: digest?.bytes,
                    checksum: digest?.hex)
                history.verification = digest == nil ? .unavailable : nil
                history.failure = nil
            case .failure:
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

    /// A verified database snapshot and the attachments into a private
    /// work directory (captured while the backend is stopped, ADR-207), the bundle built there,
    /// then either encrypted into `destination` (v2, when a passphrase is configured) or moved
    /// there as is, then retention.
    private func runBundleBackup(destination: String, localState: JSONValue?) async throws -> BackupReceipt {
        guard !destination.isEmpty else { throw BackupFailure("No backup directory configured") }
        let runtime = try await requireRuntime()
        let deviceId = try await deviceId()
        // Read before the backend stops: a stored passphrase the Keychain will not hand over
        // fails the backup instead of writing it unencrypted.
        let secret = try await encryptingPassphrase()
        let work = try BackupFiles.makeTemporaryDirectory(prefix: BackupFiles.backupPrefix, in: context.temporaryDirectory)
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
        let appVersion = context.appVersion
        let date = now()
        // With a passphrase the plain archive is built in the private work directory and
        // only its encrypted form reaches `destination`.
        let bundleDirectory = secret == nil ? destination : work
        let bundlePath = try await runBlocking {
            try BackupBundle.create(
                destinationDirectory: bundleDirectory, deviceId: deviceId, appVersion: appVersion,
                databasePath: databasePath, database: BundleDatabaseInfo(report: report),
                attachmentsDirectory: attachments, frontendState: localState, now: date)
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
        return BackupReceipt(file: finalPath, encrypted: encrypted, removedBackups: removed, warning: warning)
    }

    /// The `will-quit` backup: when the effective settings (with the iCloud Drive default)
    /// enable it, a bundle without this Mac's settings. A backup already running is awaited
    /// instead of starting a second one. Failures are logged; the caller's quit timeout
    /// bounds the whole step. The outcome drives Electron's `backup.done` / `backup.failed`
    /// notification; `nil` means no quit backup ran.
    @discardableResult
    public func runQuitBackup(stored: BackupSettingsValue?) async -> QuitBackupOutcome? {
        if restoreInFlight {
            logger.log("warn", "[backup] quit: a restore is in progress; skipping the quit backup")
            return nil
        }
        if let running = backupTask {
            logger.log("log", "[backup] quit: waiting for the backup already in progress")
            _ = await running.value
            return nil
        }
        let effective = BackupSettings.resolved(stored, defaultDirectory: defaultICloudBackupDirectory)
        guard effective.backupOnQuit, !effective.backupDir.isEmpty else { return nil }
        guard await !waitsForPlainBackupChoice(stored) else { return nil }
        do {
            let receipt = try await runBackup(destination: effective.backupDir, localState: nil)
            if let warning = receipt.warning { logger.log("warn", "[backup] \(warning)") }
            logger.log("log", "[backup] quit backup saved: \(receipt.file)")
            return .saved
        } catch {
            logger.log("error", "[backup] Backup on quit failed: \(error.message)")
            return .failed
        }
    }

    /// A day's backup counts for this long, so one made a little earlier every day still comes daily.
    static let dailyInterval: TimeInterval = 20 * 3600

    /// The backup of an app that stays open for days, where quitting never makes one: when the
    /// effective settings ask for it and the newest one in the folder is about a day old. `nil`
    /// means nothing was due.
    public func runDailyBackup(stored: BackupSettingsValue?) async -> QuitBackupOutcome? {
        let effective = BackupSettings.resolved(stored, defaultDirectory: defaultICloudBackupDirectory)
        guard effective.backupDaily, !effective.backupDir.isEmpty, !restoreInFlight, backupTask == nil else {
            return nil
        }
        let last = await backupHistory(directory: effective.backupDir).file?.completed
        // A clock that was ahead must not hold the next backup back.
        if let last, (0..<Self.dailyInterval).contains(now().timeIntervalSince(last)) { return nil }
        guard await !waitsForPlainBackupChoice(stored) else { return nil }
        guard !restoreInFlight, backupTask == nil else { return nil }
        do {
            let receipt = try await runBackup(destination: effective.backupDir, localState: nil)
            logger.log("log", "[backup] daily backup saved: \(receipt.file)")
            return .saved
        } catch {
            logger.log("error", "[backup] Daily backup failed: \(error.message)")
            return .failed
        }
    }

    // MARK: - Restore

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

    /// Replaces the database and the attachments by the backup's: a `.visionbak` bundle or a bare
    /// (optionally encrypted) SQLite database file. `willReplace` runs once the file is open and
    /// fits this version of Vision, just before the data changes; a wrong passphrase or a damaged
    /// file never gets there. After a failure the data is what it was.
    public func restore(
        path: String, passphrase: String?, willReplace: @Sendable () async -> Void
    ) async throws(BackupFailure) -> RestoredBackup {
        guard RestorableFile.hasKnownExtension(path) else { throw BackupFailure("Unsupported backup file extension") }
        guard BackupFiles.exists(path) else { throw BackupFailure("Backup file not found") }
        guard !restoreInFlight else { throw BackupFailure("A restore is already in progress") }
        // A restore never overlaps a running backup snapshot.
        guard backupTask == nil else {
            throw BackupFailure("A native backup, restore or update is already in progress")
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
                    ? try await restoreBundle(path, passphrase: passphrase, willReplace: willReplace)
                    : try await restoreDatabase(path, passphrase: passphrase, willReplace: willReplace)
            }
        } catch {
            logger.log("error", "[backup] restore failed: \(backupErrorMessage(error))")
            throw BackupFailure(wrapping: error)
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
        guard let stored = await passphrase() else { throw BackupPassphrase.required }
        return [stored]
    }

    /// `body` with each passphrase until one opens the backup.
    private static func trying<Value: Sendable>(
        _ passphrases: [String], _ body: @escaping @Sendable (String) throws -> Value
    ) async throws -> Value {
        for passphrase in passphrases.dropLast() {
            do {
                return try await runBlocking { try body(passphrase) }
            } catch let failure as BackupFailure where failure.reason == .passphraseInvalid {
                continue
            }
        }
        guard let last = passphrases.last else { throw BackupPassphrase.required }
        return try await runBlocking { try body(last) }
    }

    private func restoreBundle(
        _ bundlePath: String, passphrase requested: String?, willReplace: @Sendable () async -> Void
    ) async throws -> RestoredBackup {
        let encrypted = BackupBundle.isEncrypted(bundlePath)
        let parent = context.temporaryDirectory
        let opened: OpenedBundle
        if encrypted {
            opened = try await Self.trying(try await restorePassphrases(requested)) {
                try BackupBundle.open(bundlePath, passphrase: $0, temporaryParent: parent)
            }
        } else {
            opened = try await runBlocking {
                try BackupBundle.open(bundlePath, passphrase: nil, temporaryParent: parent)
            }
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
        await willReplace()
        let warning = try await BackupRestore.restoreBundle(
            runtime, databasePath: opened.databasePath, attachmentsDirectory: opened.attachmentsDirectory,
            expectedSchemaVersion: declaredVersion, expectedSha256: BackupRestore.metadataSha256(opened.metadata),
            log: { logger.log("error", "[backup] \($0)") })
        // Only the cleanup of the previous attachments failed: nothing the user can act on.
        if let warning { logger.log("warn", "[backup] restore: \(warning)") }
        return RestoredBackup(file: bundlePath, localState: opened.frontendState)
    }

    /// A bare Vision SQLite database file (for example a pre-migration copy the backend wrote),
    /// optionally encrypted. Any other file is refused (`BACKUP_UNRECOGNIZED`).
    private func restoreDatabase(
        _ filePath: String, passphrase requested: String?, willReplace: @Sendable () async -> Void
    ) async throws -> RestoredBackup {
        var source = filePath
        var temporary: String?
        defer { if let temporary { BackupFiles.remove(temporary) } }
        if EncryptedBackupFile.isEncrypted(filePath) {
            let secrets = try await restorePassphrases(requested)
            let directory = try BackupFiles.makeTemporaryDirectory(
                prefix: BackupFiles.restorePrefix, in: context.temporaryDirectory)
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
        // SQLite keeps the newest changes beside the file while an app has it open, or after a crash.
        // Only the file itself is copied, so those changes would be missing without a word.
        guard !["-wal", "-journal"].contains(where: { (BackupFiles.size(restoreSource + $0) ?? 0) > 0 }) else {
            throw NativeRuntimeError(
                "BACKUP_DATABASE_IN_USE",
                "This database file has changes that are not saved into it yet, so restoring it would lose them. "
                    + "Open the app it belongs to, create a backup there and restore that backup.")
        }
        let runtime = try await requireRuntime()
        if let header = try? DatabaseStatistics.parseHeader(
            try fileSystem.readHead(restoreSource, length: DatabaseStatistics.headerBytes))
        {
            let current = await runtime.packagedMigrationVersion()
            try BackupRestore.assertSchemaCompatible(header.userVersion, current: current)
        }
        let logger = self.logger
        await willReplace()
        try await BackupRestore.restoreDatabase(
            runtime, source: restoreSource, log: { logger.log("error", "[backup] \($0)") })
        return RestoredBackup(file: filePath)
    }
}
