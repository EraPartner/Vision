public import SwiftUI
public import VisionNativeCore

public struct AnalysisWorkspaceView: View, Sendable {
    let model: AnalysisWorkspaceModel
    let workbench: AnalysisWorkbenchModel
    let shell: NativeShellModel
    @State private var templatesOpen = true
    private enum Section: String, CaseIterable {
        case data, prepare, calculate, present
    }
    @State private var activeSection = Section.data
    @State private var builderOpen = false
    @State private var toolsOpen = false
    @State private var resultFocusRequest = 0
    @State private var replacement: PendingReplacement?
    @FocusState private var builderFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @Environment(\.visionTheme) private var theme

    public init(model: AnalysisWorkspaceModel, workbench: AnalysisWorkbenchModel, shell: NativeShellModel) {
        self.model = model
        self.workbench = workbench
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }

    public var body: some View {
        GeometryReader { geometry in
            let sideBySide = geometry.size.width >= 1280 && model.displayedResult != nil
            ScrollViewReader { proxy in
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                            VisionPageHeader(
                                title: strings.t(.analysisTitle), subtitle: strings.t(.analysisSubtitle),
                                symbol: VisionPageSymbol.of("/analysis", fallback: "chart.bar"))
                            workflow(proxy)
                            VStack(alignment: .leading, spacing: 24) {
                                VStack(alignment: .leading, spacing: 24) {
                                    if model.dataset?.relation.hasPrefix("service:") == true { financialParameters }
                                    templates(proxy)
                                    query(proxy)
                                    if !sideBySide, model.displayedResult != nil {
                                        AnalysisResultView(model: model, shell: shell, focusRequest: resultFocusRequest)
                                    }
                                    // The web renders the Refine card with or without a result, so the
                                    // Prepare and Calculate links always have a section to open and scroll to.
                                    AnalysisPanel {
                                        DisclosureGroup(strings.t(.analysisRefineTitle), isExpanded: $toolsOpen) {
                                            VStack(alignment: .leading, spacing: 12) {
                                                Text(strings.t(.analysisRefineHelp)).font(.visionCallout).foregroundStyle(
                                                    theme.secondaryLabel)
                                                AnalysisWorkbenchView(model: workbench, shell: shell)
                                            }.padding(.top, 12)
                                        }
                                    }
                                    savedFeedback
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                VisionResponsiveColumns(weights: [1, 1], spacing: 16, loneChildSpans: false) {
                                    AnalysisReusableView(model: model, shell: shell)
                                    AnalysisSavedLibraryView(
                                        model: model, shell: shell,
                                        onSelect: {
                                            templatesOpen = false
                                            builderOpen = true
                                        }, replaceDraft: replaceDraft)
                                }
                            }
                        }.padding(VisionPageLayout.padding).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if sideBySide {
                        Divider()
                        ScrollView {
                            AnalysisResultView(model: model, shell: shell, focusRequest: resultFocusRequest)
                                .padding(VisionPageLayout.padding)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(width: geometry.size.width * 0.48)
                    }
                }
            }
        }
        .task(id: String(shell.settingsRevision)) {
            if let screens = shell.analysis, screens.workspace === model, screens.workbench === workbench {
                screens.configure(settings: shell.settings)
                await screens.didAppear(shell.destination)
            } else {
                model.configure(settings: shell.settings)
                await model.load(destination: shell.destination)
            }
        }
        .onAppear { shell.setLeaveGuard(model.leaveGuard) }
        .discardChangesAlert($replacement, strings: strings)
        .onDisappear {
            shell.removeLeaveGuard(id: AnalysisWorkspaceModel.path)
            guard !shell.isTemporarilyCovered("/analysis") else { return }
            if let screens = shell.analysis, screens.workspace === model, screens.workbench === workbench {
                screens.didDisappear()
            } else {
                workbench.cancel()
            }
        }
        .onChange(of: model.selectedSaved?.id) { _, id in
            if id != nil {
                templatesOpen = false
                builderOpen = true
            }
        }
    }

