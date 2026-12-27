import CoreGraphics
import Darwin
import Foundation
import Testing
@testable import VisionNativeCore

final class FakeInstanceLock: InstanceLocking, @unchecked Sendable {
    private let lock = NSLock()
    private var heldElsewhere: Bool
    private(set) var acquired: [String] = []

    init(heldElsewhere: Bool = false) {
        self.heldElsewhere = heldElsewhere
    }

    func acquire(_ path: String) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        acquired.append(path)
        return !heldElsewhere
    }
}

final class RecordingLog: RuntimeLogging, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    private var rotateCount = 0

    var rotations: Int { lock.withLock { rotateCount } }

    func rotate() {
        lock.withLock { rotateCount += 1 }
    }

    var lines: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func log(_ level: String, _ message: String) {
        lock.lock()
        recorded.append("[\(level)] \(message)")
        lock.unlock()
    }
}

private let bundleResources = "/Applications/Vision Native.app/Contents/Resources"

private func makeSupervisor(
    _ harness: Harness,
    environment: [String: String]? = nil,
    lock: FakeInstanceLock = FakeInstanceLock(),
    log: RecordingLog = RecordingLog(),
    warmup: (@Sendable () async -> Void)? = nil
) -> RuntimeSupervisor {
    RuntimeSupervisor(
        configuration: SupervisorConfiguration(
            environment: environment
                ?? ["PATH": "/usr/bin", "HOME": testHome, RuntimePayload.environmentKey: testRuntimeRoot],
            homeDirectory: testHome,
            resourcesDirectory: bundleResources,
            allowPayloadOverride: true,
            databaseFiles: harness.databaseFiles,
            inProcessWarmup: warmup),
        dependencies: harness.dependencies,
        instanceLock: lock,
        logger: log)
}

@Suite struct RuntimeSupervisorTests {
    @Test func missingPayloadFailsWithAnActionableReason() async throws {
        let harness = try Harness(payload: false)
        let supervisor = makeSupervisor(harness, environment: ["PATH": "/usr/bin", "HOME": testHome])
        let error = await #expect(throws: NativeRuntimeError.self) { try await supervisor.launch() }
        #expect(error?.code == "NATIVE_RUNTIME_MISSING")
        guard case .failed(let reason) = await supervisor.phase else {
            Issue.record("expected a failed phase")
            return
        }
        #expect(reason.contains("install-native.sh"))
        #expect(harness.toolCommands.isEmpty)
    }

    @Test func secondInstanceIsRefusedBeforeTouchingTheRuntime() async throws {
        let harness = try Harness()
        let lock = FakeInstanceLock(heldElsewhere: true)
        let supervisor = makeSupervisor(harness, lock: lock)
        let error = await #expect(throws: NativeRuntimeError.self) { try await supervisor.launch() }
        #expect(error?.code == "NATIVE_ALREADY_RUNNING")
        #expect(lock.acquired == ["\(testUserData)/vision-native.lock"])
        #expect(harness.runner.calls.isEmpty)
        #expect(!harness.fileSystem.exists(harness.layout.env))
    }

    /// An update that adds a migration migrates the user's database after a copy; it does not put
    /// Demo data in its place.
    @Test func anUpdateMigratesTheDatabaseOfTheStandardVariant() async throws {
        let harness = try Harness()
        let old = harness.installDatabase(userVersion: Harness.packagedSchemaVersion - 1)
        harness.fileSystem.addFile(
            harness.layout.state,
            try JSONValue.object([
                "version": .int(1), "runtimeId": .string(harness.layout.runtimeId),
                "demoSeed": currentDemoSeedMarker(schemaVersion: Harness.packagedSchemaVersion - 1),
            ]).serialized(), mode: 0o600)
        _ = try await makeSupervisor(harness).launch()
        #expect(!harness.toolCommands.contains { $0.first == "create" })
        #expect(harness.toolCommands.contains(["migrate", harness.layout.database]))
        let kept = harness.fileSystem.paths(withPrefix: harness.layout.databaseDirectory + "/pre-migration-backups/")
        #expect(try kept.map { try harness.fileSystem.readFile($0) } == [old])
        #expect(harness.fileSystem.paths(withPrefix: testUserData + "/database.previous").isEmpty)
    }

