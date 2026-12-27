import SwiftUI
import VisionNativeCore

struct AnalysisMonitorsCreationView: View {
    let model: AnalysisMonitorsModel
    let shell: NativeShellModel
    @FocusState private var focus: AnalysisMonitorInput?
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var draft: AnalysisMonitorDraft { model.newDraft }
    var body: some View {
        AdminCard(padding: 24) {
            VStack(alignment: .leading, spacing: 14) {
                Text(strings.t(.monitorsNewRule)).font(Font.visionTitle3).accessibilityAddTraits(.isHeader)
                VisionSegmentedControl(
                    selection: Binding(get: { draft.kind }, set: { model.chooseKind($0) }),
                    values: AnalysisMonitorKind.allCases, title: { strings.t($0.labelKey) },
                    label: strings.t(.monitorsKind))
                VStack(alignment: .leading, spacing: 12) {
                    Label(
                        strings.t(draft.kind == .threshold ? .monitorsThresholdStart : .monitorsEvidenceStart),
                        systemImage: draft.kind == .threshold ? "chart.xyaxis.line" : "doc.text.magnifyingglass"
                    )
                    .font(.visionCallout)
                    .foregroundStyle(theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    if draft.kind == .threshold { analysisTarget } else { dossierTarget }
                }
                .visionInsetPanel(padding: 12)
                if model.hasNewTarget {
                    if draft.kind == .threshold {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(strings.t(.monitorsField)).font(.visionCaption)
                            VisionSelect(
                                selection: text(\.fieldId),
                                options: fieldOptions,
                                accessibilityLabel: strings.t(.monitorsField), expands: true)
                            condition
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(strings.t(.monitorsRuleTitle)).font(.visionCaption)
                        TextField(strings.t(.monitorsRuleTitle), text: text(\.title)).textFieldStyle(.vision)
                            .focused($focus, equals: .title)
                    }
                    Text(strings.t(.monitorsBaselineHint)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    AnalysisMonitorsScheduleView(draft: draft, strings: strings, update: model.updateNew, focus: $focus)
                    Button(strings.t(.monitorsCreate), systemImage: "plus") { EventTask.start { await model.create() } }
                        .buttonStyle(.visionPrimary)
                }
            }
            .disabled(model.isBusy)
            .onSubmit {
                guard model.hasNewTarget, !model.isBusy else { return }
                EventTask.start { await model.create() }
            }
            .onChange(of: model.validationRevision) { _, _ in
                if !model.validationIsEdit { focus = model.validation }
            }
        }
    }
    private var fieldOptions: [VisionSelectOption<String>] {
        var options = [VisionSelectOption(value: "", title: strings.t(.monitorsSelectField))]
        for column in model.newColumns { options.append(VisionSelectOption(value: column, title: column)) }
        return options
    }
    private var analysisEntries: [VisionSelectEntry<SavedAnalysisID>] {
        model.eligibleAnalyses.map { .option(VisionSelectOption(value: $0.id, title: $0.name)) }
    }
    private var dossierEntries: [VisionSelectEntry<ResearchDossierID>] {
        (model.dossiers?.items ?? []).map { .option(VisionSelectOption(value: $0.id, title: $0.title)) }
    }
    private var analysisTarget: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.t(.monitorsAnalysis)).font(.visionCaption)
            VisionSelect(
                selection: Binding(get: { draft.savedAnalysisId }, set: { value in model.chooseAnalysis(value) }),
                entries: analysisEntries, placeholder: strings.t(.monitorsSelectAnalysis),
                accessibilityLabel: strings.t(.monitorsAnalysis), expands: true
            ).disabled(model.eligibleAnalyses.isEmpty)
            if model.analysesLoading && model.analyses.isEmpty { ProgressView(strings.t(.monitorsTargetsLoading)) }
            if model.analysesError != nil {
                AnalysisMonitorsRetry(
                    message: strings.t(.monitorsTargetsFailed), loading: model.analysesLoading, strings: strings
                ) { await model.loadAnalyses() }
            } else if !model.analysesLoading && model.eligibleAnalyses.isEmpty {
                // `<Alert>`: the notice and its button in a tinted inset row.
                HStack(spacing: 8) {
                    Text(strings.t(.monitorsNoEligibleAnalyses)).font(.visionCallout)
                    Spacer(minLength: 0)
                    Button(strings.t(.monitorsOpenAnalysis)) { shell.navigate(to: .analysis(savedAnalysis: nil)) }
                        .buttonStyle(.vision(.outline, size: .sm))
                }
                .visionInsetPanel(padding: 12, cornerRadius: DesignTokens.Radius.control, bordered: true)
            }
            DisclosureGroup(strings.t(.monitorsHowAlertsWork)) {
                Text(strings.t(.monitorsAnalysisHint)).font(.visionCaption).foregroundStyle(theme.secondaryLabel).padding(.top, 4)
            }
        }
    }
    private var dossierTarget: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.t(.monitorsDossier)).font(.visionCaption)
            VisionSelect(
                selection: Binding(
                    get: { draft.dossierId }, set: { value in model.updateNew { $0.dossierId = value } }),
                entries: dossierEntries, placeholder: strings.t(.monitorsSelectDossier),
                accessibilityLabel: strings.t(.monitorsDossier), expands: true)
            if model.dossiersLoading && model.dossiers == nil { ProgressView(strings.t(.monitorsTargetsLoading)) }
            if model.dossiersError != nil {
                AnalysisMonitorsRetry(
                    message: strings.t(.monitorsTargetsFailed), loading: model.dossiersLoading, strings: strings
                ) { await model.loadDossiers() }
            } else if !model.dossiersLoading && model.dossiers?.total == 0 {
                Text(strings.t(.monitorsNoDossiers)).font(.visionCallout)
                Button(strings.t(.monitorsOpenDossiers)) { shell.navigate(to: .researchDossiers) }
                    .buttonStyle(.visionOutline)
            }
            if let page = model.dossiers, page.total > 500 || model.dossierOffset > 0 {
                AnalysisMonitorsPager(
                    offset: model.dossierOffset, total: page.total, pageSize: 500, strings: strings,
                    change: model.changeDossierPage)
            }
        }
    }
    private var condition: some View {
        VStack(alignment: .leading, spacing: 8) {
            VisionSegmentedControl(
                selection: Binding(get: { draft.operator }, set: { value in model.updateNew { $0.operator = value } }),
                values: AnalysisMonitorOperator.allCases, title: { strings.t(.monitors, of: $0.rawValue) },
                label: strings.t(.monitorsOperator))
            VStack(alignment: .leading, spacing: 4) {
                Text(strings.t(.monitorsThreshold)).font(.visionCaption)
                TextField(strings.t(.monitorsThreshold), text: text(\.threshold)).textFieldStyle(.vision)
                    .focused($focus, equals: .threshold)
            }
        }
    }
    private func text(_ key: WritableKeyPath<AnalysisMonitorDraft, String>) -> Binding<String> {
        Binding(get: { draft[keyPath: key] }, set: { value in model.updateNew { $0[keyPath: key] = value } })
    }
}
