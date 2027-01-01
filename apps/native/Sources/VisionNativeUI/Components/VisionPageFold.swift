import SwiftUI
import Synchronization

/// Where the window ends on a page, and which cards below it still have the width of an earlier moment.
///
/// While a window is resized, every new width laid out all the cards of a page, also those that nobody sees. The
/// column asks here how far down it has to follow. The cards below keep their width, and the stack lets them follow
/// one at a time when the window rests or when they come near.
///
/// A layout reads and writes it outside the main actor, and no view depends on it.
nonisolated final class VisionPageFold: Sendable {
    /// Which card of the page a part is, and how often it was told to take the width of the page.
    nonisolated struct Turn: LayoutValueKey, Equatable {
        static let defaultValue: Turn? = nil

        let card: Int
        var call = 0
    }

    struct Waiting: Equatable {
        let card: Int
        let top: CGFloat
    }

    private struct State {
        var end = CGFloat.infinity
        var waiting: [Waiting] = []
    }

    private let state = Mutex(State())

    /// Cards that start below this follow later. Before the page knows its window, all follow.
    var end: CGFloat {
        get { state.withLock { $0.end } }
        set { state.withLock { $0.end = newValue } }
    }

    var waiting: [Waiting] {
        get { state.withLock { $0.waiting } }
        set { state.withLock { $0.waiting = newValue } }
    }

    /// Takes the next card that may follow: any while the page rests, otherwise one that is near the window.
    func next(onlyNear: Bool) -> Int? {
        state.withLock { state in
            guard let first = state.waiting.first, !onlyNear || first.top <= state.end else { return nil }
            state.waiting.removeFirst()
            return first.card
        }
    }
}
