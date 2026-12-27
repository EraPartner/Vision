import AppKit
import SwiftUI
import VisionNativeCore

/// What a presenter draws. Alerts are the system's (VisionAlert.swift).
enum VisionModalKind {
    /// `Dialog` (dialog.tsx): centred glass panel, `modal-overlay`.
    case dialog
    /// `Sheet side="right"` (sheet.tsx): edge drawer, `modal-overlay`.
    case sideSheet
}

/// Presents a panel over the view it modifies, in the same window: a scrim, the glass panel, the
/// enter and exit motion, key handling and accessibility. The shared engine of `visionDialog` and
/// `visionSideSheet`.
///
/// - Scrim: `--background` at `Overlay.scrim` (`.modal-overlay`, index.css). With Full effects on
///   (`visionFullEffects`) or the enhanced tier it is `Overlay.scrimFrosted` and the presenting view
///   is blurred by `Overlay.blur` (`:root.fx-full .modal-overlay` and the enhanced-tier rule, index.css). SwiftUI has no backdrop filter with a chosen radius,
///   so the blur is on the content under the scrim, not on the scrim.
/// - Enter: scale `Overlay.enterScale` and `Overlay.enterOffsetY` to rest on `Spring.smooth`
///   (`animate-dialog-in`). Exit: `Overlay.exitScale`/`exitOffsetY` over `Duration.dismiss` on
///   `Ease.glide` (`animate-dialog-out`). A dialog opened by a recent pointer press shrinks to
///   `GenieOrigin.scale` toward that press instead (`useGenieOrigin`); a keyboard-opened one keeps
///   the neutral exit.
///   A side sheet slides in over `Duration.slow` and out over `Duration.normal` on `Ease.outExpo`.
///   Reduce Motion presents and dismisses at once (`motion-reduce:animate-none`); there is no
///   scale or offset to animate.
/// - Reduce Transparency: the panel is a `VisionGlassSurface`, which swaps its material for
///   `--card` at `Glass.reducedTransparencyOpacity`.
/// - Keys and focus: the presenting view is disabled and hidden from VoiceOver while the panel is
///   up, so focus cannot leave it. Escape closes (unless dismissal is disabled) after any
///   handler inside the panel has had its turn. A click on the scrim closes too, unless dismissal
///   is disabled.
/// - Accessibility: the panel is a modal container with the title as its label, and the title is
///   announced when it appears.
struct VisionModalPresenter<Panel: View>: ViewModifier {
    let kind: VisionModalKind
    @Binding var isPresented: Bool
    let metrics: VisionDialogMetrics
    let dismissDisabled: Bool
    let accessibilityTitle: String?
    let onDismiss: (() -> Void)?
    let panel: () -> Panel

    init(
        kind: VisionModalKind, isPresented: Binding<Bool>, metrics: VisionDialogMetrics, dismissDisabled: Bool,
        accessibilityTitle: String?, onDismiss: (() -> Void)?, @ViewBuilder panel: @escaping () -> Panel
    ) {
        self.kind = kind
        _isPresented = isPresented
        self.metrics = metrics
        self.dismissDisabled = dismissDisabled
        self.accessibilityTitle = accessibilityTitle
        self.onDismiss = onDismiss
        self.panel = panel
    }

