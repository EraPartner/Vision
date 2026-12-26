import Foundation
import Testing
@testable import VisionNativeCore

/// Records the calls Demo seeding makes, like the fake runtime in native-demo.test.ts. Its
/// database creation "loads" the seed (one row per INSERT) and its activation copies the
/// created database over the live one in the harness's file system.
final class FakeDemoRuntime: DemoSeedingRuntime, @unchecked Sendable {
    let layout: RuntimeLayout
    private let fileSystem: FakeFileSystem
    private let lock = NSLock()
    private var stateValue: [String: JSONValue]?
    private var recorded: [String] = []
    private var createdSQLValue: String?
    private var createdCountsValue: [String: Int] = [:]
    /// The migration head this build ships.
    var packagedVersion = Harness.packagedSchemaVersion
    /// What `verifyDatabaseFile` reports after the backend started; `nil` reports the created seed.
    var afterStart: (schemaVersion: Int, tableCounts: [String: Int]?)?
    /// Replaces the row counts the database tool reports for the created seed database.
    var createdCountsOverride: [String: Int]?
    /// Migrations the created seed database would still need.
    var createdPendingMigrations = 0
    /// Written over the live database instead of the created seed (a corrupt activation).
    var activatedContent: Data?
    /// Replaces the default recovery, which clears both restore journals.
    var recoveryFailure: (any Error)?
    let token = DatabaseSwitchToken(
        liveDirectory: "\(testUserData)/database", previousDirectory: "\(testUserData)/database.previous-1-aa",
        activatedDirectory: "\(testUserData)/database.restore-1-aa", activatedAt: "2026-10-12T00:00:00.000Z")

    init(layout: RuntimeLayout, fileSystem: FakeFileSystem, state: [String: JSONValue]? = nil) {
        self.layout = layout
        self.fileSystem = fileSystem
        stateValue = state
    }

    var events: [String] { lock.withLock { recorded } }
    var state: [String: JSONValue]? { lock.withLock { stateValue } }
    /// The seed SQL the database tool was given.
    var createdSQL: String? { lock.withLock { createdSQLValue } }

    private func record(_ event: String) {
        lock.withLock { recorded.append(event) }
    }

    func ensureLayout() async throws { record("ensureLayout") }
    func discover() async throws { record("discover") }
    func readState() async throws -> [String: JSONValue]? { state }
    func packagedMigrationVersion() async -> Int { packagedVersion }

    func writeState(set: [String: JSONValue], remove: [String]) async throws {
        lock.withLock {
            stateValue = RuntimeMarker.merged(
                current: stateValue, runtimeId: "vision_native", set: set, remove: remove,
                now: Date(timeIntervalSince1970: 0))
        }
        record("writeState")
    }

    func recoverInterruptedRestore() async throws {
        record("recoverInterruptedRestore")
        if let recoveryFailure { throw recoveryFailure }
        lock.withLock {
            _ = stateValue?.removeValue(forKey: "pendingDatabaseSwitch")
            _ = stateValue?.removeValue(forKey: "pendingAttachmentSwitch")
        }
    }

    func createDatabaseFile(_ destination: String, seedSQL: String?) async throws -> DatabaseFileReport {
        record("create:\(PathUtilities.basename(destination))")
        let sql = try seedSQL.map { try fileSystem.readText($0) } ?? ""
        let data = sqliteDatabase(userVersion: packagedVersion, body: "demo seed \(sha256Hex(Data(sql.utf8)))")
        fileSystem.addFile(destination, data)
        let counts = createdCountsOverride ?? seedTableCounts(sql)
        lock.withLock {
            createdSQLValue = sql
            createdCountsValue = counts
        }
        return DatabaseFileReport(
            file: destination, bytes: data.count, sha256: sha256Hex(data), sqliteVersion: "3.43.2",
            schemaVersion: packagedVersion, pendingMigrations: createdPendingMigrations, tableCounts: counts)
    }

