import AppKit
import SwiftUI
import VisionNativeCore

nonisolated struct ResearchChartBuilderMark: Identifiable, Equatable {
    let id: String
    let label: String
    let kind: ResearchChartSeriesKind
    let axis: ResearchChartAxis
    let color: Color
    var dashed = false
    /// What tells a line apart besides its colour, while macOS asks for it.
    var pattern: ChartPattern?
    var width: CGFloat = 1.5
    var opacity: Double = 0.18
    /// The one security's price: it leads the range-compare readout and tints its band.
    var primary = false
}
struct ResearchChartBuilderChart: View {
    let rows: [AnalysisRow]
    let marks: [ResearchChartBuilderMark]
    let logLeft: Bool
    let rebased: Bool
    let oscillator: ResearchChartOscillator?
    let shell: NativeShellModel
    @State private var selected: Int?
    /// Range compare on the price chart (`scrubbable`); the oscillator only highlights.
    @State private var scrub = ChartScrub()
    @State private var geometryCache = ResearchChartBuilderGeometryCache()
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme
    private var hasRight: Bool { marks.contains { $0.axis == .right } }
    private var references: [Double] { oscillator == .rsi ? [70, 30] : oscillator == .macd ? [0] : [] }
    private var height: CGFloat { oscillator == nil ? 400 : 160 }
    var body: some View {
        let settings = shell.settings
        let labelColor = theme.secondaryLabel
        let gridColor = theme.border.opacity(0.35)
        let showsRight = hasRight
        let referenceLines = references
        let kind = oscillator
        let isRebased = rebased
        let cursor = scrub.range == nil ? selected : nil
        // The axes and times only change with the rows and marks, not with the pointer.
        let geometryNow = geometryCache.snapshot(
            rows: rows, marks: marks, logLeft: logLeft, oscillator: oscillator, references: referenceLines)
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                let left = geometryNow.left
                let right = geometryNow.right
                // The gutters fit the widest tick label (a fixed 58 pt cut `1,234,567,890`).
                let leftGutter = ResearchChartBuilderGutter.width(
                    (0...4).map {
                        ResearchChartBuilderChartText.tick(
                            left.tick(Double($0) / 4), left: true, rebased: isRebased, oscillator: kind, settings: settings)
                    })
                let rightGutter =
                    showsRight
                    ? ResearchChartBuilderGutter.width(
                        (0...4).map {
                            ResearchChartBuilderChartText.tick(
                                right.tick(Double($0) / 4), left: false, rebased: isRebased, oscillator: kind,
                                settings: settings)
                        }) : 14
                let plot = CGRect(
                    x: leftGutter, y: 12, width: max(1, geometry.size.width - leftGutter - rightGutter),
                    height: max(1, geometry.size.height - 48))
                ZStack(alignment: .topLeading) {
                    ResearchChartBuilderMarkLayer(
                        rows: rows, marks: marks, left: left, right: right, plot: plot, gain: theme.gain,
                        loss: theme.loss
                    )
                    .equatable()
                    Canvas { context, _ in
                        for position in 0...4 {
                            let fraction = Double(position) / 4
                            let y = plot.maxY - CGFloat(fraction) * plot.height
                            var grid = Path()
                            grid.move(to: CGPoint(x: plot.minX, y: y))
                            grid.addLine(to: CGPoint(x: plot.maxX, y: y))
                            context.stroke(
                                grid, with: .color(gridColor),
                                style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                            context.draw(
                                Text(
                                    ResearchChartBuilderChartText.tick(
                                        left.tick(fraction), left: true, rebased: isRebased, oscillator: kind,
                                        settings: settings)
                                ).font(.caption2).foregroundColor(
                                    labelColor), at: CGPoint(x: plot.minX - 7, y: y), anchor: .trailing)
                            if showsRight {
                                context.draw(
                                    Text(
                                        ResearchChartBuilderChartText.tick(
                                            right.tick(fraction), left: false, rebased: isRebased, oscillator: kind,
                                            settings: settings)
                                    ).font(.caption2).foregroundColor(
                                        labelColor), at: CGPoint(x: plot.maxX + 7, y: y), anchor: .leading)
                            }
                        }
                        for reference in referenceLines {
                            if let fraction = left.fraction(reference) {
                                let y = plot.maxY - CGFloat(fraction) * plot.height
                                var line = Path()
                                line.move(to: CGPoint(x: plot.minX, y: y))
                                line.addLine(to: CGPoint(x: plot.maxX, y: y))
                                context.stroke(
                                    line, with: .color(labelColor.opacity(0.6)),
                                    style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                                if kind == .rsi {
                                    context.draw(
                                        Text(String(Int(reference))).font(.caption2).foregroundColor(
                                            labelColor), at: CGPoint(x: plot.maxX - 4, y: y - 6),
                                        anchor: .trailing)
                                }
                            }
                        }
                        let count = max(2, Int(plot.width / 90))
                        if let first = time(rows.first), let last = time(rows.last) {
                            for index in 0..<count {
                                let fraction = Double(index) / Double(count - 1)
                                let milliseconds = first + (last - first) * fraction
                                let date = Date(timeIntervalSince1970: milliseconds / 1000)
                                context.draw(
                                    Text(
                                        VisionFormat.appDate(
                                            date, format: settings.dateFormat, timeZone: .current)
                                    ).font(.caption2).foregroundColor(labelColor),
                                    at: CGPoint(x: plot.minX + CGFloat(fraction) * plot.width, y: plot.maxY + 20))
                            }
                        }
                        if let cursor, rows.indices.contains(cursor), let x = xPosition(rows[cursor], plot: plot) {
                            var line = Path()
                            line.move(to: CGPoint(x: x, y: plot.minY))
                            line.addLine(to: CGPoint(x: x, y: plot.maxY))
                            context.stroke(
                                line, with: .color(labelColor.opacity(0.5)),
                                style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        }
                    }.allowsHitTesting(false).accessibilityHidden(true)
                    ChartRangeCompareLayer(
                        scrub: $scrub, plot: plot,
                        view: oscillator == nil
                            ? ChartScrubView(scrub, count: rows.count, series: geometryNow.scrubSeries) : nil,
                        indexAt: { nearest($0, plot: plot, times: geometryNow.times) },
                        xOf: { index in
                            rows.indices.contains(index) ? xPosition(rows[index], plot: plot).map { $0 - plot.minX } : nil
                        },
                        yOf: { row, value in
                            let axis = marks.first { $0.id == row.key }?.axis == .right ? right : left
                            return axis.fraction(value).map { plot.height - CGFloat($0) * plot.height }
                        },
                        colorOf: { key in marks.first { $0.id == key }?.color ?? theme.primary },
                        titleOf: { index in
                            guard rows.indices.contains(index), let milliseconds = rows[index]["time"]?.decimalValue
                            else { return "" }
                            return VisionFormat.appDate(
                                ResearchMarketDisplay.date(milliseconds), format: settings.dateFormat, timeZone: .current)
                        },
                        deltaOf: { row in
                            ChartScrubDelta.text(
                                start: row.start, end: row.end, formatValue: { value($0) },
                                formatPercent: {
                                    VisionFormat.percent(Decimal($0), digits: 1, locale: settings.numberFormat.locale)
                                })
                        },
                        onHover: { index in if selected != index { selected = index } },
                        onPress: { focused = true },
                        scrubbable: oscillator == nil)
                    // The web chart's active dots on each line and its floating `ChartTooltip`, so
                    // the controls under the chart never move while the pointer explores it.
                    if let cursor, rows.indices.contains(cursor), let x = xPosition(rows[cursor], plot: plot) {
                        let row = rows[cursor]
                        let rings = marks.compactMap { mark -> ChartHoverRing? in
                            guard mark.kind == .line || mark.kind == .area,
                                let value = row[mark.id]?.decimalValue,
                                let fraction = (mark.axis == .right ? right : left).fraction(
                                    NSDecimalNumber(decimal: value).doubleValue)
                            else { return nil }
                            return ChartHoverRing(
                                id: mark.id, point: CGPoint(x: x, y: plot.maxY - CGFloat(fraction) * plot.height),
                                color: mark.color)
                        }
                        ChartHoverRings(rings: rings)
                        ChartHoverTooltip(
                            title: tooltipTitle(row), items: tooltipItems(row),
                            anchor: CGPoint(x: x, y: rings.map(\.point.y).min() ?? plot.minY),
                            bounds: geometry.size)
                    }
                }
            }.frame(height: height).focusable().focused($focused).chartFocusRing(focused)
                .onKeyPress(phases: .down) { press in
                    if oscillator != nil, press.modifiers.contains(.shift) { return .ignored }
                    let result = ChartKeyboard.handle(press, scrub: &scrub, selected: &selected, count: rows.count)
                    // The tooltip is not where VoiceOver is: speak the row the keys moved to.
                    if case .handled = result, let selected, rows.indices.contains(selected) {
                        AccessibilityNotification.Announcement(spokenRow(rows[selected])).post()
                    }
                    return result
                }
                .onChange(of: focused) { _, value in
                    if !value {
                        selected = nil
                        scrub.clear()
                    }
                }
                .onChange(of: rows) { _, _ in selected = nil }
                .onChange(of: geometryNow.timeline, initial: true) { _, timeline in scrub.sync(timeline: timeline) }
                .accessibilityLabel(
                    shell.strings.t(oscillator == nil ? "research.builder.chartHelp" : "research.builder.oscillator"))
                // The web draws the price as a `ComposedChart` and the oscillator as a `LineChart`.
                .chartAccessibilitySummary { strings in
                    ChartAccessibility.series(
                        strings, kind: oscillator == nil ? .composed : .line, categoryCount: rows.count,
                        seriesLabels: marks.map(\.label))
                }
                .chartAudioGraph { audioGraph }
        }
        .chartImageActions(title: shell.strings.t(.researchBuilderTitle))
    }
    private func time(_ row: AnalysisRow?) -> Double? {
        row?["time"]?.decimalValue.map { NSDecimalNumber(decimal: $0).doubleValue }
    }
    private func xPosition(_ row: AnalysisRow, plot: CGRect) -> CGFloat? {
        guard let value = time(row), let first = time(rows.first), let last = time(rows.last) else { return nil }
        return plot.minX + CGFloat(last == first ? 0.5 : (value - first) / (last - first)) * plot.width
    }
    private func nearest(_ localX: CGFloat, plot: CGRect, times: [Double]) -> Int? {
        guard let first = time(rows.first), let last = time(rows.last) else { return nil }
        let target = first + Double(min(max(localX / plot.width, 0), 1)) * (last - first)
        return times.indices.min { abs(times[$0] - target) < abs(times[$1] - target) }
    }
    /// The tooltip's number: up to two fraction digits in the number-format locale.
    private func value(_ number: Double) -> String {
        Decimal(number).formatted(
            Decimal.FormatStyle(locale: shell.settings.numberFormat.locale).precision(.fractionLength(0...2)))
    }
    /// The selected row as one sentence: its date, then each series and value.
    private func spokenRow(_ row: AnalysisRow) -> String {
        ([tooltipTitle(row)].compactMap { $0 } + tooltipItems(row).map { "\($0.label) \($0.value)" })
            .joined(separator: ", ")
    }
    /// The canvas draws the marks, so this is the chart's only sound.
    private var audioGraph: ChartAudioGraph {
        ChartAudioGraph(
            title: shell.strings.t(.researchBuilderTitle), categories: rows.map { tooltipTitle($0) ?? "" },
            series: marks.map { mark in
                ChartAudioGraph.Series(
                    name: mark.label,
                    points: rows.enumerated().compactMap { position, row in
                        guard let number = row[mark.id]?.decimalValue else { return nil }
                        let plotted = NSDecimalNumber(decimal: number).doubleValue
                        return ChartAudioGraph.Point(position: position, value: plotted, text: value(plotted))
                    })
            })
    }
    private func tooltipTitle(_ row: AnalysisRow) -> String? {
        row["time"]?.decimalValue.map {
            VisionFormat.appDate(
                ResearchMarketDisplay.date($0), format: shell.settings.dateFormat, timeZone: .current)
        }
    }
    private func tooltipItems(_ row: AnalysisRow) -> [ChartTooltipItem] {
        marks.compactMap { mark in
            guard let value = row[mark.id]?.decimalValue else { return nil }
            return ChartTooltipItem(
                id: mark.id, label: mark.label,
                value: oscillator == nil
                    ? value.formatted(
                        Decimal.FormatStyle(locale: shell.settings.numberFormat.locale).precision(
                            .fractionLength(0...2))) : ResearchCompareStyle.fixed(value, digits: 2, locale: shell.settings.numberFormat.locale),
                color: mark.color)
        }
    }
}

/// Server OHLC, rebased prices, and indicator values enter here unchanged; the layer only draws marks.
private struct ResearchChartBuilderMarkLayer: View, Equatable {
    let rows: [AnalysisRow]
    let marks: [ResearchChartBuilderMark]
    let left: ResearchChartBuilderAxisGeometry
    let right: ResearchChartBuilderAxisGeometry
    let plot: CGRect
    let gain: Color
    let loss: Color