    @Test func launchSeedsStartsAndReturnsTheLoopbackURL() async throws {
        let harness = try Harness()
        let log = RecordingLog()
        let supervisor = makeSupervisor(harness, log: log)
        let url = try await supervisor.launch()
        #expect(url.absoluteString == "http://localhost:41000")
        #expect(await supervisor.phase == .running(url))
        #expect(harness.fileSystem.json(harness.layout.settings)?["appPort"] == .int(41_000))
        // The Demo data is generated in-process and created by the database tool first.
        let demoSeed = harness.fileSystem.json(harness.layout.state)?["demoSeed"]
        #expect(demoSeed?["generatorVersion"] == .int(DemoSeedGenerator.version))
        #expect(harness.toolCommands.first?.first == "create")
        #expect(!harness.fileSystem.exists("\(testUserData)/\(NativeDemo.seedStagingName)"))
        #expect(harness.toolCommands.contains(["migrate", harness.layout.database]))
        #expect(!log.lines.contains { $0.contains("abcdef") })
        // ADR-272: nothing is asked over HTTP.
        #expect(harness.http.requests.isEmpty)

        let again = try await supervisor.launch()
        #expect(again == url)
        #expect(harness.toolCommands.filter { $0.first == "migrate" }.count == 1)
    }

    @Test func shutdownClosesTheRuntimeAndSignalsNothing() async throws {
        let harness = try Harness()
        let supervisor = makeSupervisor(harness)
        _ = try await supervisor.launch()
        await supervisor.shutdown()
        #expect(await supervisor.phase == .stopped)
        #expect(harness.processes.sentSignals.isEmpty)
        #expect(!harness.fileSystem.exists(harness.layout.pid))
    }

    /// ADR-272: no service outlives the app, so the setting has nothing to keep; it stays
    /// stored for Electron.
    @Test func keepServicesOnQuitHasNothingToKeep() async throws {
        let harness = try Harness()
        harness.fileSystem.addFile(testUserData + "/settings.json", #"{"keepServicesOnQuit":true}"#)
        let supervisor = makeSupervisor(harness)
        _ = try await supervisor.launch()
        await supervisor.shutdown()
        #expect(await supervisor.phase == .stopped)
        #expect(harness.http.requests.isEmpty)
        #expect(harness.fileSystem.json(harness.layout.settings)?["keepServicesOnQuit"] == .bool(true))
    }

    /// Nothing binds the persisted port (ADR-272), so a port another program holds is kept.
    @Test func thePersistedPortIsKeptAsTheClientsOrigin() async throws {
        let harness = try Harness()
        harness.fileSystem.addFile(testUserData + "/settings.json", #"{"appPort":41000}"#)
        harness.ports.occupy(41_000)
        let url = try await makeSupervisor(harness).launch()
        #expect(url.absoluteString == "http://localhost:41000")
        #expect(harness.fileSystem.json(harness.layout.settings)?["appPort"] == .int(41_000))
    }

    @Test func corruptSettingsAreQuarantined() async throws {
        let harness = try Harness()
        harness.fileSystem.addFile(testUserData + "/settings.json", "{not json")
        _ = try await makeSupervisor(harness).launch()
        #expect(!harness.fileSystem.paths(withPrefix: testUserData + "/settings.json.corrupt-").isEmpty)
        #expect(harness.fileSystem.json(harness.layout.settings)?["appPort"] == .int(41_000))
    }

    /// A settings file that is there but cannot be read (here: a pipe) is never written over.
    @Test func unreadableSettingsAreNotReplaced() async throws {
        let harness = try Harness()
        harness.fileSystem.addNode(harness.layout.settings, .fifo)
        let supervisor = makeSupervisor(harness)
        #expect(await supervisor.currentSettings().isEmpty)
        await #expect(throws: FileSystemError.self) {
            try await supervisor.updateSettings { $0["language"] = .string("nl") }
        }
        _ = try await supervisor.launch()
        #expect(harness.fileSystem.node(harness.layout.settings) == .fifo)
    }

    @Test func retryAfterAFailedLaunchStartsAgain() async throws {
        let harness = try Harness(payload: false)
        let supervisor = makeSupervisor(harness)
        await #expect(throws: NativeRuntimeError.self) { try await supervisor.launch() }
        harness.installPayload()
        let url = try await supervisor.launch()
        #expect(url.absoluteString == "http://localhost:41000")
    }

    /// The background work starts after the database opened, the launch waits for it (the
    /// materialized-view gate), and it starts once per process.
    @Test(.timeLimit(hangGuard(minutes: 1))) func theLaunchWaitsForTheBackgroundWorkOnce() async throws {
        let harness = try Harness()
        let entered = Latch()
        let release = Latch()
        let calls = LockedValue(0)
        let migratedFirst = LockedValue(false)
        let supervisor = makeSupervisor(
            harness,
            warmup: {
                migratedFirst.withLock { $0 = harness.toolCommands.contains { $0.first == "migrate" } }
                calls.withLock { $0 += 1 }
                entered.open()
                await release.wait()
            })
        let launch = Task { try await supervisor.launch() }
        await entered.wait()
        #expect(await supervisor.phase == .waitingForReadiness)
        #expect(migratedFirst.withLock { $0 })
        release.open()
        let url = try await launch.value
        #expect(await supervisor.phase == .running(url))

        await supervisor.shutdown()
        _ = try await supervisor.launch()
        #expect(calls.withLock { $0 } == 1)
    }

    @Test(.timeLimit(hangGuard(minutes: 1))) func shutdownDuringDemoSeedingDropsTheStagingGeneration() async throws {
        let harness = try Harness()
        let verifying = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        harness.toolGate = { command in
            guard command.first == "verify" else { return }
            verifying.signal()
            release.wait()
        }
        let supervisor = makeSupervisor(harness)
        let launch = Task { try await supervisor.launch() }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                verifying.wait()
                done.resume()
            }
        }
        #expect(await supervisor.phase == .seedingDemo)
        let staging = { harness.fileSystem.paths(withPrefix: testUserData + "/database.restore-") }
        #expect(!staging().isEmpty)

