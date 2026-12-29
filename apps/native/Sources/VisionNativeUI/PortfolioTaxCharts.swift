import Charts
import SwiftUI
import VisionNativeCore

struct PortfolioTaxAssetClassChart: View {
    let data: PortfolioTaxDashboard
    let shell: NativeShellModel
    var body: some View {
        TaxCard(
            title: shell.strings.t(.taxWidgetTaxByAssetClass),
            description: shell.strings.t(.taxTaxByAssetClassDesc), fillsRow: true
        ) {
            PortfolioTaxBarChart(
                rows: data.taxByAssetClass.map {
                    PortfolioTaxBarRow(
                        id: $0.assetClass.rawValue,
                        label: shell.strings.t(.portfolioAssetClass, of: $0.assetClass.rawValue),
                        taxes: $0.taxes, fees: $0.fees)
                }, title: shell.strings.t(.taxWidgetTaxByAssetClass), currency: data.currency, shell: shell)
        }
    }
}

struct PortfolioTaxMonthlyCostChart: View {
    let data: PortfolioTaxDashboard
    let shell: NativeShellModel
    var body: some View {
        TaxCard(
            title: shell.strings.t(.taxYearlyTaxFeeTrendTitle, ["year": String(data.year)]),
            description: shell.strings.t(.taxYearlyTaxFeeTrendDesc)
        ) {
            PortfolioTaxBarChart(
                rows: data.yearlyCostTrend.map {
                    PortfolioTaxBarRow(id: $0.period, label: $0.period, taxes: $0.taxes, fees: $0.fees)
                }, title: shell.strings.t(.taxYearlyTaxFeeTrendTitle, ["year": String(data.year)]),
                currency: data.currency, shell: shell)
        }
    }
}

private nonisolated struct PortfolioTaxBarRow: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let taxes: Decimal
    let fees: Decimal
}

