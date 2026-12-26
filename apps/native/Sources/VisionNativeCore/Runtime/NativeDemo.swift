public import Foundation

/// The synthetic Demo data a database holds (`demoSeed` in the runtime state): the generator
/// version and migration head it was created with, and the day its history ends on.
public struct DemoSeedIdentity: Sendable, Equatable {
    /// `DemoSeedGenerator.version` when the data was generated.
    public let generatorVersion: Int
    /// The migration version the Demo database was created at.
    public let schemaVersion: Int
    /// `YYYY-MM-DD`: the generator's reference date ("today" in the data).
    public let referenceDate: String
    /// Hash of the database file the database tool created; `nil` when unknown.
    public let databaseSha256: String?
    /// Rows per table of the freshly created database; empty for data seeded earlier.
    public let tableCounts: [String: Int]

    public init(
        generatorVersion: Int, schemaVersion: Int, referenceDate: String, databaseSha256: String?,
        tableCounts: [String: Int]
    ) {
        self.generatorVersion = generatorVersion
        self.schemaVersion = schemaVersion
        self.referenceDate = referenceDate
        self.databaseSha256 = databaseSha256
        self.tableCounts = tableCounts
    }
}

/// A database generation switch persisted before the live directory is renamed
/// (`pendingDatabaseSwitch` in the runtime marker, `DatabaseSwitchToken`).
public struct DatabaseSwitchToken: Codable, Sendable, Equatable {
    public static let currentVersion = 2
    public static let sqliteDirectoryKind = "sqlite-directory"

    public let version: Int
    public let kind: String
    public let liveDirectory: String
    public let previousDirectory: String
    public let activatedDirectory: String
    public let activatedAt: String

    public init(liveDirectory: String, previousDirectory: String, activatedDirectory: String, activatedAt: String) {
        version = Self.currentVersion
        kind = Self.sqliteDirectoryKind
        self.liveDirectory = liveDirectory
        self.previousDirectory = previousDirectory
        self.activatedDirectory = activatedDirectory
        self.activatedAt = activatedAt
    }

    /// `isSqliteSwitchToken`: a journal this version wrote.
    public static func isSqliteToken(_ value: JSONValue?) -> Bool {
        value?["version"] == .int(currentVersion) && value?["kind"] == .string(sqliteDirectoryKind)
    }
}

/// The result of `activateRestoredDatabase`.
public struct DatabaseActivation: Sendable, Equatable {
    public let switchToken: DatabaseSwitchToken
    public let validation: DatabaseFileReport
}

/// The runtime operations Demo seeding drives (`NativeDemoRuntime` in
/// `packaging/electron/runtime/native-demo.ts`, plus the database creation of its seed build).
public protocol DemoSeedingRuntime: Sendable {
    var layout: RuntimeLayout { get }
    func ensureLayout() async throws
    func discover() async throws
    func readState() async throws -> [String: JSONValue]?
    func writeState(set: [String: JSONValue], remove: [String]) async throws
    /// `recoverInterruptedRestore`: both restore journals, before any seed decision.
    func recoverInterruptedRestore() async throws
    /// The newest migration this build ships; 0 when it ships none.
    func packagedMigrationVersion() async -> Int
    /// A new database at the packaged migration head, loaded with a data-only SQL file.
    func createDatabaseFile(_ destination: String, seedSQL: String?) async throws -> DatabaseFileReport
    func rollbackDatabaseSwitch(_ token: JSONValue?) async throws
    func activateRestoredDatabase(_ path: String, expectedSchemaVersion: Int?, expectedSha256: String?) async throws
        -> DatabaseActivation
    func verifyDatabaseFile(_ path: String) async throws -> DatabaseFileReport
    func finalizeDatabaseSwitch(_ token: DatabaseSwitchToken) async throws
    func stop() async throws
}

/// The result of `prepareNativeDemo`.
public struct PreparedNativeDemo: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        case current
        case activated
    }

    public let status: Status
    public let seed: DemoSeedIdentity
    public let previousDemoSeed: JSONValue?
    public let resetRequested: Bool
    public let switchToken: DatabaseSwitchToken?
}

