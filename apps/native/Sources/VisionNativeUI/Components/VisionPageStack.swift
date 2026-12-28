import SwiftUI
import VisionNativeCore

/// The cards of a dashboard, all built shortly after the page opens.
///
/// A `LazyVStack` builds a card in the frame that scrolls it into sight. A card with a chart takes
/// longer than a frame, so the scroll stopped there. This stack shows the cards that fill the
/// window at once, as the lazy one did, and adds the others one at a time while the page rests: then
/// a scroll only moves what is already drawn. For rows without end, use a `LazyVStack`.
///
/// Every card reads its own turn, so the next card is the only one worked out when it is added.
struct VisionPageStack<Content: View>: View {
    private let spacing: CGFloat
    private let content: Content
    @State private var turns: VisionPageStackTurns

    /// - Parameter first: how many cards the first frame shows.
    init(spacing: CGFloat, first: Int = 3, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
        _turns = State(initialValue: VisionPageStackTurns(first: first))
    }

    var body: some View {
        if PerfTry.oldStack.isOn {
            LazyVStack(alignment: .leading, spacing: spacing) { content }
        } else {
            turned
        }
    }

    private var turned: some View {
        Group(subviews: content) { parts in
            VisionPageColumn(spacing: spacing) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                    VisionPageStackSlot(turn: turns[index], card: part)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: VisionPageStackSight.self) { proxy in
                guard let window = proxy.bounds(of: .scrollView) else { return VisionPageStackSight() }
                return VisionPageStackSight(top: window.minY, height: window.height, below: proxy.size.height - window.maxY)
            } action: { old, new in
                turns.see(new, after: old)
            }
            .background { VisionPageStackBuilder(turns: turns, count: parts.count) }
        }
    }
}

/// A card, once its turn has come.
private struct VisionPageStackSlot<Card: View>: View {
    let turn: VisionPageStackTurn
    let card: Card

    var body: some View {
        if turn.hasCome { card }
    }
}

/// The part of the page in the window, and how much of the page is below it.
nonisolated struct VisionPageStackSight: Equatable, Sendable {
    var top: CGFloat = 0
    var height: CGFloat = 0
    var below: CGFloat = 0

    /// The window shows room under the last card.
    var isShort: Bool { height > 0 && below < -1 }
    /// Less than another window of cards is ready under this one.
    var isNearTheEnd: Bool { below < height }
}

/// Gives the cards their turn. It is a view of its own, so that nothing else follows the count.
private struct VisionPageStackBuilder: View {
    let turns: VisionPageStackTurns
    let count: Int

    private struct Step: Equatable {
        let built: Int
        let count: Int
        let isShort: Bool
    }

    var body: some View {
        Color.clear
            .task(id: Step(built: turns.built, count: count, isShort: turns.isShort)) {
                await turns.buildNext(of: count)
            }
    }
}

@Observable @MainActor
private final class VisionPageStackTurn {
    fileprivate(set) var hasCome: Bool

    init(hasCome: Bool) { self.hasCome = hasCome }
}

@Observable @MainActor
private final class VisionPageStackTurns {
    @ObservationIgnored private let first: Int
    @ObservationIgnored private var cards: [VisionPageStackTurn] = []
    private(set) var built: Int
    private(set) var isShort = false
    @ObservationIgnored private var isNearTheEnd = false
    @ObservationIgnored private var lastScroll: ContinuousClock.Instant?

    init(first: Int) {
        self.first = first
        built = first
    }

    subscript(index: Int) -> VisionPageStackTurn {
        while cards.count <= index { cards.append(VisionPageStackTurn(hasCome: cards.count < first)) }
        return cards[index]
    }

    func see(_ sight: VisionPageStackSight, after last: VisionPageStackSight) {
        if sight.top != last.top { lastScroll = .now }
        isNearTheEnd = sight.isNearTheEnd
        if isShort != sight.isShort { isShort = sight.isShort }
    }

    private var isScrolling: Bool {
        lastScroll.map { $0.duration(to: .now) < VisionPageStackTiming.rest } ?? false
    }

    func buildNext(of count: Int) async {
        // New content (another period after a loading state) starts with the first cards again.
        if built > max(count, first) {
            built = max(count, first)
            for card in cards.dropFirst(built) where card.hasCome { card.hasCome = false }
        }
        guard built < count else { return }
        if !isShort {
            // The page's entrance runs first; a card built during it would show as a stutter.
            let wait = built == first ? VisionPageStackTiming.entrance : VisionPageStackTiming.pause
            do {
                try await Task.sleep(for: wait)
                // A card takes longer than a frame. While the page moves it waits, unless the
                // scroll would soon run out of cards.
                while isScrolling, !isNearTheEnd { try await Task.sleep(for: VisionPageStackTiming.pause) }
            } catch { return }
        }
        self[built].hasCome = true
        built += 1
    }
}

private enum VisionPageStackTiming {
    static let entrance: Duration = .milliseconds(600)
    /// A few frames for the pointer and the scroll between two cards.
    static let pause: Duration = .milliseconds(60)
    /// How long the page must lie still to count as resting.
    static let rest: Duration = .milliseconds(150)
}

extension View {
    @ViewBuilder func unless<Changed: View>(_ part: PerfTry, @ViewBuilder _ change: (Self) -> Changed) -> some View {
        if part.isOn { self } else { change(self) }
    }
}
