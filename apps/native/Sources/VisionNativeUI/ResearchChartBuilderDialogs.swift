import SwiftUI
import VisionNativeCore

struct ResearchChartBuilderSaveSheet: View {
    @Bindable var model: ResearchChartBuilderModel
    let shell: NativeShellModel
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: strings.t(.researchBuilderSaveAsTitle),
                description: strings.t(.researchBuilderSaveAsDescription), closeLabel: strings.t(.commonClose),
                onClose: { model.isSaveDialogPresented = false })
            VStack(alignment: .leading, spacing: 8) {
                Text(strings.t(.researchBuilderLayoutName)).font(.visionBody.weight(.medium))
                    .foregroundStyle(theme.foreground)
                TextField("", text: Binding(get: { model.layoutName }, set: { model.layoutName = Self.limit($0) }))
                    .textFieldStyle(.vision).focused($focused).disabled(model.isStorageAction)
                    .accessibilityLabel(strings.t(.researchBuilderLayoutName))
                    .onSubmit { EventTask.start { await model.saveAs() } }
            }
            if !model.isStorageLoaded && model.storageStatus == .failed {
                Button(strings.t(.commonRetry)) { EventTask.start { await model.retryStorageLoad() } }
                    .buttonStyle(.visionOutline)
            }
            VisionDialogFooter {
                Button(strings.t(.commonCancel)) { model.isSaveDialogPresented = false }
                    .buttonStyle(.visionOutline)
                Button(strings.t(.researchBuilderSaveLayout)) { EventTask.start { await model.saveAs() } }.buttonStyle(.visionPrimary
                ).disabled(
                    model.layoutName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isStorageAction
                        || !model.isStorageLoaded)
            }
        }.visionDialogPadding().frame(width: 512).visionInteractiveDismissDisabled(model.isStorageAction).onAppear { focused = true }
            .overlay(alignment: .bottom) {
                if model.notice?.kind == .error {
                    NoticeBanner(notice: model.notice, strings: strings, clear: model.clearNotice)
                }
            }
    }
    private static func limit(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            let part = String(scalar)
            if result.utf16.count + part.utf16.count > 80 { break }
            result += part
        }
        return result
    }
}

struct ResearchChartBuilderNoticeView: View {
    let model: ResearchChartBuilderModel
    let shell: NativeShellModel
    var body: some View {
        if !model.isSaveDialogPresented
            && (model.notice?.key != NativeTextKey.researchBuilderLayoutDeleted.rawValue || model.canUndoDelete)
        {
            ActionNotice(
                notice: model.notice, strings: shell.strings,
                actionTitle: model.notice?.key == NativeTextKey.researchBuilderLayoutDeleted.rawValue && model.canUndoDelete
                    ? shell.strings.t(.commonUndo) : nil,
                duration: model.notice?.key == NativeTextKey.researchBuilderLayoutDeleted.rawValue ? .seconds(8) : .seconds(4),
                action: {
                    let noticeId = model.notice?.id
                    EventTask.start { if await model.undoDelete(), let noticeId { model.clearNotice(noticeId) } }
                }, clear: model.clearNotice)
        }
    }
}
