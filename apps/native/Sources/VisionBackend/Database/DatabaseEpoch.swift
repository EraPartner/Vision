import Foundation

/// Which database file an operation works on (ADR-286). A restore puts another file behind the
/// same connection while the process keeps running, so work that started before it can wake up
/// after it: a price request that was waiting for its provider, a debounced save of a screen that
/// is being replaced. The ids such work holds belong to the old file. Work pinned to an epoch is
/// refused with a `CancellationError` once the file changed; the tasks it starts inherit the pin.
public struct DatabaseEpoch: Equatable, Sendable {
    let database: ObjectIdentifier
    /// Nil before the connection had a file. A restore that is rolled back puts the first file
    /// back, and with it the epoch of the screens that survived.
    let file: FileIdentity?

    /// The epoch the current task works in, nil for work that only ever takes one step.
    @TaskLocal static var pinned: DatabaseEpoch?

    /// Runs `work`, and every task it starts, in this epoch.
    ///
    /// A trailing closure selects the non-deprecated `withValue` overload. Passing `work` as
    /// `operation:` instead resolves to the deprecated `withValue(_:operation:isolation:)` form.
    /// The selected overload runs the operation in the caller's context; `isolation` additionally
    /// keeps `work` on the caller's actor and matches the other isolation-forwarding wrappers.
    func pin<T>(
        isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T
    ) async rethrows -> T {
        try await Self.$pinned.withValue(self) { try await work() }
    }

    /// Whether this epoch's work may use the connection while it is in `current`.
    func allows(_ current: DatabaseEpoch) -> Bool {
        database != current.database || file == nil || file == current.file
    }
}

/// The identity of a file on disk: a restore renames another file into place, which keeps the
/// path and changes this.
struct FileIdentity: Equatable, Sendable {
    let volume: UInt64
    let file: UInt64

    init?(path: String) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
            let volume = attributes[.systemNumber] as? NSNumber,
            let file = attributes[.systemFileNumber] as? NSNumber
        else { return nil }
        self.volume = volume.uint64Value
        self.file = file.uint64Value
    }
}
