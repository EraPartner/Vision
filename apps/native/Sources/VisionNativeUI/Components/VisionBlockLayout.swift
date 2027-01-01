import SwiftUI

/// A layout of whole cards or cells, which gives its container no alignment guides of its children.
///
/// By default SwiftUI answers a stack that aligns its children by placing everything inside each
/// child and asking the leaves. A stack asks each time it is measured, and a column of cards that
/// hold columns of cards asked again at every level: Portfolio stood still for one to two seconds.
/// No page lines its cards up by something inside them. Not for a row of text, whose baseline its
/// neighbours follow.
nonisolated protocol VisionBlockLayout: Layout {}

nonisolated extension VisionBlockLayout {
    func explicitAlignment(
        of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGFloat? { nil }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGFloat? { nil }
}

/// The cards of a page below each other, each as wide as the page. A card is measured once for a
/// width, where a `VStack` measures its children for several widths and asks them for alignment
/// guides. Cards that `fold` says are below the window keep the width they had.
nonisolated struct VisionPageColumn: VisionBlockLayout {
    var spacing: CGFloat
    var fold: VisionPageFold?

    struct Card {
        fileprivate let width: CGFloat?
        fileprivate let size: CGSize
        fileprivate let turn: VisionPageFold.Turn?
    }

    struct Cache {
        fileprivate var width: CGFloat?
        fileprivate var cards: [Card] = []
        /// No card has changed since they were measured.
        fileprivate var isCurrent = false
        /// The cards as they stand on the page. A card that waits keeps the width it has there, never one that it was
        /// only asked about: a window asks for the smallest size of its page too.
        fileprivate var placed: [Card] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache.isCurrent = false }

    private func cards(width: CGFloat?, subviews: Subviews, cache: inout Cache) -> [Card] {
        if cache.isCurrent, cache.width == width { return cache.cards }
        let end = fold?.end ?? .infinity
        var top: CGFloat = 0
        let measured = subviews.indices.map { index in
            let turn = subviews[index][VisionPageFold.Turn.self]
            let waits = top > end && turn != nil && cache.placed.indices.contains(index) && cache.placed[index].turn == turn
            let cardWidth = waits ? cache.placed[index].width : width
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: cardWidth, height: nil))
            top += size.height + spacing
            return Card(width: cardWidth, size: size, turn: turn)
        }
        cache.width = width
        cache.cards = measured
        cache.isCurrent = true
        return measured
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let cards = cards(width: proposal.width, subviews: subviews, cache: &cache)
        let height = cards.reduce(0) { $0 + $1.size.height } + spacing * CGFloat(max(0, cards.count - 1))
        return CGSize(width: proposal.width ?? cards.map(\.size.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let cards = cards(width: bounds.width, subviews: subviews, cache: &cache)
        cache.placed = cards
        var waiting: [VisionPageFold.Waiting] = []
        var y = bounds.minY
        for (subview, card) in zip(subviews, cards) {
            subview.place(
                at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                // The proposal it was measured with, so that its size is not worked out again.
                proposal: ProposedViewSize(width: card.width, height: nil))
            if card.width != bounds.width, let turn = card.turn {
                waiting.append(VisionPageFold.Waiting(card: turn.card, top: y - bounds.minY))
            }
            y += card.size.height + spacing
        }
        fold?.waiting = waiting
    }
}
