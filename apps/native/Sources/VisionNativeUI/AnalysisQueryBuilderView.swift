import SwiftUI
import VisionNativeCore

struct AnalysisQueryBuilderView: View {
    let model: AnalysisWorkspaceModel
    let shell: NativeShellModel
    @State private var fieldSearch = ""
    @State private var technicalFields = false
    @State private var advanced = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var dataset: AnalysisDataset? { model.datasets.first { $0.id == model.plan.datasetId } }
    private let operators = [
        "eq", "neq", "lt", "lte", "gt", "gte", "contains", "starts-with", "is-null", "is-not-null",
    ]

    init(model: AnalysisWorkspaceModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom, spacing: 16) {
                VisionSegmentedControl(
                    selection: Binding(get: { model.mode }, set: { value in model.setMode(value) }),
                    values: [AnalysisMode.visual, AnalysisMode.sql],
                    title: { strings.t($0 == .visual ? "analysis.visual" : "analysis.sql") },
                    label: strings.t(.analysisMode))
                VStack(alignment: .leading, spacing: 8) {
                    Text(strings.t(.analysisWorkspace)).font(.visionCallout.weight(.medium))
                    VisionSelect(
                        selection: Binding(get: { model.workspace }, set: { model.workspace = $0 }),
                        options: AnalysisWorkspace.allCases.map {
                            VisionSelectOption(value: $0, title: strings.t(.analysisWorkspace, of: $0.rawValue))
                        },
                        accessibilityLabel: strings.t(.analysisWorkspace))
                }
            }
            if let error = model.catalogError {
                Text(strings.t(.analysisCatalogError)).font(.headline)
                Text(error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { EventTask.start { await model.load(force: true, destination: shell.destination) } }
                    .buttonStyle(.visionOutline)
            } else if model.catalog == nil {
                ProgressView(strings.t(.analysisCatalogLoading)).frame(maxWidth: .infinity).padding(30)
            } else if model.datasets.isEmpty {
                Text(strings.t(.analysisCatalogEmpty)).foregroundStyle(theme.secondaryLabel)
            } else if model.mode == .sql {
                AnalysisSQLEditorView(model: model, shell: shell)
            } else if let dataset {
                visual(dataset)
            }
        }.toggleStyle(.visionCheckbox)
    }

    private func visual(_ dataset: AnalysisDataset) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(strings.t(.analysisDataset)).font(.visionCallout.weight(.medium))
                VisionSelect(
                    selection: Binding(get: { model.plan.datasetId }, set: { value in model.selectDataset(value) }),
                    options: model.datasets.map { VisionSelectOption(value: $0.id, title: label($0.label)) },
                    accessibilityLabel: strings.t(.analysisDataset), expands: true)
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 290), alignment: .leading)], alignment: .leading, spacing: 24
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(strings.t(.analysisFields)).font(.visionCallout.weight(.medium))
                    Text(strings.t(.analysisFieldsHelp)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    TextField(strings.t(.analysisSearchFields), text: $fieldSearch).textFieldStyle(.vision)
                    Toggle(strings.t(.analysisTechnicalFields), isOn: $technicalFields).font(.visionFootnote)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(dataset.fields.filter(visible)) { field in
                                Toggle(
                                    label(field.label ?? field.id),
                                    isOn: Binding(
                                        get: { model.plan.fields.contains(field.id) },
                                        set: { model.toggleField(field.id, $0) }))
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 220)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(strings.t(.analysisMeasures)).font(.visionCallout.weight(.medium))
                    Text(strings.t(.analysisMeasuresHelp)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    ForEach(dataset.measures) { measure in
                        Toggle(
                            label(measure.label ?? measure.id),
                            isOn: Binding(
                                get: { model.plan.measures.contains(measure.id) },
                                set: { model.toggleMeasure(measure.id, $0) }))
                    }
                    DisclosureGroup(strings.t(.analysisAdvanced), isExpanded: $advanced) {
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(dataset.joins) { join in
                                Toggle(
                                    strings.t(.analysisSafeAccountJoin),
                                    isOn: Binding(
                                        get: { model.plan.joins.contains(join.id) },
                                        set: { model.toggleJoin(join.id, $0) }))
                            }
                        }.padding(.top, 8)
                    }
                }.frame(maxHeight: .infinity, alignment: .top)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(strings.t(.analysisGroups)).font(.visionCallout.weight(.medium))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .leading)], alignment: .leading) {
                    ForEach(model.plan.fields, id: \.self) { id in
                        Toggle(
                            dataset.fields.first { $0.id == id }.map { label($0.label ?? $0.id) } ?? id,
                            isOn: Binding(
                                get: { model.plan.groups.contains(id) }, set: { model.toggleGroup(id, $0) }))
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(strings.t(.analysisFilters)).font(.visionCallout.weight(.medium))
                    Spacer()
                    Button(strings.t(.analysisAddFilter), systemImage: "plus") { model.addFilter() }
                        .buttonStyle(.visionOutline).disabled(dataset.fields.isEmpty)
                }
                ForEach(Array(model.plan.filters.enumerated()), id: \.offset) { index, filter in
                    filterRow(filter, index: index, dataset: dataset)
                }
            }
        }
    }

    private func filterRow(_ filter: AnalysisFilter, index: Int, dataset: AnalysisDataset) -> some View {
        let field = dataset.fields.first { $0.id == filter.fieldId }
        let context = ["number": String(index + 1), "field": field.map { label($0.label ?? $0.id) } ?? filter.fieldId]
        return HStack(alignment: .top, spacing: 10) {
            VisionSelect(
                selection: filterText(index, \.fieldId),
                options: dataset.fields.map { VisionSelectOption(value: $0.id, title: label($0.label ?? $0.id)) },
                accessibilityLabel: strings.t(.analysisFilterField, ["number": String(index + 1)]))
            VisionSelect(
                selection: filterText(index, \.operator),
                options: operators.map { VisionSelectOption(value: $0, title: strings.t(.analysisOperator, of: $0)) },
                accessibilityLabel: strings.t(.analysisFilterOperator, context))
            Group {
                if field?.type == AnalysisValueType.boolean {
                    VisionSelect(
                        selection: valueText(index),
                        options: [
                            VisionSelectOption(value: "", title: "—"),
                            VisionSelectOption(value: "true", title: strings.t(.commonYes)),
                            VisionSelectOption(value: "false", title: strings.t(.commonNo)),
                        ],
                        accessibilityLabel: strings.t(.analysisFilterValue, context))
                } else if model.isNumberFilter(filter) {
                    AnalysisNumberField(
                        title: strings.t(.analysisFilterValue, context), value: valueText(index),
                        format: shell.settings.numberFormat)
                } else {
                    TextField(strings.t(.analysisFilterValue, context), text: valueText(index)).textFieldStyle(
                        .vision)
                }
            }.disabled(["is-null", "is-not-null"].contains(filter.operator))
                .accessibilityLabel(strings.t(.analysisFilterValue, context))
            Button {
                if model.plan.filters.indices.contains(index) { model.plan.filters.remove(at: index) }
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.vision(.ghost, size: .iconSm))
            .accessibilityLabel(strings.t(.analysisRemoveFilterContext, context))
        }.accessibilityElement(children: .contain)
    }
    private func filterText(_ index: Int, _ path: WritableKeyPath<AnalysisFilter, String>) -> Binding<String> {
        Binding(
            get: { model.plan.filters.indices.contains(index) ? model.plan.filters[index][keyPath: path] : "" },
            set: { value in
                guard model.plan.filters.indices.contains(index) else { return }
                model.plan.filters[index][keyPath: path] = value
            })
    }
    private func valueText(_ index: Int) -> Binding<String> {
        Binding(
            get: {
                guard model.plan.filters.indices.contains(index), let value = model.plan.filters[index].value,
                    value != .null
                else { return "" }
                return AnalysisPresentation.rawText(value)
            }, set: { model.setFilterValue(index: index, text: $0) })
    }
    private func visible(_ field: AnalysisColumn) -> Bool {
        let selected = model.plan.fields.contains(field.id)
        let technical = field.id.range(of: #"(^|[_.])id$|_ids$|_segments$"#, options: .regularExpression) != nil
        return (technicalFields || selected || !technical)
            && (fieldSearch.isEmpty
                || (label(field.label ?? field.id) + " " + field.id).localizedCaseInsensitiveContains(fieldSearch))
    }
    private func label(_ value: String) -> String { AnalysisSourceLabels.catalog(value, strings: strings) }
}

