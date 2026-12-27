public import Foundation
import Observation

/// Sonner's app-lifetime notices and the web's one-slot Undo registry. Screens own
/// write semantics; this host owns deadlines and consumes an action before awaiting it.
@MainActor @Observable public final class NativeNoticeCenter: Sendable {
    public struct Entry: Identifiable, Sendable {
        public let id: UUID
        public let notice: ScreenNotice
        public let expiresAt: Date
        public let actionTitleKey: LocalizedKey?
        public let isUndo: Bool
        public let revision: UUID
    }

    public private(set) var entries: [Entry] = []
    public private(set) var focusRevision = 0
    public func requestFocus() { if !visibleEntries.isEmpty { focusRevision &+= 1 } }
    public var visibleEntries: [Entry] { Array(entries.suffix(3)) }
    public var hasUndo: Bool {
        guard let id = latestUndo, let entry = entries.first(where: { $0.id == id }) else { return false }
        return isLive(entry) && actions[id] != nil
    }
    /// Why no deadline runs.
    public enum Hold: Hashable, Sendable {
        /// The pointer or keyboard focus is on the notices: an Undo or Retry cannot expire while
        /// the user is reaching it.
        case reached
        /// Another app is in front: a notice waits until the user is back to read it.
        case away
    }

    /// True while anything holds the notices.
    public private(set) var isHeld = false
    @ObservationIgnored private var holds: Set<Hold> = []
    @ObservationIgnored private var heldRemaining: [UUID: TimeInterval] = [:]
    /// The least time a notice keeps after a hold ends.
    nonisolated public static let minimumRemainingAfterHold: TimeInterval = 1
    @ObservationIgnored private let now: @Sendable () -> Date
    @ObservationIgnored private let automaticExpiry: Bool
    @ObservationIgnored private var actions: [UUID: @MainActor () async -> Void] = [:]
    @ObservationIgnored private var clears: [UUID: @MainActor () -> Void] = [:]
    @ObservationIgnored private var timers: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var identities: [String: UUID] = [:]
    @ObservationIgnored private var latestUndo: UUID?
    /// The window's undo history. An Undo notice is in it for as long as the notice is, or for
    /// good when the change can also be redone.
    @ObservationIgnored public weak var undoRecorder: (any NativeUndoRecorder)?
    /// Notices whose step stays in the history after they expire.
    @ObservationIgnored private var lastingUndos: Set<UUID> = []

    public init(now: @escaping @Sendable () -> Date = { Date() }, automaticExpiry: Bool = true) {
        self.now = now
        self.automaticExpiry = automaticExpiry
    }

    /// `source` separates per-model notice counters. Offering an action immediately
    /// after a plain publication updates that entry rather than showing a second notice.
    ///
    /// - Parameters:
    ///   - undoName: names an Undo in the Edit menu.
    ///   - redo: applies an undone change again. Such a change stays in the Edit menu after the
    ///     notice has gone; one without a redo leaves it with the notice.
    @discardableResult public func publish(
        _ notice: ScreenNotice, source: UUID, lifetime: TimeInterval = 4,
        replacementKey: NoticeKey? = nil,
        actionTitleKey: LocalizedKey? = nil, isUndo: Bool = false, undoName: NativeTextKey? = nil,
        redo: (@MainActor () async -> Bool)? = nil, action: (@MainActor () async -> Void)? = nil, clear: @escaping @MainActor () -> Void = {}
    ) -> UUID {
        let identity = replacementKey.map { "replacement:\($0.rawValue)" } ?? "\(source.uuidString):\(notice.id)"
        let id = identities[identity] ?? UUID()
        identities[identity] = id
        let entry = Entry(
            id: id, notice: notice, expiresAt: now().addingTimeInterval(max(0, lifetime)),
            actionTitleKey: actionTitleKey, isUndo: isUndo, revision: UUID())
        if let index = entries.firstIndex(where: { $0.id == id }) {
            if replacementKey != nil { clears[id]?() }
            entries[index] = entry
        } else {
            entries.append(entry)
        }
        actions[id] = action
        clears[id] = clear
        if isUndo, action != nil { latestUndo = id } else if latestUndo == id { latestUndo = nil }
        lastingUndos.remove(id)
        if isUndo, let action {
            recordUndo(id, name: undoName, action: action, redo: redo)
        } else {
            undoRecorder?.discard(id)
        }
        timers[id]?.cancel()
        if isHeld {
            timers[id] = nil
            heldRemaining[id] = max(0, lifetime)
        } else {
            startTimer(id, after: lifetime)
        }
        return id
    }

