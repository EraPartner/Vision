import Foundation
import Testing

@testable import VisionNativeCore

@Suite struct NativeShellStateStoreTests {
    private enum InjectedFailure: Error { case save }

    private func withFile(_ body: (URL) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vision-raw-state-test-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        try await body(directory.appendingPathComponent("state.json"))
    }

    private func envelope(at url: URL) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func settings(at url: URL) throws -> [String: String] {
        try #require(try envelope(at: url)["settings"] as? [String: String])
    }

    private func retained(at url: URL) throws -> [String: String] {
        try #require(try envelope(at: url)["retainedLegacyValues"] as? [String: String])
    }

    @Test func anAbsentFileIsAnEmptyStoreAndCreatesNothing() async throws {
        try await withFile { url in
            let store = try NativeShellStateStore(persistenceURL: url)
            #expect(await store.settings == NativeShellState())
            #expect(await store.text(.themeMode) == nil)
            #expect(await store.backupSnapshot().keys.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func valuesRoundTripThroughTheFile() async throws {
        try await withFile { url in
            let store = try NativeShellStateStore(persistenceURL: url)
            try await store.setText("dark", for: .themeMode)
            try await store.setText("", for: .paletteRecents)
            try await store.setText("null", for: .lastDestination)
            #expect(try settings(at: url) == ["themeMode": "dark", "paletteRecents": "", "lastDestination": "null"])
            #expect(try envelope(at: url)["version"] as? Int == 2)
            let reopened = try NativeShellStateStore(persistenceURL: url)
            #expect(await reopened.text(.themeMode) == "dark")
            #expect(await reopened.text(.paletteRecents) == "")
            #expect(await reopened.text(.lastDestination) == "null")
            #expect(await reopened.text(.language) == nil)
            try await reopened.setText(nil, for: .themeMode)
            #expect(await reopened.text(.themeMode) == nil)
            #expect(await reopened.legacyValues().count == 2)
        }
    }

    @Test func theReminderFlagIsTypedAndKeepsItsLegacyForm() async throws {
        try await withFile { url in
            let store = try NativeShellStateStore(persistenceURL: url)
            try await store.setBackupReminderDismissed(true)
            #expect(await store.backupReminderDismissed)
            #expect(await store.backupSnapshot().keys == ["vision.backup.passphrase.reminder.dismissed": "1"])
            try await store.setBackupReminderDismissed(false)
            #expect(!(await store.backupReminderDismissed))
            #expect(await store.backupSnapshot().keys.isEmpty)
        }
    }

    @Test func aVersionOneFileIsReadAndRewrittenAsVersionTwoOnTheNextChange() async throws {
        try await withFile { url in
            let seed = Data(
                #"{"version":1,"localValues":{"legacy.unknown":"kept","vision_theme":"light","vision.backup.passphrase.reminder.dismissed":"1","vision.sidebar.collapsed":"yes"}}"#
                    .utf8)
            try seed.write(to: url)
            let store = try NativeShellStateStore(persistenceURL: url)
            #expect(await store.text(.themeMode) == "light")
            #expect(await store.backupReminderDismissed)
            #expect(await store.settings.sidebarCollapsed == nil)
            #expect(try Data(contentsOf: url) == seed)
            try await store.setText("nl", for: .language)
            #expect(try envelope(at: url)["version"] as? Int == 2)
            #expect(try retained(at: url) == ["legacy.unknown": "kept", "vision.sidebar.collapsed": "yes"])
            #expect(
                await store.legacyValues() == [
                    "legacy.unknown": "kept", "vision_theme": "light", "vision.language": "nl",
                    "vision.backup.passphrase.reminder.dismissed": "1", "vision.sidebar.collapsed": "yes",
                ])
        }
    }

    @Test func unknownHistoricalKeysSurviveWritesAndRestores() async throws {
        try await withFile { url in
            let seed = #"{"version":1,"localValues":{"legacy.unknown":"kept","vision_theme":"light"}}"#
            try Data(seed.utf8).write(to: url)
            let store = try NativeShellStateStore(persistenceURL: url)
            try await store.setText("nl", for: .language)
            try await store.applyRestoredLocalValues(["other.unknown": "also", "vision_theme": "dark"])
            let values = try await NativeShellStateStore(persistenceURL: url).legacyValues()
            #expect(values["legacy.unknown"] == "kept")
            #expect(values["other.unknown"] == "also")
            #expect(values["vision_theme"] == "dark")
            #expect(values["vision.language"] == "nl")
        }
    }

    @Test func aCorruptOrFutureFileThrowsAndIsNeverOverwritten() async throws {
        try await withFile { url in
            let garbage = Data("{not json".utf8)
            try garbage.write(to: url)
            #expect(throws: (any Error).self) { try NativeShellStateStore(persistenceURL: url) }
            #expect(try Data(contentsOf: url) == garbage)

            let future = Data(#"{"version":3,"settings":{"themeMode":"dark"}}"#.utf8)
            try future.write(to: url)
            #expect(throws: NativeShellStateStore.StoreError.unsupportedVersion) {
                try NativeShellStateStore(persistenceURL: url)
            }
            #expect(try Data(contentsOf: url) == future)
        }
    }

