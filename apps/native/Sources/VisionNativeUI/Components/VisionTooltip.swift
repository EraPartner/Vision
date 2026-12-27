import AppKit
import SwiftUI
import VisionNativeCore

/// The bubble of a `Tooltip` (components/ui/tooltip.tsx `TooltipContent`): `rounded-control
/// glass-thick px-2.5 py-1.5 type-footnote font-medium text-popover-foreground`, entering with a
/// fade, a zoom from 95% and a 4 pt slide on `Ease.outExpo` over `Duration.fast` (none under Reduce
/// Motion). The glass is `VisionGlassSurface(.thick)`.
private struct VisionTooltipBubble: View {
    let text: Text
    let edge: Edge
    let theme: VisionTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    /// Room around the bubble for the glass drop shadows, which the borderless panel must not clip.
    static let shadowMargin: CGFloat = 28
    /// `max-w` of a bubble before the text wraps.
    private static let maxWidth: CGFloat = 320

    var body: some View {
        text
            .font(VisionFonts.body(CGFloat(DesignTokens.Typography.footnote.size), weight: 500, relativeTo: .footnote))
            .foregroundStyle(theme.popoverForeground)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: Self.maxWidth, alignment: .leading)
            .background(VisionGlassSurface(material: .thick, cornerRadius: VisionControlMetrics.radius))
            .scaleEffect(appeared ? 1 : 0.95)
            .offset(y: appeared ? 0 : slide)
            .opacity(appeared ? 1 : 0)
            .padding(Self.shadowMargin)
            .environment(\.visionTheme, theme)
            .onAppear {
                withAnimation(
                    reduceMotion ? nil : .visionCurve(DesignTokens.Ease.outExpo, duration: DesignTokens.Duration.fast)
                ) { appeared = true }
            }
            .accessibilityHidden(true)
    }

    /// `slide-in-from-*-1`: 4 pt from the side the bubble sits on.
    private var slide: CGFloat {
        switch edge {
        case .top: return 4
        case .bottom: return -4
        default: return 0
        }
    }
}

/// The reusable panel's root: the bubble under the request's locale, or nothing before the
/// first tooltip.
private struct VisionTooltipRoot: View {
    let request: VisionTooltipRequest?

    var body: some View {
        if let request {
            VisionTooltipBubble(text: request.text, edge: request.edge, theme: request.theme)
                .environment(\.locale, request.locale)
        }
    }
}

/// One pending or shown tooltip.
private struct VisionTooltipRequest {
    let text: Text
    let locale: Locale
    let theme: VisionTheme
    let edge: Edge
    /// The anchor view is made when the pointer enters, so it is read when the tooltip opens.
    let anchor: VisionTooltipAnchorBox
    /// Opened by keyboard focus: Escape then closes the bubble and nothing else.
    let isFromFocus: Bool
}

/// Shows tooltips in a borderless, mouse-transparent child panel of the anchor's window, with the
/// Radix Provider timing: 700 ms before the first one opens and none when another closed less than
/// 300 ms ago. Any click, key press or scroll closes it, like Radix's pointer-down and Escape.
@MainActor
final class VisionTooltipPresenter {
    static let shared = VisionTooltipPresenter()

    /// `delayDuration` of Radix `TooltipProvider`.
    private let openDelay: Duration = .milliseconds(700)
    /// `skipDelayDuration` of Radix `TooltipProvider`.
    private let skipDelay: Duration = .milliseconds(300)
    /// `sideOffset` of `TooltipContent`.
    private let sideOffset: CGFloat = 6
    /// `kVK_Escape`.
    private static let escapeKeyCode: UInt16 = 53

    private var pending: VisionTooltipRequest?
    private var owner: ObjectIdentifier?
    private var openTask: Task<Void, Never>?
    /// The panel on screen, if any.
    private var panel: NSPanel?
    /// One panel and hosting view, made on the first tooltip and reused by every later one:
    /// building a window and a SwiftUI host per tooltip cost more than the bubble itself.
    private var reusable: (panel: NSPanel, hosting: NSHostingView<VisionTooltipRoot>)?
    // lint:allow explicit-any opaque AppKit event monitor token
    private var monitor: Any?
    private var lastClosed: ContinuousClock.Instant?

