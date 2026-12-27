public import SwiftUI
public import VisionNativeCore

public struct AnalysisWorkbenchView: View, Sendable {
    @Bindable var model: AnalysisWorkbenchModel
    let shell: NativeShellModel
    @State private var preparationOpen = true
    @State private var formulasOpen = true
    @State private var calendarOpen = false
    @State private var assumptionsOpen = false
    @State private var scenariosOpen = false
    @State private var addingStep = false
    @Environment(\.visionTheme) private var theme
    public init(model: AnalysisWorkbenchModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if model.sourceStale {
                Text(strings.t(.analysisExtWorkbenchSourceStale)).font(.visionCallout).foregroundStyle(theme.warning)
            }
            VStack(alignment: .leading, spacing: 14) {
                Text(strings.t(.analysisWorkflowPrepare)).font(Font.visionTitle3).accessibilityAddTraits(.isHeader)
                AnalysisPanel {
                    DisclosureGroup(strings.t(.analysisExtWorkbenchPreparation), isExpanded: $preparationOpen) {
                        VStack(alignment: .leading, spacing: 12) {
                            Button(strings.t(addingStep ? .analysisExtWorkbenchCancelStep : .analysisExtWorkbenchNewStep)) { addingStep.toggle() }
                                .buttonStyle(.visionOutline)
                            if addingStep {
                                AnalysisPreparationStepView(model: model, shell: shell) { addingStep = false }
                            }
                            ForEach(model.draft.steps.indices, id: \.self) { index in
                                HStack(alignment: .top) {
                                    Text("\(index + 1). " + stepSummary(model.draft.steps[index])).frame(
                                        maxWidth: .infinity, alignment: .leading)
                                    Button(strings.t(.analysisExtWorkbenchRemove), role: .destructive) { model.draft.steps.remove(at: index) }
                                        .buttonStyle(.visionOutline).controlSize(.small)
                                }.padding(.vertical, 6)
                            }
                            if !model.draft.steps.isEmpty {
                                Button(strings.t(.analysisExtWorkbenchApplySteps)) { EventTask.start { await model.run(apply: true) } }
                                    .buttonStyle(.visionPrimary).disabled(!model.canApplySteps)
                            }
                        }.padding(.top, 12)
                    }
                }
                AnalysisPanel {
                    DisclosureGroup(strings.t(.analysisExtWorkbenchTime), isExpanded: $calendarOpen) {
                        AnalysisCalendarView(model: model, shell: shell).padding(.top, 12)
                    }
                }
            }.id("analysis-prepare")
            VStack(alignment: .leading, spacing: 14) {
                Text(strings.t(.analysisWorkflowCalculate)).font(Font.visionTitle3).accessibilityAddTraits(.isHeader)
                if !model.complete { Text(strings.t(.analysisExtWorkbenchComplete)).font(.visionCallout).foregroundStyle(theme.secondaryLabel) }
                if let error = model.error {
                    Text(strings.t(error)).foregroundStyle(theme.destructive).textSelection(.enabled)
                }
                AnalysisPanel {
                    DisclosureGroup(strings.t(.analysisExtWorkbenchFormulas), isExpanded: $formulasOpen) {
                        AnalysisFormulaEditorView(model: model, shell: shell).padding(.top, 12)
                    }
                }
                AnalysisPanel {
                    DisclosureGroup(strings.t(.analysisExtWorkbenchAssumptions), isExpanded: $assumptionsOpen) {
                        AnalysisAssumptionsView(model: model, shell: shell).padding(.top, 12)
                    }
                }
                AnalysisPanel {
                    DisclosureGroup(strings.t(.analysisExtWorkbenchScenarios), isExpanded: $scenariosOpen) {
                        AnalysisScenariosView(model: model, shell: shell).padding(.top, 12)
                    }
                }
            }.id("analysis-calculate")
            if model.isBusy {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(strings.t(.analysisExtWorkbenchApplying))
                }
            }
            if let output = model.output { AnalysisWorkbenchReportView(output: output, model: model, shell: shell) }
        }
    }
    private func stepSummary(_ step: TaxValue) -> String {
        let subject = step["columnId"]?.stringValue ?? step["nameColumn"]?.stringValue
        let fields = (step["columnIds"]?.arrayValue ?? []).compactMap(\.stringValue).map {
            model.fieldLabel($0, strings: strings)
        }.joined(separator: ", ")
        return [
            strings.t(.analysisExtWorkbenchOption, of: step["type"]?.stringValue ?? ""),
            subject.map { model.fieldLabel($0, strings: strings) } ?? fields,
            step["targetType"]?.stringValue.map { strings.t(.analysisExtWorkbenchOption, of: $0) } ?? "",
            step["formula"]?["label"]?.stringValue ?? step["formula"]?["id"]?.stringValue ?? "",
        ]
        .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

extension AnalysisWorkbenchModel {
    func fieldLabel(_ id: String, strings: any Localizing) -> String {
        for items in [draft.formulas, draft.assumptions] {
            if let label = items.first(where: { $0["id"]?.stringValue == id })?["label"]?.stringValue, !label.isEmpty {
                return label
            }
        }
        guard let column = columns.first(where: { $0.id == id }), let label = column.label else { return id }
        return AnalysisSourceLabels.catalog(label, strings: strings)
    }
}

struct AnalysisWorkbenchPicker: View {
    let key: String
    @Binding var value: String
    let choices: [String]
    let shell: NativeShellModel
    var clearable = true
    var labels: ((String) -> String)?
    var segmented = false
    private var title: String { shell.strings.t(.analysisExtWorkbench, of: key) }
    /// The clear entry, each choice, and the current value when it is not one of the choices.
    private var entries: [(value: String, title: String)] {
        var items: [(value: String, title: String)] = []
        if clearable { items.append((value: "", title: "—")) }
        for choice in choices {
            items.append((value: choice, title: labels?(choice) ?? shell.strings.t(.analysisExtWorkbenchOption, of: choice)))
        }
        if !value.isEmpty, !choices.contains(value) { items.append((value: value, title: value)) }
        return items
    }
    @ViewBuilder var body: some View {
        if segmented {
            VisionSegmentedControl(
                selection: $value,
                options: entries.map { VisionSegmentOption(value: $0.value, title: $0.title) },
                label: title)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.visionCallout)
                VisionSelect(
                    selection: $value,
                    options: entries.map { VisionSelectOption(value: $0.value, title: $0.title) },
                    accessibilityLabel: title, expands: true)
            }
        }
    }
}
struct AnalysisWorkbenchTextField: View {
    let key: String
    @Binding var value: String
    let shell: NativeShellModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(shell.strings.t(.analysisExtWorkbench, of: key)).font(.visionCallout)
            TextField(shell.strings.t(.analysisExtWorkbench, of: key), text: $value).textFieldStyle(.vision)
        }
    }
}
struct AnalysisWorkbenchNumberField: View {
    let key: String
    @Binding var value: String
    let shell: NativeShellModel
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(shell.strings.t(.analysisExtWorkbench, of: key)).font(.visionCallout)
            AnalysisNumberField(
                title: shell.strings.t(.analysisExtWorkbench, of: key), value: $value,
                format: shell.settings.numberFormat)
        }
    }
}
/// A text field for a number: shown and typed in the user's number format, while `value` holds the plain
/// text. The typed text stays as it is until `value` changes from outside.
struct AnalysisNumberField: View {
    let title: String
    @Binding var value: String
    let format: NumberFormat
    @State private var text = ""
    var body: some View {
        TextField(title, text: $text).textFieldStyle(.vision)
            .onAppear { text = AnalysisNumberText.shown(value, format: format) }
            .onChange(of: text) { _, typed in
                let next = AnalysisNumberText.canonical(typed, format: format)
                if next != value { value = next }
            }
            .onChange(of: value) { _, next in
                if AnalysisNumberText.canonical(text, format: format) != next {
                    text = AnalysisNumberText.shown(next, format: format)
                }
            }
            .onChange(of: format) { _, format in text = AnalysisNumberText.shown(value, format: format) }
    }
}
struct AnalysisWorkbenchColumnChecks: View {
    let key: String
    @Binding var ids: [String]
    let model: AnalysisWorkbenchModel
    let shell: NativeShellModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(shell.strings.t(.analysisExtWorkbench, of: key)).font(.visionCallout)
            ViewThatFits(in: .horizontal) {
                HStack { choices }
                VStack(alignment: .leading) { choices }
            }
        }
    }
    private var choices: some View {
        ForEach(model.columns, id: \.id) { column in
            Toggle(
                model.fieldLabel(column.id, strings: shell.strings),
                isOn: Binding(
                    get: { ids.contains(column.id) },
                    set: { checked in
                        if checked {
                            if !ids.contains(column.id) { ids.append(column.id) }
                        } else {
                            ids.removeAll { $0 == column.id }
                        }
                    })
            ).toggleStyle(.visionCheckbox)
        }
    }
}