    /// What the layer draws; the pointer moving over the chart leaves all of it unchanged.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.plot == rhs.plot && lhs.left == rhs.left && lhs.right == rhs.right && lhs.gain == rhs.gain
            && lhs.loss == rhs.loss && lhs.marks == rhs.marks && lhs.rows == rhs.rows
    }

    var body: some View {
        Canvas { context, _ in
            context.clip(to: Path(plot))
            let first = time(rows.first) ?? 0
            let last = time(rows.last) ?? 1
            let barWidth = max(1, plot.width / CGFloat(max(1, rows.count)) * 0.6)
            func x(_ row: AnalysisRow) -> CGFloat {
                plot.minX + CGFloat(last == first ? 0.5 : ((time(row) ?? first) - first) / (last - first)) * plot.width
            }
            func y(_ value: Decimal?, _ axis: ResearchChartBuilderAxisGeometry) -> CGFloat? {
                value.flatMap { axis.fraction(NSDecimalNumber(decimal: $0).doubleValue) }.map {
                    plot.maxY - CGFloat($0) * plot.height
                }
            }
            for mark in marks.filter({ $0.kind == .bar }) {
                let axis = mark.axis == .right ? right : left
                let baseline =
                    axis.fraction(max(0, axis.lower)).map { plot.maxY - CGFloat($0) * plot.height } ?? plot.maxY
                for row in rows {
                    if let value = y(row[mark.id]?.decimalValue, axis) {
                        context.fill(
                            Path(
                                CGRect(
                                    x: x(row) - barWidth / 2, y: min(value, baseline), width: barWidth,
                                    height: abs(baseline - value))), with: .color(mark.color.opacity(mark.opacity)))
                    }
                }
            }
            for mark in marks.filter({ $0.kind == .area }) {
                let axis = mark.axis == .right ? right : left
                for segment in segments(mark.id, axis: axis, x: x, y: y) {
                    guard let start = segment.first, let end = segment.last else { continue }
                    let curve = path(segment)
                    var area = curve
                    area.addLine(to: CGPoint(x: end.x, y: plot.maxY))
                    area.addLine(to: CGPoint(x: start.x, y: plot.maxY))
                    area.closeSubpath()
                    context.fill(area, with: .color(mark.color.opacity(mark.opacity)))
                    context.stroke(curve, with: .color(mark.color), lineWidth: mark.width)
                }
            }
            for mark in marks.filter({ $0.kind == .candlestick }) {
                let axis = mark.axis == .right ? right : left
                for row in rows {
                    guard let open = row[mark.id + "_o"]?.decimalValue, let close = row[mark.id]?.decimalValue,
                        let high = y(row[mark.id + "_h"]?.decimalValue, axis),
                        let low = y(row[mark.id + "_l"]?.decimalValue, axis),
                        let o = y(open, axis), let c = y(close, axis)
                    else { continue }
                    let color = close >= open ? gain : loss
                    let center = x(row)
                    var wick = Path()
                    wick.move(to: CGPoint(x: center, y: high))
                    wick.addLine(to: CGPoint(x: center, y: low))
                    context.stroke(wick, with: .color(color), lineWidth: 1)
                    context.fill(
                        Path(
                            CGRect(x: center - barWidth / 2, y: min(o, c), width: barWidth, height: max(1, abs(o - c)))),
                        with: .color(color))
                }
            }
            // A line bridges the rows its series has no value on, so a monthly series beside a
            // daily one stays a line, and a lone point still shows (Astra report 1, finding 60).
            for mark in marks.filter({ $0.kind == .line }) {
                let axis = mark.axis == .right ? right : left
                for segment in segments(mark.id, axis: axis, x: x, y: y, bridging: true) {
                    if segment.count == 1, let point = segment.first {
                        let radius = max(mark.width, 1.5)
                        let dot = CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: dot), with: .color(mark.color))
                        continue
                    }
                    context.stroke(
                        path(segment), with: .color(mark.color),
                        style: StrokeStyle(lineWidth: mark.width, dash: mark.dashed ? [4, 4] : mark.pattern?.dash ?? []))
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
    private nonisolated func time(_ row: AnalysisRow?) -> Double? {
        row?["time"]?.decimalValue.map { NSDecimalNumber(decimal: $0).doubleValue }
    }
    private func segments(
        _ key: String, axis: ResearchChartBuilderAxisGeometry, x: (AnalysisRow) -> CGFloat,
        y: (Decimal?, ResearchChartBuilderAxisGeometry) -> CGFloat?, bridging: Bool = false
    ) -> [[CGPoint]] {
        var result: [[CGPoint]] = []
        var points: [CGPoint] = []
        for row in rows {
            if let position = y(row[key]?.decimalValue, axis) {
                points.append(CGPoint(x: x(row), y: position))
            } else if !bridging, !points.isEmpty {
                result.append(points)
                points = []
            }
        }
        if !points.isEmpty { result.append(points) }
        return result
    }
    private func path(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count > 2 {
            for segment in ResearchChartBuilderCurveGeometry.segments(points) {
                path.addCurve(to: segment.end, control1: segment.firstControl, control2: segment.secondControl)
            }
        } else {
            for point in points.dropFirst() { path.addLine(to: point) }
        }
        return path
    }
}

/// The width of an axis gutter: the widest tick label at `.caption2` plus its 7 pt gap and a
/// margin, never under the 58 pt the chart used before.
enum ResearchChartBuilderGutter {
    static let minimum: CGFloat = 58
    static func width(_ labels: [String]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption2).pointSize)
        let widest = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return max(minimum, ceil(widest) + 14)
    }
}

