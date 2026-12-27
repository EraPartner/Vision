import SwiftUI
import VisionNativeCore

/// `BulkActionsBar`: "{n} selected", Select all {n} matching filter, the Actions menu (Bulk
/// actions) and Clear selection. The bulk dialogs and the confirms present from the screen
/// (`TransactionBulkPresentations`), because an in-window dialog covers the view it modifies.
struct TransactionBulkBar: View {
    let model: TransactionsModel
    let shell: NativeShellModel

    private var strings: any Localizing { shell.strings }

    var body: some View {
        HStack(spacing: 8) {
            Text(strings.t(.txPageBulkNSelected, ["n": String(model.bulkCount)]))
                .font(.visionCallout.weight(.medium))
                .accessibilityAddTraits(.updatesFrequently)
            if model.canSelectAllMatching {
                Button(strings.t(.txPageBulkSelectAllMatching, ["n": String(model.total)])) {
                    model.selectAllMatching()
                }
                .buttonStyle(.visionOutline)
                .controlSize(.small)
                .disabled(model.bulkBusy)
            }
            actionsMenu
            Button(strings.t(.commonClearSelection)) {
                model.clearBulkSelection()
            }
            .buttonStyle(.vision(.ghost, size: .sm))
            .disabled(model.bulkBusy)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.t(.txPageBulkMenuLabel))
    }

    private var actionsMenu: some View {
        Menu {
            Section(strings.t(.txPageBulkMenuLabel)) {
                if model.transferPair != nil {
                    Button {
                        model.requestMarkTransfer()
                    } label: {
                        Label(strings.t(.txPageBulkMarkTransfer), systemImage: "arrow.left.arrow.right")
                    }
                }
                if model.bulkIdsOnly {
                    Text(strings.t(.txPageBulkTagSelectionHint))
                }
                Button {
                    model.openBulkDialog(.tag)
                } label: {
                    Label(strings.t(.txPageBulkTag), systemImage: "tag")
                }
                .disabled(model.bulkIdsOnly)
                Button {
                    model.openBulkDialog(.split)
                } label: {
                    Label(strings.t(.txPageBulkSplit), systemImage: "person.2")
                }
                .disabled(model.bulkIdsOnly)
                Button {
                    model.openBulkDialog(.recategorize)
                } label: {
                    Label(strings.t(.txPageBulkRecategorize), systemImage: "folder")
                }
                Button {
                    model.openBulkDialog(.recipient)
                } label: {
                    Label(strings.t(.txPageBulkReassignRecipient), systemImage: "person.crop.circle")
                }
                Button {
                    EventTask.start { await model.requestBulkSetActive(true) }
                } label: {
                    Label(strings.t(.txPageBulkActivate), systemImage: "eye")
                }
                Button {
                    EventTask.start { await model.requestBulkSetActive(false) }
                } label: {
                    Label(strings.t(.txPageBulkDeactivate), systemImage: "eye.slash")
                }
                Button {
                    model.openBulkDialog(.export)
                } label: {
                    Label(strings.t(.txPageBulkExport), systemImage: "square.and.arrow.down")
                }
            }
            Divider()
            Button(role: .destructive) {
                model.requestBulkDelete()
            } label: {
                Label(strings.t(.txPageBulkDelete), systemImage: "trash")
            }
        } label: {
            HStack(spacing: 4) {
                if model.bulkBusy {
                    ProgressView().controlSize(.mini)
                }
                Text(strings.t(.txPageBulkActions))
            }
        }
        .menuStyle(.button)
        .buttonStyle(.visionPrimary)
        .controlSize(.small)
        .fixedSize()
        .disabled(model.bulkBusy)
        .accessibilityLabel(strings.t(.txPageBulkActions))
    }
}

/// The bulk dialog and the bulk confirm of the screen: an in-window `visionDialog` and
/// `visionAlert`, hosted on the whole page so the panel is centred over it rather than over the
/// bar that opens it.
struct TransactionBulkPresentations: ViewModifier {
    let model: TransactionsModel
    let shell: NativeShellModel
    let theme: VisionTheme

    private var strings: any Localizing { shell.strings }

    /// Delete is destructive; the other confirms are not.
    private var confirmRole: VisionDialogActionRole? {
        if case .delete? = model.bulkConfirmation { return .destructive }
        return nil
    }

    func body(content: Content) -> some View {
        content
            .visionDialog(
                isPresented: Binding(
                    get: { model.bulkDialog != nil },
                    set: { presented in
                        if !presented { model.closeBulkDialog() }
                    })
            ) {
                if let dialog = model.bulkDialog {
                    TransactionBulkDialogView(model: model, dialog: dialog, shell: shell)
                        .environment(\.visionTheme, theme)
                        .environment(\.colorScheme, theme.colorScheme)
                }
            }
            // `useConfirmDialog`. The buttons decide; the binding only reads.
            .visionAlert(
                title: model.bulkConfirmationText()?.title ?? "",
                message: model.bulkConfirmationText()?.message,
                isPresented: Binding(get: { model.bulkConfirmation != nil }, set: { _ in })
            ) {
                VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelBulkConfirmation() }
                VisionDialogAction(model.bulkConfirmationText()?.action ?? "", role: confirmRole) {
                    EventTask.start { await model.confirmBulk() }
                }
            }
    }
}