    @Test func extraFieldsFromEarlierFilesAreIgnoredAndDroppedOnTheNextWrite() async throws {
        try await withFile { url in
            let old =
                #"{"version":1,"source":{"webOrigin":"http://127.0.0.1:43123"},"migrationCaptureID":"x","startedEmpty":true,"localValues":{"vision_theme":"dark"}}"#
            try Data(old.utf8).write(to: url)
            let store = try NativeShellStateStore(persistenceURL: url)
            #expect(await store.text(.themeMode) == "dark")
            try await store.setText("nl", for: .language)
            #expect(Set(try envelope(at: url).keys) == ["version", "settings", "retainedLegacyValues"])
            #expect(try envelope(at: url)["version"] as? Int == 2)
        }
    }

    @Test func aFailedSaveKeepsMemoryAndTheFileUnchanged() async throws {
        try await withFile { url in
            let seed = Data(#"{"version":1,"localValues":{"vision_theme":"dark"}}"#.utf8)
            try Data(seed).write(to: url)
            let failing = NativeShellStateStore.Persistence(
                load: { try Data(contentsOf: $0) }, save: { _, _ in throw InjectedFailure.save })
            let store = try NativeShellStateStore(persistenceURL: url, persistence: failing)
            await #expect(throws: InjectedFailure.self) { try await store.setText("light", for: .themeMode) }
            await #expect(throws: InjectedFailure.self) { try await store.applyRestoredLocalValues(["vision.language": "nl"]) }
            #expect(await store.text(.themeMode) == "dark")
            #expect(await store.text(.language) == nil)
            #expect(try Data(contentsOf: url) == seed)
        }
    }

    @Test func sessionValuesStayInMemory() async throws {
        try await withFile { url in
            let store = try NativeShellStateStore(persistenceURL: url)
            await store.setSessionValue("session-marker", for: .portfolioSession)
            #expect(await store.sessionValue(for: .portfolioSession) == "session-marker")
            #expect(!FileManager.default.fileExists(atPath: url.path))
            try await store.setText("dark", for: .themeMode)
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(!text.contains("session-marker"))
            #expect(await store.backupSnapshot().keys.keys.contains("vision.portfolio-import.latest-session.v1") == false)
            let reopened = try NativeShellStateStore(persistenceURL: url)
            #expect(await reopened.sessionValue(for: .portfolioSession) == nil)
        }
    }

    @Test func theBackupCarriesTheRegistryKeysOnly() async throws {
        try await withFile { url in
            #expect(LegacyLocalStateCodec.backupKeys.count == 15)
            let store = try NativeShellStateStore(persistenceURL: url)
            try await store.setText("dark", for: .themeMode)
            try await store.setText("5", for: .fxDismissedAt)
            try await store.applyRestoredLocalValues(["legacy.unknown": "kept"])
            let snapshot = await store.backupSnapshot()
            #expect(snapshot.keys == ["vision_theme": "dark"])
            for field in NativeShellState.TextField.allCases {
                try await store.setText("x", for: field)
            }
            try await store.setBackupReminderDismissed(true)
            try await store.applyRestoredLocalValues(["vision.sidebar.collapsed": "x"])
            #expect(Set(await store.backupSnapshot().keys.keys) == Set(LegacyLocalStateCodec.backupKeys))
        }
    }

    @Test func aRestoreOverlaysAndLeavesOmittedKeysAlone() async throws {
        try await withFile { url in
            let store = try NativeShellStateStore(persistenceURL: url)
            try await store.setText("dark", for: .themeMode)
            try await store.setText("en", for: .language)
            try await store.applyRestoredLocalValues(["vision.language": "nl", "vision.sidebar.collapsed": "true"])
            #expect(await store.text(.themeMode) == "dark")
            #expect(await store.text(.language) == "nl")
            #expect(await store.settings.sidebarCollapsed == true)
            #expect(await store.legacyValues()["vision.sidebar.collapsed"] == "true")
        }
    }

    @Test func everyLegacyNameMapsToOneSetting() {
        let names = NativeShellState.TextField.allCases.map(LegacyLocalStateCodec.legacyKey(for:))
        #expect(Set(names).count == names.count)
        for (field, name) in zip(NativeShellState.TextField.allCases, names) {
            #expect(LegacyLocalStateCodec.textField(forLegacyKey: name) == field)
        }
    }

    @Test func aNonFileURLIsRejected() throws {
        #expect(throws: NativeShellStateStore.StoreError.invalidPersistenceURL) {
            try NativeShellStateStore(persistenceURL: URL(string: "https://example.com/raw-state.json")!)
        }
    }
}
