import AppKit
import SwiftUI
import Testing
import VisionNativeCore

@testable import VisionNativeUI

/// Behaviour differences from the web app found by the 2026-11-22 Swift vs React audit.
@MainActor
@Suite("Chart and motion behaviour parity")
struct ChartBehaviourParityTests {
    private func volumes(_ values: [Decimal]) -> MarketVolumeBars {
        let inputs = values.enumerated().map { offset, volume in
            ChartLinePlot.Input(time: Decimal(offset * 60_000), close: 1, volume: volume)
        }
        return MarketVolumeBars(
            bars: ChartLinePlot(points: inputs).bars, count: inputs.count, color: .gray, label: "Volume",
            onHover: { _ in })
    }

    /// Finding 4: a refresh that changes only a middle volume must redraw that bar.
    @Test func volumeBarsRedrawWhenOnlyAMiddleVolumeChanges() {
        #expect(volumes([10, 20, 30]) == volumes([10, 20, 30]))
        #expect(volumes([10, 20, 30]) != volumes([10, 25, 30]))
    }

    /// Finding 5: two points at the same X far apart vertically are each found under the pointer,
    /// and empty plot space reads nothing.
    @Test func scatterHitTestUsesBothCoordinatesAndTheSeries() {
        let marks = [
            AnalysisScatterHit.Mark(row: 0, series: 0, center: CGPoint(x: 100, y: 40)),
            AnalysisScatterHit.Mark(row: 1, series: 0, center: CGPoint(x: 100, y: 200)),
            AnalysisScatterHit.Mark(row: 1, series: 1, center: CGPoint(x: 100, y: 120)),
        ]
        let radius = AnalysisScatterHit.radius
        #expect(AnalysisScatterHit.nearest(to: CGPoint(x: 101, y: 42), marks: marks, radius: radius) == marks[0])
        #expect(AnalysisScatterHit.nearest(to: CGPoint(x: 99, y: 198), marks: marks, radius: radius) == marks[1])
        #expect(AnalysisScatterHit.nearest(to: CGPoint(x: 100, y: 121), marks: marks, radius: radius) == marks[2])
        #expect(AnalysisScatterHit.nearest(to: CGPoint(x: 100, y: 80), marks: marks, radius: radius) == nil)
    }

    /// Finding 17, and the other opening animations: the window server moves the part, which already stands where
    /// it belongs, so nothing can leave it hidden. Under Reduce Motion it is simply there.
    @Test(arguments: [LayerMotion.page, .sweep, .grow, .digit(4)], [true, false])
    func aPartStandsInPlaceWhileItsLayerMoves(_ motion: LayerMotion, _ isOn: Bool) throws {
        try NativeAppKitTestApplication.prepare()
        let part = Color.red.frame(width: 60, height: 100).layerMotion(motion, isOn: isOn)
        let host = NSHostingView(rootView: VStack { Color.blue; part }.frame(width: 200, height: 300))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 300), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        let animations = animations(in: try #require(host.layer))
        #expect(animations.isEmpty != isOn)
        for (layer, animation) in animations {
            #expect(layer.bounds.size == CGSize(width: 60, height: 100) && layer.opacity == 1)
            #expect(animation.isAdditive && animation.toValue as? CGFloat == 0)
            if case .digit = motion { #expect(animation.fromValue as? CGFloat == -40) }
        }
    }

    private func animations(in layer: CALayer) -> [(CALayer, CABasicAnimation)] {
        (layer.animationKeys() ?? []).compactMap { layer.animation(forKey: $0) as? CABasicAnimation }.map { (layer, $0) }
            + (layer.sublayers ?? []).flatMap(animations(in:))
    }
}
