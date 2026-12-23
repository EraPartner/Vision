import Foundation
import Synchronization

/// A part of the data that screens show and that changes as one: what a screen names when it says
/// what it read, and the database when it says what it wrote (ADR-287).
public enum DataArea: CaseIterable, Sendable {
    /// Transactions, their tags, attachments and transfer links.
    case ledger
    /// Shares of a transaction that somebody owes.
    case splits
    case accounts
    case categories
    case recipients
    case planned
    /// Investments, trades and their current prices.
    case portfolio
    /// Daily prices and the portfolio's daily values.
    case priceHistory
    case exchangeRates
    case inflation
    /// Import batches, their rows and the saved parsers.
    case imports
    case savedCharts
    /// Saved analyses, monitors and their inbox.
    case analysis
}

/// What the database changed since the screens last looked (ADR-287). The backend records every
/// committed write; the shell drops the answers that were read from it. One value belongs to one
/// database connection.
public final class DataChanges: Sendable {
    /// Whether the current task works behind the screens: a job on a timer, a follow-up of an
    /// earlier write, a Shortcut. The screen in front does not know of such a write, so the shell
    /// reads it again; a write of the screen itself is on the screen already. A refresh that a read
    /// starts must not say so: the screen would read, refresh and read again without end.
    @TaskLocal public static var behindTheScreen = false

    public struct Pending: Equatable, Sendable {
        /// Everything that changed.
        public var areas: Set<DataArea> = []
        /// The part of it that changed behind the screens.
        public var behindTheScreen: Set<DataArea> = []

        public var isEmpty: Bool { areas.isEmpty }
    }

    private struct State {
        var pending = Pending()
        var observer: (@Sendable () -> Void)?
    }

    private let state = Mutex(State())

    public init() {}

    /// Calls `observer` when there is something to take again, once until it is taken. One shell
    /// follows at a time: the shell a restore builds takes over from the one it replaces. What
    /// changed before that is dropped, because the new shell has read nothing yet.
    public func observe(_ observer: @escaping @Sendable () -> Void) {
        state.withLock { $0 = State(observer: observer) }
    }

    /// Called before the write returns to its caller, so a screen that opens after it finds the
    /// change here.
    public func record(_ areas: Set<DataArea>) {
        guard !areas.isEmpty else { return }
        let observer = state.withLock { state in
            let isFirst = state.pending.isEmpty
            state.pending.areas.formUnion(areas)
            if Self.behindTheScreen { state.pending.behindTheScreen.formUnion(areas) }
            return isFirst ? state.observer : nil
        }
        // What a screen reads because of this is its own work again.
        Self.$behindTheScreen.withValue(false) { observer?() }
    }

    /// The changes since the last call.
    public func take() -> Pending {
        state.withLock { state in
            defer { state.pending = Pending() }
            return state.pending
        }
    }
}
