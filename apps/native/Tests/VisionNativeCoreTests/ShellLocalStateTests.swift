import Foundation
import Testing

@testable import VisionNativeCore

/// The settings of this Mac around a restore or a reload: accepted writes finish, late ones wait
/// for the same screens or fail with the old ones.
@Suite(.timeLimit(hangGuard(minutes: 1))) @MainActor struct ShellLocalStateTests {
    private func storage() throws -> NativeShellStorage {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("vision-local-\(UUID()).json")
        let persistence = NativeShellStateStore.Persistence(load: { _ in nil }, save: { _, _ in })
        return NativeShellStorage(store: try NativeShellStateStore(persistenceURL: url, persistence: persistence))
    }

    private func write(_ value: String, to state: ShellLocalState) async throws {
        try await state.write { try await $0.setText(value, for: .paletteRecents) }
    }

    private func recents(_ storage: NativeShellStorage) async -> String? { await storage.text(.paletteRecents) }

    @Test func aPauseWaitsForTheStorageAlsoWhenTheCallerIsCancelled() async throws {
        let storage = try storage()
        let state = ShellLocalState()
        state.open(storage)
        let entered = Latch()
        let release = Latch()
        let writer = Task {
            try await state.write {
                entered.open()
                await release.wait()
                try await $0.setText("accepted", for: .paletteRecents)
            }
        }
        await entered.wait()
        var paused = false
        let pause = Task {
            await state.pause()
            paused = true
        }
        writer.cancel()
        for _ in 0..<50 { await Task.yield() }
        #expect(!paused)
        release.open()
        try await writer.value
        await pause.value
        #expect(paused)
        #expect(await recents(storage) == "accepted")
    }

    @Test func aLateWriteGoesAheadWhenTheSameScreensResume() async throws {
        let storage = try storage()
        let state = ShellLocalState()
        state.open(storage)
        await state.pause()
        let late = Task { try await write("late", to: state) }
        while state.heldWriteCount == 0 { await Task.yield() }
        #expect(await recents(storage) == nil)
        await #expect(throws: CancellationError.self) { _ = try await state.read { await $0.text(.paletteRecents) } }
        state.resume()
        try await late.value
        #expect(try await state.read { await $0.text(.paletteRecents) } == "late")
    }

    @Test func replacedScreensReachNothing() async throws {
        let storage = try storage()
        let old = ShellLocalState()
        old.open(storage)
        await old.pause()
        let late = Task { try await write("old", to: old) }
        while old.heldWriteCount == 0 { await Task.yield() }
        await old.end()
        await #expect(throws: CancellationError.self) { try await late.value }
        await #expect(throws: CancellationError.self) { try await write("old", to: old) }
        await #expect(throws: CancellationError.self) { _ = try await old.read { await $0.text(.paletteRecents) } }
        old.resume()
        old.open(storage)
        #expect(old.isEnded)
        let new = ShellLocalState()
        new.open(storage)
        try await write("new", to: new)
        #expect(await recents(storage) == "new")
    }

    @Test func aCancelledWriteDoesNotWaitForTheScreens() async throws {
        let storage = try storage()
        let state = ShellLocalState()
        state.open(storage)
        await state.pause()
        let late = Task { try await write("late", to: state) }
        while state.heldWriteCount == 0 { await Task.yield() }
        late.cancel()
        await #expect(throws: CancellationError.self) { try await late.value }
        #expect(state.heldWriteCount == 0)
        state.resume()
        await state.pause()
        #expect(await recents(storage) == nil)
    }

    @Test func nothingIsReadyBeforeTheStorageOpens() async throws {
        let state = ShellLocalState()
        await #expect(throws: DomainError.notReady) { try await write("early", to: state) }
        await #expect(throws: CancellationError.self) { _ = try await state.read { await $0.text(.paletteRecents) } }
        // A write that fails leaves room for the next pause.
        state.open(try storage())
        await #expect(throws: DomainError.notReady) { try await state.write { _ in throw DomainError.notReady } }
        await state.pause()
    }
}