/// The five bulk dialogs (`BulkRecategorizeDialog`, `BulkRecipientDialog`,
/// `BulkExportDialog`, `BulkTagDialog`, `BulkSplitDialog`): a title with the count, a
/// description, the form, Cancel and the submit (Applying… while it runs). Return submits.
struct TransactionBulkDialogView: View {
    let model: TransactionsModel
    let dialog: TransactionBulkDialog
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }
    private var count: String { String(model.bulkCount) }
    private var drafts: TransactionBulkDrafts { model.bulkDrafts }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: title, description: description, closeLabel: strings.t(.commonClose),
                onClose: { if !model.bulkBusy { cancel() } })
            form
            VisionDialogFooter {
                Button(strings.t(.commonCancel)) { cancel() }
                    .buttonStyle(.visionOutline)
                    .keyboardShortcut(.cancelAction)
                    .disabled(model.bulkBusy)
                Button(action: submit) {
                    Text(model.bulkBusy ? busyLabel : strings.t(confirmKey))
                }
                .buttonStyle(.visionPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
        }
        .foregroundStyle(theme.foreground)
        .task { await model.pickers.load() }
    }

    private var title: String {
        switch dialog {
        case .recategorize: return strings.t(.txPageBulkRecategorizeTitle, ["n": count])
        case .recipient: return strings.t(.txPageBulkReassignRecipientTitle, ["n": count])
        case .export: return strings.t(.txPageBulkExportTitle, ["n": count])
        case .tag: return strings.t(.txPageBulkTagTitle, ["n": count])
        case .split: return strings.t(.txPageBulkSplitTitle, ["n": count])
        }
    }

    private var description: String {
        switch dialog {
        case .recategorize: return strings.t(.txPageBulkRecategorizeDesc)
        case .recipient: return strings.t(.txPageBulkReassignRecipientDesc)
        case .export: return strings.t(.txPageBulkExportDesc)
        case .tag: return strings.t(.txPageBulkTagDesc)
        case .split: return strings.t(.txPageBulkSplitDesc)
        }
    }

    private var confirmKey: String {
        switch dialog {
        case .recategorize: return "txPage.bulk.recategorizeConfirm"
        case .recipient: return "txPage.bulk.reassignRecipientConfirm"
        case .export: return "txPage.bulk.exportConfirm"
        case .tag: return "txPage.bulk.tagConfirm"
        case .split: return "txPage.bulk.splitConfirm"
        }
    }

    /// Split says Splitting…; the others Applying….
    private var busyLabel: String {
        strings.t(dialog == .split ? "splitDialog.splitting" : "common.applying")
    }

    private var canSubmit: Bool {
        guard !model.bulkBusy else { return false }
        switch dialog {
        case .recategorize, .export: return true
        case .recipient: return drafts.recipientId != nil
        case .tag: return !drafts.tagsEmpty
        case .split: return drafts.splitRecipientId != nil
        }
    }

    @ViewBuilder
    private var form: some View {
        switch dialog {
        case .recategorize:
            labeled("txPage.field.category") {
                CategoryPicker(pickers: model.pickers, value: drafts.categoryId, strings: strings) { id in
                    model.setBulkCategory(id)
                }
            }
        case .recipient:
            labeled("txPage.field.recipient") {
                RecipientPicker(pickers: model.pickers, value: drafts.recipientId, strings: strings) { id in
                    model.setBulkRecipient(id)
                }
            }
        case .export:
            VisionSegmentedControl(
                selection: Binding(get: { drafts.exportFormat }, set: { model.setBulkExportFormat($0) }),
                options: [
                    VisionSegmentOption(value: ExportFormat.csv, title: strings.t(.txPageBulkExportFormatCsv)),
                    VisionSegmentOption(value: ExportFormat.json, title: strings.t(.txPageBulkExportFormatJson)),
                ]
            )
            .accessibilityLabel(strings.t(.txPageBulkExportFormat))
        case .tag:
            labeled("txPage.bulk.tagAdd") {
                TagMultiSelect(pickers: model.pickers, selected: drafts.tagsToAdd, strings: strings) { slugs in
                    model.setBulkTagsToAdd(slugs)
                }
            }
            labeled("txPage.bulk.tagRemove") {
                TagMultiSelect(pickers: model.pickers, selected: drafts.tagsToRemove, strings: strings) { slugs in
                    model.setBulkTagsToRemove(slugs)
                }
            }
        case .split:
            labeled("txPage.field.recipient") {
                RecipientPicker(pickers: model.pickers, value: drafts.splitRecipientId, strings: strings) { id in
                    model.setBulkSplitRecipient(id)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                VisionSegmentedControl(
                    selection: Binding(get: { drafts.splitMode }, set: { model.setBulkSplitMode($0) }),
                    options: BulkSplitMode.allCases.map { mode in
                        VisionSegmentOption(value: mode, title: strings.t(mode.labelKey))
                    }
                )
                .accessibilityLabel(strings.t(.splitDialogSplitType))
                Text(strings.t(drafts.splitMode.hintKey))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
            }
        }
    }

    private func labeled<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(key))
                .font(.visionCallout.weight(.medium))
                .foregroundStyle(theme.foreground)
            content()
        }
    }

    private func cancel() {
        if dialog == .tag {
            model.cancelBulkTags()
        } else {
            model.closeBulkDialog()
        }
    }

    private func submit() {
        guard canSubmit else { return }
        EventTask.start {
            switch dialog {
            case .recategorize: await model.applyBulkCategory()
            case .recipient: await model.applyBulkRecipient()
            case .export: await model.applyBulkExport()
            case .tag: await model.applyBulkTags()
            case .split: await model.applyBulkSplit()
            }
        }
    }
}