    private init() {}

    /// The pointer entered `anchor`'s owner: open after the delay.
    fileprivate func enter(_ request: VisionTooltipRequest, owner: ObjectIdentifier) {
        leaveCurrent()
        pending = request
        self.owner = owner
        let skip = lastClosed.map { $0.duration(to: .now) < skipDelay } ?? false
        let delay = skip ? Duration.zero : openDelay
        openTask = Task { [weak self, delay] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            // The anchor view joins the window in the update after the hover; without the open
            // delay (another tooltip just closed) that can be a moment after this task starts.
            var waits = 0
            while !Task.isCancelled, self?.pendingAnchorIsInWindow == false, waits < 12 {
                try? await Task.sleep(for: .milliseconds(8))
                waits += 1
            }
            guard !Task.isCancelled else { return }
            self?.presentPending()
        }
    }

    /// The pointer left (or the owner went away); a no-op when another owner's tooltip is current.
    func leave(owner: ObjectIdentifier) {
        guard self.owner == owner else { return }
        leaveCurrent()
    }

    private func leaveCurrent() {
        openTask?.cancel()
        openTask = nil
        pending = nil
        owner = nil
        dismissPanel()
    }

    private var pendingAnchorIsInWindow: Bool { pending?.anchor.view?.window != nil }

    private func presentPending() {
        guard let request = pending, let anchor = request.anchor.view, let window = anchor.window else { return }
        let (panel, hosting) = reusablePanel()
        hosting.rootView = VisionTooltipRoot(request: request)
        let size = hosting.fittingSize
        let anchorRect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let screen = window.screen?.visibleFrame ?? anchorRect
        let frame = placement(size: size, anchor: anchorRect, screen: screen, edge: request.edge)

        panel.appearance = NSAppearance(named: request.theme.isDark ? .darkAqua : .aqua)
        panel.setFrame(frame, display: false)
        window.addChildWindow(panel, ordered: .above)
        self.panel = panel
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        ) { [weak self, isFromFocus = request.isFromFocus] event in
            self?.leaveCurrent()
            // The bubble is on screen, so this Escape is for it and not for the dialog around it.
            let isEscape = event.type == .keyDown && event.keyCode == Self.escapeKeyCode
            return isFromFocus && isEscape ? nil : event
        }
    }

    private func reusablePanel() -> (NSPanel, NSHostingView<VisionTooltipRoot>) {
        if let reusable { return reusable }
        let hosting = NSHostingView(rootView: VisionTooltipRoot(request: nil))
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.isReleasedWhenClosed = false
        panel.contentView = hosting
        reusable = (panel, hosting)
        return (panel, hosting)
    }

    private func dismissPanel() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard let panel else { return }
        self.panel = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        lastClosed = .now
    }

    /// The panel frame (bubble plus shadow margin) that puts the bubble `sideOffset` away from the
    /// anchor on `edge`, centred along it, flipped to the other side and clamped onto the screen.
    private func placement(size: CGSize, anchor: CGRect, screen: CGRect, edge: Edge) -> CGRect {
        let margin = VisionTooltipBubble.shadowMargin
        let bubble = CGSize(width: size.width - 2 * margin, height: size.height - 2 * margin)
        func origin(_ edge: Edge) -> CGPoint {
            switch edge {
            case .top: return CGPoint(x: anchor.midX - bubble.width / 2, y: anchor.maxY + sideOffset)
            case .bottom:
                return CGPoint(x: anchor.midX - bubble.width / 2, y: anchor.minY - sideOffset - bubble.height)
            case .leading:
                return CGPoint(x: anchor.minX - sideOffset - bubble.width, y: anchor.midY - bubble.height / 2)
            case .trailing: return CGPoint(x: anchor.maxX + sideOffset, y: anchor.midY - bubble.height / 2)
            }
        }
        var point = origin(edge)
        let opposite: Edge
        switch edge {
        case .top: opposite = .bottom
        case .bottom: opposite = .top
        case .leading: opposite = .trailing
        case .trailing: opposite = .leading
        }
        if !screen.contains(CGRect(origin: point, size: bubble)) {
            let flipped = origin(opposite)
            if screen.contains(CGRect(origin: flipped, size: bubble)) { point = flipped }
        }
        point.x = min(max(point.x, screen.minX), max(screen.minX, screen.maxX - bubble.width))
        point.y = min(max(point.y, screen.minY), max(screen.minY, screen.maxY - bubble.height))
        return CGRect(x: point.x - margin, y: point.y - margin, width: size.width, height: size.height)
    }
}