    func rollbackDatabaseSwitch(_ token: JSONValue?) async throws {
        record("rollback:\(token?["activatedDirectory"]?.stringValue.map(PathUtilities.basename) ?? "-")")
        lock.withLock { _ = stateValue?.removeValue(forKey: "pendingDatabaseSwitch") }
    }

    func activateRestoredDatabase(_ path: String, expectedSchemaVersion: Int?, expectedSha256: String?) async throws
        -> DatabaseActivation
    {
        record("activate:\(PathUtilities.basename(path)):\(expectedSchemaVersion.map(String.init) ?? "-")")
        let data = try activatedContent ?? fileSystem.readFile(path)
        fileSystem.addFile(layout.database, data)
        let report = DatabaseFileReport(
            file: layout.database, bytes: data.count, sha256: sha256Hex(data), sqliteVersion: "3.43.2",
            schemaVersion: expectedSchemaVersion ?? 0, pendingMigrations: 0)
        return DatabaseActivation(switchToken: token, validation: report)
    }

    func verifyDatabaseFile(_ path: String) async throws -> DatabaseFileReport {
        record("verify")
        let data = try fileSystem.readFile(path)
        let header = sqliteUserVersion(data) ?? 0
        let created = lock.withLock { createdCountsValue }
        return DatabaseFileReport(
            file: path, bytes: data.count, sha256: sha256Hex(data), sqliteVersion: "3.43.2",
            schemaVersion: afterStart?.schemaVersion ?? header, pendingMigrations: 0,
            tableCounts: afterStart.map { $0.tableCounts } ?? created)
    }

    func finalizeDatabaseSwitch(_ token: DatabaseSwitchToken) async throws { record("finalizeSwitch") }
    func stop() async throws { record("stop") }
}

/// 2026-09-21T14:13:20Z: the Demo generated at this time is dated 2026-09-21.
private let fixedNow: @Sendable () -> Date = { Date(timeIntervalSince1970: 1_790_000_000) }
private let fixedReferenceDate = "2026-09-21"
private let stagingDirectory = "\(testUserData)/\(NativeDemo.seedStagingName)"

