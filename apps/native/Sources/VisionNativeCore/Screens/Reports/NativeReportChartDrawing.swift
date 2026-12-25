import CoreGraphics
import Foundation

/// The report's charts, drawn on a canvas 500 wide that the page scales to its own width.
struct NativeReportChartDrawing {
    static let width = 500.0
    private static let side = 10.0
    /// Under the plot: the labels.
    private static let foot = 28.0

    let writer: NativeReportWriter
    let measuring: any NativeReportTextMeasuring

    /// A horizontal bar per item, its label before it and its amount after it.
    func bars(_ bars: [NativeReportBar]) -> (marks: [NativeReportMark], height: Double) {
        let rowHeight = 24.0
        let barHeight = 14.0
        let labelWidth = 160.0
        let style = NativeReportTextStyle(size: 10)
        let amounts = bars.map { writer.text($0.amount) }
        let area = Self.width - labelWidth - 6 - max(64, amounts.map { measuring.width($0, style) }.max() ?? 0)
        let largest = max(bars.map { abs($0.value) }.max() ?? 0, 1)
        var marks: [NativeReportMark] = []
        for (index, bar) in bars.enumerated() {
            let y = 4 + Double(index) * rowHeight
            let length = max(2, abs(bar.value) / largest * area)
            let label = measuring.lines(writer.text(bar.label), style, width: labelWidth - 8, limit: 1).first ?? ""
            marks.append(line(label, style, .text, x: labelWidth - 4, y: y + barHeight - 2, .right))
            marks.append(
                .box(
                    CGRect(x: labelWidth, y: y, width: length, height: barHeight),
                    NativeReportShade(.chart(index), opacity: 0.8), radius: 3))
            marks.append(line(amounts[index], style, .muted, x: labelWidth + length + 6, y: y + barHeight - 2, .left))
        }
        return (marks, Double(bars.count) * rowHeight + 8)
    }

    func chart(_ chart: NativeReportChart) -> (marks: [NativeReportMark], height: Double) {
        switch chart.kind {
        case .columns: return (columns(chart), 160)
        case .lines: return (lines(chart), 180)
        }
    }

    private func columns(_ chart: NativeReportChart) -> [NativeReportMark] {
        let head = 18.0
        let plot = 160 - head - Self.foot
        let baseline = head + plot
        let span = Self.width - 2 * Self.side
        let count = chart.labels.count
        let largest = largest(of: chart)
        let group = span / Double(max(count, 1))
        let width = max(3, min(14, (group - 6) / Double(chart.series.count)))
        var marks = legend(chart, gap: 10) + [axis(baseline)]
        for index in 0..<count {
            let middle = Self.side + (Double(index) + 0.5) * group
            var x = middle - (Double(chart.series.count) * (width + 1) - 1) / 2
            for series in chart.series where series.values.indices.contains(index) {
                let height = max(1, abs(series.values[index]) / largest * plot)
                marks.append(
                    .box(
                        CGRect(x: x, y: baseline - height, width: width, height: height),
                        NativeReportShade(series.ink, opacity: 0.85), radius: min(2, height / 2)))
                x += width + 1
            }
            marks += axisLabel(chart, index, x: middle, height: 160)
        }
        return marks
    }

    private func lines(_ chart: NativeReportChart) -> [NativeReportMark] {
        let head = 18.0
        let plot = 180 - head - Self.foot
        let baseline = head + plot
        let largest = largest(of: chart)
        let step = (Self.width - 2 * Self.side) / Double(max(chart.labels.count - 1, 1))
        var marks = legend(chart, gap: 20) + [axis(baseline)]
        for series in chart.series {
            let points = series.values.enumerated().map { index, value in
                CGPoint(x: Self.side + Double(index) * step, y: baseline - value / largest * plot)
            }
            marks.append(.path(points, NativeReportShade(series.ink), width: 2))
            marks += points.map { .dot($0, NativeReportShade(series.ink), radius: 2.5) }
        }
        for index in chart.labels.indices {
            marks += axisLabel(chart, index, x: Self.side + Double(index) * step, height: 180)
        }
        return marks
    }

    private func largest(of chart: NativeReportChart) -> Double {
        max(chart.series.flatMap(\.values).map { abs($0) }.max() ?? 0, 1)
    }

    /// Every second or third label once they would run into each other.
    private func axisLabel(_ chart: NativeReportChart, _ index: Int, x: Double, height: Double) -> [NativeReportMark] {
        let count = chart.labels.count
        guard index.isMultiple(of: count > 12 ? 3 : count > 6 ? 2 : 1) else { return [] }
        return [line(writer.text(chart.labels[index]), NativeReportTextStyle(size: 8.5), .muted, x: x, y: height - 6, .middle)]
    }

    private func axis(_ y: Double) -> NativeReportMark {
        .path([CGPoint(x: Self.side, y: y), CGPoint(x: Self.width - Self.side, y: y)], NativeReportShade(.border), width: 1)
    }

    private func legend(_ chart: NativeReportChart, gap: Double) -> [NativeReportMark] {
        let style = NativeReportTextStyle(size: 8)
        var marks: [NativeReportMark] = []
        var x = Self.side
        for series in chart.series {
            let label = writer.text(series.label)
            let shade = NativeReportShade(series.ink)
            switch chart.kind {
            case .columns: marks.append(.box(CGRect(x: x, y: 4, width: 8, height: 8), shade, radius: 2))
            case .lines: marks.append(.path([CGPoint(x: x, y: 8), CGPoint(x: x + 16, y: 8)], shade, width: 2))
            }
            marks.append(line(label, style, .muted, x: x + gap, y: 11, .left))
            x += gap + measuring.width(label, style) + 14
        }
        return marks
    }

    private func line(
        _ text: String, _ style: NativeReportTextStyle, _ ink: NativeReportInk, x: Double, y: Double,
        _ side: NativeReportLine.Side
    ) -> NativeReportMark {
        .text(NativeReportLine(text: text, style: style, shade: NativeReportShade(ink), x: x, baseline: y, side: side))
    }
}
