import SwiftUI
import VisionNativeCore

struct AnalysisResultTable: View {
    let result: AnalysisResult
    var datasets: [AnalysisDataset] = []
    let shell: NativeShellModel
    /// Nil where the result cannot be re-sorted (SQL results, source-row drill-downs): the
    /// headers are then plain text instead of sort buttons that do nothing.
    var onSort: ((String) -> Void)? = nil
    /// The columns the query can sort by.
    var sortable: Set<String> = []
    /// The result's current order, for the header arrow.
    var sort: AnalysisOrder? = nil
    var onDrill: ((AnalysisRow) -> Void)? = nil
    @State private var mode = AnalysisValueDisplayMode.exact
    @State private var page = 0
    @Environment(\.visionTheme) private var theme
    private var columns: [AnalysisColumn] {
        result.effectiveColumns
    }
    private var pageSize: Int { max(1, shell.settings.defaultPageSize) }
    private var pages: Int { max(1, (result.rows.count + pageSize - 1) / pageSize) }
    private var current: Int { min(page, pages - 1) }
    private var loaded: ArraySlice<AnalysisRow> { result.rows.dropFirst(current * pageSize).prefix(pageSize) }
    private var strings: any Localizing { shell.strings }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VisionSegmentedControl(
                    selection: $mode, values: [AnalysisValueDisplayMode.exact, .formatted, .raw],
                    title: { strings.t(Self.modeKey($0)) }, size: .sm
                )
                .visionAccessibilityLabel(strings.t(.analysisDisplayValues)).fixedSize()
                Text(strings.t(.analysisDisplayPrecisionHelp)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            }
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 0) {
                    GridRow {
                        ForEach(columns) { column in
                            header(column)
                        }
                    }
                    ForEach(Array(loaded.enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(columns) { column in
                                Text(verbatim: display(row[column.id], column: column))
                                    .font(mode == .raw ? .visionCallout.monospaced() : .visionCallout)
                                    .monospacedDigit().lineLimit(1).truncationMode(.tail).frame(
                                        maxWidth: 300, alignment: .leading
                                    )
                                    .help(
                                        AnalysisPresentation.format(
                                            value: row[column.id] == .null ? .string("") : row[column.id],
                                            type: column.type, id: column.id,
                                            numberFormat: shell.settings.numberFormat.rawValue, mode: .raw)
                                    )
                                    .padding(.vertical, 9)
                                    .gridColumnAlignment(
                                        AnalysisPresentation.isNumeric(column.type) ? .trailing : .leading)
                            }
                        }.contentShape(Rectangle()).onTapGesture(count: 2) { onDrill?(row) }
                            .focusable(onDrill != nil).onKeyPress(.return) {
                                guard let onDrill else { return .ignored }
                                onDrill(row)
                                return .handled
                            }.accessibilityElement(children: .contain)
                            .accessibilityActions {
                                if let onDrill {
                                    Button(strings.t(.analysisSourceRows)) { onDrill(row) }
                                }
                            }
                    }
                }.padding(.horizontal, 12).textSelection(.enabled)
            }.overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.md).stroke(theme.border))
            if result.rows.count > pageSize {
                HStack {
                    Text(
                        strings.t(
                            "analysis.loadedPage",
                            [
                                "start": String(current * pageSize + 1),
                                "end": String(min((current + 1) * pageSize, result.rows.count)),
                                "total": String(result.rows.count),
                            ])
                    )
                    .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    Spacer()
                    Button(strings.t(.analysisPrevious)) { page = max(0, current - 1) }.disabled(current == 0)
                    Button(strings.t(.analysisNext)) { page = current + 1 }.disabled(current + 1 == pages)
                }.buttonStyle(.visionOutline).controlSize(.small).accessibilityElement(children: .contain).accessibilityLabel(strings.t(.analysisLoadedRows))
            }
        }.onChange(of: result) { page = 0 }
    }
    @ViewBuilder private func header(_ column: AnalysisColumn) -> some View {
        let active = sort?.id == column.id ? sort : nil
        if let onSort, sortable.contains(column.id) {
            Button {
                onSort(column.id)
            } label: {
                Text(label(column.id))
                Image(systemName: Self.sortSymbol(active)).font(.caption2)
                    .foregroundStyle(active == nil ? theme.tertiaryLabel : theme.primary)
                    .accessibilityHidden(true)
            }.buttonStyle(.plain).font(.visionCaption.weight(.medium))
                .padding(.vertical, 10).accessibilityLabel(label(column.id))
                .accessibilityAddTraits(.isHeader)
                .accessibilityValue(
                    Text(verbatim: TableAccessibility.sortValue(ascending: active.map { $0.direction != "desc" }, strings: strings)))
        } else {
            Text(label(column.id)).font(.visionCaption.weight(.medium)).padding(.vertical, 10)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// The header arrow: up or down for the sorted column, the neutral pair otherwise.
    static func sortSymbol(_ order: AnalysisOrder?) -> String {
        guard let order else { return "arrow.up.arrow.down" }
        return order.direction == "desc" ? "arrow.down" : "arrow.up"  // lint:allow string-literal-compare the plan's wire spelling of the sort direction
    }

    private static func modeKey(_ mode: AnalysisValueDisplayMode) -> String {
        switch mode {
        case .exact: return "analysis.exactValues"
        case .formatted: return "analysis.formattedValues"
        case .raw: return "analysis.rawValues"
        }
    }
    private func display(_ value: AnalysisValue?, column: AnalysisColumn) -> String {
        if mode == .formatted, column.type == "date", let raw = value?.stringValue {
            let parts = raw.split(separator: "-").compactMap { Int($0) }
            if raw.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil, parts.count == 3 {
                return PlannedDay(year: parts[0], month: parts[1], day: parts[2]).text(
                    format: shell.settings.dateFormat)
            }
        }
        return AnalysisPresentation.format(
            value: value, type: column.type, id: column.id,
            numberFormat: shell.settings.numberFormat.rawValue, mode: mode,
            decimalPlaces: shell.settings.showDecimalPlaces)
    }
    private func label(_ id: String) -> String {
        let catalog: [TaxValue] = datasets.map {
            .object(["fields": .array($0.fields.map(\.raw)), "measures": .array($0.measures.map(\.raw))])
        }
        return AnalysisPresentation.columnLabel(result: result.raw, id: id, datasets: catalog, strings: strings)
    }
}
