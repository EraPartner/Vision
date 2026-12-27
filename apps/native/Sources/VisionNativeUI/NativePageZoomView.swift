import SwiftUI
import VisionNativeCore

/// Lay out the detail at its logical size, then scale it into the same viewport.
/// Keeping the wrapper mounted preserves screen visits and drafts during zoom changes.
struct NativePageZoomView<Content: View>: View {
    private let factor: CGFloat
    private let content: Content
    @Environment(\.visionToolbarHeight) private var toolbarHeight
    init(factor: Double, @ViewBuilder content: () -> Content) {
        self.factor = CGFloat(factor.isFinite ? min(PageZoom.maximumFactor, max(PageZoom.minimumFactor, factor)) : 1)
        self.content = content()
    }
    var body: some View {
        GeometryReader { geometry in
            content
                .environment(\.visionToolbarHeight, toolbarHeight / factor)
                .frame(
                    width: max(1, geometry.size.width / factor), height: max(1, geometry.size.height / factor),
                    alignment: .topLeading
                )
                .scaleEffect(factor, anchor: .topLeading)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
                // Clips the zoomed page's overflow on the right and at the bottom only. The screen's
                // frame starts below the titlebar strip, and a page's dialog layer and side sheet
                // run up under that strip to the window's top edge (the web overlay is `fixed
                // inset-0`); a plain `clipped()` cut them off there, leaving an unscrimmed band
                // across the top with the sheet starting below it.
                .clipShape(PageZoomClip())
        }
    }
}

/// The viewport's rectangle, open 400 pt upward (as `ColumnSidewaysClip` is): a rectangular clip,
/// not a mask, so the screen is not composited offscreen.
nonisolated struct PageZoomClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(CGRect(x: rect.minX, y: rect.minY - 400, width: rect.width, height: rect.height + 400))
    }
}

/// View Zoom for shell chrome and overlays (audit 9): lays the content out at its size divided
/// by `factor` and draws it scaled by `factor`, reporting the scaled size to its parent, so a
/// dialog or the rail grows with the zoom instead of being cropped. Always mounted, at 1 too, so
/// a zoom change never rebuilds the content (drafts and focus survive).
struct ShellZoomLayout: Layout {
    let factor: CGFloat

    static func clamped(_ factor: Double) -> CGFloat {
        CGFloat(factor.isFinite ? min(PageZoom.maximumFactor, max(PageZoom.minimumFactor, factor)) : 1)
    }

    func logical(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(width: proposal.width.map { $0 / factor }, height: proposal.height.map { $0 / factor })
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let size = child.sizeThatFits(logical(proposal))
        return CGSize(width: size.width * factor, height: size.height * factor)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin, anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width / factor, height: bounds.height / factor))
    }
}

/// The factor at which the expanded sidebar zooms: the page zoom, capped so the column keeps at
/// least `SidebarWidthGuard.minimumWidth` logical points (Tor, 2026-12-12, audit 9); widening
/// the sidebar lets it zoom further. Never below 1 when the page zooms in, never above the zoom.
enum SidebarZoom {
    static func factor(zoom: Double, columnWidth: CGFloat) -> CGFloat {
        let zoom = ShellZoomLayout.clamped(zoom)
        guard zoom > 1, columnWidth > 0 else { return zoom }
        return max(1, min(zoom, columnWidth / SidebarWidthGuard.minimumWidth))
    }
}

extension View {
    /// Zooms this view by the View Zoom factor (see `ShellZoomLayout`).
    func shellZoom(_ factor: Double) -> some View {
        let factor = ShellZoomLayout.clamped(factor)
        return ShellZoomLayout(factor: factor) { self.scaleEffect(factor, anchor: .topLeading) }
    }
}
