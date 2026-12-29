import Charts
import SwiftUI
import VisionNativeCore

/// Values, inferred axes and pie percentages/angles arrive from the source TS
/// presentation helper. Native arithmetic below is only drawing and hit testing.
struct AIChatToolChart: View {
    let presentation: AIChatToolPresentation
    let shell: NativeShellModel
    @State private var selected: Int?
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var strings: any Localizing { shell.strings }
    private var colors: [Color] {
        [
            theme.palette.chart1, theme.palette.chart2, theme.palette.chart3, theme.palette.chart4,
            theme.palette.chart5, theme.palette.chart6, theme.palette.chart7, theme.palette.chart8,
        ].map { Color(token: $0) }
    }
    private func color(_ index: Int) -> Color { colors[index % colors.count] }
    private func pattern(_ index: Int) -> ChartPattern? {
        guard withoutColor, presentation.yKeys.count > 1 else { return nil }
        return presentation.renderAs == .bar ? .fill(index) : .line(index)
    }
    private func style(_ index: Int) -> AnyShapeStyle {
        pattern(index)?.style(color(index), ink: theme.background) ?? AnyShapeStyle(color(index))
    }
    private var noData: Bool { presentation.rows.isEmpty || presentation.yKeys.isEmpty }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if noData {
                Text(strings.t(.aiChatNoChartData)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            } else if presentation.renderAs == .pie {
                pie
            } else {
                cartesian
                if presentation.yKeys.count > 1 {
                    ChartLegendRow(
                        items: presentation.yKeys.enumerated().map { index, key in
                            ChartLegendItem(id: String(index) + key, label: key, color: color(index), pattern: pattern(index))
                        }, centered: true)
                }
            }
            // The readout floats over the chart (a tooltip, or the donut's hollow), so exploring a
            // result never changes the transcript's height.
        }.onChange(of: presentation) { _, _ in selected = nil }
            .chartImageActions(title: strings.t(.aiChatToolResult), isEnabled: !noData)
    }
    /// One plotted value; `segment` counts the gaps before it, so a line breaks at each.
    private struct PlottedPoint {
        let index: Int
        let value: Double
        let segment: Int
    }
    private func plottedPoints(_ key: String) -> [PlottedPoint] {
        var gaps = 0
        return presentation.rows.enumerated().compactMap { index, row in
            guard let value = coordinate(AIChatToolPresentation.value(row, key: key)) else {
                gaps += 1
                return nil
            }
            return PlottedPoint(index: index, value: value, segment: gaps)
        }
    }
    /// Everything the marks and axes show, for `SteadyChart`.
    private nonisolated struct PlotKey: Equatable, Sendable {
        let presentation: AIChatToolPresentation
        let withoutColor: Bool
        let look: ChartLook
    }
    /// The marks and axes. They read nothing the pointer changes: the key decides when they are
    /// built again.
    private var marks: some View {
        Chart {
            ForEach(Array(presentation.yKeys.enumerated()), id: \.offset) { series, key in
                ForEach(plottedPoints(key), id: \.index) { point in
                    cartesianMark(point, key: key, series: series)
                }
            }
        }.chartXScale(domain: -0.5...max(0.5, Double(presentation.rows.count) - 0.5))
            .chartLegend(.hidden)
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 6)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    AxisValueLabel {
                        if let coordinate = value.as(Double.self) {
                            let index = Int(coordinate.rounded())
                            if abs(coordinate - Double(index)) < 0.01, presentation.rows.indices.contains(index) {
                                Text(verbatim: axisLabel(index))
                            }
                        }
                    }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    AxisValueLabel {
                        if let number = value.as(Double.self) { Text(verbatim: tick(number)) }
                    }
                }
            }
    }
    private var cartesian: some View {
        SteadyChart(
            key: PlotKey(presentation: presentation, withoutColor: withoutColor, look: ChartLook(theme, shell.settings))
        ) { marks }
            .equatable()
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location): selected = row(at: location.x, proxy: proxy, geometry: geometry)
                            case .ended: if !focused { selected = nil }
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0).onChanged { event in
                                focused = true
                                selected = row(at: event.location.x, proxy: proxy, geometry: geometry)
                            })
                    if let selected, presentation.rows.indices.contains(selected),
                        let frame = proxy.plotFrame.map({ geometry[$0] }),
                        let x = proxy.position(forX: Double(selected))
                    {
                        ChartPlotRule(x: frame.minX + x, plot: frame, color: theme.secondaryLabel.opacity(0.4))
                        ChartHoverTooltip(
                            title: axisLabel(selected), items: tooltipItems(selected),
                            anchor: CGPoint(x: frame.minX + x, y: frame.minY), bounds: geometry.size)
                    }
                }
            }.frame(height: 224).focusable().focused($focused).onKeyPress(phases: .down, action: move)
            .accessibilityLabel(strings.t(.aiChatToolResult))
            .chartAccessibilitySummary { strings in
                ChartAccessibility.series(
                    strings, kind: presentation.renderAs == .bar ? .bar : .line,
                    categoryCount: presentation.rows.count, seriesLabels: presentation.yKeys)
            }
            .chartAudioGraph { audioGraph }
    }
    @ChartContentBuilder private func cartesianMark(_ point: PlottedPoint, key: String, series: Int) -> some ChartContent {
        if presentation.renderAs == .bar {
            barMark(index: point.index, key: key, series: series, value: point.value)
        } else {
            lineMark(point, key: key, series: series)
        }
    }
    private func barMark(index: Int, key: String, series: Int, value: Double) -> some ChartContent {
        BarMark(x: .value(presentation.xKey, Double(index)), y: .value(key, value))
            .foregroundStyle(style(series))
            .position(by: .value("series", String(series)))
            .cornerRadius(4)
            .accessibilityLabel(axisLabel(index)).accessibilityValue(key + ": " + rawValue(index, key: key))
    }
    private func lineMark(_ point: PlottedPoint, key: String, series: Int) -> some ChartContent {
        let segmentKey = String(series) + ":" + String(point.segment)
        return LineMark(
            x: .value(presentation.xKey, Double(point.index)), y: .value(key, point.value),
            series: .value("series", segmentKey)
        )
        .foregroundStyle(color(series)).lineStyle(StrokeStyle(lineWidth: 2, dash: pattern(series)?.dash ?? []))
        .interpolationMethod(.monotone)
        .accessibilityLabel(axisLabel(point.index)).accessibilityValue(key + ": " + rawValue(point.index, key: key))
    }
    private var pie: some View {
        GeometryReader { geometry in
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            ZStack {
                if presentation.pieRenderable {
                    ForEach(presentation.pieRows) { row in
                        // The shared donut's hover: the active wedge grows and the hollow names it.
                        AIChatPieSector(start: row.startAngle, end: row.endAngle)
                            .fill(color(row.id)).frame(width: 160, height: 160)
                            .scaleEffect(
                                DonutHoverMotion.outer(hovered: selected == row.id, reduceMotion: reduceMotion)
                                    / DonutHoverMotion.restingOuter)
                            .animation(DonutHoverMotion.arc(reduceMotion: reduceMotion), value: selected)
                            .position(center)
                            .onHover { hovering in if hovering { selected = row.id } else if !focused { selected = nil }
                            }
                            .onTapGesture {
                                focused = true
                                selected = row.id
                            }
                            .accessibilityLabel(row.name).accessibilityValue(BalancePrivacy.amount(VisionFormat.plain(row.value)))
                        let middle = -(row.startAngle + row.endAngle) / 2 * .pi / 180
                        let near = CGPoint(x: center.x + 80 * cos(middle), y: center.y + 80 * sin(middle))
                        let far = CGPoint(x: center.x + 102 * cos(middle), y: center.y + 102 * sin(middle))
                        Path { path in
                            path.move(to: near)
                            path.addLine(to: far)
                        }.stroke(color(row.id), lineWidth: 1).accessibilityHidden(true)
                        Text(
                            verbatim: row.name + " "
                                + VisionFormat.percent(
                                    row.labelPercent, digits: 0, locale: shell.settings.numberFormat.locale)
                        )
                        .font(.visionCaption).foregroundStyle(color(row.id))
                        .position(x: far.x + (cos(middle) >= 0 ? 34 : -34), y: far.y).accessibilityHidden(true)
                    }
                    if let selected, let row = presentation.pieRows.first(where: { $0.id == selected }) {
                        VStack(spacing: 2) {
                            Text(verbatim: row.name).font(.visionCaption).multilineTextAlignment(.center).lineLimit(2)
                            Text(verbatim: BalancePrivacy.amount(VisionFormat.plain(row.value))).font(.visionCallout.weight(.semibold))
                                .monospacedDigit()
                        }
                        .frame(maxWidth: 72)
                        .id(row.id)
                        .transition(DonutHoverMotion.center(reduceMotion: reduceMotion))
                        .position(center)
                        .allowsHitTesting(false)
                    }
                }
            }
        }.frame(height: 224).focusable().focused($focused).onKeyPress(phases: .down, action: move)
            .accessibilityLabel(strings.t(.aiChatToolResult))
            // The web draws only the positive slices (`data.filter((d) => d.value > 0)`).
            .chartAccessibilitySummary { strings in
                ChartAccessibility.proportion(
                    strings, kind: .donut, names: presentation.pieRows.filter { $0.value > 0 }.map(\.name))
            }
    }
    private func tooltipItems(_ index: Int) -> [ChartTooltipItem] {
        presentation.yKeys.enumerated().compactMap { series, key in
            guard let value = AIChatToolPresentation.value(presentation.rows[index], key: key), value != .null else {
                return nil
            }
            return ChartTooltipItem(
                id: String(series) + key, label: key, value: rawValue(index, key: key), color: color(series))
        }
    }
    private var audioGraph: ChartAudioGraph {
        ChartAudioGraph(
            title: strings.t(.aiChatToolResult), categories: presentation.rows.indices.map(axisLabel),
            series: presentation.yKeys.map { key in
                ChartAudioGraph.Series(
                    name: key,
                    points: presentation.rows.indices.compactMap { index in
                        AIChatToolPresentation.value(presentation.rows[index], key: key)?.decimalValue.map {
                            ChartAudioGraph.Point(
                                position: index, value: NSDecimalNumber(decimal: $0).doubleValue,
                                text: rawValue(index, key: key))
                        }
                    })
            },
            isContinuous: presentation.renderAs != .bar)
    }
    private func axisLabel(_ index: Int) -> String {
        AIChatToolDisplay.axis(AIChatToolPresentation.value(presentation.rows[index], key: presentation.xKey))
    }
    private func rawValue(_ index: Int, key: String) -> String {
        let value = AIChatToolPresentation.value(presentation.rows[index], key: key)
        return value.map { value in BalancePrivacy.amount(AIChatText.javascriptString(value)) } ?? ""
    }
    private func tick(_ value: Double) -> String {
        BalancePrivacy.amount(
            value.formatted(FloatingPointFormatStyle<Double>(locale: shell.settings.numberFormat.locale)))
    }
    private func coordinate(_ value: TaxValue?) -> Double? {
        if let decimal = value?.decimalValue { return NSDecimalNumber(decimal: decimal).doubleValue }
        if let string = value?.stringValue, let number = Double(string), number.isFinite { return number }
        return nil
    }
    private func row(at x: CGFloat, proxy: ChartProxy, geometry: GeometryProxy) -> Int? {
        guard let frame = proxy.plotFrame else { return nil }
        let plot = geometry[frame]
        guard x >= plot.minX && x <= plot.maxX, let value = proxy.value(atX: x - plot.minX, as: Double.self) else {
            return nil
        }
        let index = Int(value.rounded())
        return presentation.rows.indices.contains(index) ? index : nil
    }
    private func move(_ press: KeyPress) -> KeyPress.Result {
        let count = presentation.renderAs == .pie ? presentation.pieRows.count : presentation.rows.count
        guard count > 0 else { return .ignored }
        switch press.key {
        case .leftArrow, .upArrow: selected = max(0, (selected ?? count) - 1)
        case .rightArrow, .downArrow: selected = min(count - 1, (selected ?? -1) + 1)
        case .home: selected = 0
        case .end: selected = count - 1
        case .escape: selected = nil
        default: return .ignored  // lint:allow switch-default KeyEquivalent is a struct: any key can come
        }
        return .handled
    }
}

private nonisolated struct AIChatPieSector: Shape {
    let start: Double
    let end: Double
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer / 2
        // Recharts Sector caps a displayed arc just below a full revolution.
        let span = (end >= start ? 1.0 : -1.0) * min(abs(end - start), 359.999)
        let drawingEnd = start + span
        var path = Path()
        path.addArc(
            center: center, radius: outer, startAngle: .degrees(-start), endAngle: .degrees(-drawingEnd),
            clockwise: end >= start)
        path.addArc(
            center: center, radius: inner, startAngle: .degrees(-drawingEnd), endAngle: .degrees(-start),
            clockwise: end < start)
        path.closeSubpath()
        return path
    }
}
