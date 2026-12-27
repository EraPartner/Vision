import AppKit
import SwiftUI
import VisionNativeCore

/// What the page draws under the window's transparent toolbar: the page header's title once the
/// screen has scrolled past 96 pt, and the bar veil once it has scrolled past 8 pt. The buttons over
/// it are the toolbar's own (`WindowToolbarItem`).
struct NativeTopbar: View {
    let model: NativeShellModel
    /// The window toolbar's height; the title sits on its centre line.
    var toolbarHeight: CGFloat = 0
    let height: CGFloat
    /// `scrolled` (`scrollY > 8`): the veil and its hairline show.
    let veiled: Bool
    /// `titleVisible` (`scrollY > 96`): the inline page title shows.
    let scrolled: Bool
    /// The page header's title (`usePageTitle`); the sidebar item's title when the screen has none.
    var pageTitle: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.visionVisualEffects) private var visualEffects
    @Environment(\.visionFullEffects) private var fullEffects
    @Environment(\.visionTheme) private var theme

    /// What the veil's gradient lies over: the blurred page, or the opaque `--card` on the reduced
    /// tier and under Reduce Transparency (`:root.fx-reduced .app-topbar` and the
    /// `prefers-reduced-transparency` block of index.css set `backdrop-filter: none` and
    /// `background: hsl(var(--card))`), so those never blur the screen scrolling under the bar.
    /// The Standard tier with Full effects off (turned down to save GPU work, ADR-255) lays the
    /// gradient over a `--background` tint instead of a material, so scrolling under the bar does
    /// not re-sample and blur the screen on every frame; the colour stays the screen background.
    @ViewBuilder private var veilBackdrop: some View {
        if visualEffects == .reduced || reduceTransparency {
            Rectangle().fill(theme.card)
        } else if visualEffects == .standard && !fullEffects {
            Rectangle().fill(Color(token: theme.palette.background, opacity: Self.unblurredTint))
        } else {
            Rectangle().fill(.ultraThinMaterial)
        }
    }

    /// The `--background` tint under the gradient without a blur: with the gradient on top the bar
    /// is about 93 % (top) to 87 % (bottom) background, so text scrolling under it stays faint.
    private static let unblurredTint = 0.6

    /// AppLayout's topbar `h-14`: the screen content starts below it.
    static let barHeight: CGFloat = 56
    /// `INLINE_TITLE_THRESHOLD` in AppLayout.
    static let titleThreshold: CGFloat = 96
    /// AppLayout's `setScrolled(window.scrollY > 8)`.
    static let veilThreshold: CGFloat = 8
    /// Back and Forward with the space around them; the title starts after them.
    static let navigationWidth: CGFloat = 96
    /// Room for the traffic lights when the sidebar no longer holds them: the icon rail
    /// under them already takes its own width of it, more of it with View Zoom.
    private var trafficLightsWidth: CGFloat {
        max(0, 80 - NativeSidebarRail.width * ShellZoomLayout.clamped(model.pageZoom))
    }
    private var titleLeading: CGFloat {
        guard toolbarHeight > 0 else { return model.isSidebarVisible ? 16 : trafficLightsWidth }
        return Self.navigationWidth + (model.isSidebarVisible ? 0 : trafficLightsWidth)
    }
    /// The inline title zooms with the page (audit 9) as far as the fixed-height bar holds it.
    static let maximumTitleZoom = 2.5

    var body: some View {
        HStack(spacing: 0) {
            // No SidebarTrigger here (Tor, 2026-11-14): beside the sidebar header's own collapse
            // button it was a second sidebar icon. The sidebar's collapse button, the icon
            // rail's toggle, ⌃⌘S and View › Toggle Sidebar keep every way to open and close it.
            if let title {
                Text(title)
                    .font(.visionDisplayHeadline)
                    .foregroundStyle(theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .shellZoom(min(model.pageZoom, Self.maximumTitleZoom))
                    .opacity(scrolled ? 1 : 0)
                    .offset(y: scrolled ? 0 : 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(!scrolled)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, titleLeading)
        .padding(.trailing, 16)
        .frame(height: toolbarHeight > 0 ? min(toolbarHeight, height) : height)
        .frame(height: height, alignment: .top)
        .frame(maxWidth: .infinity)
        // Drags the window where the toolbar does not take the press itself.
        .background { WindowDragArea() }
        .background {
            // `.app-topbar::before` (index.css): a `--background` gradient (0.82 → 0.68 light,
            // 0.7 → 0.56 dark) over a 16 px backdrop blur, the bottom border (`--border` at 0.5 /
            // 0.7), the inset glass highlight and a soft drop shadow; hidden at scroll-top.
            veilBackdrop
                .overlay(
                    LinearGradient(
                        colors: [
                            Color(token: theme.palette.background, opacity: theme.isDark ? 0.7 : 0.82),
                            Color(token: theme.palette.background, opacity: theme.isDark ? 0.56 : 0.68),
                        ], startPoint: .top, endPoint: .bottom)
                )
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color(token: theme.palette.glassHighlight, opacity: theme.isDark ? 0.06 : 0.3))
                        .frame(height: 1)
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.border.opacity(theme.isDark ? 0.7 : 0.5)).frame(height: 1)
                }
                .shadow(
                    color: Color(token: theme.palette.glassShadow, opacity: theme.isDark ? 0.38 : 0.05),
                    radius: theme.isDark ? 16 : 14, y: theme.isDark ? 14 : 12)
                .opacity(veiled ? 1 : 0)
                .allowsHitTesting(false)
        }
        // `<BackgroundQueryIndicator />` is the header's last child, `absolute inset-x-0 bottom-0`:
        // the 2 pt line runs along the bar's bottom edge, not the window's top edge.
        .overlay(alignment: .bottom) {
            if let calls = model.serviceCalls { BackgroundQueryIndicator(calls: calls) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: DesignTokens.Duration.normal), value: scrolled)
        // `transition: opacity var(--duration-normal) var(--ease-glide)`.
        .animation(
            reduceMotion ? nil : .visionCurve(DesignTokens.Ease.glide, duration: DesignTokens.Duration.normal),
            value: veiled)
    }

    private var title: String? {
        if let pageTitle, !pageTitle.isEmpty { return pageTitle }
        return NavigationRegistry.matchItem(path: model.path).map { model.strings.t($0.titleKey) }
    }
}

