import SwiftUI
import VisionNativeCore

struct PortfolioImportHistoryView: View {
    let model: PortfolioImportHistoryModel
    let shell: NativeShellModel
    @Binding var expanded: Bool
    var isLocked = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        // `Disclosure variant="card"`: a bordered, rounded disclosure inside the session card.
        DisclosureGroup(strings.t(.portfolioImportSessionHistoryTitle), isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 14) {
                    if model.isLoading {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(strings.t(.commonLoading))
                        }
                    }
                    if let error = model.error {
                        Text(error).foregroundStyle(theme.destructive).textSelection(.enabled)
                        Button(strings.t(.commonRetry)) {
                            EventTask.start { await model.load(offset: model.offset, force: true) }
                        }.buttonStyle(.visionOutline)
                    }
                    if let page = model.page {
                        ForEach(page.items) { batch in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: batch.sourceFilename ?? batch.adapterName).lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(strings.t(.portfolioImportSessionBatch, ["id": String(batch.id.rawValue)]))
                                        .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                }
                                Spacer()
                                VisionBadge(
                                    text: strings.t(batch.statusKey),
                                    tone: batch.canResumeReview ? .primary : .outline, small: true)
                                if batch.canResumeReview {
                                    Button(strings.t(.importHistoryResumeReview)) {
                                        shell.navigate(
                                            to: .portfolioImportReview(PortfolioImportBatchID(String(batch.id.rawValue))))
                                    }
                                    .buttonStyle(.visionOutline).controlSize(.small)
                                    .disabled(isLocked || model.isBusy)
                                }
                                if batch.canRollback {
                                    Button(strings.t(.portfolioImportSessionHistoryRollback)) {
                                        model.pendingRollback = batch
                                    }
                                    .buttonStyle(.visionOutline).controlSize(.small)
                                    .disabled(isLocked || model.isBusy)
                                }
                            }.padding(.vertical, 5)
                            Divider()
                        }
                        if page.total > PortfolioImportHistoryModel.pageSize {
                            HStack {
                                Button(strings.t(.commonPrevious)) {
                                    EventTask.start {
                                        await model.load(
                                            offset: max(0, model.offset - PortfolioImportHistoryModel.pageSize))
                                    }
                                }.buttonStyle(.visionOutline)
                                    .disabled(model.isBusy || model.isLoading || model.offset == 0)
                                Button(strings.t(.commonNext)) {
                                    EventTask.start {
                                        await model.load(offset: model.offset + PortfolioImportHistoryModel.pageSize)
                                    }
                                }.buttonStyle(.visionOutline).disabled(
                                    model.isBusy || model.isLoading
                                        || model.offset + PortfolioImportHistoryModel.pageSize >= page.total)
                            }
                        }
                    }
                    if let notice = model.notice { Text(strings.t(notice)).foregroundStyle(theme.success) }
                }.padding(.top, 14)
        }
        .visionInsetPanel(padding: 12, cornerRadius: DesignTokens.Radius.card, bordered: true)
        .task(id: expanded) { if expanded { await model.load(offset: model.offset) } }
            .visionAlert(
                title: strings.t(.portfolioImportSessionHistoryRollbackTitle),
                message: strings.t(
                    "portfolioImport.session.history.rollbackDescription",
                    ["file": model.pendingRollback?.sourceFilename ?? model.pendingRollback?.adapterName ?? ""]),
                isPresented: Binding(
                    get: { model.pendingRollback != nil }, set: { if !$0 { model.pendingRollback = nil } })
            ) {
                VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.pendingRollback = nil }
                VisionDialogAction(strings.t(.portfolioImportSessionHistoryRollback), role: .destructive) {
                    guard let id = model.pendingRollback?.id else { return }
                    EventTask.start { await model.rollback(batchId: id) }
                }.disabled(isLocked || model.isBusy)
            }
    }
}
