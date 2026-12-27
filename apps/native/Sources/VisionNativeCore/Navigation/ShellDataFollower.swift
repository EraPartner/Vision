import Foundation

/// Follows the database's changes for the shell (ADR-296): hands them over when the user opens
/// another screen, and asks for the screen in front again when something behind it changed what
/// it shows.
@MainActor
final class ShellDataFollower {
    struct Timing: Sendable {
        /// A burst of changes ends with this much quiet, or after `maxWait`.
        var quiet: Duration = .seconds(2)
        var maxWait: Duration = .seconds(10)
        /// The shortest time between two refreshes of the screen in front. The warmup writes for a
        /// minute or more after a launch.
        var spacing: Duration = .seconds(20)
    }

    private let changes: DataChanges
    private let timing: Timing
    private let changed: @MainActor (Set<DataArea>) -> Void
    private let refresh: @MainActor (Set<DataArea>) async -> Void
    private let sleep: @Sendable (ContinuousClock.Instant) async throws -> Void
    /// Changed since the screen in front opened.
    private var duringVisit: Set<DataArea> = []
    /// Changed behind the screen in front and not on it yet.
    private var unseen: Set<DataArea> = []
    private var pending: Task<Void, Never>?
    private var burstEnds: ContinuousClock.Instant?
    private var refreshedAt: ContinuousClock.Instant?

    /// - Parameters:
    ///   - changed: something changed, whoever wrote it.
    ///   - refresh: a burst of changes behind the screen has ended.
    init(
        _ changes: DataChanges, timing: Timing = Timing(),
        changed: @escaping @MainActor (Set<DataArea>) -> Void,
        refresh: @escaping @MainActor (Set<DataArea>) async -> Void,
        sleep: @escaping @Sendable (ContinuousClock.Instant) async throws -> Void = {
            try await Task.sleep(until: $0, clock: .continuous)
        }
    ) {
        self.changes = changes
        self.timing = timing
        self.changed = changed
        self.refresh = refresh
        self.sleep = sleep
        changes.observe { [weak self] in
            Task { @MainActor in self?.collect() }  // lint:allow fire-and-forget-task a hop to the main actor
        }
    }

    deinit { pending?.cancel() }

    /// The user opens another screen: everything that changed during the visit that ends.
    func endVisit() -> Set<DataArea> {
        collect()
        pending?.cancel()
        pending = nil
        burstEnds = nil
        unseen = []
        defer { duringVisit = [] }
        return duringVisit
    }

    private func collect() {
        let taken = changes.take()
        guard !taken.isEmpty else { return }
        duringVisit.formUnion(taken.areas)
        changed(taken.areas)
        guard !taken.behindTheScreen.isEmpty else { return }
        unseen.formUnion(taken.behindTheScreen)
        scheduleRefresh()
    }

    private func scheduleRefresh() {
        let now = ContinuousClock.now
        let deadline = burstEnds ?? now + timing.maxWait
        burstEnds = deadline
        var due = min(now + timing.quiet, deadline)
        if let refreshedAt { due = max(due, refreshedAt + timing.spacing) }
        pending?.cancel()
        // The next change, the end of the visit or the end of the shell cancels it.
        pending = Task { [weak self, sleep] in  // lint:allow fire-and-forget-task cancelled by `pending`
            try? await sleep(due)  // lint:allow discarded-error only a cancellation ends it early, checked below
            // Cancelled: a later change moved the refresh, or the visit ended.
            guard !Task.isCancelled, let self else { return }
            let areas = self.unseen
            self.unseen = []
            self.pending = nil
            self.burstEnds = nil
            self.refreshedAt = .now
            await self.refresh(areas)
        }
    }
}
