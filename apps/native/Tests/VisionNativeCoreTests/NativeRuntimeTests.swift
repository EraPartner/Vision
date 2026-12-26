import Darwin
import Foundation
import Testing
@testable import VisionNativeCore

@Suite struct NativeRuntimeLifecycleTests {
    @Test func firstStartCreatesTheLayoutAndMigratesInProcess() async throws {
        let harness = try Harness()
        let runtime = try harness.makeRuntime()
        let result = try await runtime.start()

        #expect(try harness.fileSystem.mode(harness.layout.databaseDirectory) == 0o700)
        #expect(try harness.fileSystem.mode(harness.layout.env) == 0o600)
        #expect(harness.fileSystem.text(harness.layout.env) == RuntimeEnvFile.header)
        #expect(result == BackendStartResult(database: harness.layout.database, appliedMigrations: ["0001", "0002", "0003"]))
        #expect(harness.toolCommands == [["migrate", harness.layout.database]])
        #expect(sqliteUserVersion(try harness.fileSystem.readFile(harness.layout.database)) == Harness.packagedSchemaVersion)

        // ADR-272: no backend process (no PID record) and no HTTP.
        #expect(!harness.fileSystem.exists(harness.layout.pid))
        #expect(harness.http.requests.isEmpty)

        let state = try #require(harness.fileSystem.json(harness.layout.state))
        #expect(state["activeRuntime"] == .string("native"))
        #expect(state["runtimeId"] == .string("vision_native"))
        #expect(harness.fileSystem.paths(withPrefix: "/tmp/").isEmpty)
    }

    @Test func anOlderDatabaseIsCopiedBeforeItIsMigrated() async throws {
        let harness = try Harness()
        let old = harness.installDatabase(userVersion: 1)
        let result = try await harness.makeRuntime().start()
        #expect(result.appliedMigrations == ["0002", "0003"])
        let copy = "\(harness.layout.databaseDirectory)/pre-migration-backups/vision-v1-to-v3.sqlite3"
        #expect(try harness.fileSystem.readFile(copy) == old)

        let again = try await harness.makeRuntime().start()
        #expect(again.appliedMigrations.isEmpty)
    }

