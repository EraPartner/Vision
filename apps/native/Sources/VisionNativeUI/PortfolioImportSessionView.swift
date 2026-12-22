import SwiftUI
import VisionNativeCore

struct PortfolioImportSessionView: View {
    let model: PortfolioImportSessionModel
    let shell: NativeShellModel
    /// The card ends with the history disclosure (`PortfolioImportHistory`), below the form.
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
                Text(strings.t(.portfolioImportSessionDescription)).foregroundStyle(theme.secondaryLabel)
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
                FlowLayout(spacing: 12) {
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
                    } else if !locked {
                        // Why Prepare for review is unavailable, beside it, as on the bank import (#178).
                        Text(strings.t(.importPageHintFile))
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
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
                // Import history follows the form, as on the bank import (#175).
                Divider()
                PortfolioImportHistoryView(
                    model: history, shell: shell, expanded: $historyExpanded,
                    isLocked: model.locked || isLocked)
            }
        }
    }
    private var policySettings: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.t(.portfolioImportSessionPolicy)).font(.visionCallout.weight(.medium))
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
            Text(strings.t("portfolioImport.session.policyHint." + model.policy.rawValue)).font(.visionCaption).foregroundStyle(
                theme.secondaryLabel)
        }
    }
}
