import Charts
import SwiftUI
import VisionNativeCore

/// Plot coordinates alone use Double. Selection, endpoint comparisons and every
/// readout retain the Decimal figures delivered by the portfolio service.
struct PortfolioSeriesChart: View {
    let series: [InsightChartSeries]
    let title: String
    let currency: CurrencyCode
    let shell: NativeShellModel
    var percent = false
    var area = false
    var height: CGFloat = 280
    /// The web's `xTickPattern`: day ticks ("d MMM") for 1M/3M/6M, month ticks ("MMM yy") otherwise.
    var dayTicks = false
    var colors: [String: Color] = [:]
    /// The chart's main line (`primary`): it leads the range-compare readout and tints its band.
    var primary: String?
    /// The hovered key, read only by the rule and the readout, so hover never rebuilds the marks.
    @State private var hover = ChartHover<String>()
    /// Range compare (`scrubbable`): drag, or click, move, click.
    @State private var scrub = ChartScrub()
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    /// The sorted keys and their positions, the thinned lines and the value coordinates,
    /// rebuilt only when the series change.
    @State private var plotCache = ChartSeriesPlotCache()
    /// The accessibility strings of each drawn point, formatted once per series and context.
    @State private var markLabels = ChartMarkLabelCache()
    /// Date strings shared by the lines' marks, formatted once per context.
    @State private var labelMemo = ChartLabelMemo()
    private var keys: [String] { plotCache.plot(for: series).layout.keys }

    var body: some View {
        let plot = plotCache.plot(for: series)
        let keys = plot.layout.keys
        // Each key's position: the x axis is quantitative over these indices, so it draws only
        // the requested ticks. A String-keyed (categorical) axis drew a grid line and a label
        // for every day of a long series.
        let index = plot.layout.index
        VStack(alignment: .leading, spacing: 10) {
            SteadyChart(key: plotKey) { marks(plot) }
            .equatable()
            .chartOverlay { proxy in
                GeometryReader { geometry in hoverLayer(plot, index: index, proxy: proxy, geometry: geometry) }
            }
            .frame(height: height).focusable().focused($focused).chartFocusRing(focused)
            .accessibilityLabel(title)
            // Every portfolio chart is a web `AreaChart`, lines-only ones included.
            .accessibilityValue(
                ChartAccessibility.series(
                    shell.strings, kind: .area, categoryCount: keys.count, seriesLabels: series.map(\.label)))
            .chartAudioGraph {
                ChartAudioGraph(
                    title: title, categories: keys.map(pointDate),
                    series: plot.drawn.map { line in
                        ChartAudioGraph.Series(
                            name: line.label,
                            points: line.points.compactMap { point in
                                index[point.key].map {
                                    ChartAudioGraph.Point(
                                        position: $0, value: coordinate(point.value), text: format(point.value))
                                }
                            })
                    })
            }
            .onKeyPress(phases: .down, action: moveSelection)
            .onChange(of: plot.scrubTimeline, initial: true) { _, timeline in scrub.sync(timeline: timeline) }
            .onChange(of: series) { _, _ in hover.key = nil }
            .onChange(of: focused) { _, focused in
                if !focused {
                    hover.key = nil
                    scrub.clear()
                }
            }
            ChartLegendRow(
                items: series.enumerated().map { index, line in
                    ChartLegendItem(
                        id: line.id, label: line.label,
                        color: colors[line.id] ?? Color(token: palette[index % palette.count]), dashed: line.dashed,
                        pattern: pattern(line))
                })
        }
        .chartImageActions(title: title)
    }
    /// Everything the marks and axes show, for `SteadyChart`.
    private nonisolated struct PlotKey: Equatable, Sendable {
        let series: [InsightChartSeries]
        let title: String
        let currency: CurrencyCode
        let percent: Bool
        let area: Bool
        let dayTicks: Bool
        let colors: [String: Color]
        let language: NativeLanguage
        let withoutColor: Bool
        let look: ChartLook
    }

    private var plotKey: PlotKey {
        PlotKey(
            series: series, title: title, currency: currency, percent: percent, area: area, dayTicks: dayTicks,
            colors: colors, language: shell.strings.language, withoutColor: withoutColor,
            look: ChartLook(theme, shell.settings))
    }

