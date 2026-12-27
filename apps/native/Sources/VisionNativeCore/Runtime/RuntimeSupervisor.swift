public import Foundation

/// The supervisor's lifecycle, for logs and tests.
public enum RuntimePhase: Sendable, Equatable {
    case idle
    case locatingPayload
    case preparingDatabase
    case seedingDemo
    case startingBackend
    /// The backend backs the database up before it applies pending migrations (ADR-242/263).
    case backingUpDatabase
    case waitingForReadiness
    case running(URL)
    case stopping
    case stopped
    case failed(String)
}

public struct SupervisorConfiguration: Sendable {
    /// The app's environment (`ProcessInfo.processInfo.environment`). Children only get
    /// the allowlisted keys.
    public var environment: [String: String]
    public var homeDirectory: String
    /// `Bundle.main.resourcePath`.
    public var resourcesDirectory: String?
    /// Vision Native or Vision Native Demo: the data directory and runtime id.
    public var variant: NativeVariant
    /// Whether `VISION_NATIVE_RUNTIME_DIR` is honoured (Debug builds only, like the
    /// backend URL override).
    public var allowPayloadOverride: Bool
    /// The in-process Swift backend's connection, which the runtime suspends while the
    /// database file must have no writer (ADR-270).
    public var databaseHolder: (any InProcessDatabaseHolder)?
    /// The database tool's commands (`verify`, `snapshot`, `create`) and the boot
    /// migration, in-process (P29, ADR-272).
    public var databaseFiles: (any DatabaseFileOperations)?
    /// Exports `runtime.env`'s market-data keys to the app process at each start (ADR-272).
    public var exportEnvironment: (@Sendable ([String: String?]) -> Void)?
    /// The in-process backend's background work (ADR-272): the ported warmup (P27), the
    /// analysis monitor scheduler and the resume of recoverable AI investigations, the work
    /// the Bun entry point started after it listened. It starts that work and returns once the
    /// first navigation may begin — the materialized views settled, the gate Electron's
    /// `pingReady` holds on `/health/detailed`. The supervisor awaits it once per process.
    public var inProcessWarmup: (@Sendable () async -> Void)?

    public init(
        environment: [String: String],
        homeDirectory: String,
        resourcesDirectory: String?,
        allowPayloadOverride: Bool = false,
        variant: NativeVariant = .standard,
        databaseHolder: (any InProcessDatabaseHolder)? = nil,
        databaseFiles: (any DatabaseFileOperations)? = nil,
        exportEnvironment: (@Sendable ([String: String?]) -> Void)? = nil,
        inProcessWarmup: (@Sendable () async -> Void)? = nil
    ) {
        self.databaseHolder = databaseHolder
        self.databaseFiles = databaseFiles
        self.exportEnvironment = exportEnvironment
        self.environment = environment
        self.homeDirectory = homeDirectory
        self.resourcesDirectory = resourcesDirectory
        self.variant = variant
        self.allowPayloadOverride = allowPayloadOverride
        self.inProcessWarmup = inProcessWarmup
    }
}

/// The supervisor's quit lifecycle. A quit is requested from `shutdown()` until the next
/// `launch()`; a launch is refused only while the shutdown runs.
enum SupervisorQuit: Equatable, Sendable {
    /// No quit since the last launch.
    case idle
    /// `shutdown()` is running.
    case inProgress
    /// `shutdown()` returned; the next launch clears it.
    case done

    var requested: Bool { self != .idle }
}

