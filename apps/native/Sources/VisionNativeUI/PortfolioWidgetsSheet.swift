import SwiftUI
import VisionNativeCore

struct PortfolioWidgetsSheet: View {
    /// `WidgetVisibilityDialog`'s panel (`max-w-md`).
    static let metrics = VisionDialogMetrics(maxWidth: 448)
    let definitions: [InsightWidget]
    let visible: @MainActor (String) -> Bool
    let setVisible: @MainActor (String, Bool) async -> Void
    let setAll: @MainActor (Bool) async -> Void
    let reset: @MainActor () async -> Void
    let reload: @MainActor () async -> Void
    let isLoaded: Bool
    let isSaving: Bool
    let error: String?
    let strings: any Localizing
    /// True inside `visionDialog(metrics: PortfolioWidgetsSheet.metrics)`, whose panel supplies the
    /// padding and width; false keeps the padded, fixed-size content a system sheet needs.
    var inDialog = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.visionDismissDialog) private var dismissDialog
    @Environment(\.visionTheme) private var theme

    @ViewBuilder var body: some View {
        if inDialog {
            panel.frame(height: 492)
        } else {
            panel.visionDialogPadding().frame(width: 448, height: 540)
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: strings.t(.widgetsTitle), description: strings.t(.widgetsDescription),
                closeLabel: strings.t(.commonClose),
                onClose: {
                    dismissDialog()
                    dismiss()
                }
            )
            .keyboardShortcut(.cancelAction)
            if let error {
                Text(error).foregroundStyle(theme.destructive)
                if !isLoaded { Button(strings.t(.commonRetry)) { EventTask.start { await reload() } }.buttonStyle(.visionOutline) }
            }
            if !isLoaded && error == nil { ProgressView().frame(maxWidth: .infinity) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(definitions) { widget in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(strings.t(widget.labelKey)).foregroundStyle(theme.foreground)
                                if let key = widget.descriptionKey {
                                    Text(strings.t(key)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                                }
                            }
                            Spacer(minLength: 8)
                            Toggle(
                                strings.t(widget.labelKey),
                                isOn: Binding(
                                    get: { visible(widget.id) },
                                    set: { value in EventTask.start { await setVisible(widget.id, value) } })
                            ).labelsHidden().toggleStyle(.visionSwitchLabelless)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        if widget.id != definitions.last?.id { Divider().padding(.leading, 16) }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous).fill(theme.card))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                        .strokeBorder(theme.border.opacity(0.6), lineWidth: 1))
            }
            .disabled(!isLoaded || isSaving)
            HStack(spacing: 8) {
                Group {
                    Button(strings.t(.widgetsShowAll)) { EventTask.start { await setAll(true) } }
                    Button(strings.t(.widgetsHideAll)) { EventTask.start { await setAll(false) } }
                }.disabled(!isLoaded || isSaving)
                Spacer(minLength: 0)
                if isSaving { ProgressView().controlSize(.small) }
                Button(strings.t(.widgetsReset), systemImage: "arrow.counterclockwise") { EventTask.start { await reset() } }
                    .disabled(!isLoaded || isSaving)
            }
            .buttonStyle(.visionOutline)
        }
    }
}
