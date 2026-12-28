import SwiftUI

/// The cards of a dashboard, all built shortly after the page opens.
///
/// A `LazyVStack` builds a card in the frame that scrolls it into sight. A card with a chart takes
/// longer than a frame, so the scroll stopped there. This stack shows the cards that fill the
/// window at once, as the lazy one did, and adds the others one at a time while the page rests: then
/// a scroll only moves what is already drawn. For rows without end, use a `LazyVStack`.
///
/// Every card reads its own turn, so the next card is the only one worked out when it is added.
/// With one count for the stack, each step went through all the cards before it, charts included,
/// and a page of charts stood still for a second or two.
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
        Group(subviews: content) { parts in
            VStack(alignment: .leading, spacing: spacing) {
                ForEach(Array(parts.enumerated()), id: \.element.id) { index, part in
                    VisionPageStackSlot(turn: turns[index], card: part)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Bool.self) { proxy in
                guard let window = proxy.bounds(of: .scrollView) else { return false }
                return window.maxY > proxy.size.height + 1
            } action: { short in
                turns.isShort = short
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
    /// The window shows room under the last card.
    var isShort = false

    init(first: Int) {
        self.first = first
        built = first
    }

    subscript(index: Int) -> VisionPageStackTurn {
        while cards.count <= index { cards.append(VisionPageStackTurn(hasCome: cards.count < first)) }
        return cards[index]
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
            do { try await Task.sleep(for: wait) } catch { return }
        }
        self[built].hasCome = true
        built += 1
    }
}

private enum VisionPageStackTiming {
    static let entrance: Duration = .milliseconds(600)
    /// A few frames for the pointer and the scroll between two cards.
    static let pause: Duration = .milliseconds(60)
}
