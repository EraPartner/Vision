import SwiftUI
import VisionNativeCore

struct AnalysisResultCharts: View {
    let result: AnalysisResult
    @Binding var spec: TaxValue
    let shell: NativeShellModel
    var labels: [String: String] = [:]
    @State private var selected: Int?
    /// The scatter series under the pointer; nil reads every series of the selected row.
    @State private var selectedSeries: Int?
    @State private var tableExpanded = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var columns: [AnalysisColumn] {
        result.effectiveColumns
    }
    private var kind: AnalysisChartKind {
        spec["kind"]?.stringValue.flatMap(AnalysisChartKind.init(rawValue:)) ?? .bar
    }
    private var xID: String { spec["x"]?.stringValue ?? "" }  // lint:allow raw-id analysis chart column key, not an API entity
    private var yIDs: [String] {
        let values = spec["y"]?.arrayValue?.compactMap(\.stringValue) ?? spec["y"]?.stringValue.map { [$0] } ?? []
        return values.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
    @State private var preparation = Preparation()
    private var points: [Point] { prepared.points }
    private var omitted: Int { prepared.omitted }
    /// The points of the shown result and axes, read from the rows once and not on every pointer
    /// move.
    private var prepared: Preparation {
        preparation.update(Preparation.Key(result: result, kind: kind, x: xID, y: yIDs)) { key in
            key.result.rows.enumerated().map { index, row in
                Point(
                    index: index, label: AnalysisPresentation.rawText(row[key.x]), x: coordinate(row[key.x]),
                    values: key.y.map { coordinate(row[$0]) }, raw: row)
            }
        }
        return preparation
    }
    private var unavailable: String? {
        if !AnalysisPresentation.isComplete(result.raw) { return "analysis.ext.chart.complete" }
        if !AnalysisPresentation.compatibleChartUnits(result: result.raw, series: yIDs) {
            return "analysis.ext.chart.units"
        }
        if xID.isEmpty || yIDs.isEmpty { return "analysis.ext.chart.select" }
        if kind == .waterfall && omitted > 0 { return "analysis.ext.chart.waterfallMissing" }
        if kind == .waterfall && yIDs.count != 1 { return "analysis.ext.chart.oneSeries" }
        if points.isEmpty { return "analysis.ext.chart.empty" }
        return nil
    }
    private var xOptions: [VisionSelectOption<String>] {
        var options = [VisionSelectOption(value: "", title: "—")]
        for column in columns { options.append(VisionSelectOption(value: column.id, title: label(column.id))) }
        return options
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VisionSegmentedControl(
                selection: Binding(get: { kind }, set: { spec["kind"] = .string($0.rawValue) }),
                values: AnalysisChartKind.allCases,
                title: { strings.t("analysis.ext.chart.\($0.rawValue)") }, label: strings.t(.analysisExtChartType))
            VStack(alignment: .leading, spacing: 8) {
                Text(strings.t(.analysisExtChartX)).font(.visionCallout.weight(.medium))
                VisionSelect(
                    selection: Binding(get: { xID }, set: { spec["x"] = .string($0) }), options: xOptions,
                    accessibilityLabel: strings.t(.analysisExtChartX), expands: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(strings.t(.analysisExtChartSeries)).font(.visionCallout.weight(.medium))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], alignment: .leading) {
                    ForEach(columns.filter { AnalysisPresentation.isNumeric($0.type) }) { column in
                        Toggle(
                            label(column.id),
                            isOn: Binding(
                                get: { yIDs.contains(column.id) },
                                set: { on in
                                    spec["y"] = .array(
                                        (on ? yIDs + [column.id] : yIDs.filter { $0 != column.id }).map(TaxValue.string)
                                    )
                                })
                        ).toggleStyle(.visionCheckbox)
                    }
                }
            }
            if let unavailable {
                Text(strings.t(unavailable)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            } else {
                Text(
                    strings.t(
                        "analysis.ext.chart.coverage", ["rows": String(points.count), "missing": String(omitted)])
                )
                .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                canvas
                if let selected, points.indices.contains(selected) {
                    Text(readout(points[selected], series: selectedSeries)).font(.visionCaption).monospacedDigit()
                        .textSelection(.enabled)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                // The shared legend: wraps by width, and long names wrap inside their entry.
                ChartLegendRow(
                    items: yIDs.enumerated().map { index, id in
                        ChartLegendItem(
                            id: id, label: seriesLabel(id), color: color(index),
                            dashed: kind == .line && AnalysisSeriesStyle.isDashed(index))
                    })
                DisclosureGroup(strings.t(.analysisExtChartTable), isExpanded: $tableExpanded) {
                    detailTable.font(.visionCaption).monospacedDigit().textSelection(.enabled)
                }
            }
        }.onChange(of: spec) { clearSelection() }.onChange(of: result) { clearSelection() }
    }
    @ViewBuilder private var detailTable: some View {
        if LongList.isLong(points.count) {
            let ids = [xID] + yIDs
            let points = points
            AnalysisLongTable(
                headers: ids.map(seriesLabel), rowCount: points.count, widest: widestCells(ids, points),
                cell: { row, column in formatted(points[row].raw[ids[column]], id: ids[column]) })
        } else {
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                    GridRow {
                        Text(seriesLabel(xID))
                        ForEach(yIDs, id: \.self) { Text(seriesLabel($0)) }
                    }.fontWeight(.medium)
                    ForEach(points) { point in
                        GridRow {
                            Text(verbatim: formatted(point.raw[xID], id: xID))
                            ForEach(yIDs, id: \.self) { Text(verbatim: formatted(point.raw[$0], id: $0)) }
                        }
                    }
                }
                .padding(.top, 10)
            }
        }
    }
    /// Each column's widest cells, found once per result, axes and formats.
    private func widestCells(_ ids: [String], _ points: [Point]) -> [[String]] {
        let key = Preparation.CellKey(
            revision: preparation.revision, dateFormat: shell.settings.dateFormat,
            numberFormat: shell.settings.numberFormat, hidesBalances: BalancePrivacy.isHidden)
        return preparation.widestCells(key) {
            ids.map { id in LongList.widest(points.map { formatted($0.raw[id], id: id) }) }
        }
    }
    private var canvas: some View {
        GeometryReader { geometry in
            let points = points
            let model = preparation.drawing(size: geometry.size)
            AnalysisChartCanvas(
                key: .init(
                    revision: preparation.revision, size: geometry.size, theme: theme.selection,
                    isPrintReport: theme.isPrintReport, dateFormat: shell.settings.dateFormat,
                    numberFormat: shell.settings.numberFormat, hidesBalances: BalancePrivacy.isHidden)
            ) { context in
                for step in 0...4 {
                    let value = model.minimum + model.span * Double(step) / 4
                    let y = model.y(value)
                    var line = Path()
                    line.move(to: CGPoint(x: model.left, y: y))
                    line.addLine(to: CGPoint(x: model.right, y: y))
                    context.stroke(line, with: .color(theme.border.opacity(0.5)), lineWidth: 1)
                    let tick = Text(tick(value)).font(.caption2).foregroundColor(theme.secondaryLabel)
                    context.draw(tick, at: CGPoint(x: model.left - 8, y: y), anchor: .trailing)
                }
                var zero = Path()
                zero.move(to: CGPoint(x: model.left, y: model.y(0)))
                zero.addLine(to: CGPoint(x: model.right, y: model.y(0)))
                context.stroke(zero, with: .color(theme.foreground.opacity(0.4)), lineWidth: 1)
                for index in yIDs.indices {
                    if kind == .line {
                        var line = Path()
                        var started = false
                        for point in points {
                            guard let value = point.values[index] else {
                                started = false
                                continue
                            }
                            let coordinate = CGPoint(x: model.x(point), y: model.y(value))
                            if started {
                                line.addLine(to: coordinate)
                            } else {
                                line.move(to: coordinate)
                                started = true
                            }
                        }
                        // Past the palette's colours the lines turn dashed, so the first and the
                        // seventh series never draw alike.
                        context.stroke(
                            line, with: .color(color(index)),
                            style: StrokeStyle(lineWidth: 2, dash: AnalysisSeriesStyle.dash(index)))
                    } else {
                        for point in points {
                            guard let value = point.values[index], kind != .scatter || point.x != nil,
                                kind != .waterfall || index == 0
                            else { continue }
                            if kind == .scatter {
                                let rect = CGRect(x: model.x(point) - 4, y: model.y(value) - 4, width: 8, height: 8)
                                context.fill(Path(ellipseIn: rect), with: .color(color(index)))
                            } else {
                                let ends = model.ends[point.index][index]
                                let barWidth =
                                    kind == .bar ? model.step * 0.72 / Double(max(1, yIDs.count)) : model.step * 0.72
                                let originX =
                                    model.x(point) - model.step * 0.36 + (kind == .bar ? Double(index) * barWidth : 0)
                                let rect = CGRect(
                                    x: originX, y: min(model.y(ends.0), model.y(ends.1)), width: max(1, barWidth),
                                    height: abs(model.y(ends.0) - model.y(ends.1)))
                                context.fill(
                                    Path(rect),
                                    with: .color(
                                        kind == .waterfall ? (value < 0 ? theme.loss : theme.gain) : color(index)))
                            }
                        }
                    }
                }
                // As many labels as the plot's width holds, each cut with an ellipsis to its slot
                // (a hard 20-character cut drew "Operating expense – office" and "– travel" alike);
                // the readout keeps the full name.
                let plotWidth = model.right - model.left
                let labelStride = AnalysisAxisLabels.stride(count: points.count, width: plotWidth)
                let slot = AnalysisAxisLabels.slot(count: points.count, stride: labelStride, width: plotWidth)
                for point in points where point.index % labelStride == 0 {
                    if kind != .scatter || point.x != nil {
                        context.draw(
                            Text(AnalysisAxisLabels.fit(formatted(point.raw[xID], id: xID), width: slot)).font(.caption2)
                                .foregroundStyle(theme.secondaryLabel),
                            at: CGPoint(x: model.x(point), y: model.bottom + 20), anchor: .top)
                    }
                }
            }.equatable().onContinuousHover { phase in
                switch phase {
                case .active(let position):
                    if kind == .scatter {
                        // The web attaches a readout to each mark: hit-test both axes and the series,
                        // and read nothing over empty plot space.
                        let hit = AnalysisScatterHit.nearest(
                            to: position, marks: scatterMarks(model), radius: AnalysisScatterHit.radius)
                        selected = hit?.row
                        selectedSeries = hit?.series
                    } else {
                        selectedSeries = nil
                        selected =
                            points.min { abs(model.x($0) - position.x) < abs(model.x($1) - position.x) }?.index
                    }
                case .ended: clearSelection()
                }
            }.focusable().onKeyPress(phases: .down) { key in
                if key.key == .leftArrow {
                    selected = max(0, (selected ?? 0) - 1)
                } else if key.key == .rightArrow {
                    selected = min(points.count - 1, (selected ?? -1) + 1)
                } else if key.characters == "\u{F729}" {
                    selected = 0
                } else if key.characters == "\u{F72B}" {
                    selected = points.count - 1
                } else if key.key == .escape {
                    clearSelection()
                } else {
                    return .ignored
                }
                selectedSeries = nil
                if let selected { AccessibilityNotification.Announcement(readout(points[selected])).post() }
                return .handled
            }.accessibilityLabel(kindTitle)
                .accessibilityValue(
                    selected.flatMap { points.indices.contains($0) ? readout(points[$0], series: selectedSeries) : nil }
                        ?? "")
        }.frame(height: 330)
            .chartImageActions(title: kindTitle)
    }
    private var kindTitle: String { strings.t("analysis.ext.chart.\(kind.rawValue)") }
    private func clearSelection() {
        selected = nil
        selectedSeries = nil
    }
    /// Every drawn scatter mark, at the centre the canvas draws it.
    private func scatterMarks(_ model: Drawing) -> [AnalysisScatterHit.Mark] {
        points.flatMap { point -> [AnalysisScatterHit.Mark] in
            guard point.x != nil else { return [] }
            return point.values.enumerated().compactMap { series, value in
                value.map {
                    AnalysisScatterHit.Mark(
                        row: point.index, series: series, center: CGPoint(x: model.x(point), y: model.y($0)))
                }
            }
        }
    }
    /// A scatter mark reads its own series, as the web mark's title does; otherwise every series.
    private func readout(_ point: Point, series: Int? = nil) -> String {
        let ids = series.flatMap { yIDs.indices.contains($0) ? [yIDs[$0]] : nil } ?? yIDs
        return "\(formatted(point.raw[xID], id: xID)): "
            + ids.map { "\(seriesLabel($0)) \(formatted(point.raw[$0], id: $0))" }.joined(separator: "; ")
    }
    private func label(_ id: String) -> String { labels[id] ?? columns.first { $0.id == id }?.label ?? id }
    private func seriesLabel(_ id: String) -> String {
        guard let unit = columns.first(where: { $0.id == id })?.unit else { return label(id) }
        let kinds = ["money", "quantity", "ratio", "number", "dimensionless", "currency"]
        let optionKey = "analysis.ext.workbench.option.\(unit.kind)"
        let option = strings.t(optionKey)
        let kind =
            kinds.contains(unit.kind)
            ? strings.t("analysis.ext.chart.unit.\(unit.kind)") : option == optionKey ? unit.kind : option
        let currency =
            unit.currency ?? unit.currencyColumn.map { AnalysisPresentation.rawText(result.rows.first?[$0]) } ?? ""
        return "\(label(id)) (\([kind, currency].filter { !$0.isEmpty }.joined(separator: " ")))"
    }
    private func formatted(_ value: TaxValue?, id: String) -> String {
        let type = columns.first { $0.id == id }?.type ?? "string"
        if type == AnalysisValueType.date, let raw = value?.stringValue {
            let parts = raw.split(separator: "-").compactMap { Int($0) }
            if raw.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil, parts.count == 3 {
                return PlannedDay(year: parts[0], month: parts[1], day: parts[2]).text(
                    format: shell.settings.dateFormat)
            }
        }
        return AnalysisPresentation.format(
            value: value, type: type, id: id, numberFormat: shell.settings.numberFormat.rawValue)
    }
    private func color(_ index: Int) -> Color {
        let p = theme.palette
        let colors = [p.chart1, p.chart2, p.chart3, p.chart4, p.chart5, p.chart6]
        return Color(token: colors[index % colors.count])
    }
    private func tick(_ value: Double) -> String {
        if BalancePrivacy.isHidden { return BalancePrivacy.mask }
        let locale = shell.settings.numberFormat.locale
        let formatter = FormatterCache.shared("analysis.tick|\(locale.identifier)") {
            () -> NumberFormatter in
            let made = NumberFormatter()
            made.locale = locale
            made.numberStyle = .decimal
            made.usesSignificantDigits = true
            made.maximumSignificantDigits = 5
            return made
        }
        return formatter.string(from: NSNumber(value: value)) ?? String(value)
    }
    private func coordinate(_ raw: TaxValue?) -> Double? {
        guard let raw, raw != .null, raw.boolValue == nil, raw != .string("") else { return nil }
        let text = AnalysisPresentation.rawText(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return 0 }
        for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where text.lowercased().hasPrefix(prefix) {
            let digits = text.dropFirst(2)
            guard !digits.isEmpty else { return nil }
            var value = 0.0
            for character in digits {
                guard let digit = Int(String(character), radix: radix) else { return nil }
                value = value * Double(radix) + Double(digit)
            }
            return value.isFinite ? value : nil
        }
        guard
            text.range(of: #"^[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$"#, options: .regularExpression)
                != nil,
            let value = Double(text), value.isFinite
        else { return nil }
        return value
    }
    /// The last prepared chart; `revision` counts the preparations.
    private final class Preparation {
        struct Key: Equatable {
            let result: AnalysisResult
            let kind: AnalysisChartKind
            let x: String
            let y: [String]
        }
        private(set) var points: [Point] = []
        private(set) var omitted = 0
        private(set) var revision = 0
        private var key: Key?
        private var drawn: Drawing?

        struct CellKey: Equatable {
            let revision: Int
            let dateFormat: AppDateFormat
            let numberFormat: NumberFormat
            let hidesBalances: Bool
        }
        private var cells: (key: CellKey, widest: [[String]])?

        func widestCells(_ key: CellKey, make: () -> [[String]]) -> [[String]] {
            if let cells, cells.key == key { return cells.widest }
            let widest = make()
            cells = (key, widest)
            return widest
        }

        func update(_ key: Key, points make: (Key) -> [Point]) {
            guard self.key != key else { return }
            self.key = key
            points = make(key)
            omitted = points.filter { $0.values.contains(nil) || (key.kind == .scatter && $0.x == nil) }.count
            revision += 1
            drawn = nil
        }
        func drawing(size: CGSize) -> Drawing {
            if let drawn, drawn.size == size { return drawn }
            let made = Drawing(points: points, kind: key?.kind ?? .bar, size: size)
            drawn = made
            return made
        }
    }
    private struct Point: Identifiable {
        let index: Int
        let label: String
        let x: Double?
        let values: [Double?]
        let raw: AnalysisRow
        var id: Int { index }
    }
    /// These Double sums only position drawn segments. No sum is exposed as a financial value.
    private struct Drawing {
        let points: [Point]
        let kind: AnalysisChartKind
        let size: CGSize
        let ends: [[(Double, Double)]]
        let minimum: Double
        let span: Double
        let xmin: Double
        let xspan: Double
        var left: Double { 75 }
        var right: Double { max(76, size.width - 20) }
        var bottom: Double { max(21, size.height - 60) }
        var step: Double { (right - left) / Double(max(1, points.count)) }
        init(points: [Point], kind: AnalysisChartKind, size: CGSize) {
            self.points = points
            self.kind = kind
            self.size = size
            var cumulative = 0.0
            ends = points.map { point in
                var positive = 0.0
                var negative = 0.0
                return point.values.map { optional in
                    let value = optional ?? 0
                    if kind == .waterfall {
                        let start = cumulative
                        cumulative += value
                        return (start, cumulative)
                    }
                    if kind == .stackedBar {
                        if value >= 0 {
                            let start = positive
                            positive += value
                            return (start, positive)
                        }
                        let start = negative
                        negative += value
                        return (start, negative)
                    }
                    return (0, value)
                }
            }
            let domain = ends.flatMap { $0.flatMap { [$0.0, $0.1] } }
            minimum = min(0, domain.min() ?? 0)
            let maximum = max(0, domain.max() ?? 0)
            span = maximum - minimum == 0 ? 1 : maximum - minimum
            let xs = points.compactMap(\.x)
            xmin = xs.min() ?? 0
            let xmax = xs.max() ?? 0
            xspan = xmax - xmin == 0 ? 1 : xmax - xmin
        }
        func y(_ value: Double) -> Double { 20 + ((minimum + span - value) / span) * (bottom - 20) }
        func x(_ point: Point) -> Double {
            kind == .scatter
                ? left + ((point.x ?? xmin) - xmin) / xspan * (right - left) : left + step * (Double(point.index) + 0.5)
        }
    }
}