    @Test func aFailedMigrationCarriesItsOwnCode() async throws {
        let harness = try Harness()
        harness.installDatabase(userVersion: 1)
        harness.migrationFailureCode = "PRE_MIGRATION_BACKUP_FAILED"
        harness.failTool("migrate", "Vision could not back up the database before migrating it: disk full")
        let error = await #expect(throws: NativeRuntimeError.self) { try await harness.makeRuntime().start() }
        #expect(
            error
                == NativeRuntimeError(
                    "PRE_MIGRATION_BACKUP_FAILED", "Vision could not back up the database before migrating it: disk full"))
    }

    @Test func runtimeEnvMarketDataKeysAreExportedAtStart() async throws {
        let harness = try Harness()
        harness.fileSystem.addFile(
            harness.layout.env, RuntimeEnvFile.header + "TWELVE_DATA_API_KEY=abc\nFRED_API_KEY=\nOTHER=x\n", mode: 0o600)
        let exported = LockedValue<[[String: String?]]>([])
        let runtime = try NativeRuntime(
            layout: harness.layout, runtimeRoot: testRuntimeRoot, appPort: 41_000, inheritedEnvironment: [:],
            dependencies: harness.dependencies, databaseFiles: harness.databaseFiles,
            exportEnvironment: { values in exported.withLock { $0.append(values) } })
        _ = try await runtime.start()
        let values = try #require(exported.withLock { $0 }.first)
        #expect(Set(values.keys) == Set(RuntimeConstants.applicationEnvironmentKeys + ["VISION_RUNTIME_ROOT"]))
        // Astra report 9 #14: the payload root, where the Apple Foundation Models helper lives.
        #expect(values["VISION_RUNTIME_ROOT"] == .some(testRuntimeRoot))
        #expect(values["TWELVE_DATA_API_KEY"] == .some("abc"))
        #expect(values["FRED_API_KEY"] == .some(nil))
        #expect(values["FINNHUB_API_KEY"] == .some(nil))
    }

    /// A14-11: a zone change while the app is open reaches the open connection, and a zone that
    /// `runtime.env` pins wins, as at the start.
    @Test func aNewSystemZoneReachesTheOpenDatabase() async throws {
        actor Holder: InProcessDatabaseHolder {
            var zones: [String] = []
            func suspend() {}
            func resume(databasePath: String, attachmentsDirectory: String?) {}
            func resume(databasePath: String, attachmentsDirectory: String?, timeZone: String?) {}
            func changeTimeZone(_ timeZone: String) { zones.append(timeZone) }
        }
        let harness = try Harness()
        let holder = Holder()
        let runtime = try NativeRuntime(
            layout: harness.layout, runtimeRoot: testRuntimeRoot, appPort: 41_000, inheritedEnvironment: [:],
            dependencies: harness.dependencies, databaseHolder: holder,
            databaseFiles: harness.databaseFiles)
        await runtime.updateTimeZone("America/New_York")
        await runtime.updateTimeZone(nil)
        #expect(await holder.zones == ["America/New_York"])
        harness.fileSystem.addFile(
            harness.layout.env, RuntimeEnvFile.header + "APP_TIMEZONE=Europe/Brussels\n", mode: 0o600)
        await runtime.updateTimeZone("America/New_York")
        #expect(await holder.zones == ["America/New_York", "Europe/Brussels"])
    }

    @Test func runtimeEnvLosesTheRetiredDatabaseServerSettings() async throws {
        let harness = try Harness()
        harness.fileSystem.addFile(
            harness.layout.env,
            RuntimeEnvFile.header + "DATABASE_URL=postgresql://x@127.0.0.1/vision\nTWELVE_DATA_API_KEY=abc\n",
            mode: 0o644)
        try await harness.makeRuntime().ensureLayout()
        let env = try #require(harness.fileSystem.text(harness.layout.env))
        #expect(!env.contains("DATABASE_URL"))
        #expect(env.contains("TWELVE_DATA_API_KEY=abc"))
        #expect(try harness.fileSystem.mode(harness.layout.env) == 0o600)
    }

    @Test func aLegacyBunBackendIsStoppedBeforeTheMigration() async throws {
        let harness = try Harness()
        harness.processes.add(778)
        harness.fileSystem.addFile(harness.layout.pid, #"{"pid":778,"port":41000}"#)
        _ = try await harness.makeRuntime().start()
        #expect(harness.processes.sentSignals.map { $0.0 } == [778])
        #expect(harness.processes.sentSignals.map { $0.1 } == [SIGTERM])
        #expect(!harness.processes.exists(778))
        #expect(!harness.fileSystem.exists(harness.layout.pid))
        #expect(harness.toolCommands == [["migrate", harness.layout.database]])
    }

    @Test func runtimeEnvThatIsNotARegularFileIsRefused() async throws {
        for node in [FakeFileSystem.Node.symlink("/Users/demo/elsewhere.env"), .fifo] {
            let harness = try Harness()
            harness.fileSystem.addFile("/Users/demo/elsewhere.env", "TWELVE_DATA_API_KEY=x\n", mode: 0o644)
            harness.fileSystem.addNode(harness.layout.env, node)
            let runtime = try harness.makeRuntime()
            let error = await #expect(throws: NativeRuntimeError.self) { try await runtime.ensureLayout() }
            #expect(error?.code == "INVALID_RUNTIME_ENV")
            #expect(harness.fileSystem.node(harness.layout.env) == node)
            #expect(try harness.fileSystem.mode("/Users/demo/elsewhere.env") == 0o644)
        }
    }

    @Test func recordedPIDOwnedByAnotherProgramIsNeverSignalled() async throws {
        let harness = try Harness()
        harness.processes.add(777)
        harness.fileSystem.addFile(harness.layout.pid, #"{"pid":777,"port":41000}"#)
        harness.psOutput = "/Applications/Safari.app/Contents/MacOS/Safari\n"
        let runtime = try harness.makeRuntime()
        let startError = await #expect(throws: NativeRuntimeError.self) { try await runtime.start() }
        #expect(startError?.code == "BACKEND_PID_OWNERSHIP_MISMATCH")
        let stopError = await #expect(throws: NativeRuntimeError.self) { try await runtime.stopBackend() }
        #expect(stopError?.code == "BACKEND_PID_OWNERSHIP_MISMATCH")
        #expect(harness.processes.sentSignals.isEmpty)
        #expect(harness.fileSystem.exists(harness.layout.pid))
        // Nothing migrates while another process may hold the file.
        #expect(harness.toolCommands.isEmpty)
    }

    @Test func stalePIDRecordIsRemoved() async throws {
        let harness = try Harness()
        harness.fileSystem.addFile(harness.layout.pid, #"{"pid":4242}"#)
        try await harness.makeRuntime().stopBackend()
        #expect(!harness.fileSystem.exists(harness.layout.pid))
        #expect(harness.processes.sentSignals.isEmpty)
    }

    @Test func untrustworthyPIDsAreIgnored() async throws {
        let harness = try Harness()
        harness.processes.add(1)
        harness.fileSystem.addFile(harness.layout.pid, #"{"pid":1}"#)
        try await harness.makeRuntime().stopBackend()
        #expect(harness.processes.sentSignals.isEmpty)
    }

    @Test func stopSendsTermThenKillAfterTenSeconds() async throws {
        let harness = try Harness()
        harness.processes.add(900, ignoresTerm: true)
        harness.fileSystem.addFile(harness.layout.pid, #"{"pid":900}"#)
        let started = harness.clock.now()
        try await harness.makeRuntime().stopBackend()
        let signals = harness.processes.sentSignals
        #expect(signals.map { $0.1 } == [SIGTERM, SIGKILL])
        #expect(signals.allSatisfy { $0.0 == 900 })
        #expect(harness.clock.now().timeIntervalSince(started) >= 10)
        #expect(!harness.fileSystem.exists(harness.layout.pid))
    }

    /// native.ts `stopBackend`: a backend that survives SIGKILL makes a snapshot unsafe.
    @Test func aBackendThatSurvivesKillFailsTheStop() async throws {
        let harness = try Harness()
        harness.processes.add(901, survivesKill: true)
        harness.fileSystem.addFile(harness.layout.pid, #"{"pid":901}"#)
        let started = harness.clock.now()
        let error = await #expect(throws: NativeRuntimeError.self) { try await harness.makeRuntime().stopBackend() }
        #expect(error?.code == "BACKEND_STOP_FAILED")
        #expect(harness.processes.sentSignals.map { $0.1 } == [SIGTERM, SIGKILL])
        #expect(harness.clock.now().timeIntervalSince(started) >= 20)
        #expect(harness.fileSystem.exists(harness.layout.pid))
    }

    @Test func stopWithoutABackendIsANoOp() async throws {
        let harness = try Harness()
        try await harness.makeRuntime().stop()
        #expect(harness.runner.calls.isEmpty)
        #expect(harness.processes.sentSignals.isEmpty)
    }

    @Test func aPayloadWithoutMigrationsIsRefused() async throws {
        let harness = try Harness()
        for path in harness.fileSystem.paths(withPrefix: "\(testRuntimeRoot)/db/migrations/") {
            try harness.fileSystem.remove(path)
        }
        harness.writeManifest()
        let error = await #expect(throws: NativeRuntimeError.self) { try await harness.makeRuntime().start() }
        #expect(error?.code == "NATIVE_RUNTIME_INVALID")
        #expect(harness.toolCommands.isEmpty)
    }
}

@Suite struct NativeRuntimeDatabaseToolTests {
    @Test func verifyRunsTheToolInProcessOverThePayloadMigrations() async throws {
        let harness = try Harness()
        let data = harness.installDatabase()
        let report = try await harness.makeRuntime().verifyDatabaseFile(harness.layout.database)
        #expect(report.sha256 == sha256Hex(data))
        #expect(report.bytes == data.count)
        #expect(report.schemaVersion == Harness.packagedSchemaVersion)
        #expect(report.pendingMigrations == 0)
        #expect(report.tableCounts == harness.tableCounts)
        #expect(harness.toolCommands == [["verify", harness.layout.database]])
        // No process runs for it: no Bun, no `tools/db-file.js`.
        #expect(harness.runner.calls.isEmpty)
    }

    @Test func aToolFailureCarriesTheToolsOwnError() async throws {
        let harness = try Harness()
        harness.installDatabase()
        harness.failTool("verify", "database disk image is malformed")
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await harness.makeRuntime().verifyDatabaseFile(harness.layout.database)
        }
        #expect(error == NativeRuntimeError("DATABASE_VERIFY_FAILED", "database disk image is malformed"))
    }

    @Test func aMissingToolIsReportedAsAnInstallationProblem() async throws {
        let harness = try Harness()
        harness.installDatabase()
        let runtime = try NativeRuntime(
            layout: harness.layout, runtimeRoot: testRuntimeRoot, appPort: 41_000, inheritedEnvironment: [:],
            dependencies: harness.dependencies)
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await runtime.verifyDatabaseFile(harness.layout.database)
        }
        #expect(error?.code == "DATABASE_TOOL_MISSING")
        let startError = await #expect(throws: NativeRuntimeError.self) { try await runtime.start() }
        #expect(startError?.code == "DATABASE_TOOL_MISSING")
    }

    @Test func anUnexpectedErrorIsWrappedUnderTheCommandsCode() async throws {
        struct Broken: DatabaseFileOperations {
            func run(_ command: DatabaseTool, migrationsDirectory: String) throws -> DatabaseFileReport {
                throw NativeRuntimeError("IO", "permission denied")
            }
            func migrate(databaseFile: String, migrationsDirectory: String) throws -> [String] { [] }
        }
        let harness = try Harness()
        let runtime = try NativeRuntime(
            layout: harness.layout, runtimeRoot: testRuntimeRoot, appPort: 41_000, inheritedEnvironment: [:],
            dependencies: harness.dependencies, databaseFiles: Broken())
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await runtime.createDatabaseFile("/tmp/x.sqlite3")
        }
        #expect(error == NativeRuntimeError("DATABASE_CREATE_FAILED", "Vision's database tool failed: permission denied"))
    }

    @Test func snapshotLandsAtItsFinalNameOnlyOnceVerified() async throws {
        let harness = try Harness()
        let data = harness.installDatabase()
        let runtime = try harness.makeRuntime()
        let destination = "/Users/demo/Backups/work/db.sqlite3"
        let report = try await runtime.snapshotDatabase(to: destination)
        #expect(report.file == destination)
        #expect(report.sha256 == sha256Hex(data))
        #expect(harness.toolCommands.last == ["snapshot", harness.layout.database, "\(destination).partial"])
        #expect(!harness.fileSystem.exists("\(destination).partial"))
        #expect(try harness.fileSystem.mode(destination) == 0o600)

        harness.failTool("snapshot", "disk full")
        let failed = "/Users/demo/Backups/work/second.sqlite3"
        let error = await #expect(throws: NativeRuntimeError.self) { try await runtime.snapshotDatabase(to: failed) }
        #expect(error?.code == "DATABASE_SNAPSHOT_FAILED")
        #expect(!harness.fileSystem.exists(failed))
        #expect(!harness.fileSystem.exists("\(failed).partial"))
    }

    @Test func snapshotWithoutADatabaseFailsClearly() async throws {
        let harness = try Harness()
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await harness.makeRuntime().snapshotDatabase(to: "/Users/demo/Backups/db.sqlite3")
        }
        #expect(error?.code == "DATABASE_MISSING")
        #expect(harness.toolCommands.isEmpty)
    }

    @Test func pendingSchemaUpgradeComparesTheHeaderWithThePackagedMigrations() async throws {
        let harness = try Harness()
        let runtime = try harness.makeRuntime()
        #expect(await runtime.packagedMigrationVersion() == Harness.packagedSchemaVersion)
        #expect(await runtime.pendingSchemaUpgrade() == nil)

        harness.installDatabase(userVersion: 1)
        #expect(await runtime.pendingSchemaUpgrade() == PendingSchemaUpgrade(databaseVersion: 1, packagedVersion: 3))
        harness.installDatabase(userVersion: 0)
        #expect(await runtime.pendingSchemaUpgrade() == nil)
        harness.installDatabase(userVersion: 3)
        #expect(await runtime.pendingSchemaUpgrade() == nil)
        // No tool runs: the header is read directly.
        #expect(harness.toolCommands.isEmpty)
    }

    @Test func databaseStatsReadTheHeaderAndSidecars() async throws {
        let harness = try Harness()
        let data = harness.installDatabase(userVersion: 2)
        harness.fileSystem.addFile("\(harness.layout.database)-wal", Data(count: 512))
        let stats = try await harness.makeRuntime().getDatabaseStats()
        #expect(stats.exists)
        #expect(stats.bytes == data.count)
        #expect(stats.walBytes == 512)
        #expect(stats.schemaVersion == 2)
        #expect(stats.journalMode == .wal)
        #expect(stats.sqliteVersion == "3.43.2")
    }
}