    /// The panel is in the tree: from presentation until the exit motion ends.
    @State private var mounted = false
    /// This presenter is counted in `VisionModalRegistry` (`fx-modal-open`).
    @State private var registered = false
    /// The panel is at rest; `false` is the entering and leaving pose.
    @State private var shown = false
    @State private var contentDisablesDismissal = false
    @State private var exitTask: Task<Void, Never>?
    @State private var opener: NativeOverlayFocusSnapshot?
    @State private var returnFocus: Task<Void, Never>?
    /// The press that opened the panel, in window coordinates (`useGenieOrigin`); nil when it was
    /// opened from the keyboard.
    @State private var genieOrigin: CGPoint?
    /// The centred panel's frame in window coordinates, for the genie anchor.
    @State private var panelFrame: CGRect = .zero
    @FocusState private var panelFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.visionFullEffects) private var fullEffects
    @Environment(\.visionVisualEffects) private var visualEffects
    @Environment(\.visionTheme) private var theme
    @Environment(\.visionToolbarHeight) private var toolbarHeight

    /// `:root.fx-full .modal-overlay` or the enhanced tier's frosted rule.
    private var frosted: Bool { !reduceTransparency && !theme.isPrintReport && (fullEffects || visualEffects == .enhanced) }

    private var scrimOpacity: Double {
        frosted ? DesignTokens.Overlay.scrimFrosted : DesignTokens.Overlay.scrim
    }

    private var enterAnimation: Animation? {
        if reduceMotion { return nil }
        switch kind {
        case .sideSheet: return .visionCurve(DesignTokens.Ease.outExpo, duration: DesignTokens.Duration.slow)
        case .dialog: return .visionSpring(DesignTokens.Spring.smooth)
        }
    }

    private var exitDuration: Double {
        kind == .sideSheet ? DesignTokens.Duration.normal : DesignTokens.Duration.dismiss
    }

    private var exitAnimation: Animation? {
        if reduceMotion { return nil }
        let curve = kind == .sideSheet ? DesignTokens.Ease.outExpo : DesignTokens.Ease.glide
        return .visionCurve(curve, duration: exitDuration)
    }

    private var dismissalBlocked: Bool { dismissDisabled || contentDisablesDismissal }

    func body(content: Content) -> some View {
        content
            .blur(radius: frosted && shown ? CGFloat(DesignTokens.Overlay.blur) * 0.5 : 0)
            .disabled(isPresented)
            .accessibilityHidden(mounted)
            .overlay { if mounted { layer } }
            .onChange(of: isPresented, initial: true) { _, presented in sync(presented) }
            .onChange(of: mounted, initial: true) { _, next in registerMounted(next) }
            .onAppear {
                registerMounted(mounted)
                GenieOrigin.startMonitoring()
            }
            .onDisappear {
                returnFocus?.cancel()
                opener = nil
                registerMounted(false)
            }
    }

    /// `.modal-overlay` in the document: the aurora, ticker and shimmers hold while it is.
    private func registerMounted(_ mounted: Bool) {
        guard mounted != registered else { return }
        registered = mounted
        if mounted { VisionModalRegistry.shared.opened() } else { VisionModalRegistry.shared.closed() }
    }

    /// The scrim covers everything the presenting view reaches, safe areas included. The panel is
    /// placed in the presenting view's own width: a page's detail column reaches under the
    /// floating sidebar through a leading safe-area inset, and a panel laid out across that inset
    /// sat half under the sidebar (clipped by the column, its content off-centre). Vertically it
    /// spans the window, as the web's `fixed inset-0` overlay does; the shell hides the topbar
    /// while a page panel is up (`PageModalTopbarHiding`).
    private var layer: some View {
        ZStack {
            scrim.ignoresSafeArea()
            GeometryReader { proxy in
                ZStack(alignment: kind == .sideSheet ? (metrics.sideEdge == .leading ? .leading : .trailing) : .center) {
                    Color.clear
                    placed(in: proxy.size)
                }
            }
            .ignoresSafeArea(edges: .vertical)
        }
        // The panel's system `Material` follows the environment colour scheme, not the app theme.
        // The presenter sits above the content that sets it, so without this a dark theme under a
        // light system appearance drew a light material behind dark content.
        .environment(\.colorScheme, theme.colorScheme)
        // The tint of the window does not reach a dialog above it: radio buttons and the default
        // button would be in the system blue.
        .tint(theme.primary)
    }

    private var scrim: some View {
        Color(token: theme.palette.background, opacity: scrimOpacity)
            .opacity(shown ? 1 : 0)
            .contentShape(Rectangle())
            .onTapGesture { requestDismiss() }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func placed(in size: CGSize) -> some View {
        switch kind {
        case .sideSheet:
            VisionSideSheet(available: size, metrics: metrics, topInset: toolbarHeight) { panelContent }
                .modifier(modalTraits)
                .offset(x: shown ? 0 : (metrics.sideEdge == .leading ? -size.width : size.width))
        case .dialog:
            let genie = leaving && !reduceMotion ? GenieOrigin.anchor(genieOrigin, in: panelFrame) : nil
            VisionBelowToolbarLayout(toolbarHeight: toolbarHeight) {
                VisionGlassDialog(
                    metrics: metrics, available: CGSize(width: size.width, height: max(0, size.height - toolbarHeight))
                ) { panelContent }
                    .modifier(modalTraits)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { panelFrame = $0 }
                    .opacity(shown ? 1 : 0)
                    .scaleEffect(
                        shown ? 1 : (leaving ? (genie == nil ? exitScale : GenieOrigin.scale) : enterScale),
                        anchor: genie ?? .center)
                    .offset(y: shown ? 0 : (leaving ? (genie == nil ? exitOffset : 0) : enterOffset))
            }
        }
    }

    /// The pose before the panel has appeared and after it starts to leave differ, so which one
    /// `shown == false` means is tracked by whether the model still asks for the panel.
    private var leaving: Bool { !isPresented }
    private var enterScale: CGFloat { reduceMotion ? 1 : CGFloat(DesignTokens.Overlay.enterScale) }
    private var exitScale: CGFloat { reduceMotion ? 1 : CGFloat(DesignTokens.Overlay.exitScale) }
    private var enterOffset: CGFloat { reduceMotion ? 0 : CGFloat(DesignTokens.Overlay.enterOffsetY) }
    private var exitOffset: CGFloat { reduceMotion ? 0 : CGFloat(DesignTokens.Overlay.exitOffsetY) }

    private var panelContent: some View {
        panel()
            .environment(\.visionDismissDialog, VisionDialogDismiss { isPresented = false })
            .backgroundPreferenceValue(VisionInteractiveDismissDisabledKey.self) { disabled in
                Color.clear.onChange(of: disabled, initial: true) { _, next in contentDisablesDismissal = next }
            }
    }

    private var modalTraits: VisionModalTraits {
        VisionModalTraits(title: accessibilityTitle, panelFocused: $panelFocused, onExit: requestDismiss)
    }

    private func requestDismiss() {
        guard !dismissalBlocked else { return }
        isPresented = false
    }

    /// Follows the model's request: mount and animate in, or animate out and unmount.
    private func sync(_ presented: Bool) {
        exitTask?.cancel()
        exitTask = nil
        returnFocus?.cancel()
        if presented {
            if !mounted {
                genieOrigin = GenieOrigin.recentPress()
                if let window = NSApp.keyWindow {
                    opener = NativeOverlayFocusSnapshot.capture(window.firstResponder)
                }
            }
            mounted = true
            if reduceMotion {
                shown = true
            } else {
                let animation = enterAnimation
                Task { @MainActor in
                    // One frame in the entering pose, so the spring has something to move from.
                    await Task.yield()
                    guard isPresented else { return }
                    withAnimation(animation) { shown = true }
                }
            }
        } else if mounted {
            if reduceMotion {
                finishDismissal()
            } else {
                withAnimation(exitAnimation) { shown = false }
                let duration = exitDuration
                exitTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(duration))
                    guard !Task.isCancelled, !isPresented else { return }
                    finishDismissal()
                }
            }
        }
    }

    private func finishDismissal() {
        shown = false
        mounted = false
        contentDisablesDismissal = false
        if let snapshot = opener, let window = snapshot.view?.window, window === NSApp.keyWindow {
            let previousDepth = VisionModalRegistry.shared.openCount
            // Wait for the presenting fields to re-enable. A replacement modal, another
            // window or a field the user already focused must keep its responder.
            returnFocus = Task { @MainActor [weak window] in
                await Task.yield()
                guard let window, !Task.isCancelled, NSApp.keyWindow === window,
                    window.attachedSheet == nil, VisionModalRegistry.shared.openCount < previousDepth
                else { return }
                if let current = NativeOverlayFocusSnapshot.capture(window.firstResponder),
                    current.isAvailable(in: window), current.view !== snapshot.view
                { return }
                snapshot.restore(in: window)
            }
        }
        opener = nil
        onDismiss?()
    }
}