/// Synthetic Demo data activation (ADR-114) for Vision Native's own data directory. The data
/// is generated in-process by `DemoSeedGenerator`, dated from the day it is created.
public enum NativeDemo {
    public static let resetRequestName = "demo-reset-request.json"
    /// The scratch directory, below the data directory, where the seed database is created.
    public static let seedStagingName = "demo-seed-staging"
    /// The created seed database: migrated to the build's head and loaded with the seed.
    public static let seedDatabaseName = "vision-demo.sqlite3"
    /// The generated data-only SQL the database tool loads.
    public static let seedSQLName = "demo-seed.sql"

    /// `assertDemoRuntimeIsolation`: seeding only ever touches Vision Native's own runtime.
    /// The data directory and the runtime id must belong to the same variant.
    public static func assertIsolation(_ layout: RuntimeLayout) throws {
        guard NativeVariant.allCases.contains(where: { $0.runtimeId == layout.runtimeId }) else {
            throw NativeRuntimeError("DEMO_RUNTIME_UNSAFE", "Native Demo seeding requires the Vision Native runtime id")
        }
        guard let variant = NativeVariant.owning(userDataDirectory: layout.userDataDirectory),
            variant.runtimeId == layout.runtimeId,
            PathUtilities.dirname(layout.databaseDirectory) == layout.userDataDirectory
        else {
            throw NativeRuntimeError(
                "DEMO_RUNTIME_UNSAFE", "Native Demo seeding is restricted to the Vision Native data directory")
        }
    }

    /// `hasDemoResetRequest`: a regular `demo-reset-request.json` with `version: 1`,
    /// read through one `O_NOFOLLOW | O_NONBLOCK` descriptor.
    public static func hasResetRequest(_ layout: RuntimeLayout, fileSystem: any RuntimeFileSystem) throws -> Bool {
        try assertIsolation(layout)
        switch try fileSystem.readNoFollow(layout.demoResetRequest) {
        case .missing:
            return false
        case .unsafe:
            throw NativeRuntimeError("DEMO_RESET_UNSAFE", "Native Demo reset request is unsafe")
        case .contents(let data):
            guard let request = try? JSONValue.parse(data), request["version"] == .int(1) else {
                throw NativeRuntimeError("DEMO_RESET_INVALID", "Native Demo reset request is invalid")
            }
            return true
        }
    }

    /// `requestNativeDemoReset`: fresh Demo data is generated on the next launch.
    public static func requestReset(_ layout: RuntimeLayout, fileSystem: any RuntimeFileSystem, now: Date) throws {
        try assertIsolation(layout)
        try fileSystem.createDirectory(layout.userDataDirectory, mode: 0o700)
        let request = JSONValue.object(["version": .int(1), "requestedAt": .string(isoTimestamp(now))])
        try fileSystem.writeFile(layout.demoResetRequest, try request.serialized(), mode: 0o600)
    }

    private static func seedMarker(_ seed: DemoSeedIdentity, _ timeKey: String, _ date: Date) -> JSONValue {
        var marker: [String: JSONValue] = [
            "generatorVersion": .int(seed.generatorVersion),
            "schemaVersion": .int(seed.schemaVersion),
            "referenceDate": .string(seed.referenceDate),
            timeKey: .string(isoTimestamp(date)),
        ]
        if let databaseSha256 = seed.databaseSha256 { marker["databaseSha256"] = .string(databaseSha256) }
        return .object(marker)
    }

    /// The recorded Demo data when this build would generate the same content: the same
    /// generator version and migration head. The reference date does not count, so the Demo
    /// is never regenerated just because a day passed.
    static func currentSeed(_ marker: JSONValue?, schemaVersion: Int) -> DemoSeedIdentity? {
        guard marker?["generatorVersion"] == .int(DemoSeedGenerator.version),
            marker?["schemaVersion"] == .int(schemaVersion),
            let referenceDate = marker?["referenceDate"]?.stringValue
        else { return nil }
        return DemoSeedIdentity(
            generatorVersion: DemoSeedGenerator.version, schemaVersion: schemaVersion, referenceDate: referenceDate,
            databaseSha256: marker?["databaseSha256"]?.stringValue, tableCounts: [:])
    }

    /// Whether the database is the user's own: the standard variant with a database, whatever its
    /// seed record says. It is migrated in place after a verified copy and never seeded again; a
    /// new migration or generator version replaces the data of the Demo variant only. An
    /// interrupted restore is recovered first, because the live database can be missing in the
    /// middle of one.
    public static func holdsUserData(
        runtime: any DemoSeedingRuntime, fileSystem: any RuntimeFileSystem
    ) async throws -> Bool {
        let layout = runtime.layout
        try assertIsolation(layout)
        guard layout.runtimeId == NativeVariant.standard.runtimeId else { return false }
        try await runtime.ensureLayout()
        try await runtime.discover()
        try await runtime.recoverInterruptedRestore()
        return fileSystem.exists(layout.database)
    }