/// Starts, supervises and stops Vision Native's runtime, following `launch()` and the
/// `will-quit` handler in `packaging/electron/main.ts`:
///
///     idle → locatingPayload → preparingDatabase → seedingDemo → startingBackend
///          → waitingForReadiness → running(url) → stopping → stopped
///
/// Any step can end in `failed(reason)`; the backend it started is then stopped, and
/// `launch()` may be called again (Retry). A quit during a
/// launch does not wait for it: the launch is cancelled and stops at its next phase.
public actor RuntimeSupervisor: BackupSettingsStore {
    private let configuration: SupervisorConfiguration
    private let dependencies: RuntimeDependencies
    private let instanceLock: any InstanceLocking
    private let logger: any RuntimeLogging
    public private(set) var phase: RuntimePhase = .idle
    private var runtime: NativeRuntime?
    private var launchTask: Task<URL, any Error>?
    /// Whether the in-process backend's background work has started; it starts once per
    /// process, on the first launch that opened the database.
    private var backgroundWorkStarted = false
    /// Whether a quit is running or has run since the last launch.
    private var quit: SupervisorQuit = .idle
    private var logRotated = false

    public init(
        configuration: SupervisorConfiguration,
        dependencies: RuntimeDependencies,
        instanceLock: any InstanceLocking,
        logger: any RuntimeLogging
    ) {
        self.configuration = configuration
        self.dependencies = dependencies
        self.instanceLock = instanceLock
        self.logger = logger
    }

    /// The live supervisor for the app. `main.log` is rotated only once the
    /// single-instance lock is held, so a second instance never renames it.
    public static func live(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: String = FileManager.default.homeDirectoryForCurrentUser.path,
        resourcesDirectory: String? = Bundle.main.resourcePath,
        allowPayloadOverride: Bool,
        variant: NativeVariant = .standard,
        databaseHolder: (any InProcessDatabaseHolder)? = nil,
        databaseFiles: (any DatabaseFileOperations)? = nil,
        inProcessWarmup: (@Sendable () async -> Void)? = nil
    ) -> RuntimeSupervisor {
        let log = FileRuntimeLog(path: logPath(variant: variant, homeDirectory: homeDirectory), rotate: false)
        DiagnosticLog.shared.connect(to: log)
        return RuntimeSupervisor(
            configuration: SupervisorConfiguration(
                environment: environment, homeDirectory: homeDirectory, resourcesDirectory: resourcesDirectory,
                allowPayloadOverride: allowPayloadOverride, variant: variant, databaseHolder: databaseHolder,
                databaseFiles: databaseFiles, exportEnvironment: { values in ProcessEnvironment.export(values) },
                inProcessWarmup: inProcessWarmup),
            dependencies: .live(),
            instanceLock: FileInstanceLock(),
            logger: log
        )
    }

    private var fileSystem: any RuntimeFileSystem { dependencies.fileSystem }

    private func enter(_ next: RuntimePhase) {
        phase = next
        logger.log("log", "[runtime] phase \(next)")
    }

    private static let shuttingDownError = NativeRuntimeError("SHUTTING_DOWN", "Vision Native is quitting.")

    private func checkShutdown() throws {
        if quit.requested { throw Self.shuttingDownError }
    }

    /// Enters the next launch phase unless a quit has been requested meanwhile.
    private func enterLaunchPhase(_ next: RuntimePhase) throws {
        try checkShutdown()
        enter(next)
    }

    /// Starts the runtime once and returns the frontend URL (`http://localhost:<port>`).
    /// Concurrent callers share one launch; after a failure the next call retries.
    public func launch() async throws -> URL {
        if case .running(let url) = phase { return url }
        if let launchTask { return try await launchTask.value }
        guard quit != .inProgress else { throw Self.shuttingDownError }
        quit = .idle
        let task = Task { try await self.performLaunch() }
        launchTask = task
        do {
            let url = try await task.value
            launchTask = nil
            try checkShutdown()
            enter(.running(url))
            return url
        } catch {
            launchTask = nil
            // The quit owns the phase (`stopping`, then `stopped`) and the processes. A step
            // that fails because the quit tore its work down (the staging generation it was
            // verifying, say) reports the quit, not that consequence.
            if quit.requested {
                logger.log("log", "[runtime] launch interrupted by quit: \(error)")
                throw Self.shuttingDownError
            }
            let reason = (error as? any LocalizedError)?.errorDescription ?? error.localizedDescription
            logger.log("error", "[runtime] launch failed: \(error)")
            enter(.failed(reason))
            throw error
        }
    }

    /// A failed launch stops the backend it started, so a Retry starts from a clean backend
    /// and a quit does not leave one behind.
    private func performLaunch() async throws -> URL {
        do {
            return try await launchSteps()
        } catch {
            if !quit.requested, let runtime {
                do {
                    try await runtime.stop()
                } catch {
                    logger.log("warn", "[runtime] could not stop the backend after a failed launch: \(error)")
                }
            }
            throw error
        }
    }

    private func launchSteps() async throws -> URL {
        let layout = try RuntimeLayout(variant: configuration.variant, homeDirectory: configuration.homeDirectory)
        try fileSystem.createDirectory(layout.userDataDirectory, mode: 0o700)
        guard try instanceLock.acquire(layout.instanceLock) else {
            throw NativeRuntimeError(
                "NATIVE_ALREADY_RUNNING",
                "Another Vision Native instance is already running. Quit it before opening this one.")
        }
        if !logRotated {
            logRotated = true
            logger.rotate()
        }

        try enterLaunchPhase(.locatingPayload)
        if !configuration.allowPayloadOverride, configuration.environment[RuntimePayload.environmentKey] != nil {
            logger.log("warn", "[runtime] \(RuntimePayload.environmentKey) is ignored in Release builds.")
        }
        let payload = try RuntimePayload.locate(
            environment: configuration.environment,
            resourcesDirectory: configuration.resourcesDirectory,
            allowOverride: configuration.allowPayloadOverride,
            fileSystem: fileSystem)
        logger.log("log", "[runtime] payload \(payload.runtimeDirectory) (\(payload.source))")
        let appPort = await resolveAppPort(layout)
        try checkShutdown()
        let log = logger
        let runtime = try NativeRuntime(
            layout: layout,
            runtimeRoot: payload.runtimeDirectory,
            appPort: appPort,
            inheritedEnvironment: configuration.environment,
            dependencies: dependencies,
            recordBootPhase: { phase, milliseconds in log.log("log", "[runtime] \(phase) \(milliseconds) ms") },
            databaseHolder: configuration.databaseHolder,
            databaseFiles: configuration.databaseFiles,
            exportEnvironment: configuration.exportEnvironment)
        self.runtime = runtime

        try enterLaunchPhase(.preparingDatabase)
        try await runtime.ensureLayout()
        // A restore interrupted mid-switch is recovered by the Demo preparation, attachments
        // and database together, before any write or seed decision. A malformed journal or
        // an ambiguous switch fails the launch closed (ADR-207).
        try enterLaunchPhase(.seedingDemo)
        let clock = dependencies.clock
        let now: @Sendable () -> Date = { clock.now() }
        // Nil when the database is the user's own, which no seed ever replaces.
        let prepared =
            try await NativeDemo.holdsUserData(runtime: runtime, fileSystem: fileSystem)
            ? nil : try await NativeDemo.prepare(runtime: runtime, fileSystem: fileSystem, now: now)
        if let prepared, prepared.status == .current,
            let warning = try await NativeDemo.finalize(
                runtime: runtime, prepared: prepared, fileSystem: fileSystem, now: now)
        {
            logger.log("warn", warning)
        }
        // ADR-242/263: the start backs the database up into
        // <userData>/database/pre-migration-backups before it applies pending migrations,
        // some of which delete data. The splash says so while it runs.
        let schemaUpgrade = await runtime.pendingSchemaUpgrade()
        if let schemaUpgrade {
            logger.log(
                "log",
                "[pre-migration-backup] database at schema \(schemaUpgrade.databaseVersion), this build ships \(schemaUpgrade.packagedVersion); the backend backs it up before migrating"
            )
        }
        do {
            try enterLaunchPhase(schemaUpgrade != nil ? .backingUpDatabase : .startingBackend)
            let started = try await runtime.start()
            logger.log("log", "[runtime] backend \(started)")
            if let prepared, prepared.switchToken != nil {
                try checkShutdown()
                if let warning = try await NativeDemo.finalize(
                    runtime: runtime, prepared: prepared, fileSystem: fileSystem, now: now)
                {
                    logger.log("warn", warning)
                }
            }
        } catch {
            // During a quit the persisted switch plan is rolled back on the next launch.
            if let prepared, prepared.switchToken != nil, !quit.requested {
                try await NativeDemo.rollback(runtime: runtime, prepared: prepared, now: now)
            }
            throw error
        }

        try enterLaunchPhase(.waitingForReadiness)
        // The in-process backend's background work, once per process; it returns once the
        // materialized views settled (`pingReady`'s gate).
        if !backgroundWorkStarted, let warmup = configuration.inProcessWarmup {
            backgroundWorkStarted = true
            await warmup()
            try checkShutdown()
        }
        // The API client's base URL. Nothing listens on it (ADR-272): every request is
        // answered in-process; the persisted port only keeps the origin stable.
        let port = await runtime.currentAppPort
        guard let url = URL(string: "http://localhost:\(port)") else {
            throw NativeRuntimeError("BACKEND_URL_INVALID", "Invalid backend URL for port \(port)")
        }
        return url
    }

    // MARK: - settings.json

    /// `loadSettings` for a caller that only reads: a file that cannot be read is logged and
    /// answers empty.
    private func loadSettings(_ layout: RuntimeLayout) -> [String: JSONValue] {
        do {
            return try readSettings(layout)
        } catch {
            logger.log("error", "[settings] settings.json could not be read: \(error)")
            return [:]
        }
    }

    /// `settings.json`; a corrupt file is renamed to `settings.json.corrupt-<ms>`. Throws when
    /// the file is there but cannot be read or moved away, so a read-modify-write never
    /// replaces settings it did not see.
    private func readSettings(_ layout: RuntimeLayout) throws -> [String: JSONValue] {
        guard let data = try fileSystem.readIfPresent(layout.settings) else { return [:] }
        if let parsed = try? JSONValue.parse(data) { return parsed.objectValue ?? [:] }
        let corrupt = "\(layout.settings).corrupt-\(epochMilliseconds(dependencies.clock.now()))"
        try fileSystem.move(layout.settings, corrupt)
        logger.log("warn", "[settings] Corrupt settings.json renamed to \(corrupt)")
        return [:]
    }

    private func persistAppPort(_ port: Int, _ layout: RuntimeLayout) {
        do {
            var settings = try readSettings(layout)
            settings["appPort"] = .int(port)
            try fileSystem.writeFile(layout.settings, try JSONValue.object(settings).serialized(), mode: 0o600)
        } catch {
            logger.log("warn", "[port] failed to persist appPort: \(error)")
        }
    }

    /// `resolveAppPort`: the persisted random port, else a new one, persisted.
    private func resolveAppPort(_ layout: RuntimeLayout) async -> Int {
        if let persisted = AppSettings.persistedAppPort(loadSettings(layout)) { return persisted }
        let port = await AppSettings.pickRandomFreePort(ports: dependencies.ports, random: dependencies.random)
        persistAppPort(port, layout)
        return port
    }

    // MARK: - Shell settings

    private func settingsLayout() throws -> RuntimeLayout {
        try RuntimeLayout(variant: configuration.variant, homeDirectory: configuration.homeDirectory)
    }

    /// `settings.json` for the shell (window frame, language, splash theme, services mirror).
    public func currentSettings() -> [String: JSONValue] {
        guard let layout = try? settingsLayout() else { return [:] }
        return loadSettings(layout)
    }

    /// `updateSettings`: a read-modify-write that runs on this actor, so it never interleaves
    /// with the runtime's own `appPort` writes.
    public func updateSettings(_ update: @Sendable (inout [String: JSONValue]) -> Void) throws {
        let layout = try settingsLayout()
        try fileSystem.createDirectory(layout.userDataDirectory, mode: 0o700)
        var settings = try readSettings(layout)
        update(&settings)
        try fileSystem.writeFile(layout.settings, try JSONValue.object(settings).serialized(), mode: 0o600)
    }

    /// `RuntimeLayout.rawState`: the native-only mode's raw-state store (ADR-211).
    public nonisolated var rawStatePath: String {
        PathUtilities.join(
            configuration.variant.userDataDirectory(homeDirectory: configuration.homeDirectory), "native",
            configuration.variant.runtimeId, "raw-state.json")
    }

    /// The folder of `main.log` (`RuntimeLayout.appLog`), which "Open logs" opens.
    public nonisolated var logsDirectory: String {
        PathUtilities.dirname(Self.logPath(variant: configuration.variant, homeDirectory: configuration.homeDirectory))
    }

    static func logPath(variant: NativeVariant, homeDirectory: String) -> String {
        PathUtilities.join(variant.userDataDirectory(homeDirectory: homeDirectory), "logs", "main.log")
    }

    /// `settings.json`, read synchronously before the window exists (`readSavedWindowBounds`).
    /// Unlike `currentSettings()` it never renames a corrupt file.
    public nonisolated var settingsPath: String {
        PathUtilities.join(configuration.variant.userDataDirectory(homeDirectory: configuration.homeDirectory), "settings.json")
    }

    // MARK: - Backup

    /// The runtime backup and restore use (`activeRuntime` of mode "native"): only once the
    /// launch has finished and while no quit is in progress.
    public func backupRuntime() -> NativeRuntime? {
        guard case .running = phase, !quit.requested else { return nil }
        return runtime
    }

    /// The variant this supervisor runs.
    public nonisolated var variant: NativeVariant { configuration.variant }

    /// The Mac's time zone changed while the app is open (travel): the backend's "today" follows,
    /// as the screens' does.
    public func systemTimeZoneDidChange() async {
        await runtime?.updateTimeZone()
    }

    // MARK: - Quit

    /// The `will-quit` service shutdown; the quit-time backup runs before it
    /// (`ShellController.prepareForQuit`). It closes the in-process connection. Like Electron
    /// it does not wait for a launch in progress: the launch is cancelled (which ends its
    /// running tool), the runtime refuses to start anything further, and a Demo staging
    /// database without a persisted switch plan is dropped. The caller bounds it with the
    /// 45-second hard timeout.
    public func shutdown() async {
        quit = .inProgress
        defer { quit = .done }
        launchTask?.cancel()
        guard let runtime else {
            enter(.stopped)
            return
        }
        enter(.stopping)
        await runtime.beginShutdown()
        // No service outlives the app (ADR-272): the in-process connection closes with it,
        // so "keep services running on quit" has nothing to keep.
        do {
            try await runtime.stopBackend()
            await runtime.discardStagingRestore()
        } catch {
            logger.log("error", "runtime shutdown failed: \(error)")
        }
        enter(.stopped)
    }
}