/// Modal container semantics, Escape and the focus landing of a presented panel.
private struct VisionModalTraits: ViewModifier {
    let title: String?
    var panelFocused: FocusState<Bool>.Binding
    let onExit: () -> Void

    func body(content: Content) -> some View {
        let base = content
            .environment(\.visionContainerOwnsFocus, panelFocused.wrappedValue)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            // Focus stays in the panel: it is the landing for Escape when no control inside has
            // focus, and a control that takes focus itself (a search field) wins over it.
            .focusSection()
            .focusable()
            .focused(panelFocused)
            .focusEffectDisabled()
            .defaultFocus(panelFocused, true)
            .onExitCommand(perform: onExit)
            .task {
                if let title, !title.isEmpty { AccessibilityNotification.Announcement(title).post() }
            }
        if let title, !title.isEmpty {
            base.accessibilityLabel(title)
        } else {
            base
        }
    }
}

/// `visionDialog(item:)`: presents while the item is non-nil and keeps the last item through the
/// exit motion, so the content does not blank while it fades.
struct VisionItemModal<Item: Identifiable, Panel: View>: ViewModifier {
    let kind: VisionModalKind
    @Binding var item: Item?
    let metrics: VisionDialogMetrics
    let dismissDisabled: Bool
    let accessibilityTitle: String?
    let onDismiss: (() -> Void)?
    let build: (Item) -> Panel
    @State private var retained: Item?

