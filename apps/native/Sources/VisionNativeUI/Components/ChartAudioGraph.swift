import Accessibility
import SwiftUI
import VisionNativeCore

/// What VoiceOver plays for a chart (its Audio Graph), and the points it reads out: each series as
/// a tone that follows its values, with the chart's own words for periods and amounts.
///
/// Swift Charts makes one by itself, but Vision's charts place their points by position, so that
/// one says "0, 1, 2" where the axis says "Jan, Feb, Mar". The chart builder draws on a canvas and
/// had none.
nonisolated struct ChartAudioGraph: AXChartDescriptorRepresentable {
    struct Point: Equatable {
        /// The position along the x axis: an index into `categories`.
        let position: Int
        let value: Double
        /// The value as the chart writes it, so hidden balances stay hidden here too.
        let text: String
    }

    struct Series: Equatable {
        let name: String
        let points: [Point]
    }

    let title: String
    let summary: String?
    let categories: [String]
    let series: [Series]
    /// Lines and areas glide from point to point; bars and slices sound one by one.
    let isContinuous: Bool

    init(title: String, summary: String? = nil, categories: [String], series: [Series], isContinuous: Bool = true) {
        self.title = title
        self.summary = summary
        self.categories = categories
        self.series = series
        self.isContinuous = isContinuous
    }

    /// The lowest and highest value; a flat line gets some room, which the axis needs.
    var valueRange: ClosedRange<Double> {
        let values = series.flatMap { $0.points.map(\.value) }.filter(\.isFinite)
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        return low < high ? low...high : (low - 1)...(high + 1)
    }

    /// The words for a position on the x axis.
    func category(at position: Double) -> String {
        guard position.isFinite, !categories.isEmpty else { return "" }
        let index = Int(min(max(position.rounded(), 0), Double(categories.count - 1)))
        return categories[index]
    }

    /// The words for a value: those of the nearest point, so nothing is said that the chart does
    /// not show.
    static func text(for value: Double, in points: [Point]) -> String {
        points.min { abs($0.value - value) < abs($1.value - value) }?.text ?? ""
    }

    func makeChartDescriptor() -> AXChartDescriptor {
        let points = series.flatMap(\.points).filter { $0.value.isFinite }
        let axis = AXNumericDataAxisDescriptor(
            title: "", range: 0...Double(max(categories.count - 1, 1)), gridlinePositions: []
        ) { category(at: $0) }
        let values = AXNumericDataAxisDescriptor(title: "", range: valueRange, gridlinePositions: []) {
            Self.text(for: $0, in: points)
        }
        return AXChartDescriptor(
            title: title, summary: summary, xAxis: axis, yAxis: values, additionalAxes: [],
            series: series.map { line in
                AXDataSeriesDescriptor(
                    name: line.name, isContinuous: isContinuous,
                    dataPoints: line.points.filter { $0.value.isFinite }.map {
                        AXDataPoint(x: Double($0.position), y: $0.value)
                    })
            })
    }
}

extension View {
    /// Gives the chart its Audio Graph. The graph is only built while VoiceOver runs.
    func chartAudioGraph(_ graph: @escaping () -> ChartAudioGraph) -> some View {
        modifier(ChartAudioGraphModifier(graph: graph))
    }
}

private struct ChartAudioGraphModifier: ViewModifier {
    let graph: () -> ChartAudioGraph
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    func body(content: Content) -> some View {
        if voiceOver { content.accessibilityChartDescriptor(graph()) } else { content }
    }
}
