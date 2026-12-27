public import AppKit
public import SwiftUI

/// Hosted in an `NSHostingView` (not a SwiftUI scene), `NavigationSplitView` ignores its
/// sidebar column's `min`/`ideal` widths on first layout and can start far narrower, which
/// squeezes the sidebar's search field. `ShellHostingView` owns a `Keeper` that finds the
/// `NSSplitView` once it has been laid out, widens the sidebar to `ideal` once per
/// launch and afterwards only keeps it from falling below `minimum`.
enum SidebarWidthGuard {
    /// The sidebar column's widths (AppSidebar's 248 pt default).
    static let minimumWidth: CGFloat = 200
    static let idealWidth: CGFloat = 248
    static let maximumWidth: CGFloat = 340

    /// The last corrections the probe attempted, newest last, for test diagnostics.
    @MainActor static var trace: [String] = []
    @MainActor private static let traceStart = ContinuousClock.now
    @MainActor private static func note(_ line: String) {
        let elapsed = traceStart.duration(to: .now).components
        let ms = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
        trace.append("+\(ms)ms \(line)")
        if trace.count > 20 { trace.removeFirst(trace.count - 20) }
    }

    /// The width to move the divider to, or `nil` to leave it. On the first measured layout a
    /// sidebar narrower than `ideal` widens to `ideal`. Afterwards only a sidebar below `minimum`
    /// moves, back to `ideal`: the user cannot drag below `minimum`, so that is SwiftUI
    /// re-applying its own 140 pt column default (it ignores `navigationSplitViewColumnWidth`
    /// here). Nothing moves while the split view is too narrow to hold the ideal sidebar next to
    /// a usable detail column.
    nonisolated static func correctedWidth(
        sidebar: CGFloat, splitView: CGFloat, minimum: CGFloat, ideal: CGFloat, firstLayout: Bool = true
    ) -> CGFloat? {
        guard sidebar > 0, splitView >= ideal * 2 else { return nil }
        if firstLayout { return sidebar < ideal ? max(minimum, ideal) : nil }
        return sidebar < minimum ? max(minimum, ideal) : nil
    }

    /// Lives as long as the hosting view. A probe view inside SwiftUI's tree did not: on macOS 26
    /// SwiftUI rebuilds the split view's hosted subviews after the first correction, which took
    /// the probe out of the window before SwiftUI put its 140 pt column default back.
    @MainActor final class Keeper: NSObject {
        private weak var root: NSView?
        private let minimum: CGFloat
        private let ideal: CGFloat
        private var window: NSWindow? { root?.window }
        private var widened = false
        private var pending = false
        private var scheduled = false
        /// Bounds the corrections per launch, so a split view that keeps undoing them cannot
        /// make the probe fight it forever.
        private var corrections = 0
        private weak var observedSplitView: NSSplitView?
        /// The sidebar's split view, when it is first laid out and when SwiftUI made another.
        var didFindSplitView: ((NSSplitView) -> Void)?
        private weak var observedSidebar: NSView?
        /// A too-narrow width seen after the first layout, and when it was first seen. A sidebar
        /// that is being shown or hidden passes through every width below `minimum`; moving the
        /// divider then fights the animation (and spends the bounded corrections), so only a width
        /// that stays put for `settleDelay` is treated as SwiftUI's own column default.
        private var narrowWidth: (width: CGFloat, since: ContinuousClock.Instant)?
        private var settleCheckPending = false
        private static let settleDelay: TimeInterval = 0.35

        init(root: NSView, minimum: CGFloat = SidebarWidthGuard.minimumWidth, ideal: CGFloat = SidebarWidthGuard.idealWidth) {
            self.root = root
            self.minimum = minimum
            self.ideal = ideal
            super.init()
            // SwiftUI sizes the split view's columns in its own passes, which need not lay out
            // the hosting view again, so any split resize inside it triggers a check as well.
            NotificationCenter.default.addObserver(
                self, selector: #selector(anySplitViewDidResize(_:)),
                name: NSSplitView.didResizeSubviewsNotification, object: nil)
            SidebarWidthGuard.note("keeper created")
        }

