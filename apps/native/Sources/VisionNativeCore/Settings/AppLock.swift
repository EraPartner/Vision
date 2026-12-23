public import Foundation
import Observation

/// Settings › Privacy "Lock Vision" (ADR-285).
public enum AppLockMode: String, CaseIterable, Sendable {
    case off
    /// At launch, and when the Mac sleeps or its screen locks.
    case launch
    /// The same, and after this many minutes without keyboard or mouse input.
    case idle1, idle5, idle15

    public var idleLimit: TimeInterval? {
        switch self {
        case .off, .launch: return nil
        case .idle1: return 60
        case .idle5: return 5 * 60
        case .idle15: return 15 * 60
        }
    }
}

/// Whether the window is locked. The app target covers the window and asks for Touch ID or the
/// Mac password; this holds only the state. The lock hides the window: it does not encrypt data.
@MainActor @Observable public final class AppLock: Sendable {
    public static let shared = AppLock()
    /// The copy in `settings.json`, read before the database opens so that a launch starts locked.
    public nonisolated static let settingsKey = "appLock"

    public private(set) var isLocked = false
    public private(set) var mode = AppLockMode.off
    /// Runs after `isLocked` changed.
    @ObservationIgnored public var onChange: @MainActor () -> Void = {}

    public init() {}

    /// The launch: locked at once unless the lock is off.
    public func start(mode: AppLockMode) {
        self.mode = mode
        set(mode != .off)
    }

    /// The saved setting changed or was loaded. Turning the lock on does not lock the window the
    /// user is working in; turning it off opens it.
    public func apply(mode next: AppLockMode) {
        if mode != next { mode = next }
        if next == .off { set(false) }
    }

    /// The Mac sleeps, its screen locks or another user takes over.
    public func lock() {
        if mode != .off { set(true) }
    }

    public func unlock() { set(false) }

    public func check(idleSeconds: TimeInterval) {
        if let limit = mode.idleLimit, idleSeconds >= limit { set(true) }
    }

    /// Seconds until the idle limit can be reached, nil while no check is due.
    public func nextCheck(idleSeconds: TimeInterval) -> TimeInterval? {
        guard !isLocked, let limit = mode.idleLimit else { return nil }
        return max(1, limit - idleSeconds)
    }

    private func set(_ locked: Bool) {
        guard isLocked != locked else { return }
        isLocked = locked
        onChange()
    }
}
