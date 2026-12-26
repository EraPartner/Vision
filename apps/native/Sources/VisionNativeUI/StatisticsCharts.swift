import Charts
import SwiftUI
import VisionNativeCore

struct InsightRankedChart: View {
    let rows: [CustomChartEntity]
    let settings: NativeAppSettings
    let currency: CurrencyCode
    let strings: any Localizing
    @State private var selection: String?
    @State private var rowsWidth: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let onSelectionChange: (String?) -> Void
    @Environment(\.visionTheme) private var theme
    @FocusState private var focused: Bool

    init(
        rows: [CustomChartEntity], settings: NativeAppSettings, currency: CurrencyCode, strings: any Localizing,
        initialSelection: String? = nil, onSelectionChange: @escaping (String?) -> Void = { _ in }
    ) {
        self.rows = rows
        self.settings = settings
        self.currency = currency
        self.strings = strings
        _selection = State(initialValue: initialSelection)
        self.onSelectionChange = onSelectionChange
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if rows.isEmpty { Text(strings.t(.tableNoData)).foregroundStyle(theme.secondaryLabel) }
            // The web TopRecipientsChart: names in a fixed left gutter, one palette colour per
            // bar (`--chart-1…8`). Drawn as rows rather than a Swift Charts y axis, whose
            // labels sat half a band above their bars.
            // Reserve the amount column before sizing the bars and their axis.
            let domainMax = Self.domainMax(rows)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { position, row in
                    rankedRow(row, position: position, domainMax: domainMax)
                }
            }
            .padding(.vertical, 4)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowsWidth = $0 }
            .overlay(alignment: .topLeading) { tooltip(domainMax: domainMax) }
            .focusable().focused($focused).chartFocusRing(focused).onKeyPress(phases: .down) { press in
                guard !rows.isEmpty else { return .ignored }
                let index = selection.flatMap { id in rows.firstIndex { $0.id == id } }
                if press.key == .downArrow || press.key == .rightArrow {
                    selection = rows[ChartKeyboard.step(from: index, forward: true, count: rows.count)].id
                } else if press.key == .upArrow || press.key == .leftArrow {
                    selection = rows[ChartKeyboard.step(from: index, forward: false, count: rows.count)].id
                } else if press.characters == "\u{F729}" {
                    selection = rows.first?.id
                } else if press.characters == "\u{F72B}" {
                    selection = rows.last?.id
                } else if press.key == .escape {
                    selection = nil
                } else {
                    return .ignored
                }
                return .handled
            }
            .onChange(of: focused) { _, value in if !value { selection = nil } }
            .onChange(of: selection) { _, value in onSelectionChange(value) }
            .accessibilityValue(
                ChartAccessibility.series(
                    strings, kind: .bar, categoryCount: rows.count, seriesLabels: [strings.t(.statsPageSpending)]))
            if !rows.isEmpty && plotWidth >= 240 { valueAxis(domainMax: domainMax) }
        }
    }

    /// The name gutter (`margin.left` 160) plus the gap before the bars.
    private static let gutter: CGFloat = 172
    private static let rowHeight: CGFloat = 24
    private static let rowSpacing: CGFloat = 6

    private var amountWidth: CGFloat { min(168, max(112, rowsWidth * 0.24)) }
    private var plotWidth: CGFloat { max(0, rowsWidth - Self.gutter - amountWidth - 12) }

    /// `scaleLinear({ domain: [0, max], nice: true })`.
    private static func domainMax(_ rows: [CustomChartEntity]) -> Double {
        let maximum = rows.map { NSDecimalNumber(decimal: max(0, $0.total)).doubleValue }.max() ?? 0
        guard maximum > 0 else { return 1 }
        return ChartAxisTicks.niceDomain(0, maximum).upperBound
    }

    private func barWidth(_ row: CustomChartEntity, domainMax: Double) -> CGFloat {
        let value = NSDecimalNumber(decimal: max(0, row.total)).doubleValue
        return max(4, plotWidth * CGFloat(min(1, value / domainMax)))
    }

    /// The bottom value axis: five d3 ticks, compact amounts, centred under their positions.
    private func valueAxis(domainMax: Double) -> some View {
        let ticks = ChartAxisTicks.ticks(0, domainMax, count: 5)
        let gutter = Self.gutter
        let width = plotWidth
        return ZStack(alignment: .topLeading) {
            ForEach(ticks, id: \.self) { tick in
                Text(
                    VisionFormat.currencyAxisCompact(
                        Decimal(tick), code: currency, locale: settings.numberFormat.locale)
                )
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize()
                .alignmentGuide(.leading) { dimensions in
                    dimensions.width / 2 - (gutter + width * CGFloat(tick / domainMax))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 14, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    /// `ChartTooltip` over the hovered bar's end: the full name and the full amount.
    @ViewBuilder private func tooltip(domainMax: Double) -> some View {
        if let selection, let index = rows.firstIndex(where: { $0.id == selection }) {
            let row = rows[index]
            let y = 4 + CGFloat(index) * (Self.rowHeight + Self.rowSpacing) + Self.rowHeight / 2
            ChartHoverTooltip(
                title: row.name,
                items: [
                    ChartTooltipItem(
                        id: row.id, label: strings.t(.statsPageSpending),
                        value: VisionFormat.currency(
                            row.total, code: currency, locale: settings.numberFormat.locale,
                            fractionDigits: settings.showDecimalPlaces),
                        color: barColor(index))
                ],
                anchor: CGPoint(x: Self.gutter + barWidth(row, domainMax: domainMax), y: y),
                bounds: CGSize(width: rowsWidth, height: CGFloat(rows.count) * (Self.rowHeight + Self.rowSpacing))
            )
            .allowsHitTesting(false)
        }
    }
    private func rankedRow(_ row: CustomChartEntity, position: Int, domainMax: Double) -> some View {
        let dimmed = selection != nil && selection != row.id
        return HStack(spacing: 12) {
            Text(row.name)
                .font(.visionCallout)
                .foregroundStyle(selection == row.id ? theme.foreground : theme.secondaryLabel)
                .lineLimit(1).truncationMode(.tail)
                .frame(width: 160, alignment: .trailing)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(barColor(position))
                .frame(width: barWidth(row, domainMax: domainMax), height: 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            MoneyText(amount: row.total, currency: currency, settings: settings, signed: false, colored: false)
                .font(.visionCallout.monospacedDigit()).frame(width: amountWidth, alignment: .trailing)
        }
        .frame(height: Self.rowHeight)
        .opacity(dimmed ? 0.5 : 1)
        .contentShape(Rectangle())
        .onHover { hovering in
            if hovering { selection = row.id } else if selection == row.id { selection = nil }
        }
        .accessibilityElement(children: .combine)
        .animation(reduceMotion ? nil : .easeOut(duration: DesignTokens.Duration.fast), value: dimmed)
    }

    private func barColor(_ position: Int) -> Color {
        Color(token: theme.palette.chart1).opacity(position == 0 ? 1 : 0.78)
    }
}

struct StatisticsCategoryDonut: View {
    let rows: [StatisticsCategory]
    let settings: NativeAppSettings
    let currency: CurrencyCode
    let strings: any Localizing
    @State private var selected: String?
    private let onSelectionChange: (String?) -> Void
    @State private var angle: Double?
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        rows: [StatisticsCategory], slots: [String: CategoryColorSlots.Slot],
        settings: NativeAppSettings, currency: CurrencyCode, strings: any Localizing,
        initialSelection: String? = nil, onSelectionChange: @escaping (String?) -> Void = { _ in }
    ) {
        self.rows = rows
        self.slots = slots
        self.settings = settings
        self.currency = currency
        self.strings = strings
        _selected = State(initialValue: initialSelection)
        self.onSelectionChange = onSelectionChange
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Chart(rows) { row in
                SectorMark(
                    angle: .value(row.name, NSDecimalNumber(decimal: row.total).doubleValue), innerRadius: .ratio(0.6),
                    outerRadius: .ratio(DonutHoverMotion.outer(hovered: row.id == selected, reduceMotion: reduceMotion)),
                    angularInset: 2
                )
                .foregroundStyle(by: .value(strings.t(.categoriesTitle), row.name))
                .accessibilityLabel(CategoryPathText.title(row.name, ids: row.categoryIds, strings: strings))
                .accessibilityValue(MoneyText.text(row.total, currency: currency, settings: settings, signed: false))
            }
            .chartAngleSelection(value: $angle)
            .chartForegroundStyleScale(domain: rows.map(\.name), range: rows.map { color($0) })
            .chartLegend(.hidden)
            .chartBackground { _ in
                // `DonutChart`'s centre morph: the hovered slice's swatch and name over its amount.
                if let row = rows.first(where: { $0.id == selected }) {
                    VStack(spacing: 2) {
                        HStack(spacing: 6) {
                            Circle().fill(color(row)).frame(width: 8, height: 8)
                                .accessibilityHidden(true)
                            Text(CategoryPathText.title(row.name, ids: row.categoryIds, strings: strings)).lineLimit(1).truncationMode(.tail)
                        }
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        MoneyText(
                            amount: row.total, currency: currency, settings: settings, signed: false, colored: false
                        )
                        .font(.title3.monospacedDigit()).foregroundStyle(theme.foreground)
                    }
                    .frame(maxWidth: 170)
                    .id(row.id)
                    .transition(DonutHoverMotion.center(reduceMotion: reduceMotion))
                } else if !rows.isEmpty {
                    VStack(spacing: 3) {
                        Text(strings.t(.statisticsShownCategories, ["count": String(rows.count)]))
                            .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                        MoneyText(amount: rows.reduce(Decimal.zero) { $0 + $1.total }, currency: currency,
                            settings: settings, signed: false, colored: false).font(.headline)
                    }.frame(maxWidth: 150).accessibilityElement(children: .combine)
                }
            }
            .animation(DonutHoverMotion.arc(reduceMotion: reduceMotion), value: selected)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    // The hovered slice is worked out from the pointer here and written straight to
                    // `selected` (only on change): going through the angle binding missed a slice the
                    // pointer re-entered, because the same angle fired no change.
                    Rectangle().fill(.clear).contentShape(Rectangle()).onContinuousHover { phase in
                        let hovered: String?
                        switch phase {
                        case .ended: hovered = nil
                        case .active(let point): hovered = row(at: point, proxy: proxy, geometry: geometry)?.id
                        }
                        if selected != hovered { selected = hovered }
                    }
                }
            }
            .frame(height: 300).focusable().focused($focused)
            .onKeyPress(phases: .down) { press in
                guard !rows.isEmpty else { return .ignored }
                let index = selected.flatMap { id in rows.firstIndex { $0.id == id } }
                if press.key == .rightArrow || press.key == .downArrow {
                    selected = rows[ChartKeyboard.step(from: index, forward: true, count: rows.count)].id
                } else if press.key == .leftArrow || press.key == .upArrow {
                    selected = rows[ChartKeyboard.step(from: index, forward: false, count: rows.count)].id
                } else if press.characters == "\u{F729}" {
                    selected = rows.first?.id
                } else if press.characters == "\u{F72B}" {
                    selected = rows.last?.id
                } else if press.key == .escape {
                    selected = nil
                } else {
                    return .ignored
                }
                return .handled
            }
            .onChange(of: focused) { _, value in if !value { selected = nil } }
            .onChange(of: selected) { _, value in onSelectionChange(value) }
            .accessibilityValue(ChartAccessibility.proportion(strings, kind: .donut, names: rows.map(\.name)))
            .chartAudioGraph {
                ChartAudioGraph(
                    title: strings.t(.categoriesTitle), categories: rows.map { CategoryPathText.display($0.name) },
                    series: [
                        ChartAudioGraph.Series(
                            name: strings.t(.categoriesTitle),
                            points: rows.enumerated().map {
                                ChartAudioGraph.Point(
                                    position: $0, value: NSDecimalNumber(decimal: $1.total).doubleValue,
                                    text: MoneyText.text(
                                        $1.total, currency: currency, settings: settings, signed: false))
                            })
                    ],
                    isContinuous: false)
            }
            .onChange(of: angle) { _, value in
                guard let value else { return }
                var total = 0.0
                selected =
                    rows.first { row in
                        total += NSDecimalNumber(decimal: row.total).doubleValue
                        return value < total
                    }?.id
            }
            // #239: category, amount and share in aligned columns. The share is of the shown
            // categories, the same whole the donut divides.
            let shownTotal = rows.reduce(Decimal.zero) { $0 + $1.total }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                ForEach(rows) { row in
                    GridRow {
                        Circle().fill(color(row)).frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(CategoryPathText.title(row.name, ids: row.categoryIds, strings: strings)).frame(maxWidth: .infinity, alignment: .leading)
                        Text(MoneyText.text(row.total, currency: currency, settings: settings, signed: false))
                            .monospacedDigit().gridColumnAlignment(.trailing)
                        Text(shownTotal > 0
                            ? VisionFormat.percent(row.total / shownTotal * 100, digits: 1, locale: settings.numberFormat.locale)
                            : "—")
                            .monospacedDigit().gridColumnAlignment(.trailing)
                    }
                    .foregroundStyle(row.id == selected ? theme.foreground : theme.secondaryLabel)
                    .accessibilityElement(children: .combine)
                }
            }.font(.visionFootnote)
        }
        .chartImageActions(title: strings.t(.categoriesTitle))
    }
    /// The slice under `point`, inside the ring only.
    private func row(at point: CGPoint, proxy: ChartProxy, geometry: GeometryProxy) -> StatisticsCategory? {
        guard let plot = proxy.plotFrame else { return nil }
        let bounds = geometry[plot]
        let dx = point.x - bounds.midX
        let dy = point.y - bounds.midY
        let radius = min(bounds.width, bounds.height) / 2
        let distance = hypot(dx, dy)
        guard distance >= radius * 0.6, distance <= radius else { return nil }
        var value = atan2(dx, -dy)
        if value < 0 { value += 2 * .pi }
        let total = NSDecimalNumber(decimal: rows.reduce(0) { $0 + $1.total }).doubleValue
        let position = Double(value / (2 * .pi)) * total
        var end = 0.0
        return rows.first { row in
            end += NSDecimalNumber(decimal: row.total).doubleValue
            return position < end
        }
    }
    private let slots: [String: CategoryColorSlots.Slot]
    private func color(_ row: StatisticsCategory) -> Color {
        guard let slot = slots[row.id] else { return Self.categoryColor(row.path.first ?? row.name, theme: theme) }
        return Self.color(slot, theme: theme)
    }
    static func color(_ slot: CategoryColorSlots.Slot, theme: VisionTheme) -> Color {
        let p = theme.palette
        let base = Color(token: [p.chart1, p.chart2, p.chart3, p.chart4, p.chart5, p.chart6, p.chart7, p.chart8][
            slot.palette])
        return base.opacity([1, 0.66, 0.42][min(slot.shade, 2)])
    }
    /// A root category's hashed colour, shared by the Categories list and the trend lines.
    static func categoryColor(_ root: String, theme: VisionTheme) -> Color {
        color(CategoryColorSlots.Slot(palette: CategoryColorSlots.base(root), shade: 0), theme: theme)
    }
}
