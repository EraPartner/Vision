import Foundation

/// When a screen reads its data again. One read of a key at a time; its answer is reused for
/// `lifetime`, until another key is read or the data changes.
///
/// An answer counts as fresh only when nothing changed since its read began: `expire()` during a
/// read means that whoever waits for that read, and whoever loads next, reads again.
@MainActor
final class ScreenRead<Key: Equatable & Sendable> {
    private let lifetime: TimeInterval
    private let now: @Sendable () -> Date
    private var version = 0
    private var answered: (key: Key, at: Date)?
    private var running: (key: Key, version: Int, task: Task<Void, Never>)?

    init(lifetime: TimeInterval, now: @escaping @Sendable () -> Date) {
        self.lifetime = lifetime
        self.now = now
    }

    /// The data changed: the next `load` reads again. What the screen shows stays until then.
    func expire() {
        version += 1
        answered = nil
    }

    var isReading: Bool { running != nil }

    func isFresh(_ key: Key) -> Bool {
        guard let answered, answered.key == key else { return false }
        return now().timeIntervalSince(answered.at) < lifetime
    }

    /// Reads `key` unless its answer is fresh, and returns when the read ends, whoever started it.
    /// `force` asks for an answer read from now on.
    ///
    /// - Parameter read: puts the answer on the screen and says whether there was one to put
    ///   there. A failed read and an answer nobody waits for any more are not fresh.
    func load(_ key: Key, force: Bool = false, read: @escaping @MainActor () async -> Bool) async {
        if force { expire() }
        while let running, running.key == key {
            await running.task.value
            clear(running.task)
            if running.version == version { return }
        }
        guard !isFresh(key) else { return }
        let started = version
        let task = Task { [weak self] in
            let kept = await read()
            guard let self, kept, started == self.version else { return }
            self.answered = (key, self.now())
        }
        running = (key, started, task)
        await task.value
        clear(task)
    }

    private func clear(_ task: Task<Void, Never>) {
        if running?.task == task { running = nil }
    }
}

/// The key of a screen that reads one thing.
struct OnlyAnswer: Equatable, Sendable {}

extension ScreenRead where Key == OnlyAnswer {
    var isFresh: Bool { isFresh(OnlyAnswer()) }

    func load(force: Bool = false, read: @escaping @MainActor () async -> Bool) async {
        await load(OnlyAnswer(), force: force, read: read)
    }
}
