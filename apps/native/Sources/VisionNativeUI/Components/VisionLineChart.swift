import Charts
import SwiftUI

/// The domains of a plot, which place what is drawn over it. Points are in their units.
struct ChartPlane {
    let x: ClosedRange<Double>
    let y: ClosedRange<Double>

    init(x: ClosedRange<Double>, y: ClosedRange<Double>) {
        self.x = x
        self.y = y
    }

    /// For a chart over dates. The x of a point is then its `timeIntervalSince1970`.
    init(dates: ClosedRange<Date>, y: ClosedRange<Double>) {
        self.init(x: dates.lowerBound.timeIntervalSince1970...dates.upperBound.timeIntervalSince1970, y: y)
    }

    /// The scale that Swift Charts gives these dates.
    static func span(_ times: [Date]) -> ClosedRange<Date> {
        let first = times.min() ?? .distantPast
        return first...(times.max() ?? first)
    }

    /// In the unit square of the plot, which a new size only stretches.
    private func placed(_ points: [CGPoint]) -> [CGPoint] {
        let width = x.upperBound - x.lowerBound
        let height = y.upperBound - y.lowerBound
        guard width > 0, height > 0 else { return [] }
        return points.map { CGPoint(x: ($0.x - x.lowerBound) / width, y: (y.upperBound - $0.y) / height) }
    }

    func line(_ points: [CGPoint], color: Color, stroke: StrokeStyle) -> ChartDrawing {
        ChartDrawing(path: ChartCurve.line(placed(points)), style: AnyShapeStyle(color), stroke: stroke)
    }

    /// The area between a line and the bottom of the plot.
    func area(_ points: [CGPoint], fill: some ShapeStyle) -> ChartDrawing {
        ChartDrawing(path: ChartCurve.area(placed(points), baseline: 1), style: AnyShapeStyle(fill), stroke: nil)
    }

    /// The area between two lines.
    func band(from lower: [CGPoint], to upper: [CGPoint], fill: some ShapeStyle) -> ChartDrawing {
        ChartDrawing(
            path: ChartCurve.band(from: placed(lower), to: placed(upper)), style: AnyShapeStyle(fill), stroke: nil)
    }

    /// A level line across the plot.
    func rule(at value: Double, color: Color, stroke: StrokeStyle) -> ChartDrawing {
        line([CGPoint(x: x.lowerBound, y: value), CGPoint(x: x.upperBound, y: value)], color: color, stroke: stroke)
    }
}

/// A line, an area or a band of a `VisionLineChart`, made by its `ChartPlane`.
struct ChartDrawing {
    fileprivate let path: Path
    fileprivate let style: AnyShapeStyle
    /// nil: the path is filled.
    fileprivate let stroke: StrokeStyle?
}

/// A chart that draws its lines itself, as one picture over the plot; the axes, the scales, bars
/// and stacked areas are Swift Charts'. Charts lays out every point of a line again for each new
/// width: 48 ms for the net worth chart, where stretching the paths leaves 9 ms for the whole
/// chart (ADR-313). `ChartCurve` is the curve of `.interpolationMethod(.monotone)`.
struct VisionLineChart<Marks: ChartContent>: View {
    /// The first one lowest.
    let drawings: [ChartDrawing]
    /// What `marks` builds stands over the lines and not under them.
    var marksOnTop = false
    /// The entrance of the plot; nil for none.
    var entrance: LayerMotion?
    /// What Swift Charts draws. It is asked for the lines too while VoiceOver runs, which reads a
    /// chart mark by mark.
    @ChartContentBuilder let marks: (_ withLines: Bool) -> Marks
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        Chart { marks(voiceOver) }
            .chartEntrance(entrance, drawings: voiceOver ? [] : drawings, marksOnTop: marksOnTop)
    }
}

/// The drawings of a `VisionLineChart` in the size of its plot.
struct ChartPicture: View {
    let drawings: [ChartDrawing]

    var body: some View {
        Canvas { context, size in
            let plot = CGAffineTransform(scaleX: size.width, y: size.height)
            for drawing in drawings {
                let path = drawing.path.applying(plot)
                if let stroke = drawing.stroke {
                    context.stroke(path, with: .style(drawing.style), style: stroke)
                } else {
                    context.fill(path, with: .style(drawing.style))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
