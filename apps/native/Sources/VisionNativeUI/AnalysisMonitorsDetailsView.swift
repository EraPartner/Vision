import SwiftUI
import VisionNativeCore

struct AnalysisMonitorsDetailsView: View {
    let model: AnalysisMonitorsModel
    let strings: any Localizing
    @FocusState private var focus: AnalysisMonitorInput?
    @Environment(\.visionTheme) private var theme
    var body: some View {
        if let rule = model.selectedRule, let draft = model.editDraft {
            AdminCard(padding: 24) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(strings.t(.monitorsRuleDetails)).font(Font.visionTitle3).accessibilityAddTraits(.isHeader)
                        Text(strings.t(rule.kind.labelKey) + " · " + rule.targetLabel).font(.visionCaption).foregroundStyle(
                            theme.secondaryLabel)
                        HStack {
                            Button(strings.t(.monitorsCheckNow), systemImage: "checklist") {
                                EventTask.start { await model.check(rule) }
                            }.disabled(model.isBusy)
                            Button(strings.t(.monitorsDelete), role: .destructive) { model.deletingRule = rule }
                                .disabled(model.isBusy)
                        }.buttonStyle(.visionOutline).controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(strings.t(.monitorsRuleTitle)).font(.visionCaption)
                            TextField(strings.t(.monitorsRuleTitle), text: text(draft, \.title)).textFieldStyle(
                                .vision
                            ).focused($focus, equals: .title)
                        }
                        Toggle(
                            strings.t(.monitorsEnabled),
                            isOn: Binding(
                                get: { draft.enabled }, set: { value in model.updateEdit { $0.enabled = value } })
                        ).toggleStyle(.visionSwitch)
                        if rule.kind == .threshold {
                            Text(strings.t(.monitorsField)).font(.visionCaption)
                            VisionSelect(
                                selection: text(draft, \.fieldId), options: fieldOptions,
                                accessibilityLabel: strings.t(.monitorsField), expands: true)
                            VisionSegmentedControl(
                                selection: Binding(
                                    get: { draft.operator }, set: { value in model.updateEdit { $0.operator = value } }),
                                values: AnalysisMonitorOperator.allCases, title: { strings.t(.monitors, of: $0.rawValue) },
                                label: strings.t(.monitorsOperator))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(strings.t(.monitorsThreshold)).font(.visionCaption)
                                TextField(strings.t(.monitorsThreshold), text: text(draft, \.threshold))
                                    .textFieldStyle(.vision).focused($focus, equals: .threshold)
                            }
                        }
                        AnalysisMonitorsScheduleView(
                            draft: draft, strings: strings, update: model.updateEdit, focus: $focus)
                        Button(strings.t(.monitorsSave), systemImage: "square.and.arrow.down") {
                            EventTask.start { await model.save() }
                        }.buttonStyle(.visionPrimary)
                    }.disabled(model.isBusy).onSubmit { EventTask.start { await model.save() } }
                    Divider()
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                        GridRow {
                            Text(strings.t(.monitorsNextDue)).foregroundStyle(theme.secondaryLabel)
                            Text(AnalysisMonitorPresentation.dateTime(rule.nextDueAt)).monospacedDigit()
                        }
                        GridRow {
                            Text(strings.t(.monitorsLastChecked)).foregroundStyle(theme.secondaryLabel)
                            Text(AnalysisMonitorPresentation.dateTime(rule.lastCheckedAt)).monospacedDigit()
                        }
                        GridRow {
                            Text(strings.t(.monitorsLastStatus)).foregroundStyle(theme.secondaryLabel)
                            AnalysisMonitorsStatus(status: rule.lastStatus, strings: strings)
                        }
                    }.font(.visionCallout)
                    if let observation = rule.lastObservation {
                        AnalysisMonitorsObservationView(item: observation, strings: strings)
                    }
                }
                .onChange(of: model.validationRevision) { _, _ in if model.validationIsEdit { focus = model.validation }
                }
            }
        }
    }
    private var fieldOptions: [VisionSelectOption<String>] {
        var options = [VisionSelectOption(value: "", title: strings.t(.monitorsSelectField))]
        for column in model.editColumns { options.append(VisionSelectOption(value: column, title: column)) }
        return options
    }
    private func text(_ draft: AnalysisMonitorDraft, _ key: WritableKeyPath<AnalysisMonitorDraft, String>) -> Binding<
        String
    > {
        Binding(get: { draft[keyPath: key] }, set: { value in model.updateEdit { $0[keyPath: key] = value } })
    }
}