    init(
        kind: VisionModalKind, item: Binding<Item?>, metrics: VisionDialogMetrics, dismissDisabled: Bool,
        accessibilityTitle: String?, onDismiss: (() -> Void)?, @ViewBuilder build: @escaping (Item) -> Panel
    ) {
        self.kind = kind
        _item = item
        self.metrics = metrics
        self.dismissDisabled = dismissDisabled
        self.accessibilityTitle = accessibilityTitle
        self.onDismiss = onDismiss
        self.build = build
    }

    func body(content: Content) -> some View {
        content
            .modifier(
                VisionModalPresenter(
                    kind: kind,
                    isPresented: Binding(
                        get: { item != nil },
                        set: { if !$0 { item = nil } }),
                    metrics: metrics, dismissDisabled: dismissDisabled,
                    accessibilityTitle: accessibilityTitle,
                    onDismiss: {
                        retained = nil
                        onDismiss?()
                    }
                ) {
                    if let current = item ?? retained { build(current) }
                })
            .onChange(of: item?.id, initial: true) { _, _ in if let item { retained = item } }
    }
}

/// `useGenieOrigin`: the last pointer press, if it is recent enough to be the click that opened a
/// dialog, so the dialog can shrink toward it as it leaves.
@MainActor enum GenieOrigin {
    /// `--genie-scale`.
    static let scale: CGFloat = 0.5
    /// Presses older than this did not open the dialog (`RECENCY_MS`).
    static let recency: TimeInterval = 1.5
    private static var lastPress: (point: CGPoint, at: Date)?
    // lint:allow explicit-any opaque AppKit event monitor token
    private static var monitor: Any?

    /// Starts recording presses (once per process).
    static func startMonitoring() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated {  // lint:allow assume-isolated framework callback the system guarantees on MainActor, runtime-checked hop
                if let height = event.window?.contentView?.bounds.height {
                    // AppKit window coordinates rise from the bottom; SwiftUI's global space falls from the top.
                    lastPress = (CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y), Date())
                }
            }
            return event
        }
    }

    /// The press that just opened a dialog, or nil (keyboard, or too long ago).
    static func recentPress(now: Date = Date()) -> CGPoint? {
        startMonitoring()
        guard let press = lastPress, now.timeIntervalSince(press.at) <= recency else { return nil }
        return press.point
    }

    /// The press as a unit point of the panel, the scale's anchor; nil without a press or a frame.
    nonisolated static func anchor(_ origin: CGPoint?, in frame: CGRect) -> UnitPoint? {
        guard let origin, frame.width > 0, frame.height > 0 else { return nil }
        return UnitPoint(x: (origin.x - frame.minX) / frame.width, y: (origin.y - frame.minY) / frame.height)
    }
}

extension EnvironmentValues {
    /// The window toolbar's height over this view, in the view's own points: 0 without a toolbar.
    /// The toolbar takes the clicks there, so panels keep their buttons below it.
    @Entry var visionToolbarHeight: CGFloat = 0
}

/// Centres one panel in the window, and moves it down when it would reach under the toolbar.
struct VisionBelowToolbarLayout: Layout {
    let toolbarHeight: CGFloat
    static let gap: CGFloat = 8

    static func top(container: CGFloat, panel: CGFloat, toolbarHeight: CGFloat) -> CGFloat {
        max(toolbarHeight > 0 ? toolbarHeight + gap : 0, (container - panel) / 2)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let panel = subviews.first else { return }
        let proposed = ProposedViewSize(width: bounds.width, height: bounds.height)
        let size = panel.sizeThatFits(proposed)
        let top = Self.top(container: bounds.height, panel: size.height, toolbarHeight: toolbarHeight)
        panel.place(
            at: CGPoint(x: bounds.midX, y: bounds.minY + top), anchor: .top, proposal: proposed)
    }
}
