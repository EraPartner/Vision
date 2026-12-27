public import Foundation

/// What one set of screens may read and write of the settings this Mac keeps outside the
/// database (`NativeShellStorage`). Every rebuild of the screens gets a new one, so a late
/// callback of the old screens reaches nothing.
///
/// A restore or a reload pauses it: accepted writes finish, new ones wait. They go ahead when the
/// same screens resume, and fail when new screens take over.
@MainActor public final class ShellLocalState: Sendable {
    private enum Phase {
        /// The storage is not open yet.
        case waiting
        case open(NativeShellStorage)
        case paused(NativeShellStorage?)
        case ended
    }

    private var phase = Phase.waiting
    private var runningWrites = 0
    private var heldWrites: [UUID: CheckedContinuation<NativeShellStorage, any Error>] = [:]
    private var drains: [CheckedContinuation<Void, Never>] = []

    public init() {}

    /// The screens it belongs to were replaced.
    public var isEnded: Bool {
        if case .ended = phase { true } else { false }
    }

    var heldWriteCount: Int { heldWrites.count }

    public func open(_ storage: NativeShellStorage) {
        if case .waiting = phase { phase = .open(storage) }
    }

    /// Reads while the screens are the current ones; a value of paused or replaced screens is
    /// cancelled, never shown.
    public func read<Value: Sendable>(
        _ body: @Sendable (NativeShellStorage) async throws -> Value
    ) async throws -> Value {
        guard case .open(let storage) = phase else { throw CancellationError() }
        try Task.checkCancellation()
        let value = try await body(storage)
        guard case .open = phase else { throw CancellationError() }
        try Task.checkCancellation()
        return value
    }

    /// Writes once the screens may. A write that started runs to its end, also when its caller is
    /// cancelled: a pause waits for the storage, not for the caller.
    public func write<Value: Sendable>(
        _ body: @Sendable (NativeShellStorage) async throws -> Value
    ) async throws -> Value {
        let storage = try await admitWrite()
        defer { finishWrite() }
        try Task.checkCancellation()
        return try await body(storage)
    }

    /// Holds new writes and waits for the accepted ones.
    public func pause() async {
        switch phase {
        case .waiting: phase = .paused(nil)
        case .open(let storage): phase = .paused(storage)
        case .paused, .ended: break
        }
        guard runningWrites > 0 else { return }
        await withCheckedContinuation { drains.append($0) }
    }

    /// The same screens go on, and so do the writes that waited.
    public func resume() {
        guard case .paused(let storage) = phase else { return }
        guard let storage else {
            phase = .waiting
            return
        }
        phase = .open(storage)
        let held = heldWrites.values
        heldWrites.removeAll()
        runningWrites += held.count
        for write in held { write.resume(returning: storage) }
    }

    /// New screens take over: the accepted writes finish, the waiting ones fail.
    public func end() async {
        await pause()
        phase = .ended
        let held = heldWrites.values
        heldWrites.removeAll()
        for write in held { write.resume(throwing: CancellationError()) }
    }

    private func admitWrite() async throws -> NativeShellStorage {
        try Task.checkCancellation()
        switch phase {
        case .waiting: throw DomainError.notReady
        case .ended: throw CancellationError()
        case .open(let storage):
            runningWrites += 1
            return storage
        case .paused: break
        }
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    heldWrites[id] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in self.heldWrites.removeValue(forKey: id)?.resume(throwing: CancellationError()) }
        }
    }

    private func finishWrite() {
        runningWrites -= 1
        guard runningWrites == 0 else { return }
        let waiting = drains
        drains.removeAll()
        for drain in waiting { drain.resume() }
    }
}

// What the screens store by name. A read of paused or replaced screens gives nothing, and a
// document that could not be written is written again with the next change.
extension ShellLocalState {
    public func text(_ field: NativeShellState.TextField) async throws -> String? {
        try await read { await $0.text(field) }
    }

    /// `nil` removes the setting.
    public func setText(_ value: String?, for field: NativeShellState.TextField) async throws {
        try await write { try await $0.setText(value, for: field) }
    }

    /// Home, Tax and Analysis documents (`NativeShellStorage.componentDocuments`).
    public func document(_ field: NativeShellState.TextField) async -> JSONValue? {
        await DiagnosticLog.shared.attempt("read a page document") {
            try await read { await $0.document(field, writing: nil) }
        } ?? nil
    }

    public func setDocument(_ value: JSONValue, for field: NativeShellState.TextField) async {
        await DiagnosticLog.shared.attempt("save a page document") {
            try await write { await $0.document(field, writing: value) }
        }
    }

    /// Import checkpoints are session values and contain metadata only.
    public func sessionDocument(key: String) async -> JSONValue? {
        await DiagnosticLog.shared.attempt("read an import checkpoint") {
            try await read { await $0.sessionDocument(key: key, writing: nil) }
        } ?? nil
    }

    public func setSessionDocument(_ value: JSONValue, key: String) async {
        await DiagnosticLog.shared.attempt("save an import checkpoint") {
            try await write { await $0.sessionDocument(key: key, writing: value) }
        }
    }

    public func chartLayouts() async throws -> Data? {
        try await read { try await $0.chartLayouts(writing: nil) }.map { Data($0.utf8) }
    }

    /// Whether the library is stored now.
    public func setChartLayouts(_ data: Data) async -> Bool {
        guard let value = try? NativeShellStorage.chartLayoutValue(data) else { return false }
        return (try? await write { try await $0.chartLayouts(writing: value) }) == value
    }
}
