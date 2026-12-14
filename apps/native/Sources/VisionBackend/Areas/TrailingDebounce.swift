import Synchronization

/// A trailing debounce flushed by its burst's deadline, the `debounceTimer` plus
/// `debounceDeadline` pair of `materializedViewService.ts` and `scheduleReconcile`: each call
/// restarts the quiet period, but never past `maxWait` after the burst's first call. The timer
/// and the deadline live in one enum case, so a deadline without a timer (or the reverse) is not
/// representable.
final class TrailingDebounce: Sendable {
    enum State {
        case idle
        case armed(timer: Task<Void, Never>, deadline: ContinuousClock.Instant)
    }

    private let quiet: Duration
    private let maxWait: Duration
    private let state = Mutex(State.idle)

    init(quiet: Duration, maxWait: Duration) {
        self.quiet = quiet
        self.maxWait = maxWait
    }

    /// The deadline of the burst in progress, nil while idle.
    var deadline: ContinuousClock.Instant? {
        state.withLock { (state: inout State) -> ContinuousClock.Instant? in
            if case .armed(_, let deadline) = state { return deadline }
            return nil
        }
    }

    /// Restarts the quiet period; `fire` runs once when the burst settles or its deadline
    /// passes. A newer call cancels the older timer under the same lock, so a timer that is
    /// still live when it wakes is the burst's last.
    func schedule(_ fire: @escaping @Sendable () async -> Void) {
        let now = ContinuousClock.now
        state.withLock { state in
            let deadline: ContinuousClock.Instant
            if case .armed(let timer, let burstDeadline) = state {
                timer.cancel()
                deadline = burstDeadline
            } else {
                deadline = now + maxWait
            }
            let delay = min(quiet, max(.zero, deadline - now))
            let timer = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard let self else { return }
                let live = self.state.withLock { (state: inout State) -> Bool in
                    if Task.isCancelled { return false }
                    state = .idle
                    return true
                }
                if live { await fire() }
            }
            state = .armed(timer: timer, deadline: deadline)
        }
    }
}