    /// `prepareNativeDemo`: recovers an interrupted restore, keeps current Demo data, or
    /// generates the seed for today (UTC), has the database tool create a database from it in
    /// a scratch directory of the data directory, and activates that as the next generation
    /// (the runtime copies and verifies it and refuses it unless its checksum and schema
    /// version match what the tool created) while keeping the previous generation for
    /// rollback. `generate` maps a reference date to its seed.
    public static func prepare(
        runtime: any DemoSeedingRuntime,
        reset: Bool = false,
        fileSystem: any RuntimeFileSystem,
        now: @Sendable () -> Date,
        generate: (String) throws -> GeneratedDemoSeed = { try DemoSeedGenerator.generate(referenceDate: $0) }
    ) async throws -> PreparedNativeDemo {
        let layout = runtime.layout
        try assertIsolation(layout)
        let resetRequested = try reset || hasResetRequest(layout, fileSystem: fileSystem)
        try await runtime.ensureLayout()
        try await runtime.discover()
        // Recover both generations before deciding whether the seed is current (ADR-207).
        // Database-only rollback would leave new attachments against the old data.
        try await runtime.recoverInterruptedRestore()
        let schemaVersion = await runtime.packagedMigrationVersion()
        guard schemaVersion > 0 else {
            throw NativeRuntimeError(
                "NATIVE_RUNTIME_INVALID", "This installation ships no database migrations. Reinstall Vision.")
        }
        let state = try await runtime.readState() ?? [:]
        if !resetRequested, let current = currentSeed(state["demoSeed"], schemaVersion: schemaVersion),
            fileSystem.exists(layout.database)
        {
            try await runtime.writeState(
                set: ["activeRuntime": .string("native"), "activation": .string("demo-native")],
                remove: ["demoSeedInProgress"])
            return PreparedNativeDemo(
                status: .current, seed: current, previousDemoSeed: nil, resetRequested: resetRequested,
                switchToken: nil)
        }
        let referenceDate = DemoSeedGenerator.referenceDate(for: now())
        let planned = DemoSeedIdentity(
            generatorVersion: DemoSeedGenerator.version, schemaVersion: schemaVersion, referenceDate: referenceDate,
            databaseSha256: nil, tableCounts: [:])
        try await runtime.writeState(
            set: [
                "activeRuntime": .string("native"),
                "activation": .string("demo-native"),
                "demoSeedInProgress": seedMarker(planned, "startedAt", now()),
            ],
            remove: [])
        let staging = PathUtilities.join(layout.userDataDirectory, seedStagingName)
        let created: DatabaseFileReport
        let activation: DatabaseActivation
        do {
            created = try await createSeedDatabase(
                runtime: runtime, staging: staging, referenceDate: referenceDate, schemaVersion: schemaVersion,
                fileSystem: fileSystem, generate: generate)
            activation = try await runtime.activateRestoredDatabase(
                created.file, expectedSchemaVersion: created.schemaVersion, expectedSha256: created.sha256)
        } catch {
            try? fileSystem.remove(staging)
            throw error
        }
        // The runtime staged and verified its own copy; the scratch directory has served.
        try? fileSystem.remove(staging)
        do {
            guard try fileSystem.sha256(layout.database).hex == created.sha256 else {
                throw NativeRuntimeError(
                    "DEMO_SEED_CHECKSUM_MISMATCH", "The activated Demo database does not match the created seed")
            }
        } catch {
            try await runtime.rollbackDatabaseSwitch(try JSONValue(encoding: activation.switchToken))
            throw error
        }
        let seed = DemoSeedIdentity(
            generatorVersion: DemoSeedGenerator.version, schemaVersion: created.schemaVersion,
            referenceDate: referenceDate, databaseSha256: created.sha256, tableCounts: created.tableCounts ?? [:])
        return PreparedNativeDemo(
            status: .activated, seed: seed, previousDemoSeed: state["demoSeed"], resetRequested: resetRequested,
            switchToken: activation.switchToken)
    }