    /// The marks and axes. They read nothing the pointer changes: `plotKey` decides when they are
    /// built again.
    private func marks(_ plot: ChartSeriesPlot) -> some View {
        let keys = plot.layout.keys
        // The web AreaChart's fitted domain: the data range plus an 8 % margin, niced, not
        // zero-based, so a slowly growing portfolio fills the plot instead of a flat line at
        // the top. It spans the full series, not only the drawn points.
        let domain = ChartAxisTicks.fittedDomain(plot.values)
        let span = 0...Double(max(keys.count - 1, 1))
        return VisionLineChart(drawings: lines(plot, on: ChartPlane(x: span, y: domain)), entrance: .sweep) { withLines in
            if withLines { lineMarks(plot, index: plot.layout.index, domain: domain, context: labelContext) }
        }
        .chartXScale(domain: span)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: ChartAxisTicks.evenlySpaced(Array(keys.indices), count: 7).map(Double.init)) { value in
                AxisValueLabel {
                    if let position = value.as(Double.self).map({ Int($0.rounded()) }), keys.indices.contains(position) {
                        Text(dateLabel(keys[position], pattern: dayTicks ? "d MMM" : "MMM yy"))
                            .font(ChartTickText.font).foregroundStyle(theme.secondaryLabel)
                    }
                }
            }
        }
        .visionChartYAxis(domain: domain) { format(Decimal($0), axis: true) }
    }

    private func lines(_ plot: ChartSeriesPlot, on plane: ChartPlane) -> [ChartDrawing] {
        let index = plot.layout.index
        return plot.drawn.flatMap { line -> [ChartDrawing] in
            let color = lineColor(line)
            let points = line.points.compactMap { point in
                index[point.key].map { CGPoint(x: Double($0), y: coordinate(point.value)) }
            }
            return (fills(line) ? [plane.area(points, fill: ChartFill.areaGradient(color))] : [])
                + [plane.line(points, color: color, stroke: stroke(line))]
        }
    }
    private func fills(_ line: InsightChartSeries) -> Bool { area && !line.dashed }
    private func stroke(_ line: InsightChartSeries) -> StrokeStyle {
        StrokeStyle(
            lineWidth: line.dashed ? 1.5 : 2.5, lineCap: .round, lineJoin: .round,
            dash: line.dashed ? [4, 4] : pattern(line)?.dash ?? [])
    }

    /// The lines and areas as marks, built outside `body` so the type checker handles them on their own.
    @ChartContentBuilder
    private func lineMarks(
        _ plot: ChartSeriesPlot, index: [String: Int], domain: ClosedRange<Double>, context: String
    ) -> some ChartContent {
        ForEach(plot.drawn) { line in
            let color = lineColor(line)
            let marks = markLabels.marks(for: line, context: context) { point -> ChartMarkLabelCache.Mark in
                let label = "\(line.label). \(pointDate(point.key))"
                return ChartMarkLabelCache.Mark(label: label, value: format(point.value))
            }
            let points = zip(line.points, marks).compactMap { point, mark in
                index[point.key].map {
                    ChartDrawnPoint(
                        line: line.id, x: $0, floor: domain.lowerBound, y: coordinate(point.value), label: mark.label,
                        value: mark.value)
                }
            }
            if fills(line) {
                AreaPlot(
                    points, x: .value(title, \.position), yStart: .value(line.label, \.floor), yEnd: .value(line.label, \.y),
                    series: .value(title, \.line)
                )
                .foregroundStyle(ChartFill.areaGradient(color))
                .interpolationMethod(.monotone)
                .accessibilityHidden(true)
            }
            LinePlot(points, x: .value(title, \.position), y: .value(line.label, \.y), series: .value(title, \.line))
                .accessibilityLabel(\.label)
                .accessibilityValue(\.value)
                .foregroundStyle(color)
                .lineStyle(stroke(line))
                .interpolationMethod(.monotone)
        }
    }

    /// The hover rule, range compare and floating tooltip, built outside `body` for the type checker.
    @ViewBuilder
    private func hoverLayer(
        _ plot: ChartSeriesPlot, index: [String: Int], proxy: ChartProxy, geometry: GeometryProxy
    ) -> some View {
        let keys = plot.layout.keys
        let scrubbed = plot.scrubSeries(primary: primary)
        let plotRect = proxy.plotFrame.map { geometry[$0] } ?? .zero
        ZStack(alignment: .topLeading) {
            ChartHoverRule(
                hover: hover, plot: plotRect,
                x: { key in index[key].flatMap { proxy.position(forX: Double($0)) } },
                color: theme.secondaryLabel.opacity(0.5), hidden: scrub.range != nil)
            ChartRangeCompareLayer(
                scrub: $scrub, plot: plotRect,
                view: ChartScrubView(scrub, count: keys.count, series: scrubbed),
                indexAt: { position(at: $0, proxy: proxy) },
                xOf: { proxy.position(forX: Double($0)) },
                yOf: { _, value in proxy.position(forY: value) },
                colorOf: { key in scrubbed.firstIndex { $0.key == key }.map { lineColor(series[$0]) } ?? theme.primary },
                titleOf: { keys.indices.contains($0) ? dateLabel(keys[$0]) : "" },
                deltaOf: { row in
                    ChartScrubDelta.text(
                        start: row.start, end: row.end, formatValue: { format(Decimal($0)) },
                        formatPercent: percent ? nil : { scrubPercent($0) })
                },
                onHover: { hovered in
                    hover.set(hovered.flatMap { keys.indices.contains($0) ? keys[$0] : nil })
                },
                onPress: { focused = true })
            PortfolioChartHoverOverlay(
                hover: hover, hidden: scrub.range != nil, plot: plotRect, bounds: geometry.size,
                series: series,
                x: { key in index[key].flatMap { proxy.position(forX: Double($0)) } },
                y: { proxy.position(forY: $0) },
                color: lineColor, dateLabel: { dateLabel($0) }, format: { format($0) })
        }
    }
    /// What the date and value strings of a point depend on besides the point.
    private var labelContext: String {
        let locale = shell.settings.numberFormat.locale.identifier
        let language = shell.strings.language.rawValue
        return "\(language)|\(locale)|\(currency.rawValue)|\(percent)|\(shell.settings.showDecimalPlaces)"
    }
    private func pointDate(_ key: String) -> String {
        labelMemo.label(key, context: labelContext) { dateLabel(key) }
    }
    private func lineColor(_ line: InsightChartSeries) -> Color {
        let position = series.firstIndex { $0.id == line.id } ?? 0
        return colors[line.id] ?? Color(token: palette[position % palette.count])
    }
    /// A dashed line is told apart already, and a lone line has nothing beside it.
    private func pattern(_ line: InsightChartSeries) -> ChartPattern? {
        guard withoutColor, series.count > 1, !line.dashed else { return nil }
        return series.firstIndex { $0.id == line.id }.map(ChartPattern.line)
    }
    private var palette: [HSLColor] {
        [
            theme.palette.chart1, theme.palette.chart2, theme.palette.chart3,
            theme.palette.chart4, theme.palette.chart5, theme.palette.chart6, theme.palette.chart7,
            theme.palette.chart8,
        ]
    }
    private func coordinate(_ value: Decimal) -> Double { NSDecimalNumber(decimal: value).doubleValue }
    private func format(_ value: Decimal, axis: Bool = false, signed: Bool = false) -> String {
        if percent {
            return (signed && value > 0 ? "+" : "")
                + VisionFormat.percent(
                    value,
                    digits: axis ? 0 : 2, locale: shell.settings.numberFormat.locale)
        }
        return VisionFormat.currency(
            value, code: currency, locale: shell.settings.numberFormat.locale,
            fractionDigits: axis ? 0 : shell.settings.showDecimalPlaces, signed: signed)
    }
    /// `formatDate(parseISO(day), pattern, appLanguageToLocale(language))`: month names follow the
    /// app language, never the system or number-format locale. The default is the web's
    /// `CHART_DATE_PATTERNS.detail`.
    private func dateLabel(_ key: String, pattern: String = "d MMM yyyy") -> String {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        guard parts.count >= 2,
            let date = calendar.date(
                from: DateComponents(
                    year: parts[0], month: parts[1], day: parts.count > 2 ? parts[2] : 1))
        else { return key }
        let locale = LanguageLocale.locale(shell.strings.language)
        let formatter = FormatterCache.shared("portfolio.chart|\(locale.identifier)|\(pattern)") {
            () -> DateFormatter in
            let made = DateFormatter()
            made.locale = locale
            made.calendar = Calendar(identifier: .gregorian)
            made.dateFormat = pattern
            return made
        }
        return formatter.string(from: date)
    }
    /// The nearest key position to a plot x.
    private func position(at x: CGFloat, proxy: ChartProxy) -> Int? {
        let keys = self.keys
        guard !keys.isEmpty, let position = proxy.value(atX: x, as: Double.self) else { return nil }
        return min(max(Int(position.rounded()), 0), keys.count - 1)
    }
    private func scrubPercent(_ value: Double) -> String {
        VisionFormat.percent(Decimal(value), digits: 1, locale: shell.settings.numberFormat.locale)
    }
    /// The shared chart key map: ←/→, Home/End, Shift+←/→ range compare, Escape.
    private func moveSelection(_ press: KeyPress) -> KeyPress.Result {
        let keys = self.keys
        if press.key == .escape {
            guard hover.key != nil || scrub.scrubbing else { return .ignored }
            hover.key = nil
            scrub.clear()
            return .handled
        }
        guard let chartKey = press.chartKey,
            let next = scrub.key(
                chartKey, shift: press.modifiers.contains(.shift), index: hover.key.flatMap(keys.firstIndex),
                count: keys.count)
        else { return .ignored }
        hover.key = keys[next]
        return .handled
    }
}

