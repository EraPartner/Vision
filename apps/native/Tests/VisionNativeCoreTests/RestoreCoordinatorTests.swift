import Foundation
import Testing

@testable import VisionNativeCore

/// A restore as the window lives through it, with the real `BackupService` and real files. Every
/// step waits for a pool thread again, so under the ThreadSanitizer these tests end among the last
/// ones, up to 18 minutes after they start: the limit is longer than that.
@Suite(.timeLimit(hangGuard(minutes: 3))) @MainActor struct RestoreCoordinatorTests {
    /// Records what the window was asked, and what the data was at that moment.
    private final class Window: RestorableScreens {
        let runtime: FakeBackupRuntime
        let storage: NativeShellStorage
        private(set) var events: [String] = []
        private(set) var languageOfNewScreens: String?

        init(runtime: FakeBackupRuntime, storage: NativeShellStorage) {
            self.runtime = runtime
            self.storage = storage
        }

        func pauseForRestore() async {
            let replaced = await runtime.restoredDatabase != nil
            events.append(replaced ? "pause too late" : "pause")
        }
        func resumeAfterFailedRestore() async { events.append("resume") }
        func replaceAfterRestore() async {
            languageOfNewScreens = await storage.text(.language)
            events.append("replace")
        }
        func show(_ notice: ScreenNotice, lifetime: TimeInterval) { events.append(notice.key) }
    }

    private actor Settings: NativeSettingsService {
        private(set) var completed: TaxValue
        private let refuses: Bool
        init(completed: TaxValue, refuses: Bool = false) {
            self.completed = completed
            self.refuses = refuses
        }
        func readNativeSettings() async throws -> NativeSettingsSnapshot { throw DomainError.notReady }
        func readNativeSetting(_ key: SettingKey) async throws -> NativeSettingsRecord {
            .init(key: key.rawValue, value: completed, expected: completed)
        }
        func saveNativeSetting(
            _ key: SettingKey, value: TaxValue, expected: TaxValue
        ) async throws -> NativeSettingsRecord {
            if refuses { throw DomainError.unavailable("Synthetic failure") }
            completed = value
            return .init(key: key.rawValue, value: value, expected: value)
        }
        func nativeSettingsCategories() async throws -> [OpenAPI.CategoryNode] { [] }
        func nativeSettingsRecipients() async throws -> [OpenAPI.Recipient] { [] }
    }

    private struct Strings: Localizing {
        let language: NativeLanguage = .en
        func t(_ key: String, _ variables: [String: String]) -> String { key }
    }

    private struct Fixture {
        let backups: BackupServiceFixture
        let storage: NativeShellStorage
        let window: Window
        let settings: Settings
        let coordinator: RestoreCoordinator
        let file: String
    }

    /// A backup of a Dutch interface, and a window over an English one.
    private func fixture(
        settings: Settings = Settings(completed: .bool(false)),
        save: @escaping @Sendable (Data, URL) throws -> Void = { _, _ in }
    ) async throws -> Fixture {
        let backups = try BackupServiceFixture()
        let localState: JSONValue = .object([
            "keys": .object(["vision.language": .string("nl"), "vision.onboarding.draft.v1": .string("{}")])
        ])
        let file = try await backups.service.runBackup(destination: backups.backups, localState: localState).file
        let storage = NativeShellStorage(
            store: try NativeShellStateStore(
                persistenceURL: URL(fileURLWithPath: backups.directory + "/raw-state.json"),
                persistence: .init(load: { _ in nil }, save: save)))
        let window = Window(runtime: backups.runtime, storage: storage)
        let coordinator = RestoreCoordinator(
            backups: backups.service, settings: settings, screens: window, strings: { Strings() })
        return Fixture(
            backups: backups, storage: storage, window: window, settings: settings, coordinator: coordinator,
            file: file)
    }

    @Test func newScreensComeOverTheRestoredDataAndSettings() async throws {
        let fixture = try await fixture()
        defer { fixture.backups.remove() }
        try await fixture.coordinator.restore(
            path: fixture.file, passphrase: nil, localState: fixture.storage, endsOnboarding: false)
        #expect(fixture.window.events == ["pause", "replace", "settings.restore.success"])
        #expect(fixture.window.languageOfNewScreens == "nl")
        #expect(await fixture.settings.completed == .bool(false))
        #expect(await fixture.storage.text(.onboardingDraft) == "{}")
        #expect(!fixture.coordinator.isRunning)
    }

    @Test func aRestoreFromTheOnboardingEndsIt() async throws {
        let fixture = try await fixture()
        defer { fixture.backups.remove() }
        try await fixture.coordinator.restore(
            path: fixture.file, passphrase: nil, localState: fixture.storage, endsOnboarding: true)
        #expect(await fixture.settings.completed == .bool(true))
        #expect(await fixture.storage.text(.onboardingDraft) == nil)
    }

    @Test func aWrongPassphraseNeverReachesTheScreens() async throws {
        let fixture = try await fixture()
        defer { fixture.backups.remove() }
        await #expect(throws: BackupPassphrase.invalid) {
            try await fixture.coordinator.restore(
                path: BackupFixture.path(), passphrase: "not it", localState: fixture.storage, endsOnboarding: false)
        }
        #expect(fixture.window.events.isEmpty)
        // The next try is a new restore.
        try await fixture.coordinator.restore(
            path: fixture.file, passphrase: nil, localState: fixture.storage, endsOnboarding: false)
        #expect(fixture.window.events.last == "settings.restore.success")
    }

    @Test func aRestoreThatRollsBackKeepsTheScreensAndTheirSettings() async throws {
        let fixture = try await fixture()
        defer { fixture.backups.remove() }
        await fixture.backups.runtime.failStarts(after: 0)
        await #expect(throws: BackupFailure("backend did not become ready")) {
            try await fixture.coordinator.restore(
                path: fixture.file, passphrase: nil, localState: fixture.storage, endsOnboarding: true)
        }
        #expect(fixture.window.events == ["pause", "resume"])
        #expect(await fixture.storage.text(.language) == nil)
        #expect(await fixture.settings.completed == .bool(false))
        #expect(!fixture.coordinator.isRunning)
    }

    @Test func theNewScreensComeAlsoWhenTheirSettingsCouldNotBeWritten() async throws {
        let fixture = try await fixture(
            settings: Settings(completed: .bool(false), refuses: true),
            save: { _, _ in throw CocoaError(.fileWriteOutOfSpace) })
        defer { fixture.backups.remove() }
        try await fixture.coordinator.restore(
            path: fixture.file, passphrase: nil, localState: fixture.storage, endsOnboarding: true)
        #expect(
            fixture.window.events == [
                "pause", "replace", "settings.restore.success", "settings.restore.localStateFailed",
                "onboarding.persist.failed",
            ])
    }

    @Test func oneRestoreRunsAtATime() async throws {
        let fixture = try await fixture()
        defer { fixture.backups.remove() }
        let entered = Latch()
        let release = Latch()
        await fixture.backups.runtime.holdRestore(entered: entered, release: release)
        let first = Task {
            try await fixture.coordinator.restore(
                path: fixture.file, passphrase: nil, localState: fixture.storage, endsOnboarding: false)
        }
        await entered.wait()
        #expect(fixture.coordinator.isRunning)
        await #expect(throws: BackupFailure("A restore is already in progress")) {
            try await fixture.coordinator.restore(
                path: fixture.file, passphrase: nil, localState: fixture.storage, endsOnboarding: false)
        }
        #expect(fixture.window.events == ["pause"])
        release.open()
        try await first.value
        #expect(fixture.window.events == ["pause", "replace", "settings.restore.success"])
    }
}
