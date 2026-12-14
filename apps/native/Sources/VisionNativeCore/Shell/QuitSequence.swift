/// The app's quit lifecycle (`applicationShouldTerminate`): running, then shutting down while
/// the quit-time backup and the service shutdown run, then finished. AppKit is answered
/// exactly once, by whichever of the shutdown and its hard timeout finishes first.
public struct QuitSequence: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case running
        case shuttingDown
        case finished
    }

    /// What `applicationShouldTerminate` answers for a quit request.
    public enum Request: Equatable, Sendable {
        /// The shutdown already finished: terminate now.
        case terminateNow
        /// A shutdown is already running: wait for it.
        case wait
        /// No shutdown yet: confirm unsaved changes, then `begin()`.
        case confirmAndBegin
    }

    public private(set) var phase: Phase = .running

    public init() {}

    public var request: Request {
        switch phase {
        case .running: .confirmAndBegin
        case .shuttingDown: .wait
        case .finished: .terminateNow
        }
    }

    /// Starts the shutdown. Only a running app starts one.
    @discardableResult
    public mutating func begin() -> Bool {
        guard phase == .running else { return false }
        phase = .shuttingDown
        return true
    }

    /// Finishes the shutdown once; the second caller (the hard timeout or the normal path,
    /// whichever comes later) gets false and must not reply to AppKit again.
    @discardableResult
    public mutating func finish() -> Bool {
        guard phase != .finished else { return false }
        phase = .finished
        return true
    }
}