@Suite struct DemoSeedActivationTests {
    /// The Demo is not regenerated because a day passed: the marker is from 2026-06-18.
    @Test func currentDemoDataIsKeptOnLaterDays() async throws {
        let harness = try Harness()
        harness.installDatabase()
        let runtime = FakeDemoRuntime(
            layout: harness.layout, fileSystem: harness.fileSystem,
            state: [
                "activeRuntime": .string("native"), "demoSeed": currentDemoSeedMarker(),
                "demoSeedInProgress": .object([:]),
            ])
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(prepared.status == .current)
        #expect(prepared.switchToken == nil)
        #expect(prepared.seed.referenceDate == "2026-06-18")
        #expect(!runtime.events.contains { $0.hasPrefix("create") || $0.hasPrefix("activate") })
        #expect(runtime.state?["demoSeedInProgress"] == nil)
        #expect(runtime.state?["activation"] == .string("demo-native"))

        _ = try await NativeDemo.finalize(
            runtime: runtime, prepared: prepared, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(runtime.state?["demoSeed"]?["referenceDate"] == .string("2026-06-18"))
        #expect(!runtime.events.contains("finalizeSwitch"))
    }

    @Test func aCurrentMarkerWithoutADatabaseFileReseeds() async throws {
        let harness = try Harness()
        let runtime = FakeDemoRuntime(
            layout: harness.layout, fileSystem: harness.fileSystem, state: ["demoSeed": currentDemoSeedMarker()])
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(prepared.status == .activated)
    }

    /// A new generator, a new migration head or a marker of the bundled seed (before the
    /// generator ran in-process) means new Demo data.
    @Test(arguments: [
        JSONValue.object([
            "generatorVersion": .int(DemoSeedGenerator.version + 1), "schemaVersion": .int(3),
            "referenceDate": .string("2026-06-18"),
        ]),
        JSONValue.object([
            "generatorVersion": .int(DemoSeedGenerator.version), "schemaVersion": .int(2),
            "referenceDate": .string("2026-06-18"),
        ]),
        JSONValue.object([
            "logicalSha256": .string(String(repeating: "1", count: 64)),
            "databaseSha256": .string(String(repeating: "2", count: 64)), "schemaVersion": .int(3),
        ]),
    ])
    func anotherGeneratorOrSchemaReseeds(_ marker: JSONValue) async throws {
        let harness = try Harness()
        harness.installDatabase()
        let runtime = FakeDemoRuntime(
            layout: harness.layout, fileSystem: harness.fileSystem, state: ["demoSeed": marker])
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(prepared.status == .activated)
        #expect(prepared.previousDemoSeed == marker)
    }

    /// The standard variant holds the user's own data: no seed record, or one of an older
    /// migration head, replaces it. Without a database it starts with a seed.
    @Test func theStandardVariantKeepsItsDatabase() async throws {
        let harness = try Harness()
        let runtime = FakeDemoRuntime(layout: harness.layout, fileSystem: harness.fileSystem)
        #expect(try await !NativeDemo.holdsUserData(runtime: runtime, fileSystem: harness.fileSystem))
        harness.installDatabase()
        #expect(try await NativeDemo.holdsUserData(runtime: runtime, fileSystem: harness.fileSystem))
        #expect(runtime.events.contains("recoverInterruptedRestore"))

        let demo = try RuntimeLayout(variant: .demo, homeDirectory: testHome)
        harness.fileSystem.addFile(demo.database, sqliteDatabase(userVersion: 1))
        let demoRuntime = FakeDemoRuntime(layout: demo, fileSystem: harness.fileSystem)
        #expect(try await !NativeDemo.holdsUserData(runtime: demoRuntime, fileSystem: harness.fileSystem))
    }

    @Test func todaysSeedIsGeneratedCreatedActivatedThenFinalizedAfterStart() async throws {
        let harness = try Harness()
        let runtime = FakeDemoRuntime(layout: harness.layout, fileSystem: harness.fileSystem)
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(prepared.status == .activated)
        #expect(prepared.switchToken == runtime.token)
        #expect(
            runtime.events == [
                "ensureLayout", "discover", "recoverInterruptedRestore", "writeState", "create:vision-demo.sqlite3",
                "activate:vision-demo.sqlite3:3",
            ])
        let expected = try DemoSeedGenerator.generate(referenceDate: fixedReferenceDate)
        #expect(runtime.createdSQL == expected.sql)
        #expect(prepared.seed.referenceDate == fixedReferenceDate)
        #expect(prepared.seed.schemaVersion == 3)
        #expect(prepared.seed.tableCounts["transactions"] == expected.summary.transactions)
        let inProgress = runtime.state?["demoSeedInProgress"]
        #expect(inProgress?["generatorVersion"] == .int(DemoSeedGenerator.version))
        #expect(inProgress?["schemaVersion"] == .int(3))
        #expect(inProgress?["referenceDate"] == .string(fixedReferenceDate))
        #expect(prepared.seed.databaseSha256 == (try harness.fileSystem.sha256(harness.layout.database).hex))
        // The scratch directory with the SQL and the created file is gone.
        #expect(!harness.fileSystem.exists(stagingDirectory))

        let warning = try await NativeDemo.finalize(
            runtime: runtime, prepared: prepared, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(warning == nil)
        #expect(runtime.events.suffix(3) == ["verify", "finalizeSwitch", "writeState"])
        let applied = runtime.state?["demoSeed"]
        #expect(applied?["generatorVersion"] == .int(DemoSeedGenerator.version))
        #expect(applied?["referenceDate"] == .string(fixedReferenceDate))
        #expect(applied?["databaseSha256"] == prepared.seed.databaseSha256.map(JSONValue.string))
        #expect(applied?["appliedAt"] != nil)
        #expect(runtime.state?["demoSeedInProgress"] == nil)
    }

    @Test func aCreatedDatabaseWithOtherRowsThanTheGeneratorPromisedIsRefused() async throws {
        let harness = try Harness()
        let runtime = FakeDemoRuntime(layout: harness.layout, fileSystem: harness.fileSystem)
        let summary = try DemoSeedGenerator.generate(referenceDate: fixedReferenceDate).summary
        var counts = summary.tableCounts
        counts["transactions"] = summary.transactions - 1
        runtime.createdCountsOverride = counts
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        }
        #expect(error?.code == "DEMO_SEED_COUNT_MISMATCH")
        #expect(!runtime.events.contains { $0.hasPrefix("activate") })
        #expect(!harness.fileSystem.exists(stagingDirectory))
    }