/// Reports the vertical offset of the screen-level scroll view in this view's area: the
/// widest scrolling `NSClipView` of the window that covers most of this view's width, so
/// inner tables and carousels do not count. SwiftUI scroll views are clip-view backed on
/// macOS; every screen is covered without per-screen hooks.
struct PageScrollObserver: NSViewRepresentable {
    let onChange: (CGFloat) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onChange = onChange
    }

    final class ObserverView: NSView {
        var onChange: ((CGFloat) -> Void)?
        private var observer: (any NSObjectProtocol)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            guard window != nil else { return }
            observer = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: nil, queue: .main
            ) { [weak self] note in
                guard let clip = note.object as? NSClipView else { return }
                MainActor.assumeIsolated { self?.clipDidScroll(clip) }  // lint:allow assume-isolated framework callback the system guarantees on MainActor, runtime-checked hop
            }
        }

        private func clipDidScroll(_ clip: NSClipView) {
            guard clip.window === window, let document = clip.documentView,
                document.frame.height > clip.bounds.height,
                clip.bounds.width >= bounds.width * 0.6, !Self.isNestedInVerticalScroller(clip)
            else { return }
            let offset =
                document.isFlipped
                ? clip.bounds.minY + clip.contentInsets.top
                : document.frame.height - clip.bounds.maxY
            onChange?(max(0, offset))
        }

        /// A table body that scrolls inside the screen (`VirtualDataTable`'s `maxHeight`) is as wide
        /// as the screen but sits inside the screen's own scroller; only the outermost vertical
        /// scroller moves the topbar.
        private static func isNestedInVerticalScroller(_ clip: NSClipView) -> Bool {
            var view = clip.superview
            while let current = view {
                if let outer = current as? NSClipView, let document = outer.documentView,
                    document.frame.height > outer.bounds.height + 1
                {
                    return true
                }
                view = current.superview
            }
            return false
        }
    }
}

/// A titlebar-like region: dragging moves the window and a double-click zooms or minimises
/// it per the system's "double-click a window's title bar" setting.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                if action == "Minimize" {  // lint:allow string-literal-compare a value of the macOS setting
                    window.performMiniaturize(nil)
                } else if action != "None" {
                    window.performZoom(nil)
                }
            } else {
                window.performDrag(with: event)
            }
        }
    }
}
