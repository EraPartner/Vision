public import Foundation

/// The typed section history (ADR-278): visited destinations with a cursor, as in Finder and
/// System Settings. Back and Forward traverse it; the leave guard and the admin gate run here.
/// Legacy redirects and path canonicalization happen once, in `DestinationURL.decode`.
public struct NativeNavigationHistory: Sendable {
    public typealias Link = DestinationURL.Link

    public enum Intent: Equatable, Sendable {
        case push(Link)
        case replace(Link)
        case traverse(Int)
    }

    public enum Outcome: Equatable, Sendable {
        case committed(Link)
        case blocked(Link)
        case waitingForSettings
        case unchanged
    }

    private struct Entry: Sendable {
        let id: UUID
        var link: Link
    }

    public static let home = Link(.home(.init()))

    private var entries: [Entry]
    public private(set) var index = 0
    public private(set) var pending: Intent?
    private var pendingNeedsSettings = false
    private var pendingOpensSettings = false
    private var settingsEntryID: UUID?
    public var link: Link { entries[index].link }
    public var destination: Destination { link.destination }
    /// The current visit's identity; a replace keeps it, a push creates a new one.
    public var entryID: UUID { entries[index].id }
    /// Whether the last committed change was Back or Forward (scroll restoration).
    public private(set) var lastCommitWasTraversal = false
    public var count: Int { entries.count }
    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index + 1 < entries.count }
    /// The destination Back would show, for the stack's own back button.
    public var previousDestination: Destination? { canGoBack ? entries[index - 1].link.destination : nil }

    /// Suggestions follow the current history branch and never trigger a quote request.
    public var recentMarketSymbols: [String] {
        var symbols: [String] = []
        for entry in entries.prefix(index).reversed() {
            guard case .researchMarketLookup(let lookup) = entry.link.destination,
                let raw = lookup.symbol, let symbol = ResearchCompareSymbols.normalize(raw),
                !symbols.contains(symbol)
            else { continue }
            symbols.append(symbol)
            if symbols.count == 4 { break }
        }
        return symbols
    }

    public init(initial: Link = Self.home) {
        entries = [Entry(id: UUID(), link: initial)]
    }

    /// `nil` adminMode means settings are still loading, as in RequireAdmin. A pending
    /// intent holds its operation as well as its destination so a confirmed Back stays Back.
    @discardableResult
    public mutating func request(_ intent: Intent, adminMode: Bool?, hasUnsavedChanges: Bool) -> Outcome {
        performRequest(intent, adminMode: adminMode, hasUnsavedChanges: hasUnsavedChanges, opensSettings: false)
    }

    private mutating func performRequest(
        _ intent: Intent, adminMode: Bool?, hasUnsavedChanges: Bool, opensSettings: Bool
    ) -> Outcome {
        guard let proposed = target(of: intent) else {
            cancelPending()
            return .unchanged
        }
        guard let next = Self.resolve(proposed, adminMode: adminMode) else {
            pending = intent
            pendingNeedsSettings = true
            pendingOpensSettings = opensSettings
            return .waitingForSettings
        }
        if hasUnsavedChanges, !next.destination.isSameScreen(as: destination) {
            pending = intent
            pendingNeedsSettings = false
            pendingOpensSettings = opensSettings
            return .blocked(next)
        }
        cancelPending()
        if case .traverse = intent { lastCommitWasTraversal = true } else { lastCommitWasTraversal = false }
        switch intent {
        case .push:
            if canGoForward { entries.removeSubrange((index + 1)..<entries.count) }
            entries.append(Entry(id: UUID(), link: next))
            index += 1
        case .replace:
            entries[index].link = next
        case .traverse(let delta):
            index += delta
            // An admin page reached by Back or Forward after admin mode went off is replaced.
            entries[index].link = next
        }
        if !Self.isSettingsOpen(next) {
            settingsEntryID = nil
        } else if opensSettings {
            settingsEntryID = entries[index].id
        }
        return .committed(next)
    }

    public mutating func cancelPending() {
        pending = nil
        pendingNeedsSettings = false
        pendingOpensSettings = false
    }

    @discardableResult
    public mutating func confirmPending(adminMode: Bool?) -> Outcome {
        guard let pending else { return .unchanged }
        return performRequest(
            pending, adminMode: adminMode, hasUnsavedChanges: false, opensSettings: pendingOpensSettings)
    }

    /// Resolve an initial destination or a settings-mode change without creating an entry.
    /// A loading admin request is retried with the same leave guard once settings arrive.
    @discardableResult
    public mutating func settingsDidLoad(adminMode: Bool, hasUnsavedChanges: Bool) -> Outcome {
        if pendingNeedsSettings, let pending {
            return performRequest(
                pending, adminMode: adminMode, hasUnsavedChanges: hasUnsavedChanges, opensSettings: pendingOpensSettings
            )
        }
        guard let next = Self.resolve(link, adminMode: adminMode), next != link else { return .unchanged }
        return request(.replace(next), adminMode: adminMode, hasUnsavedChanges: hasUnsavedChanges)
    }

    @discardableResult
    public mutating func openSettings(section: String = "general", adminMode: Bool?, hasUnsavedChanges: Bool = false)
        -> Outcome
    {
        var next = link
        next.settingsSection = DestinationURL.settingsSections.contains(section) ? section : "general"
        let alreadyOpen = Self.isSettingsOpen(link)
        return performRequest(
            alreadyOpen ? .replace(next) : .push(next), adminMode: adminMode,
            hasUnsavedChanges: hasUnsavedChanges, opensSettings: !alreadyOpen)
    }

    @discardableResult
    public mutating func closeSettings(adminMode: Bool?, hasUnsavedChanges: Bool = false) -> Outcome {
        guard Self.isSettingsOpen(link) else { return .unchanged }
        if settingsEntryID == entries[index].id, canGoBack {
            return request(.traverse(-1), adminMode: adminMode, hasUnsavedChanges: hasUnsavedChanges)
        }
        var next = link
        next.settingsSection = nil
        return request(.replace(next), adminMode: adminMode, hasUnsavedChanges: hasUnsavedChanges)
    }

    private func target(of intent: Intent) -> Link? {
        switch intent {
        case .push(let next), .replace(let next): return next
        case .traverse(let delta):
            // Avoid overflow for arbitrary external history deltas.
            guard delta != 0, delta >= -index, delta < entries.count - index else { return nil }
            return entries[index + delta].link
        }
    }

    private static func isSettingsOpen(_ link: Link) -> Bool { link.settingsSection != nil }

    /// The admin gate: an admin destination waits while settings load (`nil`), and opens Home
    /// when admin mode is off.
    public static func resolve(_ link: Link, adminMode: Bool?) -> Link? {
        guard link.destination.requiresAdmin else { return link }
        guard let adminMode else { return nil }
        return adminMode ? link : home
    }
}