    private func recordUndo(
        _ id: UUID, name: NativeTextKey?, action: @escaping @MainActor () async -> Void,
        redo: (@MainActor () async -> Bool)?
    ) {
        guard let redo else {
            undoRecorder?.record(
                NativeUndoStep(id: id, name: name) { [weak self] in await self?.performAction(id) ?? false })
            return
        }
        lastingUndos.insert(id)
        undoRecorder?.record(
            NativeUndoStep(id: id, name: name) { [weak self] in
                // The notice offers the same Undo: it goes, and its step now waits as a Redo.
                self?.dismiss(id)
                await action()
                return true
            } redo: { await redo() })
    }

    private func startTimer(_ id: UUID, after lifetime: TimeInterval) {
        timers[id]?.cancel()
        guard automaticExpiry else { return }
        timers[id] = Task { [weak self] in
            // The registry's boundary is strictly greater than the deadline.
            do { try await Task.sleep(for: .seconds(max(0, lifetime)) + .milliseconds(1)) } catch { return }
            self?.expire()
        }
    }

    private func isLive(_ entry: Entry) -> Bool {
        (isHeld && heldRemaining[entry.id] != nil) || now() <= entry.expiresAt
    }

    /// Holds or releases every deadline. A release gives each notice the time it had left when
    /// the hold began (at least `minimumRemainingAfterHold`).
    public func setHeld(_ hold: Hold, _ isOn: Bool) {
        if isOn { holds.insert(hold) } else { holds.remove(hold) }
        let held = !holds.isEmpty
        guard held != isHeld else { return }
        let current = now()
        if held {
            isHeld = true
            for entry in entries {
                heldRemaining[entry.id] = max(0, entry.expiresAt.timeIntervalSince(current))
                timers.removeValue(forKey: entry.id)?.cancel()
            }
            return
        }
        isHeld = false
        let remaining = heldRemaining
        heldRemaining = [:]
        entries = entries.map { entry in
            guard let left = remaining[entry.id] else { return entry }
            let lifetime = max(left, Self.minimumRemainingAfterHold)
            startTimer(entry.id, after: lifetime)
            return Entry(
                id: entry.id, notice: entry.notice, expiresAt: current.addingTimeInterval(lifetime),
                actionTitleKey: entry.actionTitleKey, isUndo: entry.isUndo, revision: entry.revision)
        }
    }

    public func contains(_ notice: ScreenNotice) -> Bool { entries.contains { $0.notice == notice } }

    public func dismiss(_ id: UUID) {
        guard entries.contains(where: { $0.id == id }) else { return }
        let clear = clears.removeValue(forKey: id)
        entries.removeAll { $0.id == id }
        actions[id] = nil
        timers.removeValue(forKey: id)?.cancel()
        heldRemaining[id] = nil
        identities = identities.filter { $0.value != id }
        if latestUndo == id { latestUndo = nil }
        if lastingUndos.remove(id) == nil { undoRecorder?.discard(id) }
        clear?()
    }

    public func expire() {
        guard !isHeld else { return }
        let expired = entries.filter { now() > $0.expiresAt }.map(\.id)
        for id in expired { dismiss(id) }
    }

    /// Clicking an older Undo notice clears the shared shortcut slot too, like
    /// undoNotice's clearUndo(). Its own captured action still runs at most once.
    @discardableResult public func performAction(_ id: UUID) async -> Bool {
        guard let entry = entries.first(where: { $0.id == id }), isLive(entry),
            let action = actions[id]
        else {
            expire()
            return false
        }
        if entry.isUndo { latestUndo = nil }
        // The button ran the change back, so the menu must not offer it again.
        lastingUndos.remove(id)
        dismiss(id)
        await action()
        return true
    }

    @discardableResult public func consumeUndo() async -> Bool {
        expire()
        guard let id = latestUndo else { return false }
        // Reserve synchronously, before performAction reaches its first suspension.
        latestUndo = nil
        return await performAction(id)
    }
}
