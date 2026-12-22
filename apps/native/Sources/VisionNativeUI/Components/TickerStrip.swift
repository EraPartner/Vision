import AppKit
import QuartzCore
import SwiftUI

/// Where the ticker tape stands: it slides left by one tape width every `duration` seconds.
nonisolated struct TickerMotion: Equatable {
    /// The width of one pass of the tape.
    let width: CGFloat
    let duration: TimeInterval
    /// The time the tape has moved so far, up to `startedAt`.
    let elapsed: TimeInterval
    /// When the tape started to move again; nil while it holds.
    let startedAt: Date?

    /// How long the tape has moved in all.
    func time(at now: Date) -> TimeInterval { elapsed + (startedAt.map { now.timeIntervalSince($0) } ?? 0) }

    /// How far left of its start the tape is.
    func offset(at now: Date) -> CGFloat {
        guard duration > 0 else { return 0 }
        return width * CGFloat(time(at: now).truncatingRemainder(dividingBy: duration) / duration)
    }
}

/// The moving ticker tape as a Core Animation layer (list-74 #27): the render server slides it,
/// so no SwiftUI view is evaluated per frame. While the tape holds (hover, pause, an idle window)
/// the view itself stands at the held place, so clicks, popovers and focus meet the tiles where
/// they are drawn.
struct TickerStrip<Content: View>: NSViewRepresentable {
    let motion: TickerMotion
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> TickerStripView {
        TickerStripView(content: NSHostingView(rootView: hosted(context)))
    }

    func updateNSView(_ view: TickerStripView, context: Context) {
        (view.content as? NSHostingView<TickerStripContent<Content>>)?.rootView = hosted(context)
        view.apply(motion)
    }

    static func dismantleNSView(_ view: TickerStripView, coordinator: ()) { view.stop() }

    private func hosted(_ context: Context) -> TickerStripContent<Content> {
        TickerStripContent(environment: context.environment, content: content)
    }
}

/// The tape in its own hosting view, with the environment of the page around it.
struct TickerStripContent<Content: View>: View {
    let environment: EnvironmentValues
    let content: Content

    var body: some View { content.environment(\.self, environment) }
}

@MainActor final class TickerStripView: NSView {
    static let slideKey = "ticker-slide"
    let content: NSView
    /// The held place of the tape, or where it stood when the layer animation started.
    private(set) var leading = NSLayoutConstraint()
    /// `.ticker-mask`: the tiles fade in and out over the outer 4 % at each edge.
    private let fade = CAGradientLayer()
    private var motion: TickerMotion?

    init(content: NSView) {
        self.content = content
        super.init(frame: .zero)
        wantsLayer = true
        content.wantsLayer = true
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        leading = content.leadingAnchor.constraint(equalTo: leadingAnchor)
        NSLayoutConstraint.activate([leading, content.centerYAnchor.constraint(equalTo: centerYAnchor)])
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.locations = [0, 0.04, 0.96, 1]
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        layer?.masksToBounds = true
        layer?.mask = fade
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        CATransaction.commit()
    }

    /// A view that returns to a window has lost its animations.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, let motion else { return }
        self.motion = nil
        apply(motion)
    }

    func stop() {
        content.layer?.removeAnimation(forKey: Self.slideKey)
        motion = nil
    }

    func apply(_ next: TickerMotion, now: Date = Date()) {
        guard next != motion else { return }
        motion = next
        content.layer?.removeAnimation(forKey: Self.slideKey)
        let offset = next.offset(at: now)
        leading.constant = -offset
        guard next.startedAt != nil, next.width > 0, next.duration > 0, let layer = content.layer else { return }
        // The view keeps its place, so an open explanation stays where it was opened; the layer
        // moves from the start of the pass, `offset` to the right of it.
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = offset
        slide.toValue = offset - next.width
        slide.duration = next.duration
        slide.repeatCount = .infinity
        // Started that long ago, so the tape goes on from where it stood.
        slide.beginTime =
            layer.convertTime(CACurrentMediaTime(), from: nil)
            - next.time(at: now).truncatingRemainder(dividingBy: next.duration)
        slide.isRemovedOnCompletion = false
        slide.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        layer.add(slide, forKey: Self.slideKey)
    }
}
