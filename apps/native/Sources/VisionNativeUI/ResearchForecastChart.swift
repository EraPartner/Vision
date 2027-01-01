import Charts
import SwiftUI
import VisionNativeCore

/// Percentile bands and invested capital are authoritative server amounts.
/// Double is used only for the chart coordinates and date hit testing.
struct ResearchForecastChart: View {
    let points: [ResearchForecastPoint]
    let currency: CurrencyCode
    let shell: NativeShellModel
    let isLoading: Bool
    @State private var selected: Int?
    /// Range compare (`scrubbable`), led by the median.
    @State private var scrub = ChartScrub()
    @FocusState private var focused: Bool
    /// The points' dates, parsed once per series for the hover lookup.
    @State private var dateCache = ForecastDateCache()
    @Environment(\.visionTheme) private var theme
    init(points: [ResearchForecastPoint], currency: CurrencyCode, shell: NativeShellModel, isLoading: Bool) {
        self.points = points
        self.currency = currency
        self.shell = shell
        self.isLoading = isLoading
    }
    private struct Series: Identifiable {
        let id: String
        let value: KeyPath<ResearchForecastPoint, Decimal>
        let color: Color
        let width: CGFloat
        var dashed = false
    }
    private var series: [Series] {
        [
            .init(id: "p90", value: \.p90, color: theme.primary.opacity(0.55), width: 1, dashed: true),
            .init(id: "p75", value: \.p75, color: theme.primary.opacity(0.75), width: 1),
            .init(id: "p50", value: \.p50, color: theme.primary, width: 2.5),
            .init(id: "p25", value: \.p25, color: theme.primary.opacity(0.75), width: 1),
            .init(id: "p10", value: \.p10, color: theme.primary.opacity(0.55), width: 1, dashed: true),
            .init(id: "netInvested", value: \.netInvested, color: theme.secondaryLabel, width: 1.5, dashed: true),
        ]
    }
    /// The web LineChart's value domain: the data range plus 8 %, niced, never zero-based, so the
    /// fan of percentiles fills the plot.
    private var yDomain: ClosedRange<Double> {
        ChartAxisTicks.fittedDomain(
            series.flatMap { line in points.map { coordinate($0[keyPath: line.value]) } })
    }