    /// Opens another analysis: at once, or after the question when this one has unsaved changes.
    private func replaceDraft(_ proceed: @escaping @MainActor () -> Void) {
        if model.hasUnsavedChanges {
            replacement = PendingReplacement(proceed: proceed)
        } else {
            proceed()
        }
    }

    private func workflow(_ proxy: ScrollViewProxy) -> some View {
        FlowLayout(spacing: 8) {
            ForEach(Section.allCases, id: \.self) { section in
                Button(strings.t(.analysisWorkflow, of: section.rawValue)) {
                    activeSection = section
                    if section == .data { builderOpen = true }
                    if section == .prepare || section == .calculate { toolsOpen = true }
                    if section == .present { resultFocusRequest += 1 }
                    EventTask.start {
                        await Task.yield()
                        scroll(proxy, to: "analysis-" + section.rawValue)
                    }
                }.buttonStyle(.vision(activeSection == section ? .outline : .ghost, size: .sm))
                .disabled(section == .present && model.displayedResult == nil)
                .accessibilityAddTraits(activeSection == section ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain).accessibilityLabel(strings.t(.analysisWorkflowTitle))
    }

    private var financialParameters: some View {
        AnalysisPanel {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 180), alignment: .leading)], alignment: .leading, spacing: 14
            ) {
                financialText("reportingCurrency", path: \.reportingCurrency)
                financialDate("from", path: \.from)
                financialDate("to", path: \.to)
                financialText("symbol", path: \.symbol)
                financialText("range", path: \.range)
                financialText("costBasisMethod", path: \.costBasisMethod)
            }
        }
    }
    private func financialText(_ key: String, path: WritableKeyPath<AnalysisPlan, String?>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(strings.t(.analysisExtFinancial, of: key)).font(.visionCallout)
            TextField(
                "",
                text: Binding(
                    get: { model.plan[keyPath: path] ?? "" },
                    set: {
                        model.plan[keyPath: path] = $0.isEmpty ? nil : $0
                    })
            ).textFieldStyle(.vision).accessibilityLabel(strings.t(.analysisExtFinancial, of: key))
        }
    }
    private func financialDate(_ key: String, path: WritableKeyPath<AnalysisPlan, String?>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(strings.t(.analysisExtFinancial, of: key)).font(.visionCallout)
            VisionDateField(
                day: PlannedDay(ymd: model.plan[keyPath: path], calendar: PlannedDates.local),
                placeholder: strings.t(.analysisExtFinancial, of: key), allowClear: true,
                settings: shell.settings, strings: strings, calendar: PlannedDates.local,
                onChange: { model.plan[keyPath: path] = $0?.ymd }
            )
            .accessibilityLabel(strings.t(.analysisExtFinancial, of: key))
        }
    }

    private func templates(_ proxy: ScrollViewProxy) -> some View {
        AnalysisPanel {
            DisclosureGroup(
                strings.t(templatesOpen ? "analysis.startTitle" : "analysis.chooseTemplate"), isExpanded: $templatesOpen
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(strings.t(.analysisTaskStartHelp))
                        .font(.visionCallout)
                        .foregroundStyle(theme.secondaryLabel)
                        .frame(maxWidth: 560, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    // `grid gap-3 md:grid-cols-3`.
                    VisionResponsiveColumns(weights: [1, 1, 1], minimumPageWidth: 600, spacing: 12) {
                        ForEach(AnalysisTemplate.all) { template in
                            Button {
                                replaceDraft {
                                    model.applyTemplate(template, name: strings.t(template.titleKey))
                                    templatesOpen = false
                                    builderOpen = false
                                    builderFocused = true
                                    scroll(proxy, to: "analysis-data")
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(strings.t(template.titleKey)).font(.headline)
                                    Text(strings.t(template.descriptionKey)).font(.visionFootnote).foregroundStyle(
                                        theme.secondaryLabel)
                                }.padding(12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .visionCardBackground()
                        }
                    }
                    Button(strings.t(.analysisBlank)) {
                        replaceDraft {
                            model.startBlank()
                            templatesOpen = false
                            builderOpen = true
                        }
                    }.buttonStyle(.visionOutline)
                }.padding(.top, 12)
            }
        }
    }

    private func query(_ proxy: ScrollViewProxy) -> some View {
        AnalysisPanel(title: strings.t(.analysisWorkflowData), description: strings.t(.analysisBuildHelp)) {
            if !builderOpen, model.mode == .visual, let dataset = model.dataset { summary(dataset) }
            HStack {
                Button(strings.t(model.activeRequest == nil ? "analysis.run" : "analysis.running"), systemImage: "play")
                {
                    EventTask.start {
                        if await model.run(offset: 0) {
                            builderOpen = false
                            toolsOpen = false
                            activeSection = .present
                            resultFocusRequest += 1
                            await Task.yield()
                            scroll(proxy, to: "analysis-present")
                        } else {
                            builderOpen = true
                        }
                    }
                }.buttonStyle(.visionPrimary).disabled(model.activeRequest != nil)
                if model.activeRequest != nil {
                    ProgressView().controlSize(.small)
                    Button(strings.t(.analysisCancel), systemImage: "stop", role: .destructive) {
                        EventTask.start { await model.cancel() }
                    }
                    .buttonStyle(.visionOutline)
                }
            }
            DisclosureGroup(isExpanded: $builderOpen) {
                AnalysisQueryBuilderView(model: model, shell: shell).padding(.top, 14)
            } label: {
                Text(strings.t(.analysisEditConfiguration)).focusable().focused($builderFocused)
                    .onKeyPress(.return) {
                        builderOpen.toggle()
                        return .handled
                    }
                    .onKeyPress(.space) {
                        builderOpen.toggle()
                        return .handled
                    }
                    .accessibilityAction { builderOpen.toggle() }
            }
            if let error = model.error {
                Text(strings.t(error)).foregroundStyle(theme.destructive).textSelection(.enabled)
                if model.lastUsableResult != nil {
                    Text(strings.t(.analysisLastResultPreserved)).font(.visionFootnote).foregroundStyle(
                        theme.secondaryLabel)
                }
            }
        }.id("analysis-data")
    }
    private func summary(_ dataset: AnalysisDataset) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), alignment: .leading)], alignment: .leading, spacing: 14) {
            summaryItem("analysis.dataset", value: AnalysisSourceLabels.catalog(dataset.label, strings: strings))
            summaryItem(
                "analysis.fields",
                value: model.plan.fields.map { id in
                    dataset.fields.first { $0.id == id }.map {
                        AnalysisSourceLabels.catalog($0.label ?? $0.id, strings: strings)
                    } ?? id
                }.joined(separator: ", "))
            summaryItem(
                "analysis.measures",
                value: model.plan.measures.map { id in
                    dataset.measures.first { $0.id == id }.map {
                        AnalysisSourceLabels.catalog($0.label ?? $0.id, strings: strings)
                    } ?? id
                }.joined(separator: ", "))
            summaryItem(
                "analysis.configurationScope",
                value: strings.t(
                    .analysisConfigurationScopeValue, ["filters": String(model.plan.filters.count), "limit": String(model.plan.limit)]))
        }
    }
    private func summaryItem(_ key: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(strings.t(key)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            Text(value.isEmpty ? "—" : value)
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder private var savedFeedback: some View {
        if model.savedAction || model.isSaving {
            HStack {
                ProgressView().controlSize(.small)
                Text(strings.t(.analysisSavedActionWorking))
            }
        } else if let feedback = model.savedFeedback {
            VStack(alignment: .leading, spacing: 8) {
                Text(strings.t(feedback.message)).foregroundStyle(feedback.error ? theme.destructive : theme.foreground)
                if feedback.error {
                    Button(strings.t(.analysisSavedActionRetry)) { EventTask.start { await model.loadSavedList() } }.buttonStyle(.visionOutline)
                }
            }
        }
    }
    private func scroll(_ proxy: ScrollViewProxy, to id: String) {
        if reducedMotion {
            proxy.scrollTo(id, anchor: .top)
        } else {
            withAnimation { proxy.scrollTo(id, anchor: .top) }
        }
    }
}
