import SwiftUI
import VisionNativeCore

struct AIInvestigationView: View {
    let model: AIInvestigationModel
    let shell: NativeShellModel
    @State private var settingsExpanded = false
    @FocusState private var questionFocused: Bool
    @Environment(\.visionTheme) private var theme
    let status: AIChatOllamaStatus?
    let checking: Bool
    init(model: AIInvestigationModel, shell: NativeShellModel, status: AIChatOllamaStatus? = nil, checking: Bool = false) {
        self.status = status
        self.checking = checking
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var settingsSummary: String {
        strings.t(model.depth == .quick ? .aiResearchQuick : .aiResearchDetailed)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(strings.t(.aiResearchTitle)).font(.researchCardTitle).accessibilityAddTraits(.isHeader)
                OllamaStatusLine(status: status, checking: checking, strings: strings)
                if let name = model.job?.raw["model"]?.stringValue, !name.isEmpty {
                    LabeledContent(strings.t(.aiChatModel), value: name).font(.visionFootnote)
                } else if let name = model.selectedModel ?? status.flatMap({ $0.ok && !$0.defaultModel.isEmpty ? $0.defaultModel : nil }),
                    model.job == nil || model.canCancel
                {
                    LabeledContent(strings.t(.settingsAiChatDefaultModel), value: name).font(.visionFootnote)
                }
                if case .unknown = model.researchMode {
                    Label(strings.t(.researchMappingStatusUnavailable), systemImage: "questionmark.circle")
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                } else {
                    Label(strings.t(Self.researchModeKey(model.researchMode)), systemImage: "magnifyingglass")
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
            }
            question
            Divider()
            settings
            publicInputs
            Divider()
            AIInvestigationDocumentsView(model: model, shell: shell)
            AIInvestigationPrivacyView(
                researchMode: model.researchMode, depth: model.depth, shell: shell,
                localEndpoint: status.flatMap { OllamaStatusLine.endpoint($0) } == .settingsAiChatLoopback)
            Divider()
            lifecycle
            if let error = model.error {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle").accessibilityHidden(true)
                    Text(error == NativeTextKey.aiResearchFailed.rawValue ? strings.t(error) : error).textSelection(.enabled)
                }.font(.visionCallout).foregroundStyle(theme.destructive)
            }
            if model.job?.state == .waiting { clarification }
            if let answer = model.job?.result { AIInvestigationAnswerView(answer: answer, shell: shell) }
        }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var question: some View {
        VStack(alignment: .leading, spacing: 12) {
            textArea(
                label: "aiResearch.question", placeholder: "aiResearch.question", text: field(\.question),
                minimumHeight: 90
            )
            .focused($questionFocused)
            if model.question.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { starters }
                    VStack(alignment: .leading, spacing: 8) { starters }
                }.accessibilityLabel(strings.t(.aiResearchQuestionIdeas))
            }
        }
    }
    private var starters: some View {
        ForEach(["spending", "portfolio"], id: \.self) { topic in
            Button(strings.t(.aiResearchStarterLabel, of: topic)) {
                model.question = strings.t(.aiResearchStarterQuestion, of: topic)
                questionFocused = true
            }.buttonStyle(.visionOutline)
        }
    }
    private static func researchModeKey(_ mode: AIResearchMode) -> String {
        switch mode {
        case .localOnly: return "aiResearch.localOnly"
        case .publicProviders: return "aiResearch.publicProviders"
        case .publicWeb: return "aiResearch.publicWeb"
        // Never offered: the control lists the three known modes.
        case .unknown(let raw): return raw
        }
    }
    private var settings: some View {
        DisclosureGroup(isExpanded: $settingsExpanded) {
            VStack(alignment: .leading, spacing: 16) {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 280), alignment: .leading)], alignment: .leading, spacing: 16
                ) {
                    VisionSegmentedControl(
                        selection: Binding(get: { model.depth }, set: { model.depthOverride = $0 }),
                        values: [AIInvestigationDepth.quick, .detailed],
                        title: { strings.t($0 == .quick ? "aiResearch.quick" : "aiResearch.detailed") }
                    )
                    .visionAccessibilityLabel(strings.t(.aiResearchDepth))
                }
                VisionSegmentedControl(
                    selection: field(\.researchMode),
                    values: [AIResearchMode.localOnly, .publicProviders],
                    title: { strings.t(Self.researchModeKey($0)) }
                )
                .visionAccessibilityLabel(strings.t(.aiResearchResearchMode))
                Text(strings.t(.aiResearchPublicWebUnavailable)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            }.padding(.top, 12)
        } label: {
            // `flex flex-wrap items-baseline gap-x-2`: title and summary share one line.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { configureTitle; configureSummary }
                VStack(alignment: .leading, spacing: 4) { configureTitle; configureSummary }
            }
        }
    }
    private var configureTitle: some View {
        Text(strings.t(.aiResearchConfigure)).font(.visionCallout.weight(.medium))
    }
    private var configureSummary: some View {
        Text(settingsSummary).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
    }
    @ViewBuilder private var publicInputs: some View {
        if model.researchMode == .publicWeb {
            input(
                "aiResearch.publicWebQuery", placeholder: "aiResearch.publicWebQueryPlaceholder",
                text: field(\.publicWebQuery))
            Text(strings.t(.aiResearchPublicWebQueryHelp)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
        }
        if model.researchMode == .publicProviders {
            input(
                "aiResearch.publicSymbols", placeholder: "aiResearch.publicSymbolsPlaceholder",
                text: field(\.publicSymbols))
            Text(strings.t(.aiResearchPublicSymbolsHelp)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
        }
    }
    /// The lifecycle row (`flex flex-wrap items-center gap-2`): the buttons, then the state note
    /// in the same row, as a footnote.
    private var lifecycle: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                lifecycleActions
                lifecycleNote
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) { lifecycleActions }
                lifecycleNote
            }
        }
    }
    private var lifecycleNote: some View {
        Text(
            model.job.map { strings.t(.aiResearchJobState, ["state": $0.state.rawValue]) }
                ?? strings.t(.aiResearchLocalDefault)
        )
        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
    }
    @ViewBuilder private var lifecycleActions: some View {
        Button {
            EventTask.start { await model.run() }
        } label: {
            HStack(spacing: 8) {
                if model.busy || model.isInvestigating { ProgressView().controlSize(.small) }
                Text(strings.t(.aiResearchRun))
            }
        }.buttonStyle(.visionPrimary).disabled(model.runDisabled)
        if let job = model.job {
            if ![.completed, .failed, .cancelled, .partial].contains(job.state) {
                Button(strings.t(.aiResearchCancel)) { EventTask.start { await model.cancel() } }
                    .buttonStyle(.visionOutline)
            }
            if [.partial, .failed].contains(job.state) {
                Button(strings.t(.aiResearchResume)) { EventTask.start { await model.resume() } }
                    .buttonStyle(.visionOutline)
            }
            Button(strings.t(.aiResearchDeleteInvestigation), role: .destructive) { EventTask.start { await model.deleteJob() } }
                .buttonStyle(.visionOutline)
        }
    }
    private var clarification: some View {
        ResearchCard {
            Text(model.job?.plan?["ambiguity"]?["question"]?.stringValue.map(strings.authored) ?? strings.t(.aiResearchClarificationNeeded))
                .font(.visionCallout).foregroundStyle(theme.warning)
            HStack(spacing: 10) {
                TextField(strings.t(.aiResearchClarificationPlaceholder), text: field(\.clarification))
                    .textFieldStyle(.vision).accessibilityLabel(strings.t(.aiResearchClarificationNeeded))
                Button(strings.t(.aiResearchResume)) { EventTask.start { await model.resume() } }
                    .buttonStyle(.visionPrimary).disabled(!model.canClarify)
            }
        }
    }
    private func field(_ key: ReferenceWritableKeyPath<AIInvestigationModel, String>) -> Binding<String> {
        Binding(get: { model[keyPath: key] }, set: { model[keyPath: key] = $0 })
    }
    private func field(_ key: ReferenceWritableKeyPath<AIInvestigationModel, AIResearchMode>) -> Binding<AIResearchMode> {
        Binding(get: { model[keyPath: key] }, set: { model[keyPath: key] = $0 })
    }
    private func input(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(label)).font(.visionCaption)
            TextField(strings.t(placeholder), text: text).textFieldStyle(.vision).accessibilityLabel(
                strings.t(label))
        }
    }
    private func textArea(label: String, placeholder: String, text: Binding<String>, minimumHeight: CGFloat)
        -> some View
    {
        TextEditor(text: text).visionTextEditor(minHeight: minimumHeight)
            .visionTextEditorPlaceholder(strings.t(placeholder), shown: text.wrappedValue.isEmpty)
            .accessibilityLabel(strings.t(label))
    }
}