/// The chart's detail table for many rows: the short table's layout, with only the visible rows made.
struct AnalysisLongTable: View {
    let headers: [String]
    let rowCount: Int
    /// Per column, the cells that can be the widest.
    let widest: [[String]]
    let cell: (_ row: Int, _ column: Int) -> String
    @State private var widths: [Int: CGFloat] = [:]
    @State private var availableWidth: CGFloat?

    private var overflows: Bool {
        guard let availableWidth else { return false }
        return widths.values.reduce(0, +) + 18 * CGFloat(max(0, headers.count - 1)) > availableWidth + 0.5
    }

    /// Sideways scrolling only when the columns need it: inside a second scroll view SwiftUI may
    /// build every row.
    var body: some View {
        Group {
            if overflows {
                ScrollView(.horizontal) { table.padding(.top, 10) }
            } else {
                table.padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if availableWidth != width { availableWidth = width }
        }
    }
    private var table: some View {
        VStack(alignment: .leading, spacing: 8) {
            row { headers[$0] }.fontWeight(.medium)
                .background(alignment: .topLeading) { sizers.hidden().accessibilityHidden(true) }
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(0..<rowCount, id: \.self) { index in row { cell(index, $0) } }
            }
        }
    }
    private func row(_ text: @escaping (Int) -> String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            ForEach(headers.indices, id: \.self) { column in
                Text(verbatim: text(column)).frame(width: widths[column], alignment: .leading)
            }
        }
    }
    /// The column widths a `Grid` would find by laying out every row.
    private var sizers: some View {
        ForEach(headers.indices, id: \.self) { column in
            ZStack {
                Text(verbatim: headers[column]).fontWeight(.medium)
                ForEach(widest[column], id: \.self) { Text(verbatim: $0) }
            }
            .fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width.rounded(.up) } action: { widths[column] = $0 }
        }
    }
}

