import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VisionNativeCore

/// The rows of an analysis result in a macOS table: columns are resized, moved and hidden from the
/// header, rows are selected with the mouse or the arrow keys, ⌘C copies them for a spreadsheet,
/// and a double click or Return shows the records behind a row.
struct AnalysisResultTable: View {
    let result: AnalysisResult
    var datasets: [AnalysisDataset] = []
    let shell: NativeShellModel
    /// Nil where the result cannot be re-sorted (SQL results, source-row drill-downs): a click on a
    /// header then does nothing.
    var onSort: ((String) -> Void)? = nil
    /// The columns the query can sort by.
    var sortable: Set<String> = []
    /// The result's current order, for the header arrow.
    var sort: AnalysisOrder? = nil
    var onDrill: ((AnalysisRow) -> Void)? = nil
    @State private var mode = AnalysisValueDisplayMode.exact
    @State private var selection: Set<Int> = []
    @State private var layout = TableColumnCustomization<AnalysisTableLine>()
    @State private var widths = AnalysisColumnWidths()
    @Environment(\.visionTheme) private var theme
    private var columns: [AnalysisColumn] {
        result.effectiveColumns
    }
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
            table
                .tableStyle(.inset)
                .alternatingRowBackgrounds(.disabled)
                .scrollContentBackground(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .contextMenu(forSelectionType: Int.self) { ids in
                    rowMenu(ids)
                } primaryAction: { ids in
                    drill(ids)
                }
                .onCopyCommand(perform: selection.isEmpty ? nil : { [copied(selection)] })
                .accessibilityLabel(strings.t(.analysisLoadedRows))
                .frame(height: Self.height(rows: result.rows.count))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
                .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.md).stroke(theme.border))
        }.onChange(of: result) { selection = [] }
    }

    // MARK: Table

    @ViewBuilder private var table: some View {
        let lines = result.rows.enumerated().map { AnalysisTableLine(id: $0.offset, row: $0.element) }
        let ideal = widths.ideal(columns: columns, rows: result.rows) {
            label($0)
        } text: {
            display($0, column: $1)
        }
        if onSort != nil {
            Table(lines, selection: $selection, sortOrder: order, columnCustomization: $layout) {
                TableColumnForEach(columns) { column in
                    TableColumn(label(column.id), sortUsing: AnalysisTableOrder(column: column.id)) { line in
                        cell(line, column)
                    }
                    .width(min: 48, ideal: ideal[column.id])
                    .alignment(AnalysisPresentation.isNumeric(column.type) ? .numeric : .leading)
                    .customizationID(column.id)
                }
            }
        } else {
            Table(lines, selection: $selection, columnCustomization: $layout) {
                TableColumnForEach(columns) { column in
                    TableColumn(label(column.id)) { line in
                        cell(line, column)
                    }
                    .width(min: 48, ideal: ideal[column.id])
                    .alignment(AnalysisPresentation.isNumeric(column.type) ? .numeric : .leading)
                    .customizationID(column.id)
                }
            }
        }
    }

    private func cell(_ line: AnalysisTableLine, _ column: AnalysisColumn) -> some View {
        let value = line.row[column.id]
        return Text(verbatim: display(value, column: column))
            .font(mode == .raw ? .visionCallout.monospaced() : .visionCallout)
            .monospacedDigit().lineLimit(1).truncationMode(.tail)
            .padding(.vertical, 4)
            .help(AnalysisPresentation.rawText(value == .null ? .string("") : value))
    }

    /// The table shows the order of the result, and a click on a header asks for another one.
    private var order: Binding<[AnalysisTableOrder]> {
        Binding {
            guard let sort else { return [] }
            let down = sort.direction == "desc"  // lint:allow string-literal-compare the plan's wire spelling of the sort direction
            return [AnalysisTableOrder(column: sort.id, order: down ? .reverse : .forward)]
        } set: { orders in
            if let column = orders.first?.column, sortable.contains(column) { onSort?(column) }
        }
    }

    /// A short result is shown whole; a long one scrolls inside the table.
    private static func height(rows: Int) -> CGFloat { min(520, 40 + CGFloat(max(rows, 2)) * 30) }

    // MARK: Actions

    @ViewBuilder private func rowMenu(_ ids: Set<Int>) -> some View {
        if !ids.isEmpty {
            if onDrill != nil, ids.count == 1 {
                Button(strings.t(.analysisSourceRows), systemImage: "list.bullet.rectangle") { drill(ids) }
                Divider()
            }
            Button(strings.t(.menuTransactionCopy), systemImage: "tablecells") { write(text(ids)) }
            if let row = ids.first.flatMap({ result.rows.indices.contains($0) ? result.rows[$0] : nil }), ids.count == 1 {
                Menu(strings.t(.menuCopy), systemImage: "doc.on.doc") {
                    ForEach(columns) { column in
                        Button(label(column.id)) { write(AnalysisTableText.value(row[column.id], column: column)) }
                    }
                }
            }
        }
    }

    private func drill(_ ids: Set<Int>) {
        guard let onDrill, ids.count == 1, let id = ids.first, result.rows.indices.contains(id) else { return }
        onDrill(result.rows[id])
    }

    private func text(_ ids: Set<Int>) -> String {
        let rows = ids.sorted().filter(result.rows.indices.contains).map { result.rows[$0] }
        return AnalysisTableText.text(rows, columns: columns, titles: columns.map { label($0.id) })
    }

    private func write(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The rows as a table for spreadsheets and as plain text for everything else.
    private func copied(_ ids: Set<Int>) -> NSItemProvider {
        let text = text(ids)
        let provider = NSItemProvider(object: text as NSString)
        let data = Data(text.utf8)
        provider.registerDataRepresentation(for: .utf8TabSeparatedText, visibility: .all) { @Sendable completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    // MARK: Text

    private static func modeKey(_ mode: AnalysisValueDisplayMode) -> String {
        switch mode {
        case .exact: return "analysis.exactValues"
        case .formatted: return "analysis.formattedValues"
        case .raw: return "analysis.rawValues"
        }
    }
    private func display(_ value: AnalysisValue?, column: AnalysisColumn) -> String {
        if mode == .formatted, column.type == AnalysisValueType.date, let raw = value?.stringValue {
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

/// One row of the table, by its place in the result.
nonisolated struct AnalysisTableLine: Identifiable, Sendable {
    let id: Int
    let row: AnalysisRow
}

/// Which column a header stands for. The rows come sorted, so it never compares them.
private nonisolated struct AnalysisTableOrder: SortComparator, Sendable {
    let column: String
    var order: SortOrder = .forward

    func compare(_ lhs: AnalysisTableLine, _ rhs: AnalysisTableLine) -> ComparisonResult { .orderedSame }
}

/// The width each column starts with: its title and its first rows, measured once per result.
private final class AnalysisColumnWidths {
    private static let sample = 100
    private var columns: [AnalysisColumn] = []
    private var rows: [AnalysisRow] = []
    private var widths: [String: CGFloat] = [:]

    func ideal(
        columns: [AnalysisColumn], rows: [AnalysisRow], title: (String) -> String,
        text: (AnalysisValue?, AnalysisColumn) -> String
    ) -> [String: CGFloat] {
        if !widths.isEmpty, rows == self.rows, columns == self.columns { return widths }
        self.columns = columns
        self.rows = rows
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: CGFloat(DesignTokens.Typography.callout.size), weight: .regular)
        func width(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }
        widths = [:]
        for column in columns {
            // The arrow of the sorted column needs its place beside the title.
            let widest = rows.prefix(Self.sample).map { width(text($0[column.id], column)) }.max() ?? 0
            widths[column.id] = min(300, max(widest, width(title(column.id)) + 20) + 14).rounded(.up)
        }
        return widths
    }
}