        // Returns while the seed verification is still in flight.
        await supervisor.shutdown()
        #expect(await supervisor.phase == .stopped)
        #expect(staging().isEmpty)

        release.signal()
        let result = await launch.result
        guard case .failure(let error) = result else {
            Issue.record("the interrupted launch must fail")
            return
        }
        #expect((error as? NativeRuntimeError)?.code == "SHUTTING_DOWN")
        #expect(await supervisor.phase == .stopped)
        #expect(!harness.toolCommands.contains { $0.first == "migrate" })
        #expect(staging().isEmpty)
        #expect(!harness.fileSystem.exists("\(testUserData)/\(NativeDemo.seedStagingName)"))
        let state = try #require(harness.fileSystem.json(harness.layout.state))
        #expect(state["pendingDatabaseSwitch"] == nil)
    }

    /// ADR-242/263: the in-process migration backs an outdated database up before it migrates
    /// it; the launch logs that and shows `splash.backingUp` instead of `splash.startingBackend`.
    @Test func anOutdatedDatabaseIsReportedAsBackingUp() async throws {
        let harness = try Harness()
        harness.installCurrentDemo(userVersion: 1)
        let log = RecordingLog()
        _ = try await makeSupervisor(harness, log: log).launch()
        #expect(log.lines.contains { $0.contains("[pre-migration-backup] database at schema 1, this build ships 3") })
        let phases = log.lines.filter { $0.contains("[runtime] phase ") }
        #expect(phases.contains { $0.hasSuffix("phase backingUpDatabase") })
        #expect(!phases.contains { $0.hasSuffix("phase startingBackend") })
        #expect(LaunchAppearance.statusKey(for: .backingUpDatabase) == "splash.backingUp")
    }

    @Test func aCurrentDatabaseSkipsTheBackingUpPhase() async throws {
        let harness = try Harness()
        let log = RecordingLog()
        _ = try await makeSupervisor(harness, log: log).launch()
        #expect(!log.lines.contains { $0.contains("backingUpDatabase") || $0.contains("[pre-migration-backup]") })
    }

    @Test func aFailedMigrationFailsTheLaunchWithItsOwnCode() async throws {
        let harness = try Harness()
        harness.installCurrentDemo(userVersion: 1)
        harness.failTool("migrate", "disk full")
        harness.migrationFailureCode = "PRE_MIGRATION_BACKUP_FAILED"
        let error = await #expect(throws: NativeRuntimeError.self) { try await makeSupervisor(harness).launch() }
        #expect(error == NativeRuntimeError("PRE_MIGRATION_BACKUP_FAILED", "disk full"))
    }

    @Test func logIsRotatedOnlyByTheInstanceHoldingTheLock() async throws {
        let harness = try Harness()
        let refusedLog = RecordingLog()
        let refused = makeSupervisor(harness, lock: FakeInstanceLock(heldElsewhere: true), log: refusedLog)
        await #expect(throws: NativeRuntimeError.self) { try await refused.launch() }
        #expect(refusedLog.rotations == 0)

        let log = RecordingLog()
        let supervisor = makeSupervisor(harness, log: log)
        _ = try await supervisor.launch()
        await supervisor.shutdown()
        _ = try await supervisor.launch()
        #expect(log.rotations == 1)
    }

    /// The quit lifecycle: while the quit has run, the backup gets no runtime; the next launch
    /// clears it and starts again.
    @Test func aLaunchAfterAFinishedQuitStartsAgain() async throws {
        let harness = try Harness()
        let supervisor = makeSupervisor(harness)
        _ = try await supervisor.launch()
        #expect(await supervisor.backupRuntime() != nil)
        await supervisor.shutdown()
        #expect(await supervisor.phase == .stopped)
        #expect(await supervisor.backupRuntime() == nil)
        let url = try await supervisor.launch()
        #expect(await supervisor.phase == .running(url))
        #expect(await supervisor.backupRuntime() != nil)
        await supervisor.shutdown()
    }

    @Test func shutdownBeforeLaunchIsClean() async throws {
        let harness = try Harness()
        let supervisor = makeSupervisor(harness)
        await supervisor.shutdown()
        #expect(await supervisor.phase == .stopped)
        #expect(harness.runner.calls.isEmpty)
    }
}

