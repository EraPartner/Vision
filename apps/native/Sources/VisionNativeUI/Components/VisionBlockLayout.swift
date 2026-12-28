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
/// guides.
nonisolated struct VisionPageColumn: VisionBlockLayout {
    var spacing: CGFloat

    struct Cache {
        var width: CGFloat?
        var sizes: [CGSize] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private func sizes(width: CGFloat?, subviews: Subviews, cache: inout Cache) -> [CGSize] {
        if cache.width == width, cache.sizes.count == subviews.count { return cache.sizes }
        cache.sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        cache.width = width
        return cache.sizes
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let sizes = sizes(width: proposal.width, subviews: subviews, cache: &cache)
        let height = sizes.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, sizes.count - 1))
        return CGSize(width: proposal.width ?? sizes.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let sizes = sizes(width: bounds.width, subviews: subviews, cache: &cache)
        var y = bounds.minY
        for (subview, size) in zip(subviews, sizes) {
            subview.place(
                at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading,
                // The proposal it was measured with, so that its size is not worked out again.
                proposal: ProposedViewSize(width: bounds.width, height: nil))
            y += size.height + spacing
        }
    }
}
