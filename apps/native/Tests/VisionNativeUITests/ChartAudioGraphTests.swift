import Accessibility
import Testing

@testable import VisionNativeUI

/// The graph VoiceOver plays for a chart (ADR-294).
struct ChartAudioGraphTests {
    private let graph = ChartAudioGraph(
        title: "Net worth", categories: ["Jan 2026", "Feb 2026", "Mar 2026"],
        series: [
            ChartAudioGraph.Series(
                name: "Total",
                points: [
                    ChartAudioGraph.Point(position: 0, value: 100, text: "€100"),
                    ChartAudioGraph.Point(position: 1, value: 250, text: "€250"),
                    ChartAudioGraph.Point(position: 2, value: 180, text: "€180"),
                ])
        ])

    @Test func positionsAndValuesSpeakTheChartsOwnWords() {
        #expect(graph.category(at: 1) == "Feb 2026")
        #expect(graph.category(at: 1.6) == "Mar 2026")
        #expect(graph.category(at: -3) == "Jan 2026" && graph.category(at: 9) == "Mar 2026")
        #expect(graph.category(at: .nan) == "")
        #expect(ChartAudioGraph.text(for: 190, in: graph.series[0].points) == "€180")
        #expect(ChartAudioGraph.text(for: 1, in: []) == "")
    }

    @Test func theAxesCoverTheData() {
        #expect(graph.valueRange == 100...250)
        let flat = ChartAudioGraph(
            title: "", categories: ["Jan"],
            series: [.init(name: "", points: [.init(position: 0, value: 5, text: "5")])])
        #expect(flat.valueRange == 4...6)
        #expect(ChartAudioGraph(title: "", categories: [], series: []).valueRange == 0...1)
    }

    @Test func theDescriptorCarriesEverySeriesAndSkipsGaps() throws {
        let gap = ChartAudioGraph(
            title: "Prices", summary: "Two lines", categories: ["Mon", "Tue"],
            series: [
                .init(name: "A", points: [.init(position: 0, value: 1, text: "1"), .init(position: 1, value: .nan, text: "")]),
                .init(name: "B", points: [.init(position: 1, value: 3, text: "3")]),
            ],
            isContinuous: false)
        let made = gap.makeChartDescriptor()
        #expect(made.title == "Prices" && made.summary == "Two lines")
        #expect(made.series.map(\.name) == ["A", "B"])
        #expect(made.series.map(\.dataPoints.count) == [1, 1])
        #expect(made.series.allSatisfy { !$0.isContinuous })
        let axis = try #require(made.yAxis)
        #expect(axis.range == 1...3 && axis.valueDescriptionProvider(2.9) == "3")
    }
}