/// The drawn chart. It is drawn again only when something it shows changes, so the pointer
/// moving over it redraws nothing.
private struct AnalysisChartCanvas: View, Equatable {
    nonisolated struct Key: Equatable {
        let revision: Int
        let size: CGSize
        let theme: ThemeSelection
        let isPrintReport: Bool
        let dateFormat: AppDateFormat
        let numberFormat: NumberFormat
        let hidesBalances: Bool
    }
    let key: Key
    let draw: (GraphicsContext) -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }

    var body: some View { Canvas { context, _ in draw(context) } }
}

/// Scatter pointer targeting: the mark nearest the pointer in both coordinates, within a radius
/// a little larger than the drawn dot. Later marks are drawn on top, so they win ties.
enum AnalysisScatterHit {
    struct Mark: Equatable {
        let row: Int
        let series: Int
        let center: CGPoint
    }
    /// The drawn dot has radius 4; 8 keeps it easy to acquire without reaching neighbours.
    static let radius: CGFloat = 8

    static func nearest(to point: CGPoint, marks: [Mark], radius: CGFloat) -> Mark? {
        var best: Mark?
        var bestDistance = radius
        for mark in marks {
            let distance = hypot(mark.center.x - point.x, mark.center.y - point.y)
            if distance <= bestDistance {
                best = mark
                bestDistance = distance
            }
        }
        return best
    }
}

/// Analysis series past the palette repeat a colour, so they change line style instead.
enum AnalysisSeriesStyle {
    static let paletteSize = 6
    static func isDashed(_ index: Int) -> Bool { (index / paletteSize) % 2 == 1 }
    static func dash(_ index: Int) -> [CGFloat] { isDashed(index) ? [6, 4] : [] }
}

/// Category labels under an Analysis chart: as many as fit, each cut to its slot.
enum AnalysisAxisLabels {
    /// The least room one label gets.
    static let minimumSlot = 72.0
    /// An average `.caption2` character, for the cut.
    static let characterWidth = 6.0

    static func stride(count: Int, width: Double) -> Int {
        let fitting = max(1, Int(width / minimumSlot))
        return max(1, Int(ceil(Double(count) / Double(fitting))))
    }

    static func slot(count: Int, stride: Int, width: Double) -> Double {
        let shown = max(1, (count + stride - 1) / stride)
        return width / Double(shown)
    }

    static func fit(_ label: String, width: Double) -> String {
        let limit = max(4, Int(width / characterWidth))
        guard label.count > limit else { return label }
        return String(label.prefix(limit - 1)) + "…"
    }
}
