import SwiftUI

/// The cards of a dashboard, all built shortly after the page opens.
///
/// A `LazyVStack` builds a card in the frame that scrolls it into sight. A card with a chart takes
/// longer than a frame, so the scroll stopped there. This stack shows the cards that fill the
/// window at once, as the lazy one did, and adds the others one at a time while the page rests: then
/// a scroll only moves what is already drawn. For rows without end, use a `LazyVStack`.
///
/// Every card reads its own turn, so the next card is the only one worked out when it is added.
///
/// While the window is resized, only the cards in it and just below it follow each width. The others follow one at a
/// time when it rests (`VisionPageFold`).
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
            VisionPageColumn(spacing: spacing, fold: turns.fold) {
                ForEach(Array(zip(turns.turns(for: parts.count), parts)), id: \.1.id) { turn, part in
                    VisionPageStackSlot(turn: turn, card: part)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: VisionPageStackSight.self) { proxy in
                guard let window = proxy.bounds(of: .scrollView) else { return VisionPageStackSight() }
                return VisionPageStackSight(
                    top: window.minY, height: window.height, below: proxy.size.height - window.maxY, width: proxy.size.width)
            } action: { old, new in
                turns.see(new, after: old)
            }
            .onChange(of: parts.count) { turns.startAgain() }
            .onAppear { turns.startAgain() }
            .onDisappear { turns.stop() }
        }
    }
}

/// A card, once its turn has come.
private struct VisionPageStackSlot<Card: View>: View {
    let turn: VisionPageStackTurn
    let card: Card

    var body: some View {
        if turn.hasCome { card.layoutValue(key: VisionPageFold.Turn.self, value: turn.follows) }
    }
}

/// The part of the page in the window, and how much of the page is below it.
nonisolated struct VisionPageStackSight: Equatable, Sendable {
    var top: CGFloat = 0
    var height: CGFloat = 0
    var below: CGFloat = 0
    /// Of the page.
    var width: CGFloat = 0

    /// The window shows room under the last card.
    var isShort: Bool { height > 0 && below < -1 }
    /// Less than another window of cards is ready under this one.
    var isNearTheEnd: Bool { below < height }
    /// How far down the cards follow a new width at once: to half a window under it, so that one is ready before it is
    /// scrolled into sight.
    var fold: CGFloat { height > 0 ? top + height * 1.5 : .infinity }
}

@Observable @MainActor
private final class VisionPageStackTurn {
    fileprivate(set) var hasCome: Bool
    fileprivate(set) var follows: VisionPageFold.Turn

    init(card: Int, hasCome: Bool) {
        self.hasCome = hasCome
        follows = VisionPageFold.Turn(card: card)
    }
}

/// Gives the cards their turn: to be built, and to take a new width of the page.
///
/// One task does it, from start to end. A `task(id:)` for each card was not enough: SwiftUI leaves out changes of an
/// id that changes several times within one frame, and then the rest of the page never came.
@MainActor
private final class VisionPageStackTurns {
    private let first: Int
    private var cards: [VisionPageStackTurn] = []
    /// How many cards the page has, and how many of them are built.
    private var count = 0
    private var built: Int
    private var sight = VisionPageStackSight()
    /// The last time a card came or followed, or the page got other cards.
    private var lastTurn = ContinuousClock.now
    private var lastLayout = ContinuousClock.now
    private var lastScroll: ContinuousClock.Instant?
    private var lastResize: ContinuousClock.Instant?
    private var work: Task<Void, Never>?
    let fold = VisionPageFold()

    init(first: Int) {
        self.first = first
        built = first
    }

    /// The turns of the cards that the page has now.
    func turns(for count: Int) -> ArraySlice<VisionPageStackTurn> {
        self.count = count
        while cards.count < count { cards.append(VisionPageStackTurn(card: cards.count, hasCome: cards.count < first)) }
        return cards.prefix(count)
    }

    func see(_ sight: VisionPageStackSight, after last: VisionPageStackSight) {
        if sight.top != last.top { lastScroll = .now } else { lastLayout = .now }
        if sight.width != last.width { lastResize = .now }
        self.sight = sight
        fold.end = sight.fold
        while let card = fold.next(onlyNear: true) { cards[card].follows.call += 1 }
        start()
    }

    /// The page opened, or got other cards. New content (another period after a loading state) starts with the first
    /// cards again.
    func startAgain() {
        lastTurn = .now
        if built > max(count, first) {
            built = max(count, first)
            for card in cards.dropFirst(built) where card.hasCome { card.hasCome = false }
        }
        start()
    }

    /// Starts the task if there is something to do for it.
    private func start() {
        guard work == nil, hasWork else { return }
        work = Task {
            await run()
            if !Task.isCancelled { work = nil }
        }
    }

    func stop() {
        work?.cancel()
        work = nil
    }

    private var hasWork: Bool { built < count || !fold.waiting.isEmpty }

    private func run() async {
        while hasWork {
            do { try await Task.sleep(for: VisionPageStackTiming.frame) } catch { return }
            guard isDue else { continue }
            if built < count {
                cards[built].hasCome = true
                built += 1
            } else if let card = fold.next(onlyNear: false) {
                cards[card].follows.call += 1
            }
            lastTurn = .now
        }
    }

    /// The next card may come. It takes longer than a frame.
    private var isDue: Bool {
        let (waited, rested) = (lastTurn.duration(to: .now), lastLayout.duration(to: .now))
        let builds = built < count
        // The last card is shown first. Two in one frame are one long stop.
        if builds, sight.isShort { return rested > VisionPageStackTiming.frame }
        guard waited >= VisionPageStackTiming.pause, rested >= VisionPageStackTiming.pause else { return false }
        guard builds else { return !isScrolling && !isResizing }
        // While the page moves a card waits, unless the scroll would soon run out of cards.
        if isScrolling, !sight.isNearTheEnd { return false }
        // The page's entrance runs first; a card built during it would show as a stutter.
        return built > first || waited >= VisionPageStackTiming.entrance
    }

    private var isScrolling: Bool {
        lastScroll.map { $0.duration(to: .now) < VisionPageStackTiming.rest } ?? false
    }

    private var isResizing: Bool {
        lastResize.map { $0.duration(to: .now) < VisionPageStackTiming.resizeRest } ?? false
    }
}

private enum VisionPageStackTiming {
    static let frame: Duration = .milliseconds(16)
    static let entrance: Duration = .milliseconds(600)
    /// A few frames for the pointer and the scroll between two cards.
    static let pause: Duration = .milliseconds(60)
    /// How long the page must lie still to count as resting.
    static let rest: Duration = .milliseconds(150)
    /// How long the window must keep its width to count as resting: longer than the sidebar takes to slide.
    static let resizeRest: Duration = .milliseconds(400)
}