    /// Month step of the x-axis ticks: the smallest of 1, 3, 6, 12, 24 or 60 months that keeps
    /// the span to eight ticks or fewer (a four-year fan is labelled every half year).
    private var tickMonths: Int {
        guard let first = points.first.flatMap({ date($0.date) }), let last = points.last.flatMap({ date($0.date) })
        else { return 6 }
        let span = PlannedDates.local.dateComponents([.month], from: first, to: last).month ?? 0
        return [1, 3, 6, 12, 24, 60].first { span / $0 <= 8 } ?? 60
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ChartLegendRow(items: [
                ChartLegendItem(id: "p50", label: shell.strings.t(.researchForecastP50), color: theme.primary),
                ChartLegendItem(id: "netInvested", label: shell.strings.t(.researchForecastNetInvested),
                                color: theme.secondaryLabel, dashed: true),
                ChartLegendItem(id: "inner", label: shell.strings.t(.researchForecastMiddle), color: theme.primary.opacity(0.75)),
                ChartLegendItem(id: "outer", label: shell.strings.t(.researchForecastOuter), color: theme.primary.opacity(0.55), dashed: true),
            ])
            Text(shell.strings.t(.researchForecastIntervalHint)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            if isLoading {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control).fill(theme.muted).frame(height: 360)
                    .accessibilityLabel(shell.strings.t(.commonLoading))
            } else if points.isEmpty {
                VisionEmptyState(
                    symbol: "chart.line.uptrend.xyaxis", title: shell.strings.t(.researchForecastNoData)
                ) {}
                .frame(height: 360)
            } else {
                SteadyChart(key: plotKey) { marks }
                .equatable()
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        let lines = series
                        // The hovered month's rule and, as the web LineChart's active dots, a ring in
                        // each line's colour.
                        if scrub.range == nil, let index = selected, points.indices.contains(index),
                            let day = date(points[index].date),
                            let frame = proxy.plotFrame.map({ geometry[$0] }),
                            let x = proxy.position(forX: day)
                        {
                            ChartPlotRule(
                                x: frame.minX + x, plot: frame, color: theme.secondaryLabel.opacity(0.5), dash: [3, 3])
                            ChartHoverRings(
                                rings: lines.compactMap { line in
                                    proxy.position(forY: coordinate(points[index][keyPath: line.value])).map {
                                        ChartHoverRing(
                                            id: line.id, point: CGPoint(x: frame.minX + x, y: frame.minY + $0),
                                            color: line.color)
                                    }
                                })
                        }
                        ChartRangeCompareLayer(
                            scrub: $scrub, plot: proxy.plotFrame.map { geometry[$0] } ?? .zero,
                            view: ChartScrubView(scrub, count: points.count, series: scrubSeries),
                            indexAt: { x in proxy.value(atX: x, as: Date.self).flatMap(nearest) },
                            xOf: { index in
                                points.indices.contains(index) ? date(points[index].date).flatMap { proxy.position(forX: $0) } : nil
                            },
                            yOf: { _, value in proxy.position(forY: value) },
                            colorOf: { key in lines.first { $0.id == key }?.color ?? theme.primary },
                            titleOf: { points.indices.contains($0) ? fullDate(points[$0].date) : "" },
                            deltaOf: { row in
                                ChartScrubDelta.text(
                                    start: row.start, end: row.end, formatValue: { money(Decimal($0)) },
                                    formatPercent: {
                                        VisionFormat.percent(
                                            Decimal($0), digits: 1, locale: shell.settings.numberFormat.locale)
                                    })
                            },
                            onHover: { index in
                                if index == nil, focused { return }
                                if selected != index { selected = index }
                            },
                            onPress: { focused = true })
                        // `ChartTooltip`: the hovered month's percentiles and capital in, floating
                        // above the median, so the layout below the chart never moves.
                        if scrub.range == nil, let index = selected, points.indices.contains(index),
                            let day = date(points[index].date),
                            let frame = proxy.plotFrame.map({ geometry[$0] }),
                            let x = proxy.position(forX: day),
                            let y = proxy.position(forY: coordinate(points[index].p90))
                        {
                            ChartHoverTooltip(
                                title: fullDate(points[index].date),
                                items: lines.map { line in
                                    ChartTooltipItem(
                                        id: line.id, label: label(line), value: money(points[index][keyPath: line.value]),
                                        color: line.color)
                                },
                                anchor: CGPoint(x: frame.minX + x, y: frame.minY + y), bounds: geometry.size)
                        }
                    }
                }
                .frame(height: 360).focusable().focused($focused)
                .onKeyPress(phases: .down) { press in
                    ChartKeyboard.handle(press, scrub: &scrub, selected: &selected, count: points.count)
                }
                .onChange(of: focused) { _, focused in
                    // `useChartKeyboardNav`'s blur clears the highlight with the range.
                    if !focused {
                        selected = nil
                        scrub.clear()
                    }
                }
                .accessibilityLabel(shell.strings.t(.researchForecastChartTitle))
                .chartAccessibilitySummary { strings in
                    ChartAccessibility.series(
                        strings, kind: .line, categoryCount: points.count, seriesLabels: series.map(label))
                }
                .chartAudioGraph {
                    ChartAudioGraph(
                        title: shell.strings.t(.researchForecastChartTitle),
                        categories: points.map { fullDate($0.date) },
                        series: series.map { line in
                            ChartAudioGraph.Series(
                                name: label(line),
                                points: points.enumerated().map { position, point in
                                    let value = point[keyPath: line.value]
                                    return ChartAudioGraph.Point(
                                        position: position, value: coordinate(value), text: money(value))
                                })
                        })
                }
            }
        }
        .onChange(of: points) { _, _ in selected = nil }
        .onChange(of: scrubTimeline, initial: true) { _, timeline in scrub.sync(timeline: timeline) }
        .chartImageActions(title: shell.strings.t(.researchForecastChartTitle), isEnabled: !points.isEmpty)
    }
    /// Everything the marks and axes show, for `SteadyChart`.
    private nonisolated struct PlotKey: Equatable, Sendable {
        let points: [ResearchForecastPoint]
        let currency: CurrencyCode
        let language: NativeLanguage
        let look: ChartLook
    }

    private var plotKey: PlotKey {
        PlotKey(
            points: points, currency: currency, language: shell.strings.language,
            look: ChartLook(theme, shell.settings))
    }

    /// The marks and axes. They read nothing the pointer changes: `plotKey` decides when they are
    /// built again.
    private var marks: some View {
        let domain = yDomain
        // Each date is parsed once. A date that is none has no place in the chart.
        let places = points.compactMap { point in date(point.date).map { (point: point, date: $0) } }
        let span = ChartPlane.span(places.map(\.date))
        let plane = ChartPlane(dates: span, y: domain)
        func line(_ value: KeyPath<ResearchForecastPoint, Decimal>) -> [CGPoint] {
            places.map { CGPoint(x: $0.date.timeIntervalSince1970, y: coordinate($0.point[keyPath: value])) }
        }
        let drawings =
            [
                plane.band(from: line(\.p10), to: line(\.p90), fill: outerFill),
                plane.band(from: line(\.p25), to: line(\.p75), fill: innerFill),
            ] + series.map { plane.line(line($0.value), color: $0.color, stroke: stroke($0)) }
        return VisionLineChart(drawings: drawings) { withLines in
            if withLines {
                bands
                lineMarks
            }
        }
        .chartXScale(domain: span)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: .stride(by: .month, count: tickMonths)) { value in
                AxisTick()
                if let date = value.as(Date.self) {
                    AxisValueLabel {
                        Text(
                            date.formatted(
                                Date.FormatStyle(locale: LanguageLocale.locale(shell.strings.language))
                                    .month(.abbreviated).year())
                        )
                        .font(ChartTickText.font).foregroundStyle(theme.secondaryLabel)
                    }
                }
            }
        }
        .visionChartYAxis(domain: domain) { money(Decimal($0)) }
    }

    private var outerFill: Color { theme.primary.opacity(0.06) }
    private var innerFill: Color { theme.primary.opacity(0.10) }
    private func stroke(_ line: Series) -> StrokeStyle {
        StrokeStyle(lineWidth: line.width, dash: line.dashed ? [5, 4] : [])
    }

    @ChartContentBuilder private var bands: some ChartContent {
        ForEach(points, id: \.monthIndex) { point in
            if let date = date(point.date) {
                AreaMark(
                    x: .value("date", date),
                    yStart: .value("p10", coordinate(point.p10)),
                    yEnd: .value("p90", coordinate(point.p90)),
                    series: .value("interval", "p10-p90")
                )
                .foregroundStyle(outerFill)
                .interpolationMethod(.monotone)
                .accessibilityHidden(true)
                AreaMark(
                    x: .value("date", date),
                    yStart: .value("p25", coordinate(point.p25)),
                    yEnd: .value("p75", coordinate(point.p75)),
                    series: .value("interval", "p25-p75")
                )
                .foregroundStyle(innerFill)
                .interpolationMethod(.monotone)
                .accessibilityHidden(true)
            }
        }
    }
    @ChartContentBuilder private var lineMarks: some ChartContent {
        ForEach(series) { line in
            ForEach(points, id: \.monthIndex) { point in
                if let date = date(point.date) {
                    LineMark(
                        x: .value("date", date),
                        y: .value(label(line), coordinate(point[keyPath: line.value])),
                        series: .value("series", line.id)
                    )
                    .foregroundStyle(line.color)
                    .interpolationMethod(.monotone)
                    .lineStyle(stroke(line))
                    .accessibilityLabel(fullDate(point.date) + ", " + label(line))
                    .accessibilityValue(money(point[keyPath: line.value]))
                }
            }
        }
    }

    private func label(_ line: Series) -> String { shell.strings.t(.researchForecast, of: line.id) }
    private func coordinate(_ value: Decimal) -> Double { NSDecimalNumber(decimal: value).doubleValue }
    private func money(_ value: Decimal) -> String {
        ResearchForecastDisplay.money(value, currency: currency, shell: shell)
    }
    private func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
    private func fullDate(_ day: String) -> String { VisionFormat.appDate(day, format: shell.settings.dateFormat) }
    /// The point nearest a date: the dates are parsed once per series and searched by bisection
    /// (a scan when they are not ascending).
    private func nearest(_ hovered: Date) -> Int? {
        let prepared = dateCache.dates(for: points) { date($0) ?? .distantPast }
        return ChartLinePlot.nearest(in: prepared.dates, ascending: prepared.ascending, to: hovered)
    }
    /// Every line as a range-compare series; the median leads.
    private var scrubSeries: [ChartScrubSeries] {
        series.map { line in
            let values = points.map { coordinate($0[keyPath: line.value]) }
            // lint:allow string-literal-compare the median line of the forecast
            return ChartScrubSeries(key: line.id, label: label(line), primary: line.id == "p50") { index in
                values.indices.contains(index) ? values[index] : nil
            }
        }
    }
    private var scrubTimeline: String {
        "\(points.count):\(points.first?.date ?? ""):\(points.last?.date ?? "")"
    }
}

/// `ResearchForecastChart`'s parsed point dates, rebuilt only when the points change.
final class ForecastDateCache {
    private var source: [String]?
    private var cached: (dates: [Date], ascending: Bool) = ([], true)

    func dates(for points: [ResearchForecastPoint], parse: (String) -> Date) -> (dates: [Date], ascending: Bool) {
        let days = points.map(\.date)
        if let source, source == days { return cached }
        source = days
        let dates = days.map(parse)
        cached = (dates, ChartLinePlot.isAscending(dates))
        return cached
    }
}
