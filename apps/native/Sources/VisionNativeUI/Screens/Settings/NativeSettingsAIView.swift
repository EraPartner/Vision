import SwiftUI
import VisionNativeCore

struct NativeSettingsAIView: View {
    let model: NativeSettingsAIModel
    let settings: NativeSettingsModel
    let shell: NativeShellModel
    @FocusState private var benchmarkFocused: Bool
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        NativeSettingsSection(title: strings.t(.settingsSectionAi)) {
            NativeSettingsGroup(title: strings.t(.settingsAiChatSection)) {
                NativeSettingsRow(title: strings.t(.settingsAiChatStatus), stacked: true) {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(
                            strings.t(model.statusLabelKey),
                            systemImage: model.ollamaStatus?.ok == true ? "checkmark.circle.fill" : "circle.fill"
                        )
                        .foregroundStyle(model.ollamaStatus?.ok == true ? theme.success : theme.secondaryLabel)
                        if let status = model.ollamaStatus {
                            if !(status.displayUrl ?? status.baseUrl).isEmpty {
                                Text(status.displayUrl ?? status.baseUrl).font(.caption.monospaced()).textSelection(
                                    .enabled)
                            }
                            if !status.ok {
                                if let error = status.error { Text(error).foregroundStyle(theme.destructive) }
                                if let hint = status.hint { Text(hint).foregroundStyle(theme.secondaryLabel) }
                            }
                        }
                    }
                }
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsAiChatDefaultModel),
                    description: strings.t(.settingsAiChatDefaultModelHint),
                    value: Binding(
                        get: { model.selectedLocalModel }, set: { settings.setAppValue("aiDefaultModel", .string($0)) }),
                    options: localOptions
                ).disabled(!model.canSelectLocalModel)
                // AIChatSettingsSection `fitLine`: memory advisor line under the model select.
                if let fit = model.fitVariables {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.t(.settingsAiChatModelFit, fit))
                        Text(strings.t(.settingsAiChatModelFitTip))
                    }
                    .font(.footnote).foregroundStyle(theme.secondaryLabel)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.bottom, 12)
                }
            }
            preferences
            NativeSettingsGroup(
                title: strings.t(.settingsResearchSection), description: strings.t(.settingsResearchHint)
            ) {
                ForEach(Array((model.providerStatuses?.items ?? []).enumerated()), id: \.element.id) { index, status in
                    if index > 0 { Divider() }
                    provider(status)
                }
                if model.isLoadingProviders {
                    NativeSettingsRow(title: strings.t(.settingsResearchLoading)) { ProgressView() }
                }
            }
        }
    }
    private var localOptions: [NativeSettingsOption] {
        let rows = model.ollamaModels ?? []
        if rows.isEmpty { return [.init(value: model.selectedLocalModel, label: strings.t(model.modelPlaceholderKey))] }
        return rows.map { .init(value: $0.name, label: $0.name) }
    }
    private var preferences: some View {
        NativeSettingsGroup(
            title: strings.t(.settingsAnalysisPreferencesTitle),
            description: strings.t(.settingsAnalysisPreferencesDescription)
        ) {
            NativeSettingsSelectRow(
                title: strings.t(.settingsAnalysisPreferencesAnswerDepth),
                description: strings.t(.settingsAnalysisPreferencesAnswerDepthHint),
                value: Binding(
                    get: { model.selectedAnswerDepth },
                    set: { settings.setAppValue("aiAnswerDepth", $0 == "product-default" ? nil : .string($0)) }),
                options: ["product-default", "quick", "detailed"].map {
                    .init(
                        value: $0,
                        label: strings.t(
                            "settings.analysisPreferences." + ($0 == "product-default" ? "productDefault" : $0)))
                })
            Divider()
            NativeSettingsRow(
                title: strings.t(.settingsAnalysisPreferencesBenchmark),
                description: strings.t(.settingsAnalysisPreferencesBenchmarkHint), stacked: true
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField(
                            strings.t(.settingsAnalysisPreferencesBenchmarkPlaceholder),
                            text: Binding(get: { model.benchmarkDraft }, set: { model.updateBenchmarkDraft($0) })
                        )
                        .textFieldStyle(.vision).focused($benchmarkFocused)
                        .onChange(of: benchmarkFocused) { wasFocused, focused in
                            if wasFocused && !focused {
                                model.commitBenchmark { settings.setAppValue("analysisBenchmark", $0) }
                            }
                        }
                        Button(strings.t(.settingsAnalysisPreferencesClear)) {
                            model.clearBenchmark { settings.setAppValue("analysisBenchmark", $0) }
                        }.buttonStyle(.visionOutline)
                    }
                    if model.benchmarkError {
                        Text(strings.t(.settingsAnalysisPreferencesInvalidBenchmark)).foregroundStyle(
                            theme.destructive
                        ).font(.caption)
                    }
                }
            }
        }
    }
    private func provider(_ status: NativeSettingsAIProviderStatus) -> some View {
        let sourceKey: String
        switch status.source {
        case .settings: sourceKey = "settings.research.sourceSettings"
        case .env: sourceKey = "settings.research.sourceEnv"
        case .none, .unknown: sourceKey = "settings.research.sourceNone"
        }
        return NativeSettingsRow(title: status.label, stacked: true) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if status.configured {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.success).accessibilityHidden(
                            true)
                    }
                    Text(strings.t(sourceKey) + (status.masked.map { " · " + $0 } ?? "")).font(.caption)
                        .foregroundStyle(status.configured ? theme.success : theme.secondaryLabel)
                }
                HStack {
                    SecureField(
                        strings.t(.settingsResearchPlaceholder),
                        text: Binding(
                            get: { model.keyInput(status.provider) }, set: { model.setKeyInput(status.provider, $0) })
                    )
                    .textFieldStyle(.vision).font(.body.monospaced()).accessibilityLabel(status.label)
                    Button(strings.t(.settingsResearchSave)) {
                        Task { await model.saveProviderKey(status.provider) }
                    }.buttonStyle(.visionOutline).disabled(!model.canSaveKey(status.provider))
                    if status.source == .settings {
                        Button(strings.t(.settingsResearchClear)) {
                            Task { await model.clearProviderKey(status.provider) }
                        }.buttonStyle(NativeSettingsGhostButtonStyle()).disabled(!model.canClearKey(status.provider))
                    }
                }
                Text(status.envVar).font(.caption.monospaced()).foregroundStyle(theme.tertiaryLabel)
            }
        }
    }
}