/// Grouped bars retain server order and localized accessibility labels. Double is only a drawing coordinate.
private struct PortfolioTaxBarChart: View {
    let rows: [PortfolioTaxBarRow]
    let title: String
    let currency: CurrencyCode
    let shell: NativeShellModel
    @State private var selection: String?
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    private var taxLabel: String { shell.strings.t(.taxTaxes) }
    private var feeLabel: String { shell.strings.t(.taxFees) }
    private var taxColor: Color { Color(token: theme.palette.chart5) }
    private var feeColor: Color { Color(token: theme.palette.chart4) }
    private var feePattern: ChartPattern? { withoutColor ? .fill(1) : nil }
    private var feeStyle: AnyShapeStyle {
        feePattern?.style(feeColor, ink: theme.background) ?? AnyShapeStyle(feeColor)
    }
    /// `BarChart`'s value domain: the baseline stays in view, the top is padded.
    // lint:allow double-money chart coordinate, not a money value
    private var yDomain: ClosedRange<Double> {
        ChartAxisTicks.zeroBasedDomain(rows.flatMap { [coordinate($0.taxes), coordinate($0.fees)] })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SteadyChart(key: plotKey) { marks }
            .equatable()
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let location) = phase {
                                select(location.x, proxy: proxy, geometry: geometry)
                            } else if selection != nil {
                                selection = nil
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0).onChanged { value in
                                focused = true
                                select(value.location.x, proxy: proxy, geometry: geometry)
                            })
                    if let row = selected, let position = rows.firstIndex(of: row),
                        let plot = proxy.plotFrame.map({ geometry[$0] }),
                        // lint:allow double-money chart coordinate, not a money value
                        let x = proxy.position(forX: Double(position))
                    {
                        ChartPlotRule(x: plot.minX + x, plot: plot, color: theme.secondaryLabel.opacity(0.5))
                    }
                }
            }
            .frame(height: 280).focusable().focused($focused).chartFocusRing(focused)
            .accessibilityLabel(title).onKeyPress(phases: .down, action: move)
            .accessibilityValue(
                ChartAccessibility.series(
                    shell.strings, kind: .bar, categoryCount: rows.count, seriesLabels: [taxLabel, feeLabel]))
            .chartAudioGraph {
                ChartAudioGraph(
                    title: title, categories: rows.map(\.label),
                    series: [sound(taxLabel, \.taxes), sound(feeLabel, \.fees)], isContinuous: false)
            }
            ChartLegendRow(items: [
                ChartLegendItem(id: "taxes", label: taxLabel, color: taxColor, pattern: withoutColor ? .fill(0) : nil),
                ChartLegendItem(id: "fees", label: feeLabel, color: feeColor, pattern: feePattern),
            ])
            if let row = selected {
                VStack(alignment: .leading, spacing: 5) {
                    Text(row.label).font(.visionCaption.weight(.medium))
                    HStack {
                        Text(taxLabel)
                        Spacer()
                        Text(money(row.taxes)).monospacedDigit()
                    }
                    HStack {
                        Text(feeLabel)
                        Spacer()
                        Text(money(row.fees)).monospacedDigit()
                    }
                }.font(.visionCaption).padding(10)
                    .background(
                        theme.foreground.opacity(0.04), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
                    .accessibilityElement(children: .combine)
            }
        }
        .onChange(of: rows) { _, _ in selection = nil }
        .onChange(of: focused) { _, value in if !value { selection = nil } }
        .chartImageActions(title: title)
    }
    /// Everything the marks and axes show, for `SteadyChart`.
    private nonisolated struct PlotKey: Equatable, Sendable {
        let rows: [PortfolioTaxBarRow]
        let title: String
        let currency: CurrencyCode
        let language: NativeLanguage
        let withoutColor: Bool
        let look: ChartLook
    }
    private var plotKey: PlotKey {
        PlotKey(
            rows: rows, title: title, currency: currency, language: shell.strings.language,
            withoutColor: withoutColor, look: ChartLook(theme, shell.settings))
    }

    /// The marks and axes. They read nothing the pointer changes: `plotKey` decides when they are
    /// built again.
    private var marks: some View {
        Chart {
            // Grouped bars on a quantitative index axis: a categorical axis labels every
            // month whatever ticks it is given, so long ranges overlapped.
            ForEach(Array(rows.enumerated()), id: \.element.id) { position, row in
                RectangleMark(
                    // lint:allow double-money chart coordinate, not a money value
                    xStart: .value(title, Double(position) - 0.34), xEnd: .value(title, Double(position) - 0.02),
                    yStart: .value(taxLabel, 0.0), yEnd: .value(taxLabel, coordinate(row.taxes))
                )
                .foregroundStyle(by: .value(title, taxLabel)).cornerRadius(3)
                .accessibilityLabel(Text(row.label + " · " + taxLabel))
                .accessibilityValue(Text(money(row.taxes)))
                RectangleMark(
                    // lint:allow double-money chart coordinate, not a money value
                    xStart: .value(title, Double(position) + 0.02), xEnd: .value(title, Double(position) + 0.34),
                    yStart: .value(feeLabel, 0.0), yEnd: .value(feeLabel, coordinate(row.fees))
                )
                .foregroundStyle(by: .value(title, feeLabel)).cornerRadius(3)
                .accessibilityLabel(Text(row.label + " · " + feeLabel))
                .accessibilityValue(Text(money(row.fees)))
            }
        }
        // lint:allow double-money chart coordinate, not a money value
        .chartXScale(domain: -0.5...(Double(max(rows.count, 1)) - 0.5))
        .chartEntrance(.grow)
        .chartXAxis {
            // lint:allow double-money chart coordinate, not a money value
            AxisMarks(values: ChartAxisTicks.evenlySpaced(rows.indices.map(Double.init), count: 12)) { value in
                AxisValueLabel {
                    // lint:allow double-money chart coordinate, not a money value
                    if let position = value.as(Double.self), rows.indices.contains(Int(position.rounded())) {
                        Text(rows[Int(position.rounded())].label).font(ChartTickText.font)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                }
            }
        }
        .chartForegroundStyleScale(
            domain: [taxLabel, feeLabel],
            range: [AnyShapeStyle(taxColor), feeStyle]
        )
        .chartLegend(.hidden)
        .visionChartYAxis(domain: yDomain) { value in
            VisionFormat.currency(
                Decimal(value), code: currency, locale: shell.settings.numberFormat.locale,
                fractionDigits: shell.settings.showDecimalPlaces)
        }
    }
    private func sound(_ name: String, _ amount: (PortfolioTaxBarRow) -> Decimal) -> ChartAudioGraph.Series {
        ChartAudioGraph.Series(
            name: name,
            points: rows.enumerated().map { index, row in
                ChartAudioGraph.Point(position: index, value: coordinate(amount(row)), text: money(amount(row)))
            })
    }
    private var selected: PortfolioTaxBarRow? { rows.first { $0.id == selection } }
    private func select(_ x: CGFloat, proxy: ChartProxy, geometry: GeometryProxy) {
        // Scrolling re-reports a parked pointer every frame: write on change only.
        func set(_ id: String?) { if selection != id { selection = id } }
        guard let plot = proxy.plotFrame else {
            set(nil)
            return
        }
        let frame = geometry[plot]
        // lint:allow double-money chart coordinate, not a money value
        guard let position = proxy.value(atX: min(max(0, x - frame.minX), frame.width), as: Double.self),
            !rows.isEmpty
        else {
            set(nil)
            return
        }
        set(rows[min(max(Int(position.rounded()), 0), rows.count - 1)].id)
    }
    private func move(_ press: KeyPress) -> KeyPress.Result {
        guard !rows.isEmpty else { return .ignored }
        let current = selection.flatMap { id in rows.firstIndex { $0.id == id } }
        let next: Int
        if press.key == .leftArrow {
            next = max(0, (current ?? 1) - 1)
        } else if press.key == .rightArrow {
            next = min(rows.count - 1, (current ?? -1) + 1)
        } else if press.characters == "\u{F729}" {
            next = 0
        } else if press.characters == "\u{F72B}" {
            next = rows.count - 1
        } else if press.key == .escape {
            selection = nil
            return .handled
        } else {
            return .ignored
        }
        selection = rows[next].id
        return .handled
    }
    // lint:allow double-money chart coordinate, not a money value
    private func coordinate(_ value: Decimal) -> Double { NSDecimalNumber(decimal: value).doubleValue }
    private func money(_ value: Decimal) -> String {
        MoneyText.text(value, currency: currency, settings: shell.settings, signed: false)
    }
}
