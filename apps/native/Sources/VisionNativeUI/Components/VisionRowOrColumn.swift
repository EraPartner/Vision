import SwiftUI

/// Its content in a row while every part fits at its own width, and below each other when not: what a `ViewThatFits`
/// of an `HStack` and a `VStack` with the same content shows.
///
/// A `ViewThatFits` builds the content once for each of the two, and builds the one that is not shown again for every
/// new width. That was up to half of the work of each picture while a window was being resized. Here the content is
/// built once and only its places change.
///
/// A `Spacer` for the row alone is marked `onlyInRow()`.
typealias VisionRowOrColumn = RowOrColumn<HStackLayout, VStackLayout>

nonisolated extension RowOrColumn where Row == HStackLayout, Column == VStackLayout {
    init(
        rowAlignment: VerticalAlignment = .center, rowSpacing: CGFloat? = nil,
        columnAlignment: HorizontalAlignment = .center, columnSpacing: CGFloat? = nil
    ) {
        self.init(
            row: HStackLayout(alignment: rowAlignment, spacing: rowSpacing),
            column: VStackLayout(alignment: columnAlignment, spacing: columnSpacing))
    }
}

extension View {
    func onlyInRow() -> some View { layoutValue(key: OnlyInRow.self, value: true) }
}

private nonisolated struct OnlyInRow: LayoutValueKey {
    static let defaultValue = false
}

nonisolated struct RowOrColumn<Row: Layout, Column: Layout>: Layout {
    fileprivate let row: Row
    fileprivate let column: Column

    struct Cache {
        fileprivate var row: Row.Cache
        fileprivate var column: Column.Cache
        /// The parts of the column.
        fileprivate let stacked: [Int]
        /// The width of the row with every part at its own width.
        fileprivate var rowWidth: CGFloat?
    }

    /// For a `Spacer`, which stretches along the row.
    static var layoutProperties: LayoutProperties { Row.layoutProperties }

    func makeCache(subviews: Subviews) -> Cache {
        let stacked = subviews.indices.filter { !subviews[$0][OnlyInRow.self] }
        return Cache(
            row: row.makeCache(subviews: subviews), column: column.makeCache(subviews: subviews[stacked]), stacked: stacked)
    }

    private func isRow(_ proposal: ProposedViewSize, _ subviews: Subviews, _ cache: inout Cache) -> Bool {
        guard let width = proposal.width else { return true }
        if let known = cache.rowWidth { return known <= width }
        let ideal = row.sizeThatFits(
            proposal: ProposedViewSize(width: nil, height: proposal.height), subviews: subviews, cache: &cache.row
        ).width
        cache.rowWidth = ideal
        return ideal <= width
    }

    func spacing(subviews: Subviews, cache: inout Cache) -> ViewSpacing {
        row.spacing(subviews: subviews, cache: &cache.row)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        if isRow(proposal, subviews, &cache) {
            return row.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache.row)
        }
        return column.sizeThatFits(proposal: proposal, subviews: subviews[cache.stacked], cache: &cache.column)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        if isRow(proposal, subviews, &cache) {
            row.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache.row)
        } else {
            column.placeSubviews(in: bounds, proposal: proposal, subviews: subviews[cache.stacked], cache: &cache.column)
        }
    }

    func explicitAlignment(
        of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
        cache: inout Cache
    ) -> CGFloat? { nil }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
        cache: inout Cache
    ) -> CGFloat? {
        guard guide == .firstTextBaseline || guide == .lastTextBaseline else { return nil }
        return isRow(proposal, subviews, &cache)
            ? row.explicitAlignment(of: guide, in: bounds, proposal: proposal, subviews: subviews, cache: &cache.row)
            : column.explicitAlignment(
                of: guide, in: bounds, proposal: proposal, subviews: subviews[cache.stacked], cache: &cache.column)
    }
}

/// Two parts beside each other while there is room for both, and below each other when not. The first takes half the
/// width within `leading`, the second gets the rest, at least `trailing`. Built once, like `VisionRowOrColumn`.
nonisolated struct VisionSideBySide: VisionBlockLayout {
    let leading: ClosedRange<CGFloat>
    let trailing: CGFloat
    let spacing: CGFloat
    let stackedSpacing: CGFloat

    struct Cache {
        /// The width at which both parts fit beside each other.
        fileprivate var needed: CGFloat?
        fileprivate var plan: (width: CGFloat, frames: [CGRect], height: CGFloat)?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private func plan(_ width: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) -> (width: CGFloat, frames: [CGRect], height: CGFloat) {
        guard let first = subviews.first, subviews.count == 2, let second = subviews.last else {
            let size = subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
            let width = width ?? size.width
            return (width, [CGRect(x: 0, y: 0, width: width, height: size.height)], size.height)
        }
        let needed = cache.needed ?? min(max(first.sizeThatFits(.unspecified).width, leading.lowerBound), leading.upperBound)
            + spacing + max(second.sizeThatFits(.unspecified).width, trailing)
        cache.needed = needed
        let width = width ?? needed
        if let known = cache.plan, known.width == width { return known }
        func height(_ part: LayoutSubview, _ width: CGFloat) -> CGFloat {
            part.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }
        let frames: [CGRect]
        if width >= needed {
            let half = min(max((width - spacing) / 2, leading.lowerBound), leading.upperBound)
            let narrow = min(half, width - spacing - trailing)
            let wide = width - spacing - narrow
            frames = [
                CGRect(x: 0, y: 0, width: narrow, height: height(first, narrow)),
                CGRect(x: narrow + spacing, y: 0, width: wide, height: height(second, wide)),
            ]
        } else {
            let top = height(first, width)
            frames = [
                CGRect(x: 0, y: 0, width: width, height: top),
                CGRect(x: 0, y: top + stackedSpacing, width: width, height: height(second, width)),
            ]
        }
        let made = (width: width, frames: frames, height: frames.map(\.maxY).max() ?? 0)
        cache.plan = made
        return made
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let laidOut = plan(proposal.width, subviews, &cache)
        return CGSize(width: laidOut.width, height: laidOut.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        for (part, frame) in zip(subviews, plan(bounds.width, subviews, &cache).frames) {
            part.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: nil))
        }
    }
}