/// The hovered point's active dots and floating `ChartTooltip` (the web AreaChart's), drawn in
/// the overlay so the layout under the chart never moves. Its own view, so it alone re-renders as
/// the pointer moves.
private struct PortfolioChartHoverOverlay: View {
    let hover: ChartHover<String>
    let hidden: Bool
    let plot: CGRect
    let bounds: CGSize
    let series: [InsightChartSeries]
    let x: (String) -> CGFloat?
    let y: (Double) -> CGFloat?
    let color: (InsightChartSeries) -> Color
    let dateLabel: (String) -> String
    let format: (Decimal) -> String

    var body: some View {
        if !hidden, let selected = hover.key, let px = x(selected) {
            let values = series.compactMap { line -> (line: InsightChartSeries, value: Decimal)? in
                line.points.first(where: { $0.key == selected }).map { (line, $0.value) }
            }
            let rings = values.compactMap { entry -> ChartHoverRing? in
                y(NSDecimalNumber(decimal: entry.value).doubleValue).map {
                    ChartHoverRing(
                        id: entry.line.id, point: CGPoint(x: plot.minX + px, y: plot.minY + $0),
                        color: color(entry.line))
                }
            }
            ChartHoverRings(rings: rings)
            ChartHoverTooltip(
                title: dateLabel(selected),
                items: values.map {
                    ChartTooltipItem(
                        id: $0.line.id, label: $0.line.label, value: format($0.value), color: color($0.line))
                },
                anchor: CGPoint(x: plot.minX + px, y: rings.map(\.point.y).min() ?? plot.minY), bounds: bounds)
        }
    }
}