    @Test func aCreatedDatabaseBehindTheMigrationHeadIsRefused() async throws {
        let harness = try Harness()
        let runtime = FakeDemoRuntime(layout: harness.layout, fileSystem: harness.fileSystem)
        runtime.createdPendingMigrations = 1
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        }
        #expect(error?.code == "DATABASE_SCHEMA_MISMATCH")
        #expect(!runtime.events.contains { $0.hasPrefix("activate") })
        #expect(!harness.fileSystem.exists(stagingDirectory))
    }

    @Test func aBuildWithoutMigrationsSeedsNothing() async throws {
        let harness = try Harness()
        let runtime = FakeDemoRuntime(layout: harness.layout, fileSystem: harness.fileSystem)
        runtime.packagedVersion = 0
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        }
        #expect(error?.code == "NATIVE_RUNTIME_INVALID")
        #expect(!runtime.events.contains("writeState"))
    }

    @Test func anActivatedDatabaseThatDiffersFromTheSeedIsRolledBack() async throws {
        let harness = try Harness()
        let runtime = FakeDemoRuntime(layout: harness.layout, fileSystem: harness.fileSystem)
        runtime.activatedContent = sqliteDatabase(userVersion: 3, body: "something else")
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        }
        #expect(error?.code == "DEMO_SEED_CHECKSUM_MISMATCH")
        #expect(runtime.events.last == "rollback:database.restore-1-aa")
    }

    @Test func aMigratedSeedIsAcceptedWhileStableRowsStayTheSame() async throws {
        let harness = try Harness()
        let runtime = FakeDemoRuntime(layout: harness.layout, fileSystem: harness.fileSystem)
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        // The backend migrated 3 → 4 and wrote its own settings rows on start.
        var counts = prepared.seed.tableCounts
        counts["user_settings"] = (counts["user_settings"] ?? 0) + 4
        runtime.afterStart = (4, counts)
        _ = try await NativeDemo.finalize(
            runtime: runtime, prepared: prepared, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(runtime.events.contains("finalizeSwitch"))
    }

    @Test(arguments: ["schema moved backwards", "stable rows changed"])
    func driftAfterStartFailsFinalization(_ drift: String) async throws {
        let harness = try Harness()
        let runtime = FakeDemoRuntime(layout: harness.layout, fileSystem: harness.fileSystem)
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        var counts = prepared.seed.tableCounts
        let code: String
        if drift == "schema moved backwards" {
            runtime.afterStart = (2, counts)
            code = "DATABASE_SCHEMA_MISMATCH"
        } else {
            counts["accounts"] = (counts["accounts"] ?? 0) + 1
            runtime.afterStart = (3, counts)
            code = "DATABASE_COUNT_MISMATCH"
        }
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await NativeDemo.finalize(
                runtime: runtime, prepared: prepared, fileSystem: harness.fileSystem, now: fixedNow)
        }
        #expect(error?.code == code)
        #expect(!runtime.events.contains("finalizeSwitch"))
    }

    /// native-demo.test.ts: paired journals are recovered before a current seed is trusted.
    @Test func pairedRestoreJournalsAreRecoveredBeforeTrustingACurrentSeed() async throws {
        let harness = try Harness()
        harness.installDatabase()
        let runtime = FakeDemoRuntime(
            layout: harness.layout, fileSystem: harness.fileSystem,
            state: [
                "pendingDatabaseSwitch": .object(["previousDirectory": .string("database.previous")]),
                "pendingAttachmentSwitch": .object(["previousDirectory": .string("attachments.previous")]),
                "demoSeed": currentDemoSeedMarker(),
            ])
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(prepared.status == .current)
        #expect(runtime.state?["pendingDatabaseSwitch"] == nil)
        #expect(runtime.state?["pendingAttachmentSwitch"] == nil)
        let events = runtime.events
        let recovered = try #require(events.firstIndex(of: "recoverInterruptedRestore"))
        let firstWrite = try #require(events.firstIndex(of: "writeState"))
        #expect(firstWrite > recovered)
        #expect(!events.contains { $0.hasPrefix("rollback") || $0.hasPrefix("create") || $0.hasPrefix("activate") })
    }

    /// native-demo.test.ts: a failed coordinated recovery stops the preparation before
    /// any write, rollback or seed restore.
    @Test func aFailedCoordinatedRecoveryStopsDemoPreparation() async throws {
        let harness = try Harness()
        let journals: [String: JSONValue] = [
            "pendingDatabaseSwitch": .object(["previousDirectory": .string("database.previous")]),
            "pendingAttachmentSwitch": .object(["previousDirectory": .string("attachments.previous")]),
        ]
        let runtime = FakeDemoRuntime(layout: harness.layout, fileSystem: harness.fileSystem, state: journals)
        runtime.recoveryFailure = NativeRuntimeError("SYNTHETIC", "Synthetic recovery failure")
        let error = await #expect(throws: NativeRuntimeError.self) {
            try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        }
        #expect(error?.code == "SYNTHETIC")
        #expect(runtime.state == journals)
        #expect(!runtime.events.contains("writeState"))
        #expect(!runtime.events.contains { $0.hasPrefix("rollback") || $0.hasPrefix("create") || $0.hasPrefix("activate") })
    }

    @Test func rollbackRestoresThePreviousSeedMarker() async throws {
        let harness = try Harness()
        let previous = JSONValue.object(["logicalSha256": .string("old"), "schemaVersion": .int(2)])
        let runtime = FakeDemoRuntime(
            layout: harness.layout, fileSystem: harness.fileSystem, state: ["demoSeed": previous])
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        try await NativeDemo.rollback(runtime: runtime, prepared: prepared, now: fixedNow)
        #expect(runtime.events.contains("stop"))
        #expect(runtime.events.contains("rollback:database.restore-1-aa"))
        #expect(runtime.state?["demoSeed"] == previous)
        #expect(runtime.state?["demoSeedInProgress"] == nil)
        #expect(runtime.state?["lastDemoSeedFailureAt"] != nil)
    }
}

