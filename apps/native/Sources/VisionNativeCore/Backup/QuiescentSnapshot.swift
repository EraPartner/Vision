import Foundation

/// The runtime half a consistent backup capture drives (`SnapshotRuntime` in
/// `packaging/electron/backup/quiescent-snapshot.ts`).
public protocol SnapshotRuntime: Sendable {
    /// `stop()`: the backend, the only writer of the database file.
    func stop() async throws
    /// `start()` then `waitUntilReady({ detailed: true })`: in-process, the database is open
    /// and migrated when it returns (ADR-272).
    func startBackendAndWait() async throws
}

/// `captureQuiescentSnapshot` (ADR-207): the backend writer is stopped, so the database
/// snapshot and the attachments describe one application state. The backend restarts and must reach detailed readiness even when
/// the capture failed; a failed restart is the error then.
public enum QuiescentSnapshot: Sendable {
    public static func capture<T: Sendable>(
        _ runtime: any SnapshotRuntime, _ capture: @Sendable () async throws -> T
    ) async throws -> T {
        let captured: Result<T, any Error>
        do {
            try await runtime.stop()
            captured = .success(try await capture())
        } catch {
            captured = .failure(error)
        }
        // A failed dump or partial stop must not leave the application stopped.
        try await runtime.startBackendAndWait()
        return try captured.get()
    }
}

/// The native runtime as a `SnapshotRuntime`.
struct BackupSnapshotRuntime: SnapshotRuntime {
    let runtime: any BackupRuntime

    func stop() async throws { try await runtime.stop() }
    func startBackendAndWait() async throws { try await runtime.startBackendAndWait() }
}

/// What the app does around a native backup, restore or update (`beginNativeMaintenance`
/// and `endNativeMaintenance` in `packaging/electron/main.ts`, where they pause and restart
/// Electron's health watchdog). The Swift app has no watchdog, because nothing runs out of
/// process (ADR-272), and passes no hooks.
public struct BackupMaintenanceHooks: Sendable {
    public var willBeginSnapshot: @Sendable () async -> Void
    public var didEndSnapshot: @Sendable () async -> Void

    public init(
        willBeginSnapshot: @escaping @Sendable () async -> Void = {},
        didEndSnapshot: @escaping @Sendable () async -> Void = {}
    ) {
        self.willBeginSnapshot = willBeginSnapshot
        self.didEndSnapshot = didEndSnapshot
    }
}
