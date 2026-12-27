public import SwiftUI
public import VisionNativeCore

public struct AnalysisResultView: View, Sendable {
    let model: AnalysisWorkspaceModel
    let shell: NativeShellModel
    let focusRequest: Int
    private enum Tab: String, CaseIterable { case table, chart, pivot }
    @State private var tab = Tab.table
    @State private var sqlExpanded = false
    @State private var provenanceExpanded = false
    @FocusState private var headingFocused: Bool
    @Environment(\.visionTheme) private var theme
    public init(model: AnalysisWorkspaceModel, shell: NativeShellModel, focusRequest: Int = 0) {
        self.model = model
        self.shell = shell
        self.focusRequest = focusRequest
    }
    private var strings: any Localizing { shell.strings }
    private static func tabKey(_ tab: Tab) -> NativeTextKey {
        switch tab {
        case .table: .analysisTableView
        case .chart: .analysisChart
        case .pivot: .analysisPivot
        }
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let result = model.displayedResult {
                AnalysisPanel {
                    HStack(spacing: 8) {
                        Image(systemName: "cylinder").foregroundStyle(theme.secondaryLabel).accessibilityHidden(true)
                        Text(strings.t(.analysisWorkflowPresent)).font(.visionCardTitle).focusable().focused(
                            $headingFocused
                        )
                        .accessibilityAddTraits(.isHeader)
                        VisionBadge(text: String(result.window.returnedRows), tone: .secondary).monospacedDigit()
                    }
                    Text(strings.t(.analysisResultsHelp)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                    if model.queryOutdated || model.transformationsOutdated {
                        Text(strings.t(.analysisResultsOutdated)).foregroundStyle(theme.warning)
                    }
                    if let errors = result.formulaErrors, !errors.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(strings.t(.analysisFormulaErrorsNotice))
                            ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                                Text(
                                    "\(AnalysisPresentation.rawText(error["formulaId"]))\(error["rowIndex"]?.decimalValue.map { " (" + strings.t(.analysisFormulaErrorRow, ["row": NSDecimalNumber(decimal: $0 + 1).stringValue]) + ")" } ?? ""): \(AnalysisPresentation.rawText(error["message"]))"
                                )
                                .font(.visionCaption).textSelection(.enabled)
                            }
                        }.foregroundStyle(theme.warning)
                    }
                    VisionSegmentedControl(
                        selection: $tab, values: Tab.allCases,
                        title: { strings.t(Self.tabKey($0)) },
                        label: strings.t(.analysisResultViews))
                    if tab == .table {
                        AnalysisResultTable(
                            result: result, datasets: model.datasets, shell: shell,
                            onSort: model.mode == .visual ? { id in EventTask.start { await model.sort(by: id) } } : nil,
                            sortable: model.sortableColumns,
                            sort: model.mode == .visual ? model.plan.orderBy.first : nil,
                            onDrill: model.mode == .visual && !model.queryOutdated
                                ? { row in EventTask.start { await model.drill(row: row) } } : nil)
                        HStack {
                            Text(
                                strings.t(
                                    result.window.kind == .truncated
                                        ? "analysis.truncated"
                                        : result.window.hasMore == true ? "analysis.moreRows" : "analysis.completeRows")
                            )
                            .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                            Spacer()
                            Button(strings.t(.analysisPrevious)) {
                                EventTask.start { await model.turnPage(forward: false) }
                            }
                            .disabled(model.offset == 0 || model.activeRequest != nil)
                            Button(strings.t(.analysisNext)) {
                                EventTask.start { await model.turnPage(forward: true) }
                            }
                            .disabled(
                                result.window.kind != .page || result.window.hasMore != true
                                    || model.activeRequest != nil)
                        }.buttonStyle(.visionOutline).controlSize(.small)
                        DisclosureGroup(strings.t(.analysisGeneratedSql), isExpanded: $sqlExpanded) {
                            AnalysisCodeText(text: result.generatedSql).padding(.top, 8)
                        }
                    }
                    if let coverage = result.coverage {
                        Text(
                            strings.t(
                                "analysis.ext.financial.coverage",
                                [
                                    "status": coverage["status"]?.stringValue ?? "—",
                                    "missing": AnalysisPresentation.rawText(coverage["unavailableRows"] ?? .number(0)),
                                ])
                        )
                        .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                    if let provenance = result.provenance?.objectValue {
                        DisclosureGroup(strings.t(.analysisExtFinancialProvenance), isExpanded: $provenanceExpanded)
                        {
                            ForEach(provenance.keys.sorted(), id: \.self) { key in
                                HStack(alignment: .top) {
                                    Text(verbatim: key)
                                    Text(verbatim: AnalysisPresentation.rawText(provenance[key]))
                                }
                                .font(.visionCaption).textSelection(.enabled)
                            }
                        }
                    }
                    if tab == .chart {
                        AnalysisResultCharts(
                            result: result, spec: Binding(get: { model.chartSpec }, set: { model.chartSpec = $0 }),
                            shell: shell, labels: labels(result))
                    }
                    if tab == .pivot {
                        if model.mode == .visual, let dataset = model.dataset {
                            AnalysisResultPivot(model: model, dataset: dataset, shell: shell)
                        } else {
                            Text(strings.t(.analysisPivotHelp)).foregroundStyle(theme.secondaryLabel)
                        }
                    }
                }.id("analysis-present")
            }
            if let drill = model.drillResult {
                AnalysisPanel(title: strings.t(.analysisSourceRows)) {
                    AnalysisResultTable(result: drill, datasets: model.datasets, shell: shell)
                }
            }
        }.task(id: focusRequest) { if focusRequest > 0 { headingFocused = true } }
    }
    private func labels(_ result: AnalysisResult) -> [String: String] {
        AnalysisPresentation.columnLabels(result: result, datasets: model.datasets, strings: strings)
    }
}