        @objc private func anySplitViewDidResize(_ note: Notification) {
            guard let split = note.object as? NSView, let root, split.isDescendant(of: root),
                split !== observedSplitView
            else { return }
            scheduleCorrection()
        }

        /// The first layout can run before the split view has sized its columns, and SwiftUI can
        /// later re-apply its own width, so this re-checks after every split resize.
        @objc private func splitViewDidResize(_ note: Notification) { scheduleCorrection() }

        /// On macOS 26 SwiftUI can put its own column width back on the sidebar's item view
        /// without resizing the probe or posting a split resize, so the column's frame is watched too.
        @objc private func sidebarFrameDidChange(_ note: Notification) { scheduleCorrection() }

        /// Called by the hosting view on every layout and window change.
        func scheduleCorrection() {
            if !scheduled {
                scheduled = true
                SidebarWidthGuard.note("first check window=\(window != nil)")
            }
            guard window != nil, !pending, corrections < 8 else {
                if corrections >= 8 || window == nil {
                    SidebarWidthGuard.note("skip window=\(window != nil) corrections=\(corrections)")
                }
                return
            }
            pending = true
            // Moving the divider inside a layout pass would re-enter it.
            Self.onRunLoop(after: 0) { [weak self] in
                self?.pending = false
                self?.correctIfNeeded()
            }
        }

        /// Runs `body` on the main run loop's next pass (or after `delay` seconds) in every
        /// common mode. Not a main-actor `Task`: those wait for the main queue, which does not
        /// drain while a synchronous main-queue caller (a modal loop, or a test pumping events)
        /// spins the run loop itself, so the sidebar stayed narrow until that caller returned.
        private static func onRunLoop(after delay: TimeInterval, _ body: @escaping @MainActor @Sendable () -> Void) {
            let run: @Sendable () -> Void = { MainActor.assumeIsolated { body() } }  // lint:allow assume-isolated framework callback the system guarantees on MainActor, runtime-checked hop
            if delay <= 0 {
                RunLoop.main.perform(inModes: [.common], block: run)
            } else {
                RunLoop.main.add(Timer(timeInterval: delay, repeats: false) { _ in run() }, forMode: .common)
            }
        }

        private func correctIfNeeded() {
            guard let splitView = enclosingSplitView(), let sidebar = splitView.arrangedSubviews.first
            else {
                SidebarWidthGuard.note("no split view (window=\(window != nil))")
                return
            }
            if observedSplitView !== splitView {
                if let previous = observedSplitView {
                    NotificationCenter.default.removeObserver(
                        self, name: NSSplitView.didResizeSubviewsNotification, object: previous)
                }
                observedSplitView = splitView
                didFindSplitView?(splitView)
                NotificationCenter.default.addObserver(
                    self, selector: #selector(splitViewDidResize(_:)),
                    name: NSSplitView.didResizeSubviewsNotification, object: splitView)
            }
            if observedSidebar !== sidebar {
                if let previous = observedSidebar {
                    NotificationCenter.default.removeObserver(
                        self, name: NSView.frameDidChangeNotification, object: previous)
                }
                observedSidebar = sidebar
                sidebar.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(
                    self, selector: #selector(sidebarFrameDidChange(_:)),
                    name: NSView.frameDidChangeNotification, object: sidebar)
            }
            // SwiftUI rewrites the item's minimum on its own update passes, so restate it each time.
            if let item = (splitView.delegate as? NSSplitViewController)?.splitViewItems.first,
                item.minimumThickness < minimum
            {
                item.minimumThickness = minimum
            }
            let splitWidth = splitView.bounds.width
            guard splitWidth > 0, sidebar.frame.width > 0 else {
                SidebarWidthGuard.note("unsized split=\(splitWidth) sidebar=\(sidebar.frame.width)")
                return
            }
            let before = sidebar.frame.width
            let firstLayout = !widened
            let width = SidebarWidthGuard.correctedWidth(
                sidebar: before, splitView: splitWidth, minimum: minimum, ideal: ideal,
                firstLayout: firstLayout)
            widened = true
            if width != nil, !firstLayout, !hasSettled(at: before) {
                SidebarWidthGuard.note("settling sidebar=\(before)")
                return
            }
            narrowWidth = nil
            if let width {
                corrections += 1
                splitView.setPosition(width, ofDividerAt: 0)
                // SwiftUI can put its own column width back on a later pass without resizing
                // the probe, posting a split resize or a frame change (seen on macOS 26 about
                // 0.1-0.5 s after the first correction), so check again a few times after it.
                for delay in [0.05, 0.35, 1.25] {
                    Self.onRunLoop(after: delay) { [weak self] in self?.scheduleCorrection() }
                }
            }
            SidebarWidthGuard.note(
                "split=\(splitWidth) sidebar=\(before) target=\(width.map { "\($0)" } ?? "none") after=\(sidebar.frame.width)")
        }

