import SwiftUI
import VisionNativeCore

struct PortfolioImportSessionView: View {
    let model: PortfolioImportSessionModel
    let shell: NativeShellModel
    /// The web card holds the history disclosure under its title (`PortfolioImportHistory`).
    let history: PortfolioImportHistoryModel
    @Binding var historyExpanded: Bool
    var isLocked = false
    var onReviewHistory: () -> Void = {}
    var onRecover: () async -> Void = {}
    @State private var fileErrorKey: String?
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var locked: Bool { isLocked || model.locked }
    var body: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings.t(.portfolioImportSessionTitle)).font(.visionCardTitle)
                        .accessibilityAddTraits(.isHeader)
                    Text(strings.t(.portfolioImportSessionDescription)).foregroundStyle(theme.secondaryLabel)
                }
                PortfolioImportHistoryView(
                    model: history, shell: shell, expanded: $historyExpanded,
                    isLocked: model.locked || isLocked)
                PortfolioImportFileDropzone(
                    multiple: true, strings: strings, isDisabled: locked,
                    maximumFiles: max(0, 100 - model.statements.count),
                    onFiles: { files in
                        fileErrorKey = nil
                        await model.addFiles(files)
                    }, onUnreadable: { fileErrorKey = "portfolioImport.invalidFile" },
                    onTooMany: { fileErrorKey = "portfolioImport.session.tooMany" })
                if let key = fileErrorKey { Text(strings.t(key)).foregroundStyle(theme.destructive) }
                ForEach(model.statements) { statement in
                    PortfolioImportStatementView(statement: statement, model: model, shell: shell, isLocked: isLocked)
                }
                policySettings
                HStack(spacing: 12) {
                    Button(strings.t(.portfolioImportSessionStage)) { Task { await model.stage() } }
                        .buttonStyle(.visionPrimary).disabled(
                            !model.canStage || model.operation != .idle || isLocked)
                    if model.operation == .staging {
                        Button(strings.t(.portfolioImportSessionStop)) { model.stop() }
                            .buttonStyle(.visionOutline)
                    }
                    Button(strings.t(.portfolioImportSessionPreview)) { Task { await model.preview() } }
                        .buttonStyle(.visionOutline).disabled(!model.canPreview || isLocked)
                    if !model.statements.isEmpty {
                        Button(strings.t(.portfolioImportSessionClear)) { model.clear() }
                            .buttonStyle(.visionOutline).disabled(locked)
                    }
                }
                if model.stopped {
                    Text(strings.t(.portfolioImportSessionStopped)).foregroundStyle(theme.secondaryLabel)
                }
                if model.operation == .preview {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(strings.t(.portfolioImportSessionPreviewing))
                    }
                }
                if let error = model.error {
                    Text(strings.t(error)).foregroundStyle(theme.destructive).textSelection(.enabled)
                }
                if model.outcomeUncertain {
                    Text(strings.t(.portfolioImportSessionResponseUnverified)).foregroundStyle(theme.warning)
                    HStack {
                        Button(strings.t(.portfolioImportSessionHistoryTitle), action: onReviewHistory)
                            .buttonStyle(.visionOutline)
                        Button(strings.t(.commonRetry)) { Task { await onRecover() } }
                            .buttonStyle(.visionOutline).disabled(locked || model.isBusy)
                    }
                }
                PortfolioImportReconciliationView(model: model, shell: shell)
            }
        }
    }
    private var policySettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.t(.portfolioImportSessionPolicy)).font(.callout.weight(.medium))
            VisionSelect(
                selection: Binding(get: { model.policy }, set: { model.setPolicy($0) }),
                options: [
                    VisionSelectOption(
                        value: PortfolioImportSessionPolicy.auto, title: strings.t(.portfolioImportSessionAuto)),
                    VisionSelectOption(
                        value: PortfolioImportSessionPolicy.preserveExisting,
                        title: strings.t(.portfolioImportSessionPreserve)),
                    VisionSelectOption(
                        value: PortfolioImportSessionPolicy.preferSource,
                        title: strings.t(.portfolioImportSessionSource)),
                ], accessibilityLabel: strings.t(.portfolioImportSessionPolicy), expands: true
            ).disabled(locked)
            Text(strings.t("portfolioImport.session.policyHint." + model.policy.rawValue)).font(.caption).foregroundStyle(
                theme.secondaryLabel)
        }
    }
}