struct PortfolioCard<Content: View, Accessory: View>: View {
    let title: String
    var description: String? = nil
    /// `CardTitle` default (type-title-2) rather than `variant="sm"` (type-title-3).
    var large = false
    /// The trailing header control (the web `CardHeader` row's right side).
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content
    @Environment(\.visionTheme) private var theme

    init(
        title: String, description: String? = nil, large: Bool = false,
        @ViewBuilder accessory: @escaping () -> Accessory, @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.description = description
        self.large = large
        self.accessory = accessory
        self.content = content
    }

    var body: some View {
        AdminCard(padding: 24) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(large ? .visionCardTitle : Font.visionTitle3)
                            .accessibilityAddTraits(.isHeader)
                        if let description { Text(description).foregroundStyle(theme.secondaryLabel) }
                    }
                    Spacer(minLength: 0)
                    accessory()
                }
                content()
            }
        }
    }
}

extension PortfolioCard where Accessory == EmptyView {
    init(
        title: String, description: String? = nil, large: Bool = false, @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(title: title, description: description, large: large, accessory: { EmptyView() }, content: content)
    }
}

struct PortfolioInlineDisclosure: View {
    let label: String
    let explanation: String
    @State private var open = false
    var body: some View {
        Button(label) { open = true }.buttonStyle(.plain).help(explanation)
            .accessibilityLabel(label == "ⓘ" ? explanation : label + ". " + explanation)
            .popover(isPresented: $open) { Text(explanation).padding(16).frame(maxWidth: 320) }
    }
}

enum PortfolioChartTicks {
    /// The web `xTickPattern`: day ticks for 1M, 3M and 6M, month ticks for longer periods.
    static func usesDayTicks(_ period: PortfolioPeriod) -> Bool {
        switch period {
        case .oneMonth, .threeMonths, .sixMonths: return true
        case .oneYear, .threeYears, .all: return false
        }
    }
}