@Suite struct DemoResetRequestTests {
    @Test func resetRequestForcesNewDataAndIsRemovedOnlyAfterFinalize() async throws {
        let harness = try Harness()
        harness.installDatabase()
        try NativeDemo.requestReset(harness.layout, fileSystem: harness.fileSystem, now: fixedNow())
        #expect(try harness.fileSystem.mode(harness.layout.demoResetRequest) == 0o600)
        let runtime = FakeDemoRuntime(
            layout: harness.layout, fileSystem: harness.fileSystem, state: ["demoSeed": currentDemoSeedMarker()])
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(prepared.status == .activated)
        #expect(prepared.resetRequested)
        #expect(prepared.seed.referenceDate == fixedReferenceDate)
        #expect(harness.fileSystem.exists(harness.layout.demoResetRequest))
        _ = try await NativeDemo.finalize(
            runtime: runtime, prepared: prepared, fileSystem: harness.fileSystem, now: fixedNow)
        #expect(!harness.fileSystem.exists(harness.layout.demoResetRequest))
    }

    @Test func unsafeResetRequestsAreRefused() throws {
        for node: FakeFileSystem.Node in [.symlink("/etc/passwd"), .fifo, .directory(0o700)] {
            let harness = try Harness()
            harness.fileSystem.addNode(harness.layout.demoResetRequest, node)
            let error = #expect(throws: NativeRuntimeError.self) {
                try NativeDemo.hasResetRequest(harness.layout, fileSystem: harness.fileSystem)
            }
            #expect(error?.code == "DEMO_RESET_UNSAFE")
        }
    }

    @Test func invalidResetRequestIsRefused() throws {
        let harness = try Harness()
        harness.fileSystem.addFile(harness.layout.demoResetRequest, #"{"version":2}"#)
        let error = #expect(throws: NativeRuntimeError.self) {
            try NativeDemo.hasResetRequest(harness.layout, fileSystem: harness.fileSystem)
        }
        #expect(error?.code == "DEMO_RESET_INVALID")
        #expect(try !NativeDemo.hasResetRequest(Harness().layout, fileSystem: FakeFileSystem()))
    }

    @Test func seedingRefusesAnyOtherRuntime() throws {
        let foreign = try RuntimeLayout(userDataDirectory: testUserData, runtimeId: "vision_demo")
        let error = #expect(throws: NativeRuntimeError.self) { try NativeDemo.assertIsolation(foreign) }
        #expect(error?.code == "DEMO_RUNTIME_UNSAFE")
        #expect(throws: NativeRuntimeError.self) {
            try RuntimeLayout(userDataDirectory: "/Users/demo/Library/Application Support/Vision Demo")
        }
    }
}

