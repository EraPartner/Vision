import SwiftUI
import VisionNativeCore

struct AnalysisResultPivot: View {
    let model: AnalysisModel
    let dataset: AnalysisDataset
    let shell: NativeShellModel
    private enum PivotAxis: String, CaseIterable { case rows, columns, values }
    @State private var choosing: PivotAxis?
    @State private var search = ""
    @State private var expandedRows: Set<String> = []
    @State private var expandedColumns: Set<String> = []
    @State private var percentages = false
    @State private var errorDetails = false
    @State private var hasRun = false
    @State private var matrixCache = MatrixCache()
    @State private var matrixRevision = 0
    @FocusState private var addFocus: PivotAxis?
    @FocusState private var searchFocused: Bool
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var config: AnalysisPivotConfig { model.pivotConfig }
    private var result: AnalysisPivotResult? { hasRun ? model.pivotResult : nil }
    private var rowDepth: Int { min(1, config.rows.count) }
    private var columnDepth: Int { min(1, config.columns.count) }
    private var rowIDs: [String] { unique((result?.partitions ?? []) + config.rows) }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 20) {
                ForEach(PivotAxis.allCases, id: \.self) { axis in axisEditor(axis) }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(strings.t(.analysisExtPivotFiltersHelp)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                Text(strings.t(.analysisExtPivotFilterField)).font(.visionCallout.weight(.medium))
                VisionSelect(
                    selection: Binding(
                        get: { "" },
                        set: { id in
                            if !id.isEmpty {
                                model.pivotConfig.filters.append(.init(fieldId: id, operator: "eq", value: .string("")))
                            }
                        }),
                    options: filterFieldOptions,
                    accessibilityLabel: strings.t(.analysisExtPivotFilterField), expands: true)
                ForEach(Array(config.filters.enumerated()), id: \.offset) { index, filter in
                    HStack {
                        let value = Binding(
                            get: {
                                filter.value == .null || filter.value == nil
                                    ? "" : AnalysisPresentation.rawText(filter.value)
                            },
                            set: { (text: String) in
                                guard model.pivotConfig.filters.indices.contains(index) else { return }
                                model.pivotConfig.filters[index].value =
                                    dataset.fields.first { $0.id == filter.fieldId }?.type == AnalysisValueType.boolean
                                    ? .bool(Bool(text) == true) : .string(text)
                            })
                        if model.isNumberFilter(filter) {
                            AnalysisNumberField(
                                title: fieldLabel(filter.fieldId), value: value, format: shell.settings.numberFormat)
                        } else {
                            TextField(fieldLabel(filter.fieldId), text: value)
                        }
                        Button(strings.t(.analysisExtRemove)) { model.pivotConfig.filters.remove(at: index) }
                            .buttonStyle(.visionOutline).controlSize(.small)
                    }
                }
            }
            HStack {
                Button(strings.t(model.isPivotLoading ? "analysis.ext.pivot.running" : "analysis.ext.pivot.run")) {
                    hasRun = true
                    EventTask.start { await model.runPivot() }
                }.buttonStyle(.visionPrimary).disabled(model.isPivotLoading || config.values.isEmpty)
                Toggle(strings.t(.analysisExtPivotShare), isOn: $percentages).toggleStyle(.visionSwitch)
            }
            if let error = model.pivotError {
                VStack(alignment: .leading) {
                    Text(strings.t(.analysisExtPivotFailed))
                    DisclosureGroup(strings.t(.analysisExtPivotErrorDetails), isExpanded: $errorDetails) {
                        Text(verbatim: error).textSelection(.enabled).padding(.top, 8)
                    }
                }.foregroundStyle(theme.destructive)
            } else if result == nil && !model.isPivotLoading {
                Text(
                    strings.t(
                        config.values.isEmpty
                            ? "analysis.ext.pivot.chooseValue"
                            : hasRun ? "analysis.ext.pivot.rerun" : "analysis.ext.pivot.ready")
                )
                .foregroundStyle(theme.secondaryLabel)
            }
            if let result {
                if result.coverage.financialComplete == false {
                    Text(
                        strings.t(
                            .analysisExtPivotPartial, ["missing": String(result.coverage.unavailableRows ?? 0)])
                    )
                    .foregroundStyle(theme.warning)
                }
                Text(strings.t(.analysisExtPivotComplete, ["rows": String(result.coverage.rows)]))
                    .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                if presentation.rows.isEmpty { Text(strings.t(.analysisExtPivotEmpty)) } else { matrix }
            }
        }.onChange(of: config) {
            choosing = nil
            search = ""
            expandedRows = []
            expandedColumns = []
        }
        .onChange(of: model.plan) {
            expandedRows = []
            expandedColumns = []
        }
    }
    private var filterFieldOptions: [VisionSelectOption<String>] {
        var options = [VisionSelectOption(value: "", title: "—")]
        for field in dataset.fields { options.append(VisionSelectOption(value: field.id, title: fieldLabel(field.id))) }
        return options
    }
    private func axisEditor(_ axis: PivotAxis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.t(.analysisExtPivot, of: axis.rawValue)).font(.headline)
            Text(strings.t(.analysisExtPivotHelp, of: axis.rawValue)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            ForEach(Array(ids(axis).enumerated()), id: \.element) { index, id in
                HStack(spacing: 6) {
                    Text("\(index + 1). \(fieldLabel(id))").frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        move(axis, index, -1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(index == 0).accessibilityLabel(
                        strings.t(.analysisExtPivotMoveUp, ["field": fieldLabel(id)]))
                    Button {
                        move(axis, index, 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(index + 1 == ids(axis).count).accessibilityLabel(
                        strings.t(.analysisExtPivotMoveDown, ["field": fieldLabel(id)]))
                    Button {
                        set(axis, ids(axis).filter { $0 != id })
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(strings.t(.analysisExtPivotRemoveField, ["field": fieldLabel(id)]))
                }.buttonStyle(.vision(.ghost, size: .iconXs)).font(.visionCaption)
            }
            Button(strings.t(.analysisExtPivotAddField)) {
                choosing = choosing == axis ? nil : axis
                search = ""
                searchFocused = choosing != nil
            }.buttonStyle(.visionOutline).controlSize(.small).focused($addFocus, equals: axis)
            if choosing == axis {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(strings.t(.analysisExtPivotSearchFields), text: $search).textFieldStyle(.vision)
                        .focused($searchFocused)
                    let fields = (axis == .values ? dataset.measures : dataset.fields).filter {
                        !ids(axis).contains($0.id)
                            && (search.isEmpty || ($0.label ?? $0.id).localizedCaseInsensitiveContains(search))
                    }
                    if fields.isEmpty { Text(strings.t(.analysisExtPivotNoFields)).font(.visionCaption) }
                    ScrollView {
                        LazyVStack(alignment: .leading) {
                            ForEach(fields) { field in
                                Button(fieldLabel(field.id)) {
                                    set(axis, ids(axis) + [field.id])
                                    closePicker(axis)
                                }
                                .buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.frame(maxHeight: 180)
                }.padding(10).background(theme.foreground.opacity(0.04), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
                    .onKeyPress(.escape) {
                        closePicker(axis)
                        return .handled
                    }
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
    private func closePicker(_ axis: PivotAxis) {
        choosing = nil
        search = ""
        addFocus = axis
    }
    private func ids(_ axis: PivotAxis) -> [String] {
        switch axis {
        case .rows: config.rows
        case .columns: config.columns
        case .values: config.values
        }
    }
    private func set(_ axis: PivotAxis, _ ids: [String]) {
        switch axis {
        case .rows: model.pivotConfig.rows = ids
        case .columns: model.pivotConfig.columns = ids
        case .values: model.pivotConfig.values = ids
        }
    }
    private func move(_ axis: PivotAxis, _ index: Int, _ by: Int) {
        var values = ids(axis)
        guard values.indices.contains(index + by) else { return }
        values.swapAt(index, index + by)
        set(axis, values)
    }
    private func fieldLabel(_ id: String) -> String {
        let label = (dataset.fields + dataset.measures).first { $0.id == id }?.label ?? id
        return AnalysisPresentation.catalogLabel(label, strings: strings)
    }
    private func columnKey(_ row: AnalysisRow, _ depth: Int) -> String { matrixInputs.columnKey(row, depth) }
    private var matrixInputs: AnalysisPivotMatrixInputs {
        AnalysisPivotMatrixInputs(
            result: result, config: config, expandedRows: expandedRows, expandedColumns: expandedColumns)
    }
    @MainActor
    private final class MatrixCache {
        /// The last matrix built, by either path, and the inputs it was built from.
        var entry: (inputs: AnalysisPivotMatrixInputs, value: PivotMatrixPresentation)?
        /// The inputs of the off-main build in flight.
        var pending: AnalysisPivotMatrixInputs?
    }
    /// The matrix for the current result, configuration and expansion. A new result or
    /// configuration is built here, so the grid never shows (or drills into) cells of the
    /// previous query under the new headers; an expansion change of the same query is built off
    /// the main actor while the previous matrix stays on screen, and lands only if it is still
    /// for the inputs last asked for (the version check).
    private var presentation: PivotMatrixPresentation {
        // An off-main build bumps this when it lands, which re-renders the matrix.
        _ = matrixRevision
        let inputs = matrixInputs
        if let entry = matrixCache.entry, entry.inputs == inputs {
            // Back at the shown inputs (a row expanded then collapsed again): the build for the
            // expansion must not land and reopen the row.
            matrixCache.pending = nil
            return entry.value
        }
        let sameQuery = matrixCache.entry.map { $0.inputs.result == inputs.result && $0.inputs.config == inputs.config }
        guard let shown = matrixCache.entry, sameQuery == true else {
            matrixCache.pending = nil
            let interval = NativePerformance.begin("Analysis.pivot")
            defer { NativePerformance.end("Analysis.pivot", interval) }
            let value = inputs.build()
            matrixCache.entry = (inputs, value)
            return value
        }
        if matrixCache.pending != inputs {
            matrixCache.pending = inputs
            let cache = matrixCache
            EventTask.start {
                let value = await Task.detached(priority: .userInitiated) { inputs.build() }.value
                guard cache.pending == inputs else { return }
                cache.pending = nil
                cache.entry = (inputs, value)
                matrixRevision &+= 1
            }
        }
        return shown.value
    }
    private var matrix: some View {
        let snapshot = presentation
        return ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    ForEach(rowIDs, id: \.self) { Text(fieldLabel($0)) }
                    ForEach(snapshot.columns) { entry in
                        ForEach(config.values, id: \.self) { value in
                            HStack {
                                if entry.depth < config.columns.count {
                                    expansion(
                                        key: entry.id,
                                        label: config.columns.prefix(entry.depth).map {
                                            AnalysisPresentation.rawText(entry.row[$0])
                                        }.joined(separator: " / "), columns: true)
                                }
                                Text(
                                    "\(config.columns.prefix(entry.depth).map { AnalysisPresentation.rawText(entry.row[$0]) }.joined(separator: " / ")) · \(fieldLabel(value))"
                                )
                            }
                        }
                    }
                    if !config.columns.isEmpty {
                        ForEach(config.values, id: \.self) {
                            Text("\(strings.t(.analysisExtPivotTotal)) · \(fieldLabel($0))")
                        }
                    }
                }.fontWeight(.medium)
                ForEach(snapshot.rows) { entry in
                    GridRow {
                        ForEach(rowIDs, id: \.self) { id in
                            HStack {
                                if entry.depth > 0 && entry.depth < config.rows.count
                                    && id == config.rows[entry.depth - 1]
                                {
                                    expansion(
                                        key: entry.id, label: AnalysisPresentation.rawText(entry.row[id]),
                                        columns: false)
                                }
                                Text(
                                    verbatim: entry.depth == 0 && id == config.rows.first
                                        ? strings.t(.analysisExtPivotTotal)
                                        : AnalysisPresentation.rawText(entry.row[id]))
                            }
                        }
                        ForEach(snapshot.columns) { column in
                            ForEach(config.values, id: \.self) { id in
                                let level = snapshot.levels[PivotLevelKey(row: entry.depth, column: column.depth)]
                                let cell = level?.cells[PivotCellKey(row: entry.id, column: column.id)]
                                Button(displayCell(cell, id)) {
                                    guard let cell, let source = level?.source else { return }
                                    let values = Dictionary(
                                        uniqueKeysWithValues: source.groups.map { ($0, cell[$0] ?? .null) })
                                    EventTask.start { await model.drill(row: values, groups: source.groups) }
                                }.buttonStyle(.plain).disabled(cell == nil).help(strings.t(.analysisExtPivotDrill))
                            }
                        }
                        if !config.columns.isEmpty {
                            ForEach(config.values, id: \.self) { id in
                                let total = snapshot.levels[PivotLevelKey(row: entry.depth, column: 0)]?
                                    .cells[PivotCellKey(row: entry.id, column: columnKey([:], 0))]
                                Text(verbatim: displayCell(total, id)).fontWeight(.medium)
                            }
                        }
                    }
                }
            }.font(.visionCaption).monospacedDigit().textSelection(.enabled).padding(12)
        }.overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.md).stroke(theme.border))
    }
    private func expansion(key: String, label: String, columns: Bool) -> some View {
        let open = (columns ? expandedColumns : expandedRows).contains(key)
        return Button {
            if columns {
                if !expandedColumns.insert(key).inserted { expandedColumns.remove(key) }
            } else {
                if !expandedRows.insert(key).inserted { expandedRows.remove(key) }
            }
        } label: {
            Image(systemName: open ? "minus" : "plus")
        }
        .buttonStyle(.vision(.ghost, size: .iconXs)).accessibilityLabel(
            strings.t(open ? "analysis.ext.pivot.collapse" : "analysis.ext.pivot.expand", ["field": label]))
    }
    private func displayCell(_ row: AnalysisRow?, _ id: String) -> String {
        if percentages {
            guard let raw = row?["__percentages"]?[id], raw != .null,
                let value = raw.decimalValue
                    ?? raw.stringValue.flatMap({ Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) })
            else { return "—" }
            // A share of a total, not an amount: it stays readable while balances are hidden.
            return BalancePrivacy.revealed {
                AnalysisPresentation.format(
                    value: .number(value * 100), type: "decimal", id: id,
                    numberFormat: shell.settings.numberFormat.rawValue, mode: .formatted, decimalPlaces: 2)
            } + "%"
        }
        return AnalysisPresentation.format(
            value: row?[id], type: dataset.measures.first { $0.id == id }?.type ?? "decimal",
            id: id, numberFormat: shell.settings.numberFormat.rawValue)
    }
    private func unique(_ ids: [String]) -> [String] { ids.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
}

private struct PivotMatrixEntry: Identifiable, Sendable {
    let row: AnalysisRow
    let depth: Int
    let id: String
}
private nonisolated struct PivotLevelKey: Hashable, Sendable {
    let row: Int
    let column: Int
}
private nonisolated struct PivotCellKey: Hashable, Sendable {
    let row: String
    let column: String
}
private struct PivotIndexedLevel: Sendable {
    let source: AnalysisPivotResult.Level
    let cells: [PivotCellKey: AnalysisRow]
}
private struct PivotMatrixPresentation: Sendable {
    var rows: [PivotMatrixEntry] = []
    var columns: [PivotMatrixEntry] = []
    var levels: [PivotLevelKey: PivotIndexedLevel] = [:]
}

/// What the pivot matrix is built from, and the build itself. Pure, so it runs off the main actor.
private nonisolated struct AnalysisPivotMatrixInputs: Equatable, Sendable {
    let result: AnalysisPivotResult?
    let config: AnalysisPivotConfig
    let expandedRows: Set<String>
    let expandedColumns: Set<String>

    private var rowDepth: Int { min(1, config.rows.count) }
    private var columnDepth: Int { min(1, config.columns.count) }

    func build() -> PivotMatrixPresentation {
        var next = PivotMatrixPresentation(rows: visibleRows, columns: matrixColumns)
        for source in result?.levels ?? [] {
            var cells: [PivotCellKey: AnalysisRow] = [:]
            for row in source.rows {
                let key = PivotCellKey(row: rowKey(row, source.rowDepth), column: columnKey(row, source.columnDepth))
                if cells[key] == nil { cells[key] = row }
            }
            let key = PivotLevelKey(row: source.rowDepth, column: source.columnDepth)
            if next.levels[key] == nil { next.levels[key] = PivotIndexedLevel(source: source, cells: cells) }
        }
        return next
    }
    private func key(_ row: AnalysisRow, ids: [String], depth: Int) -> String {
        let value = TaxValue.array([.number(Decimal(depth))] + ids.map { row[$0] ?? .null })
        return (try? String(decoding: APIBody.encode(value), as: UTF8.self)) ?? ""
    }
    func rowKey(_ row: AnalysisRow, _ depth: Int) -> String {
        key(row, ids: Self.unique((result?.partitions ?? []) + Array(config.rows.prefix(depth))), depth: depth)
    }
    func columnKey(_ row: AnalysisRow, _ depth: Int) -> String {
        key(row, ids: Array(config.columns.prefix(depth)), depth: depth)
    }
    private func sorted(_ values: [AnalysisRow], ids: [String]) -> [AnalysisRow] {
        values.sorted { a, b in
            for id in ids {
                let first = a[id] == nil || a[id] == .null ? "" : AnalysisPresentation.rawText(a[id])
                let second = b[id] == nil || b[id] == .null ? "" : AnalysisPresentation.rawText(b[id])
                let order = first.compare(second, options: [.numeric], locale: Locale.current)
                if order != .orderedSame { return order == .orderedAscending }
            }
            return false
        }
    }
    private var visibleRows: [PivotMatrixEntry] {
        guard let result else { return [] }
        var output: [PivotMatrixEntry] = []
        func collect(_ depth: Int, _ parent: AnalysisRow? = nil) {
            let source = result.levels.first { $0.rowDepth == depth && $0.columnDepth == columnDepth }
            let ids = Self.unique(result.partitions + Array(config.rows.prefix(depth)))
            let parentIDs = Self.unique(result.partitions + Array(config.rows.prefix(max(0, depth - 1))))
            let rows =
                source?.rows.filter { row in parent == nil || parentIDs.allSatisfy { row[$0] == parent?[$0] } } ?? []
            var seen: Set<String> = []
            for row in sorted(rows, ids: ids) where seen.insert(rowKey(row, depth)).inserted {
                let key = rowKey(row, depth)
                output.append(.init(row: row, depth: depth, id: key))
                if depth < config.rows.count && expandedRows.contains(key) { collect(depth + 1, row) }
            }
        }
        collect(rowDepth)
        if !config.rows.isEmpty { collect(0) }
        return output
    }
    private var matrixColumns: [PivotMatrixEntry] {
        guard let result else { return [] }
        var output: [PivotMatrixEntry] = []
        func collect(_ depth: Int, _ parent: AnalysisRow? = nil) {
            let source = result.levels.first { $0.rowDepth == rowDepth && $0.columnDepth == depth }
            let parentIDs = Array(config.columns.prefix(max(0, depth - 1)))
            let rows =
                source?.rows.filter { row in parent == nil || parentIDs.allSatisfy { row[$0] == parent?[$0] } } ?? []
            var seen: Set<String> = []
            for row in sorted(rows, ids: Array(config.columns.prefix(depth)))
            where seen.insert(columnKey(row, depth)).inserted {
                let key = columnKey(row, depth)
                output.append(.init(row: row, depth: depth, id: key))
                if depth < config.columns.count && expandedColumns.contains(key) { collect(depth + 1, row) }
            }
        }
        collect(columnDepth)
        return output
    }
    static func unique(_ ids: [String]) -> [String] {
        ids.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