struct AnalysisSQLEditorView: View {
    let model: AnalysisWorkspaceModel
    let shell: NativeShellModel
    @State private var historyOpen = false
    @State private var editorFocused = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    init(model: AnalysisWorkspaceModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(strings.t(.analysisSqlEditor)).font(.visionCallout.weight(.medium))
            CodeTextEditor(
                text: Binding(get: { model.sql }, set: { model.sql = $0 }), label: strings.t(.analysisSqlEditor),
                isFocused: $editorFocused
            ) { typed in
                AnalysisSQLWords.completions(of: typed, datasets: model.datasets, chosen: model.sqlDatasets)
            }
            .frame(height: 220).visionTextEditor(isFocused: editorFocused, minHeight: 220)
            VStack(alignment: .leading, spacing: 10) {
                Text(strings.t(.analysisApprovedDatasets)).font(.visionCallout.weight(.medium))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), alignment: .leading)], alignment: .leading) {
                    ForEach(model.datasets) { dataset in
                        Toggle(
                            AnalysisSourceLabels.catalog(dataset.label, strings: strings),
                            isOn: Binding(
                                get: { model.sqlDatasets.contains(dataset.id) },
                                set: { chosen in
                                    if chosen && !model.sqlDatasets.contains(dataset.id) {
                                        model.sqlDatasets.append(dataset.id)
                                    }
                                    if !chosen { model.sqlDatasets.removeAll { $0 == dataset.id } }
                                }))
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading) {
                    ForEach(model.datasets.filter { model.sqlDatasets.contains($0.id) }) { dataset in
                        ForEach(Array(dataset.fields.prefix(12))) { field in
                            Button(field.id) {
                                model.sql += (model.sql.isEmpty || model.sql.hasSuffix(" ") ? "" : " ") + field.id
                            }.font(.visionCaption.monospaced()).buttonStyle(.visionOutline)
                        }
                    }
                }
            }.padding(12).overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control).stroke(theme.border.opacity(0.6)))
            VStack(alignment: .leading, spacing: 6) {
                Text(strings.t(.analysisSqlParameters)).font(.visionCallout)
                TextField(
                    "[\"2026-01-01\", 100]", text: Binding(get: { model.sqlValues }, set: { model.sqlValues = $0 })
                )
                .font(.visionBody.monospaced()).textFieldStyle(.vision)
                .accessibilityLabel(strings.t(.analysisSqlParameters))
                Text(strings.t(.analysisSqlParametersHint)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                Text(strings.t(.analysisSqlHint)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            }
            if !model.sqlHistory.isEmpty {
                DisclosureGroup(strings.t(.analysisQueryHistory), isExpanded: $historyOpen) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(model.sqlHistory.prefix(10).enumerated()), id: \.offset) { _, query in
                            Button {
                                model.sql = query
                            } label: {
                                Text(query).font(.visionCaption.monospaced()).lineLimit(2).frame(
                                    maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.visionGhost).padding(.vertical, 4).help(query)
                        }
                    }.padding(.top, 8)
                }
            }
        }.toggleStyle(.visionCheckbox)
    }
}