private enum ResearchChartBuilderChartText {
    static func tick(_ value: Double, left: Bool, rebased: Bool, oscillator: ResearchChartOscillator?, settings: NativeAppSettings)
        -> String
    {
        if oscillator != nil { return ResearchCompareStyle.fixed(
            Decimal(value), digits: oscillator == .rsi ? 0 : 2, locale: settings.numberFormat.locale) }
        return Decimal(value).formatted(
            Decimal.FormatStyle(locale: settings.numberFormat.locale).precision(
                .fractionLength(0...(left && rebased ? 0 : 3))))
    }
}

/// The chart's axis geometry and row times, kept while the rows and marks are the ones they were
/// built from. Equal row arrays compare in O(1) while they share a buffer.
final class ResearchChartBuilderGeometryCache {
    struct Snapshot {
        let left: ResearchChartBuilderAxisGeometry
        let right: ResearchChartBuilderAxisGeometry
        /// One time per row (the first row's time when a row has none), for the nearest-row search.
        let times: [Double]
        /// The marks as range-compare series over the rows.
        let scrubSeries: [ChartScrubSeries]
        let timeline: String
    }

    private var rows: [AnalysisRow]?
    private var marks: [ResearchChartBuilderMark] = []
    private var logLeft = false
    private var oscillator: ResearchChartOscillator?
    private var snapshot: Snapshot?