@Suite struct DemoSeedRuntimeIntegrationTests {
    @Test func nativeRuntimeCreatesAndSwapsInTheSeedAndKeepsThePreviousGeneration() async throws {
        let harness = try Harness()
        let old = harness.installDatabase(body: "user data")
        let runtime = try harness.makeRuntime()
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        let token = try #require(prepared.switchToken)
        #expect(token.liveDirectory == harness.layout.databaseDirectory)
        #expect(
            harness.toolCommands.first == [
                "create", "\(stagingDirectory)/\(NativeDemo.seedDatabaseName)",
                "\(stagingDirectory)/\(NativeDemo.seedSQLName)",
            ])
        #expect(harness.toolCommands.dropFirst().first?.first == "verify")
        #expect(try harness.fileSystem.sha256(harness.layout.database).hex == prepared.seed.databaseSha256)
        #expect(try harness.fileSystem.readFile("\(token.previousDirectory)/vision.sqlite3") == old)
        #expect(harness.fileSystem.json(harness.layout.state)?["pendingDatabaseSwitch"] != nil)
        #expect(!harness.fileSystem.exists(stagingDirectory))

        _ = try await NativeDemo.finalize(
            runtime: runtime, prepared: prepared, fileSystem: harness.fileSystem, now: fixedNow)
        let state = try #require(harness.fileSystem.json(harness.layout.state))
        #expect(state["pendingDatabaseSwitch"] == nil)
        #expect(state["previousDatabase"] == .string(token.previousDirectory))
        #expect(state["demoSeed"]?["schemaVersion"] == .int(3))
        #expect(state["demoSeed"]?["referenceDate"] == .string(fixedReferenceDate))
    }

    @Test func nativeRuntimeRollbackRestoresThePreviousDatabase() async throws {
        let harness = try Harness()
        let old = harness.installDatabase(body: "user data")
        let runtime = try harness.makeRuntime()
        let prepared = try await NativeDemo.prepare(runtime: runtime, fileSystem: harness.fileSystem, now: fixedNow)
        let token = try #require(prepared.switchToken)
        try await NativeDemo.rollback(runtime: runtime, prepared: prepared, now: fixedNow)
        let state = try #require(harness.fileSystem.json(harness.layout.state))
        #expect(state["pendingDatabaseSwitch"] == nil)
        #expect(state["lastRollback"]?["restoredDatabase"] == .string(token.previousDirectory))
        #expect(state["lastRollback"]?["preservedFailedDatabase"] != nil)
        #expect(try harness.fileSystem.readFile(harness.layout.database) == old)
    }
}