        /// Whether `width` has held since it was first seen at least `settleDelay` ago; otherwise
        /// records it and re-checks once the delay has passed.
        private func hasSettled(at width: CGFloat) -> Bool {
            let now = ContinuousClock.now
            if let narrowWidth, narrowWidth.width == width,
                narrowWidth.since.duration(to: now) >= .seconds(Self.settleDelay)
            {
                return true
            }
            if narrowWidth?.width != width { narrowWidth = (width, now) }
            if !settleCheckPending {
                settleCheckPending = true
                Self.onRunLoop(after: Self.settleDelay + 0.03) { [weak self] in
                    self?.settleCheckPending = false
                    self?.scheduleCorrection()
                }
            }
            return false
        }

        /// The `NavigationSplitView` split view inside the hosting view.
        private func enclosingSplitView() -> NSSplitView? {
            root.flatMap(Self.navigationSplitView(in:))
        }

        private static func navigationSplitView(in view: NSView) -> NSSplitView? {
            if let split = view as? NSSplitView, split.isVertical, split.delegate is NSSplitViewController {
                return split
            }
            for child in view.subviews {
                if let split = navigationSplitView(in: child) { return split }
            }
            return nil
        }
    }
}

/// Hosts a view with a `NavigationSplitView`. Owns the sidebar width keeper, which must outlive
/// SwiftUI's rebuilds of the split view's subviews.
// lint:allow public-sendable a view, main-actor bound and Sendable by that
public class SidebarHostingView<Root: View>: NSHostingView<Root> {
    private lazy var sidebarWidthKeeper = SidebarWidthGuard.Keeper(
        root: self, minimum: sidebarWidths.minimum, ideal: sidebarWidths.ideal)
    /// The sidebar column's narrowest and first width.
    var sidebarWidths: (minimum: CGFloat, ideal: CGFloat) {
        (SidebarWidthGuard.minimumWidth, SidebarWidthGuard.idealWidth)
    }
    /// The split view of the sidebar, for the toolbar that follows its divider.
    public var onSplitView: ((NSSplitView) -> Void)? {
        get { sidebarWidthKeeper.didFindSplitView }
        set { sidebarWidthKeeper.didFindSplitView = newValue }
    }

    public required init(rootView: Root) {
        super.init(rootView: rootView)
    }

    @available(*, unavailable)
    // lint:allow fatal-error required init(coder:) is never used, no storyboard decoding
    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        sidebarWidthKeeper.scheduleCorrection()
    }

    public override func layout() {
        super.layout()
        sidebarWidthKeeper.scheduleCorrection()
    }
}

/// Hosts the shell.
public final class ShellHostingView: SidebarHostingView<ShellRootView>, Sendable {}

/// Hosts the Settings window, whose list of sections is narrower than the shell's sidebar.
// lint:allow public-sendable a view, main-actor bound and Sendable by that
public final class SettingsHostingView: SidebarHostingView<SettingsWindowRoot> {
    override var sidebarWidths: (minimum: CGFloat, ideal: CGFloat) {
        (NativeSettingsWindow.Layout.sidebarWidth, NativeSettingsWindow.Layout.sidebarWidth)
    }
}