/// Hands the modifier the `NSView` whose screen frame the tooltip anchors to.
private final class VisionTooltipAnchorBox {
    weak var view: NSView?
}

/// Only measures where the tooltip goes. It is transparent to the mouse, so it can never take a
/// mouse-down meant for the menu or button it is attached to.
private final class VisionTooltipAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
}

private struct VisionTooltipAnchor: NSViewRepresentable {
    let box: VisionTooltipAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = VisionTooltipAnchorView()
        box.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        box.view = view
    }
}

private struct VisionTooltipModifier: ViewModifier {
    let text: Text
    let isEmpty: Bool
    let edge: Edge
    @Environment(\.visionTheme) private var theme
    @Environment(\.locale) private var locale
    @State private var anchor = VisionTooltipAnchorBox()
    /// The pointer is over the view. The anchor is an AppKit view, and 70-odd controls carry a
    /// tooltip (one in every ledger row), so it exists only while its control is hovered.
    @State private var hovering = false
    /// Shown for keyboard focus, as Radix's trigger opens on focus too; blur hides it, and the presenter's
    /// key monitor on Escape.
    @State private var focusShown = false
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .background { if hovering || focusShown { VisionTooltipAnchor(box: anchor) } }
            .focused($focused)
            .onChange(of: focused) { _, isFocused in
                let owner = ObjectIdentifier(anchor)
                // A click focuses too; only keyboard focus (no button down) opens the bubble.
                let show = isFocused && !isEmpty && NSEvent.pressedMouseButtons == 0
                focusShown = show
                if show {
                    // The anchor view mounts with `focusShown`; present on the next turn.
                    Task { @MainActor in
                        guard focusShown else { return }
                        VisionTooltipPresenter.shared.enter(
                            VisionTooltipRequest(
                                text: text, locale: locale, theme: theme, edge: edge, anchor: anchor,
                                isFromFocus: true),
                            owner: owner)
                    }
                } else if !hovering {
                    VisionTooltipPresenter.shared.leave(owner: owner)
                }
            }
            .onHover { inside in
                let owner = ObjectIdentifier(anchor)
                let show = inside && !isEmpty
                if hovering != show { hovering = show }
                if show {
                    VisionTooltipPresenter.shared.enter(
                        VisionTooltipRequest(
                            text: text, locale: locale, theme: theme, edge: edge, anchor: anchor, isFromFocus: false),
                        owner: owner)
                } else if !focusShown {
                    VisionTooltipPresenter.shared.leave(owner: owner)
                }
            }
            .onDisappear { VisionTooltipPresenter.shared.leave(owner: ObjectIdentifier(anchor)) }
            // `.help` also supplied the accessibility hint, so VoiceOver keeps reading it.
            .accessibilityHint(isEmpty ? Text("") : text)
    }
}

extension View {
    /// The web `Tooltip` (components/ui/tooltip.tsx): a `glass-thick` bubble after the Radix hover
    /// delay, replacing the system yellow tooltip of `.help(_:)`. The text stays the accessibility
    /// hint, as `.help` made it. `edge` is the side of the view the bubble opens on (`side="top"`).
    func visionTooltip(_ text: LocalizedStringKey, edge: Edge = .top) -> some View {
        modifier(VisionTooltipModifier(text: Text(text), isEmpty: false, edge: edge))
    }

    /// `.visionTooltip` for a string; an empty string shows nothing, as `.help("")` did.
    func visionTooltip<S: StringProtocol>(_ text: S, edge: Edge = .top) -> some View {
        modifier(VisionTooltipModifier(text: Text(String(text)), isEmpty: text.isEmpty, edge: edge))
    }
}
