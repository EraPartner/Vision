import SwiftUI
import VisionNativeCore

struct AnalysisReusableView: View {
    let model: AnalysisWorkspaceModel
    let shell: NativeShellModel
    @State private var sourcesOpen = false
    @State private var preferencesOpen = false
    @State private var filesOpen = false
    @State private var proposalOpen = false
    @State private var nameMissing = false
    @State private var proposalFocused = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }

    init(model: AnalysisWorkspaceModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    var body: some View {
        AnalysisPanel(title: strings.t(.analysisSaveTitle), description: strings.t(.analysisSaveHelp)) {
            VStack(alignment: .leading, spacing: 6) {
                Text(strings.t(.analysisNamePlaceholder)).font(.visionCallout)
                TextField(strings.t(.analysisNamePlaceholder), text: text(\.name)).textFieldStyle(.vision)
                if nameMissing {
                    Text(strings.t(.analysisNameRequired)).font(.visionFootnote).foregroundStyle(theme.destructive)
                }
            }
            DisclosureGroup(strings.t(.analysisSourcesLabel), isExpanded: $sourcesOpen) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(strings.t(.analysisSourcesPlaceholder)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    TextEditor(text: text(\.sourceReferences)).visionTextEditor(minHeight: 100)
                        .accessibilityLabel(strings.t(.analysisSourcesLabel))
                }.padding(.top, 8)
            }
            DisclosureGroup(strings.t(.analysisRunPreferences), isExpanded: $preferencesOpen) {
                preferences.padding(.top, 12)
            }
            DisclosureGroup(strings.t(.analysisFilesAndScenarios), isExpanded: $filesOpen) {
                VStack(alignment: .leading, spacing: 10) {
                    if model.displayedResult != nil
                        && (!model.exportInputsKnown || model.queryOutdated || model.transformationsOutdated)
                    {
                        Text(strings.t(.analysisExportNeedsRun)).font(.visionFootnote).foregroundStyle(theme.warning)
                    }
                    AnalysisInterchangeView(model: model, shell: shell)
                }.padding(.top, 12)
            }
            Button(
                strings.t(model.selectedSaved == nil ? "analysis.save" : "analysis.saveVersion"),
                systemImage: "square.and.arrow.down"
            ) {
                if model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    nameMissing = true
                } else {
                    EventTask.start { await model.save() }
                }
            }.buttonStyle(.visionPrimary).frame(maxWidth: .infinity)
                .disabled(model.displayedResult == nil || model.isSaving || model.savedAction)
            if let saved = model.selectedSaved {
                versions(saved)
                DisclosureGroup(strings.t(.analysisAiEditProposal), isExpanded: $proposalOpen) {
                    proposal.padding(.top, 12)
                }
            }
        }
        .onChange(of: model.name) { _, _ in nameMissing = false }
        .onChange(of: model.displayedResult == nil) { _, empty in if empty { nameMissing = false } }
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(strings.t(.analysisReportingCurrency)).font(.visionCallout)
                TextField(model.effectivePreferences.currency.rawValue, text: normalized(\.runCurrency, limit: 3))
                    .textFieldStyle(.vision).accessibilityLabel(strings.t(.analysisReportingCurrency))
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(strings.t(.analysisBenchmark)).font(.visionCallout)
                TextField(
                    model.effectivePreferences.benchmark ?? strings.t(.analysisNone),
                    text: normalized(\.runBenchmark, limit: 32)
                )
                .textFieldStyle(.vision).disabled(model.runWithoutBenchmark)
                .accessibilityLabel(strings.t(.analysisBenchmark))
                Toggle(
                    strings.t(.analysisNoBenchmarkForRun),
                    isOn: Binding(
                        get: { model.runWithoutBenchmark }, set: { model.runWithoutBenchmark = $0 })
                ).toggleStyle(.visionCheckbox)
            }
            VisionSegmentedControl(
                selection: text(\.runAnswerDepth),
                options: [
                    VisionSegmentOption(value: "", title: strings.t(.analysisUseDefault)),
                    VisionSegmentOption(value: "quick", title: strings.t(.aiResearchQuick)),
                    VisionSegmentOption(value: "detailed", title: strings.t(.aiResearchDetailed)),
                ], label: strings.t(.analysisAnswerDepth))
            VisionSegmentedControl(
                selection: text(\.runLanguage),
                options: [
                    VisionSegmentOption(value: "", title: strings.t(.analysisUseDefault)),
                    VisionSegmentOption(value: "en", title: strings.t(.settingsGeneralLangEn)),
                    VisionSegmentOption(value: "nl", title: strings.t(.settingsGeneralLangNl)),
                ], label: strings.t(.analysisLanguage))
            Text(strings.t(.analysisPreferencePrecedence)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
        }
    }

    private func versions(_ saved: AnalysisSaved) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(strings.t(.analysisVersion, ["version": String(saved.version)])).font(.visionFootnote).foregroundStyle(
                theme.secondaryLabel)
            Button(strings.t(model.versionsLoading ? "common.loading" : "analysis.versionHistory")) {
                EventTask.start { await model.loadVersions() }
            }.buttonStyle(.visionOutline).disabled(model.versionsLoading)
            if let versions = model.versions {
                let earlier = versions.map(\.version).filter { $0 != saved.version }
                if earlier.isEmpty {
                    Text(strings.t(.analysisNoEarlierVersions)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                }
                ForEach(earlier, id: \.self) { version in
                    Button(strings.t(.analysisRestoreVersion, ["version": String(version)])) {
                        EventTask.start { await model.restoreVersion(version) }
                    }.buttonStyle(.visionGhost).controlSize(.small).disabled(model.savedAction || model.isSaving)
                }
            }
        }
    }

    private var proposal: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(strings.t(.analysisAiEditProposalPlaceholder)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            CodeTextEditor(
                text: text(\.proposalJson), label: strings.t(.analysisAiEditProposalPlaceholder),
                fontSize: CGFloat(DesignTokens.Typography.caption.size), isFocused: $proposalFocused
            )
            .frame(height: 150).visionTextEditor(isFocused: proposalFocused, minHeight: 150)
            ViewThatFits(in: .horizontal) {
                HStack { proposalButtons }
                VStack(alignment: .leading) { proposalButtons }
            }
            if let preview = model.proposalPreview {
                AnalysisCodeText(text: pretty(.object(["before": preview.before, "after": preview.after])))
            }
        }
    }
    @ViewBuilder private var proposalButtons: some View {
        Button(strings.t(.analysisGenerateProposal)) {
            EventTask.start { await model.generateProposal(instruction: model.proposalJson, model: nil) }
        }.buttonStyle(.visionPrimary).disabled(
            model.isProposalLoading || model.proposalJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button(strings.t(.analysisRevalidateProposal)) { EventTask.start { await model.previewProposal() } }.buttonStyle(.visionOutline
        ).disabled(model.isProposalLoading)
        if model.proposalPreview != nil {
            Button(strings.t(.analysisApplyProposal)) { EventTask.start { await model.applyProposal() } }
                .buttonStyle(.visionOutline).disabled(model.savedAction || model.isSaving)
        }
    }
    private func text(_ path: ReferenceWritableKeyPath<AnalysisWorkspaceModel, String>) -> Binding<String> {
        Binding(get: { model[keyPath: path] }, set: { model[keyPath: path] = $0 })
    }
    private func normalized(_ path: ReferenceWritableKeyPath<AnalysisWorkspaceModel, String>, limit: Int) -> Binding<
        String
    > {
        Binding(get: { model[keyPath: path] }, set: { model[keyPath: path] = String($0.uppercased().prefix(limit)) })
    }
    private func pretty(_ value: TaxValue) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "—"
    }
}