@Suite struct FileInstanceLockTests {
    @Test func secondHolderIsRefusedWhileTheFirstHoldsTheLock() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vision-native-lock-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("vision-native.lock").path

        let first = FileInstanceLock()
        #expect(try first.acquire(path))
        #expect(try first.acquire(path))
        let second = FileInstanceLock()
        #expect(try !second.acquire(path))
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }
}

@Suite struct FileRuntimeLogTests {
    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vision-native-log-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func size(_ path: String) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.intValue ?? -1
    }

    @Test func secondInstanceLeavesTheFirstInstancesLogAlone() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("main.log").path
        let large = Data(count: FileRuntimeLog.rotationThreshold + 1)
        try large.write(to: URL(fileURLWithPath: path))

        let second = FileRuntimeLog(path: path, rotate: false)
        second.log("log", "second instance")
        #expect(!FileManager.default.fileExists(atPath: path + ".1"))
        #expect(size(path) > FileRuntimeLog.rotationThreshold)

        // The instance that takes the lock rotates, then keeps writing to a fresh main.log.
        second.rotate()
        #expect(size(path + ".1") > FileRuntimeLog.rotationThreshold)
        second.log("log", "after rotation")
        let text = try String(contentsOfFile: path, encoding: .utf8)
        #expect(text.contains("after rotation"))
        #expect(size(path) < 4096)
    }

    @Test func rotatingConstructorRotatesALargeLog() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("main.log").path
        try Data(count: FileRuntimeLog.rotationThreshold + 1).write(to: URL(fileURLWithPath: path))
        let log = FileRuntimeLog(path: path)
        log.log("log", "hello")
        #expect(FileManager.default.fileExists(atPath: path + ".1"))
        #expect(size(path) < 4096)
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
    }
}

@Suite struct SupervisorShellSettingsTests {
    @Test func updateSettingsKeepsOtherKeysAndCurrentSettingsReadsThem() async throws {
        let harness = try Harness()
        harness.fileSystem.addFile(harness.layout.settings, #"{"appPort":41000,"keepServicesOnQuit":true}"#)
        let supervisor = makeSupervisor(harness)
        try await supervisor.updateSettings { settings in
            settings["windowBounds"] = .object(["x": .int(1), "y": .int(2), "width": .int(800), "height": .int(600)])
            settings["nativeLanguage"] = .string("nl")
        }
        let settings = await supervisor.currentSettings()
        #expect(settings["appPort"] == .int(41000))
        #expect(settings["keepServicesOnQuit"] == .bool(true))
        #expect(settings["nativeLanguage"] == .string("nl"))
        #expect(WindowFrame.savedBounds(settings) == CGRect(x: 1, y: 2, width: 800, height: 600))
        #expect(supervisor.settingsPath == harness.layout.settings)
        #expect(supervisor.logsDirectory == PathUtilities.dirname(harness.layout.appLog))
    }
}
