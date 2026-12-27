import AppKit

/// The window's content view. It takes back and forward the way Finder and Safari do (ADR-295): a
/// two-finger swipe with "Swipe between pages" on, a three-finger swipe, and a mouse's side buttons.
@MainActor
final class PageSwipeView: NSView {
    enum Side { case back, forward }

    /// Which way a two-finger scroll goes, decided once per gesture.
    private enum Gesture { case none, undecided(x: CGFloat, y: CGFloat) }

    /// Whether the page before or after can be shown now, and showing it.
    var canGo: @MainActor (Side) -> Bool = { _ in false }
    var go: @MainActor (Side) -> Void = { _ in }

    // lint:allow explicit-any the token AppKit returns for removeMonitor
    private var monitor: Any?
    private var gesture = Gesture.none
    private var arrow: SwipeArrowView?

    /// Travel in points before a scroll counts as sideways or up and down.
    private static let decisionDistance: CGFloat = 4

    // MARK: Side buttons and three fingers

    /// A SwiftUI view under the pointer keeps these events, so they are taken before it sees them.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.swipe, .otherMouseDown]) { [weak self] event in
            let isTaken = MainActor.assumeIsolated { self?.takes(event) ?? false }  // lint:allow assume-isolated framework callback the system guarantees on MainActor, runtime-checked hop
            return isTaken ? nil : event
        }
    }

    private func takes(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, let side = Self.side(of: event), canGo(side) else { return false }
        go(side)
        return true
    }

    private static func side(of event: NSEvent) -> Side? {
        switch event.type {
        case .otherMouseDown:
            return switch event.buttonNumber {
            case 3: .back
            case 4: .forward
            default: nil  // lint:allow switch-default a button number, not an enum
            }
        // Fingers to the right show the page before.
        case .swipe where event.deltaX != 0: return event.deltaX > 0 ? .back : .forward
        default: return nil  // lint:allow switch-default AppKit event types
        }
    }

    // MARK: Two fingers

    /// Asks the scroll views in the page to pass on a sideways scroll they have no room for.
    override func wantsScrollEventsForSwipeTracking(on axis: NSEvent.GestureAxis) -> Bool {
        axis == .horizontal
    }

    override func scrollWheel(with event: NSEvent) {
        guard let side = sideways(event) else { return super.scrollWheel(with: event) }
        follow(event, to: side)
    }

    /// The side a sideways gesture goes to, once per gesture and only while that page exists.
    private func sideways(_ event: NSEvent) -> Side? {
        if event.phase == .began { gesture = .undecided(x: 0, y: 0) }
        guard case .undecided(var x, var y) = gesture, event.phase == .began || event.phase == .changed else {
            return nil
        }
        x += event.scrollingDeltaX
        y += event.scrollingDeltaY
        guard max(abs(x), abs(y)) >= Self.decisionDistance else {
            gesture = .undecided(x: x, y: y)
            return nil
        }
        gesture = .none
        let side: Side = x > 0 ? .back : .forward
        guard NSEvent.isSwipeTrackingFromScrollEventsEnabled, abs(x) > abs(y), canGo(side) else { return nil }
        return side
    }

    private func follow(_ event: NSEvent, to side: Side) {
        arrow?.removeFromSuperview()
        let arrow = SwipeArrowView(pointsBack: side == .back)
        self.arrow = arrow
        arrow.place(in: self)
        event.trackSwipeEvent(
            options: [.lockDirection, .clampGestureAmount], dampenAmountThresholdMin: side == .back ? 0 : -1,
            max: side == .back ? 1 : 0
        ) { [weak self, weak arrow] amount, phase, isComplete, _ in
            MainActor.assumeIsolated {  // lint:allow assume-isolated framework callback the system guarantees on MainActor, runtime-checked hop
                arrow?.show(progress: abs(amount))
                // The fingers lifted far enough; the arrow finishes by itself.
                if phase == .ended, let self, self.canGo(side) { self.go(side) }
                if isComplete { arrow?.removeFromSuperview() }
            }
        }
    }
}

/// The arrow at the window's edge that follows the fingers, as in Safari.
private final class SwipeArrowView: NSVisualEffectView {
    private static let side: CGFloat = 44
    private let pointsBack: Bool
    private var edge: NSLayoutConstraint?

    init(pointsBack: Bool) {
        self.pointsBack = pointsBack
        super.init(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
        material = .popover
        blendingMode = .withinWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = Self.side / 2
        layer?.masksToBounds = true
        alphaValue = 0
        setAccessibilityElement(false)
        let image = NSImageView()
        image.image = NSImage(
            systemSymbolName: pointsBack ? "chevron.left" : "chevron.right", accessibilityDescription: nil)
        image.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        image.contentTintColor = .labelColor
        image.translatesAutoresizingMaskIntoConstraints = false
        addSubview(image)
        NSLayoutConstraint.activate([
            image.centerXAnchor.constraint(equalTo: centerXAnchor),
            image.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func place(in content: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(self)
        let edge =
            pointsBack
            ? leadingAnchor.constraint(equalTo: content.leadingAnchor)
            : trailingAnchor.constraint(equalTo: content.trailingAnchor)
        self.edge = edge
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.side), heightAnchor.constraint(equalToConstant: Self.side),
            centerYAnchor.constraint(equalTo: content.centerYAnchor), edge,
        ])
        show(progress: 0)
    }

    /// Slides in from the edge; with Reduce Motion it only fades in.
    func show(progress: CGFloat) {
        let progress = min(1, progress)
        alphaValue = min(1, progress * 2)
        let isStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let inset = isStill ? 16 : -Self.side + progress * (Self.side + 16)
        edge?.constant = pointsBack ? inset : -inset
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