struct AnalysisSavedLibraryView: View {
    let model: AnalysisWorkspaceModel
    let shell: NativeShellModel
    var onSelect: () -> Void = {}
    /// Asks first when the analysis on the page has unsaved changes.
    let replaceDraft: @MainActor (@escaping @MainActor () -> Void) -> Void
    @State private var deletion: AnalysisSaved?
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    init(
        model: AnalysisWorkspaceModel, shell: NativeShellModel, onSelect: @escaping () -> Void = {},
        replaceDraft: @escaping @MainActor (@escaping @MainActor () -> Void) -> Void
    ) {
        self.model = model
        self.shell = shell
        self.onSelect = onSelect
        self.replaceDraft = replaceDraft
    }
    var body: some View {
        AnalysisPanel(title: strings.t(.analysisSavedTitle)) {
            if let error = model.savedError {
                Text(error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { EventTask.start { await model.loadSavedList() } }
                    .buttonStyle(.visionOutline)
            }
            if model.isSavedLoading && model.saved.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(20)
            } else if model.saved.isEmpty {
                Text(strings.t(.analysisNoneSaved)).font(.visionCallout).foregroundStyle(theme.secondaryLabel).padding(
                    .vertical, 18)
            } else {
                ForEach(model.saved) { saved in
                    HStack(alignment: .top, spacing: 10) {
                        Button {
                            replaceDraft {
                                model.selectSaved(saved)
                                onSelect()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(saved.name).fontWeight(.medium).foregroundStyle(theme.foreground)
                                Text("v\(saved.version) · \(refreshStatusLabel(saved.refreshStatus.rawValue))").font(.visionFootnote).foregroundStyle(
                                    theme.secondaryLabel)
                                if let error = saved.lastError?["message"]?.stringValue {
                                    Text(strings.authored(error)).font(.visionFootnote).foregroundStyle(theme.destructive)
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(saved.name)
                        Menu {
                            rowActions(saved)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuIndicator(.hidden)
                        .accessibilityLabel(strings.t(.analysisRowMenu, ["name": saved.name]))
                        .disabled(model.savedAction || model.isSaving)
                    }.padding(10)
                        .background(
                            model.selectedSaved?.id == saved.id ? theme.primary.opacity(0.07) : Color.clear,
                            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md)
                        )
                        .contentShape(Rectangle())
                        .contextMenu { rowActions(saved).disabled(model.savedAction || model.isSaving) }
                        .accessibilityElement(children: .contain)
                    if saved.id != model.saved.last?.id { Divider() }
                }
            }
        }
        .visionAlert(
            title: strings.t(.analysisDeleteConfirmTitle),
            message: { strings.t(.analysisDeleteConfirm, ["name": $0.name]) }, item: $deletion
        ) { saved in
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { deletion = nil }
            VisionDialogAction(strings.t(.commonDelete), role: .destructive) {
                deletion = nil
                EventTask.start { await model.deleteSaved(id: saved.id) }
            }
        }
    }
    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private func rowActions(_ saved: AnalysisSaved) -> some View {
        Button(strings.t(.analysisRefresh), systemImage: "play") {
            // Its new result opens it.
            replaceDraft { Task { await model.runSaved(id: saved.id) } }  // lint:allow fire-and-forget-task the model shows the run's progress and its error
        }
        Divider()
        Button(strings.t(.analysisDelete), systemImage: "trash", role: .destructive) {
            deletion = saved
        }
    }

    /// The saved analysis `refreshStatus` wire value through its locale key, or as-is.
    private func refreshStatusLabel(_ status: String) -> String {
        let key = "analysis.refreshStatus." + status
        let text = strings.t(key)
        return text == key ? status : text
    }
}