    /// Generates the seed for `referenceDate` and has the database tool create a database at
    /// the packaged head from it in `staging` (`buildDemoSeed`). The database must be at
    /// `schemaVersion` with nothing pending and hold exactly the rows the generator promised.
    private static func createSeedDatabase(
        runtime: any DemoSeedingRuntime,
        staging: String,
        referenceDate: String,
        schemaVersion: Int,
        fileSystem: any RuntimeFileSystem,
        generate: (String) throws -> GeneratedDemoSeed
    ) async throws -> DatabaseFileReport {
        let seed = try generate(referenceDate)
        guard seed.referenceDate == referenceDate, !seed.sql.isEmpty else {
            throw NativeRuntimeError("DEMO_SEED_INVALID", "Synthetic Demo generator returned an invalid result")
        }
        try fileSystem.remove(staging)
        try fileSystem.createDirectory(staging, mode: 0o700)
        let sqlPath = PathUtilities.join(staging, seedSQLName)
        try fileSystem.writeText(sqlPath, seed.sql, mode: 0o600)
        let report = try await runtime.createDatabaseFile(
            PathUtilities.join(staging, seedDatabaseName), seedSQL: sqlPath)
        try? fileSystem.remove(sqlPath)
        guard report.pendingMigrations == 0, report.schemaVersion == schemaVersion else {
            throw NativeRuntimeError(
                "DATABASE_SCHEMA_MISMATCH", "The Demo database is not at this build's schema version")
        }
        guard let counts = report.tableCounts else {
            throw NativeRuntimeError(
                "DEMO_SEED_COUNT_MISMATCH", "The database tool did not report the Demo row counts")
        }
        for (table, expected) in seed.summary.tableCounts.sorted(by: { $0.key < $1.key })
        where counts[table] != expected {
            throw NativeRuntimeError("DEMO_SEED_COUNT_MISMATCH", "Synthetic Demo row count mismatch for \(table)")
        }
        return report
    }

    /// `finalizeNativeDemo`: after detailed readiness (the backend has started), the database
    /// must not have moved backwards and its stable tables must still hold the rows of the
    /// database the seed created; then the switch is finalized and the applied seed recorded.
    /// Returns a warning when the reset request could not be removed.
    public static func finalize(
        runtime: any DemoSeedingRuntime,
        prepared: PreparedNativeDemo,
        fileSystem: any RuntimeFileSystem,
        now: @Sendable () -> Date
    ) async throws -> String? {
        if let token = prepared.switchToken {
            let afterStart = try await runtime.verifyDatabaseFile(runtime.layout.database)
            guard afterStart.schemaVersion >= prepared.seed.schemaVersion else {
                throw NativeRuntimeError(
                    "DATABASE_SCHEMA_MISMATCH", "The Demo database schema moved backwards after startup")
            }
            if let counts = afterStart.tableCounts {
                try DatabaseStatistics.assertTableCountsEqual(
                    expected: prepared.seed.tableCounts, actual: counts, tables: DatabaseStatistics.stableTables)
            }
            try await runtime.finalizeDatabaseSwitch(token)
        }
        try await runtime.writeState(
            set: [
                "activeRuntime": .string("native"),
                "activation": .string("demo-native"),
                "demoSeed": seedMarker(prepared.seed, "appliedAt", now()),
            ],
            remove: ["demoSeedInProgress"])
        guard prepared.resetRequested else { return nil }
        do {
            try fileSystem.remove(runtime.layout.demoResetRequest)
            return nil
        } catch {
            return "The Demo database is ready, but its reset request could not be removed; the next launch may repeat the reset."
        }
    }

    /// `rollbackNativeDemo`: stops the backend, restores the previous generation and seed
    /// marker, and records the failure time.
    public static func rollback(
        runtime: any DemoSeedingRuntime,
        prepared: PreparedNativeDemo?,
        now: @Sendable () -> Date
    ) async throws {
        await DiagnosticLog.shared.attempt("demo rollback: stop the backend") { try await runtime.stop() }
        if let token = prepared?.switchToken {
            try await runtime.rollbackDatabaseSwitch(try JSONValue(encoding: token))
        }
        var set: [String: JSONValue] = [
            "activeRuntime": .string("native"),
            "activation": .string("demo-native"),
            "lastDemoSeedFailureAt": .string(isoTimestamp(now())),
        ]
        var remove = ["demoSeedInProgress"]
        if let previous = prepared?.previousDemoSeed {
            set["demoSeed"] = previous
        } else {
            remove.append("demoSeed")
        }
        try await runtime.writeState(set: set, remove: remove)
    }
}