    func snapshot(
        rows: [AnalysisRow], marks: [ResearchChartBuilderMark], logLeft: Bool, oscillator: ResearchChartOscillator?,
        references: [Double]
    ) -> Snapshot {
        if let snapshot, let cached = self.rows, cached == rows, self.marks == marks, self.logLeft == logLeft,
            self.oscillator == oscillator
        {
            return snapshot
        }
        self.rows = rows
        self.marks = marks
        self.logLeft = logLeft
        self.oscillator = oscillator
        let made = Snapshot(
            left: axis(.left, rows: rows, marks: marks, logLeft: logLeft, oscillator: oscillator, references: references),
            right: axis(.right, rows: rows, marks: marks, logLeft: logLeft, oscillator: oscillator, references: references),
            times: Self.times(rows), scrubSeries: Self.scrubSeries(rows, marks: marks),
            timeline: ChartScrub.timeline(count: rows.count, first: rows.first.flatMap(Self.time), last: rows.last.flatMap(Self.time)))
        snapshot = made
        return made
    }

    private static func time(_ row: AnalysisRow) -> Double? {
        row["time"]?.decimalValue.map { NSDecimalNumber(decimal: $0).doubleValue }
    }

    private static func scrubSeries(_ rows: [AnalysisRow], marks: [ResearchChartBuilderMark]) -> [ChartScrubSeries] {
        marks.map { mark in
            let values = rows.map { row in row[mark.id]?.decimalValue.map { NSDecimalNumber(decimal: $0).doubleValue } }
            return ChartScrubSeries(key: mark.id, label: mark.label, primary: mark.primary) { index in
                values.indices.contains(index) ? values[index] : nil
            }
        }
    }

    private static func times(_ rows: [AnalysisRow]) -> [Double] {
        let first = rows.first.flatMap(time) ?? 0
        return rows.map { time($0) ?? first }
    }

    private func axis(
        _ name: ResearchChartAxis, rows: [AnalysisRow], marks: [ResearchChartBuilderMark], logLeft: Bool, oscillator: ResearchChartOscillator?,
        references: [Double]
    ) -> ResearchChartBuilderAxisGeometry {
        let values = marks.filter { $0.axis == name }.flatMap { mark in
            rows.flatMap { row -> [Double] in
                let keys = mark.kind == .candlestick ? [mark.id + "_h", mark.id + "_l"] : [mark.id]
                return keys.compactMap { row[$0]?.decimalValue }.map { NSDecimalNumber(decimal: $0).doubleValue }
            }
        }
        return .init(
            values: values + (name == .left && oscillator != nil ? references : []),
            requestsLog: name == .left && logLeft, fixed: oscillator == .rsi ? 0...100 : nil)
    }
}
