import AppKit
import Charts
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

    private nonisolated struct Point: Sendable {
        let x: Double
        let low: Double
        let y: Double
    }

    /// The app draws the lines of a chart itself, because Swift Charts lays out each point again for every
    /// width. They must stand and look as Swift Charts draws them, also after a macOS update.
    @Test func linesOverAPlotLookAsSwiftChartsDrawsThem() throws {
        func picture(_ chart: some View) throws -> [UInt8] {
            let renderer = ImageRenderer(
                content: chart.chartXScale(domain: -1...12).chartYScale(domain: -40...60)
                    .frame(width: 420, height: 240).background(.white).environment(\.colorScheme, .light))
            renderer.scale = 2
            let image = try #require(renderer.cgImage)
            var bytes = [UInt8](repeating: 0, count: image.width * image.height)
            let context = try #require(
                CGContext(
                    data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return bytes
        }
        func apart(_ first: [UInt8], _ second: [UInt8]) -> Int {
            zip(first, second).count { abs(Int($0) - Int($1)) > 16 }
        }
        let heights: [Double] = [3, 30, 12, 12, -25, -20, 44, 41, 18, 52, 7]
        let points = heights.enumerated().map { Point(x: Double($0), low: $1 / 2 - 10, y: $1) }
        let line = points.map { CGPoint(x: $0.x, y: $0.y) }
        let fill = ChartFill.areaGradient(.blue)
        let stroke = StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: [12, 6])
        let plane = ChartPlane(x: -1...12, y: -40...60)
        let drawn = try picture(
            VisionLineChart(drawings: [
                plane.area(line, fill: fill),
                plane.band(from: points.map { CGPoint(x: $0.x, y: $0.low) }, to: line, fill: .green.opacity(0.3)),
                plane.line(line, color: .black, stroke: stroke), plane.rule(at: 0, color: .red, stroke: StrokeStyle(lineWidth: 1)),
            ]) { _ in RectangleMark(x: .value("x", 11.0), yStart: .value("y", 0.0), yEnd: .value("y", 20.0), width: 8) })
        let marks = try picture(
            Chart {
                RectangleMark(x: .value("x", 11.0), yStart: .value("y", 0.0), yEnd: .value("y", 20.0), width: 8)
                // Each with a series of its own: Swift Charts joins areas and lines that have none.
                ForEach(points, id: \.x) { point in
                    AreaMark(
                        x: .value("x", point.x), yStart: .value("y", -40.0), yEnd: .value("y", point.y), series: .value("part", "area"))
                }
                .foregroundStyle(fill).interpolationMethod(.monotone)
                ForEach(points, id: \.x) { point in
                    AreaMark(
                        x: .value("x", point.x), yStart: .value("y", point.low), yEnd: .value("y", point.y), series: .value("part", "band"))
                }
                .foregroundStyle(.green.opacity(0.3)).interpolationMethod(.monotone)
                ForEach(points, id: \.x) { point in
                    LineMark(x: .value("x", point.x), y: .value("y", point.y), series: .value("part", "line"))
                }
                .foregroundStyle(.black).lineStyle(stroke).interpolationMethod(.monotone)
                RuleMark(y: .value("y", 0.0)).foregroundStyle(.red).lineStyle(StrokeStyle(lineWidth: 1))
            })
        let without = try picture(VisionLineChart(drawings: []) { _ in RuleMark(y: .value("y", 0.0)) })
        #expect(apart(without, marks) > 5_000)
        // A shade at the edges may differ. The thin rule alone, missing or a pixel off, is about 1,500 pixels.
        #expect(apart(drawn, marks) < 500)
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
