import AppKit
import SwiftUI
import VisionNativeCore

/// A motion that the window server plays. SwiftUI steps an animation itself: for every frame the app lays the
/// page out and draws what moved again, which was a third to two thirds of the work of opening a page with
/// figures and charts.
enum LayerMotion: Equatable {
    /// A screen fades in and rises.
    case page
    /// A plot appears from the left, or grows up from its baseline.
    case sweep, grow
    /// A strip of the digits 0 to 9 rolls to one of them.
    case digit(Int)

    private var timing: (duration: Double, curve: BezierCurve) {
        switch self {
        case .page, .sweep: (VisionMotion.page, DesignTokens.Ease.outExpo)
        case .grow: (DesignTokens.Duration.normal, DesignTokens.Ease.outExpo)
        case .digit: (VisionMotion.reveal, DesignTokens.Ease.glide)
        }
    }

    /// How far each property starts from where SwiftUI has put the layer. Without an `old` motion the part has
    /// just appeared; only digits move again after that.
    private func starts(from old: LayerMotion?, size: CGSize) -> [(path: String, by: CGFloat)] {
        switch self {
        case .digit(let digit):
            var shown = 0
            if case .digit(let before)? = old { shown = before }
            return [("bounds.origin.y", CGFloat(shown - digit) * size.height / 10)]
        case .page:
            return old == nil ? [("opacity", -1), ("transform.translation.y", 14)] : []
        case .sweep:
            return old == nil ? [("bounds.size.width", -size.width)] : []
        case .grow:
            guard old == nil else { return [] }
            return [("bounds.size.height", -size.height), ("bounds.origin.y", size.height), ("position.y", size.height)]
        }
    }

    @MainActor fileprivate func play(on layer: CALayer, from old: LayerMotion?, size: CGSize) {
        for start in starts(from: old, size: size) {
            let animation = CABasicAnimation(keyPath: start.path)
            animation.fromValue = start.by
            animation.toValue = 0
            // Added to what the layer shows, so a figure that changes again while it rolls goes on from there.
            animation.isAdditive = true
            animation.duration = timing.duration
            animation.timingFunction = CAMediaTimingFunction(
                controlPoints: Float(timing.curve.x1), Float(timing.curve.y1), Float(timing.curve.x2), Float(timing.curve.y2))
            layer.add(animation, forKey: old == nil ? start.path : nil)
        }
    }
}

extension View {
    /// Plays `motion` on this view when it appears, and when the motion changes, while `isOn`. A clip or a mask goes
    /// outside it. `ImageRenderer` cannot draw it.
    func layerMotion(_ motion: LayerMotion, isOn: Bool = true) -> some View {
        // The group is one layer, and the view behind its content finds it.
        background(LayerMotionView(motion: motion, isOn: isOn)).compositingGroup()
    }
}

private struct LayerMotionView: NSViewRepresentable {
    let motion: LayerMotion
    let isOn: Bool

    func makeNSView(context: Context) -> MotionView { MotionView(motion, isOn: isOn) }

    func updateNSView(_ view: MotionView, context: Context) {
        view.isOn = isOn
        view.motion = motion
    }

    final class MotionView: NSView {
        var motion: LayerMotion { didSet { if motion != oldValue { play(from: oldValue) } } }
        var isOn: Bool
        private var hasAppeared = false

        init(_ motion: LayerMotion, isOn: Bool) {
            self.motion = motion
            self.isOn = isOn
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, !hasAppeared else { return }
            hasAppeared = true
            play(from: nil)
        }

        /// SwiftUI puts this view in a host of its own and the host in the group's view, which shows this view's
        /// bounds or, with a clip, less of them. If a later macOS does it in another way, the part appears without
        /// the motion.
        private func play(from old: LayerMotion?) {
            guard isOn, window != nil, let group = superview?.superview, let layer = group.layer,
                bounds.insetBy(dx: -1, dy: -1).contains(group.bounds)
            else { return }
            motion.play(on: layer, from: old, size: bounds.size)
        }
    }
}
