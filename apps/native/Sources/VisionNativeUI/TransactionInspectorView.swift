import AppKit
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import VisionNativeCore

/// `TransactionInspector`: the payee, the date, account and status, and the amount; the
/// Category and payee pickers with their tips, editable detail rows with a shared menu, the
/// tags; the attachments; and the footer actions. Docked beside the table, or in a sheet.
struct TransactionInspectorView: View {
    let model: TransactionsModel
    let inspector: TransactionInspectorModel
    let row: TransactionRow
    let shell: NativeShellModel
    let docked: Bool
    @State private var hoveredField: TransactionDetailField?
    @FocusState private var focusedField: TransactionDetailField?
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var labels: TransactionLabels { model.labels }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                classifySection
                detailsSection
                tagsSection
                payeeHistorySection
                LinkedPlannedPayments(shell: shell, transactionID: row.id)
                TransactionAttachmentsPanel(model: model, attachments: inspector.attachments, strings: strings)
                footer
            }
            .padding(16)
        }
        .frame(maxHeight: docked ? CGFloat(760) : CGFloat.infinity)
        .background {
            if docked { Color.clear.visionCardBackground() }
        }
        .task(id: row.recipientId) {
            if inspector.rulePayee != row.recipientId {
                inspector.rulePayee = nil
                inspector.ruleCategory = nil
                inspector.ruleFailed = false
            }
            await inspector.load(recipientId: row.recipientId)
        }
        .task { await inspector.attachments.load() }
        .onExitCommand {
            // The button that opened Split can still own keyboard focus.
            if model.splitForm != nil {
                model.dismissSplit()
                return
            }
            guard !inspector.savingRule, !inspector.isSaving else { return }
            if let field = inspector.editingField {
                inspector.cancelEdit()
                focusedField = field
            } else if inspector.rulePayee != nil {
                inspector.rulePayee = nil
            } else {
                model.closeInspector()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.t(.txPageDetailsTitle))
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(row.recipient(labels))
                        .font(Font.visionCardTitle)
                        .lineLimit(2)
                        .accessibilityAddTraits(.isHeader)
                    FinancialInspector(shell: shell, source: .transaction(row, row.recipient(labels)))
                }
                Text(verbatim: subtitle)
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                MoneyText(amount: row.amount, currency: row.displayCurrency, settings: settings, display: .largeTitle)
                    .strikethrough(!row.isActive)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
            VisionDialogCloseButton(label: strings.t(.commonClose)) {
                model.closeInspector()
            }
            .keyboardShortcut(
                docked || inspector.rulePayee != nil || inspector.editingField != nil || model.splitForm != nil ? nil : .cancelAction)
        }
    }

    /// "date · bank" and ` · Excluded`.
    private var subtitle: String {
        var parts = [VisionFormat.appDate(row.date, format: settings.dateFormat)]
        if let bank = row.bank, !bank.isEmpty { parts.append(bank) }
        var text = parts.joined(separator: " · ")
        if !row.isActive { text += " · " + strings.t(.txPageStatusInactive) }
        return text
    }

    private func section<Content: View>(_ title: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.visionCallout.weight(.semibold))
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityAddTraits(.isHeader)
            }
            content()
        }
    }

    // MARK: Category and payee

    private var classifySection: some View {
        section(strings.t(.txPageInspectorClassify)) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    TransactionCategoryDot(category: row.category(labels), uncategorised: row.isUncategorised(labels))
                    Text(strings.t(.txPageFieldCategory))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
                CategoryPicker(
                    pickers: model.pickers, value: row.categoryId, disabled: model.updatesInFlight > 0,
                    payee: row.recipientId, strings: strings
                ) { id in
                    EventTask.start { await model.selectCategory(row, categoryId: id) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(strings.t(.txPageFieldRecipient))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                RecipientPicker(
                    pickers: model.pickers, value: row.recipientId, disabled: model.updatesInFlight > 0,
                    required: true, strings: strings
                ) { id in
                    EventTask.start { await model.selectRecipient(row, recipientId: id) }
                }
            }
            tips
        }
    }

    @ViewBuilder
    private var tips: some View {
        if let tips = inspector.tips(for: row, labels: labels), let recipient = inspector.recipient,
            recipient.id == row.recipientId {
            if tips.showsTipBox {
                VStack(alignment: .leading, spacing: 8) {
                    if tips.showsUseForAll {
                        tipLine(
                            strings.t(
                                "txPage.inspector.othersNeedCategory",
                                ["count": String(tips.othersNeedingCategory), "name": recipient.name]),
                            action: strings.t(.txPageInspectorUseForAll, ["count": String(tips.othersNeedingCategory)])
                        ) {
                            EventTask.start { await model.useForAll() }
                        }
                    }
                    if tips.canSetUsual {
                        tipLine(
                            strings.t(
                                "txPage.inspector.alwaysUseQuestion",
                                ["category": CategoryPathText.display(row.category(labels)), "name": recipient.name]),
                            action: strings.t(.txPageInspectorAlwaysUse)
                        ) {
                            EventTask.start { await model.alwaysUse() }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .fill(theme.foreground.opacity(0.04)))
            }
            if inspector.rulePayee == recipient.id {
                ruleEditor(recipient)
            } else if tips.ruleApplies {
                tipLine(
                    strings.t(
                        "txPage.inspector.ruleApplies", ["name": recipient.name, "category": CategoryPathText.display(row.category(labels))]),
                    action: strings.t(.txPageInspectorEditRule)
                ) {
                    inspector.ruleCategory = recipient.defaultCategoryId
                    inspector.rulePayee = recipient.id
                    inspector.ruleFailed = false
                }
            }
        }
    }

    private func ruleEditor(_ payee: OpenAPI.Recipient) -> some View {
        let label = strings.t(.txPageInspectorEditDefault, ["name": payee.name])
        return VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.visionCallout.weight(.medium))
            CategoryPicker(pickers: model.pickers, value: inspector.ruleCategory, strings: strings) { id in
                inspector.ruleCategory = id
            }
            .accessibilityLabel(label)
            if inspector.ruleFailed {
                Text(strings.t(.recipientsUpdateFailedTitle)).foregroundStyle(theme.destructive)
            }
            HStack {
                Button(strings.t(.commonCancel)) { inspector.rulePayee = nil }
                    .buttonStyle(.visionOutline)
                    .keyboardShortcut(model.splitForm == nil ? .cancelAction : nil)
                if inspector.savingRule { ProgressView().controlSize(.small) }
                Button(strings.t(.commonSave)) {
                    inspector.submitRule { category in
                        await saveRule(payee, category: category)
                    }
                }
                .buttonStyle(.visionPrimary)
                .disabled(inspector.ruleCategory == payee.defaultCategoryId)
            }
        }
        .disabled(shell.recipients.isUpdating || inspector.savingRule)
    }

    // Rebuilding the inspector as a sheet during a resize must not start another save.
    private func saveRule(_ payee: OpenAPI.Recipient, category: CategoryID?) async {
        await shell.recipients.setDefaultCategory(payee, to: category)
        await model.pickers.load()
        guard model.inspector === inspector, inspector.rulePayee == payee.id, model.selectedRow?.recipientId == payee.id else { return }
        await inspector.load(recipientId: payee.id, force: true)
        guard inspector.rulePayee == payee.id else { return }
        if let current = inspector.recipient, current.id == payee.id, current.defaultCategoryId == category {
            inspector.rulePayee = nil
        } else {
            inspector.ruleFailed = true
        }
    }

    private func tipLine(_ text: String, action title: String, perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
            Button(title, action: perform)
                .buttonStyle(.visionLink)
                .font(.visionFootnote)
        }
    }

    // MARK: Details

    private var detailsSection: some View {
        section(nil) {
            HStack {
                Text(strings.t(.txPageInspectorDetails))
                    .font(.visionCallout.weight(.semibold))
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Menu {
                    ForEach(TransactionDetailField.allCases, id: \.self) { field in
                        Button(strings.t(field.labelKey)) {
                            inspector.startEdit(field, row: row, format: settings.numberFormat)
                        }
                    }
                } label: {
                    Label(strings.t(.commonEdit), systemImage: "pencil")
                }
                .menuStyle(.button)
                .buttonStyle(.vision(.ghost, size: .sm))
                .menuIndicator(.hidden)
                .fixedSize()
                .disabled(inspector.editingField != nil || inspector.isSaving)
            }
            VStack(alignment: .leading, spacing: 0) {
                fieldRow(.date) { Text(VisionFormat.appDate(row.date, format: settings.dateFormat)) }
                Divider()
                fieldRow(.memo) { valueText(row.memo) }
                Divider()
                fieldRow(.amount) { MoneyText(amount: row.amount, currency: row.displayCurrency, settings: settings) }
                Divider()
                fieldRow(.currency) { valueText(row.currency?.rawValue) }
                Divider()
                fieldRow(.bank) { valueText(row.bank) }
                if let balance = row.balance {
                    Divider()
                    staticRow(strings.t(.txPageFieldBalance)) {
                        MoneyText(
                            amount: balance, currency: row.displayCurrency, settings: settings, signed: false,
                            colored: false)
                    }
                }
                Divider()
                fieldRow(.comment) { valueText(row.comment) }
                Divider()
                DisclosureGroup(strings.t(.txPageFieldId)) {
                    Text(verbatim: String(row.id.rawValue)).monospacedDigit().textSelection(.enabled)
                }
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .padding(.vertical, 8)
            }
        }
    }

    private func valueText(_ value: String?) -> some View {
        let empty = value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true
        return Text(empty ? "—" : (value ?? ""))
            .font(empty ? .visionFootnote : .visionBody)
            .foregroundStyle(empty ? theme.tertiaryLabel : theme.foreground)
            .multilineTextAlignment(.trailing)
    }

    private func staticRow<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .foregroundStyle(theme.secondaryLabel)
            Spacer(minLength: 8)
            value()
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func fieldRow<Value: View>(_ field: TransactionDetailField, @ViewBuilder value: () -> Value) -> some View {
        let label = strings.t(field.labelKey)
        if inspector.editingField == field {
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                    .foregroundStyle(theme.secondaryLabel)
                HStack(spacing: 6) {
                    editor(field, label: label)
                    Button {
                        EventTask.start { await model.saveDetail() }
                    } label: {
                        Image(systemName: "checkmark")
                    }
                    .buttonStyle(.vision(.ghost, size: .iconSm))
                    .foregroundStyle(theme.primary)
                    .disabled(inspector.isSaving)
                    .help(strings.t(.commonSave))
                    .accessibilityLabel(strings.t(.commonSave))
                    Button {
                        inspector.cancelEdit()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(.vision(.ghost, size: .iconSm))
                    .foregroundStyle(theme.secondaryLabel)
                    .help(strings.t(.commonCancel))
                    .accessibilityLabel(strings.t(.ariaCancel))
                }
                if field == .amount && inspector.amountError {
                    Text(strings.t(.addTxnInvalidAmount))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.destructive)
                }
                if field == .currency && inspector.currencyError {
                    Text(strings.t(.validationCurrencyCode))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.destructive)
                }
            }
            .padding(.vertical, 8)
        } else {
            Button {
                inspector.startEdit(field, row: row, format: settings.numberFormat)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(label).foregroundStyle(theme.secondaryLabel)
                    Spacer(minLength: 8)
                    value()
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focusedField, equals: field)
            .disabled(inspector.editingField != nil || inspector.isSaving)
            .onHover { inside in
                if inside { hoveredField = field }
                else if hoveredField == field { hoveredField = nil }
            }
            .background {
                if hoveredField == field && inspector.editingField == nil {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .fill(theme.foreground.opacity(0.05))
                }
            }
            .help(strings.t(.commonEditField, ["field": label]))
            .accessibilityHint(strings.t(.commonEditField, ["field": label]))
        }
    }

    @ViewBuilder
    private func editor(_ field: TransactionDetailField, label: String) -> some View {
        let text = Binding(get: { inspector.editingValue }, set: { inspector.editingValue = $0 })
        switch field {
        case .date:
            VisionDateField(
                day: inspector.editingDate, placeholder: label, settings: settings, strings: strings,
                calendar: model.calendar
            ) { day in
                inspector.editingDate = day
            }
        case .bank:
            AccountPicker(
                pickers: model.pickers, value: inspector.editingValue, placeholder: label, accessibilityName: label,
                strings: strings
            ) { name, id in
                inspector.editingValue = name
                inspector.editingAccountId = id
            }
        case .comment:
            TextField(label, text: text, axis: .vertical)
                .textFieldStyle(.vision)
                .lineLimit(2...5)
                .onSubmit { EventTask.start { await model.saveDetail() } }
        case .amount, .memo, .currency:
            TextField(label, text: text)
                .textFieldStyle(.vision)
                .onSubmit { EventTask.start { await model.saveDetail() } }
        }
    }

    // MARK: Tags and footer

    /// The payee's most recent other amounts, so an unusual charge stands out (#112).
    @ViewBuilder private var payeeHistorySection: some View {
        if let history = inspector.payeeHistory, !history.rows.isEmpty, let name = row.recipientName {
            section(strings.t(.txPageInspectorPayeeHistory, ["name": name])) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(history.rows.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider() }
                        HStack(spacing: 8) {
                            Text(VisionFormat.appDate(item.date, format: settings.dateFormat))
                                .foregroundStyle(theme.secondaryLabel)
                            Spacer(minLength: 8)
                            MoneyText(amount: item.amount, currency: item.displayCurrency, settings: settings)
                        }
                        .font(.visionCallout)
                        .monospacedDigit()
                        .padding(.vertical, 6)
                        .accessibilityElement(children: .combine)
                    }
                }
                if history.total > history.rows.count + 1 {
                    Text(strings.t(.txPageInspectorPayeeHistoryMore, ["count": String(history.total)]))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
        }
    }

    private var tagsSection: some View {
        section(strings.t(.txPageFieldTags)) {
            TagField(
                pickers: model.pickers, selected: inspector.tagSlugs, disabled: model.updatesInFlight > 0,
                label: strings.t(.txPageFieldTags), strings: strings
            ) { slugs in
                EventTask.start { await model.setTags(slugs) }
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            if TransactionsModel.splitIsNative {
                footerButton(strings.t(.splitDialogButtonTitle), symbol: "person.2") { model.requestSplit(row) }
            }
            if row.canDuplicate {
                footerButton(strings.t(.contextMenuDuplicate), symbol: "plus.square.on.square") {
                    EventTask.start { await model.duplicate(row) }
                }
            }
            if row.recipientId != nil {
                footerButton(strings.t(.txPageInspectorShowAllFromPayee), symbol: "line.3.horizontal.decrease") {
                    model.showAllFrom(row)
                }
            }
            footerButton(
                row.isActive ? strings.t(.contextMenuMarkInactive) : strings.t(.contextMenuMarkActive),
                symbol: row.isActive ? "eye.slash" : "eye"
            ) {
                EventTask.start { await model.toggleActive(row) }
            }
            .disabled(model.updatesInFlight > 0)
            footerButton(strings.t(.contextMenuDelete), symbol: "trash", destructive: true) {
                model.requestDelete(row)
            }
            .disabled(model.deletePending)
        }
    }

    private func footerButton(
        _ title: String, symbol: String, destructive: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(role: destructive ? .destructive : nil, action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.vision(.ghost, size: .sm))
    }
}

/// `AttachmentPanel`: the transaction's files. Pictures and PDFs come in from the Open panel, a
/// drop, Paste or an iPhone; each file can be previewed, dragged out, shared, saved and deleted.
struct TransactionAttachmentsPanel: View {
    let model: TransactionsModel
    let attachments: TransactionAttachmentsModel
    let strings: any Localizing
    @State private var isPickerPresented = false
    @State private var isDropTarget = false
    @State private var share = SharePicker()
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(strings.t(.txPageAttachments))
                    .font(.visionCaption.weight(.semibold))
                    .foregroundStyle(theme.secondaryLabel)
                    .textCase(.uppercase)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    isPickerPresented = true
                } label: {
                    HStack(spacing: 4) {
                        if attachments.isUploading {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "paperclip")
                        }
                        Text(strings.t(.txPageUploadAttachment))
                    }
                }
                .buttonStyle(.vision(.outline, size: .sm))
                .disabled(attachments.isUploading)
            }
            if attachments.uploadFailed {
                VStack(alignment: .leading, spacing: 2) {
                    Text(strings.t(.txPageUploadError))
                        .foregroundStyle(theme.destructive)
                    if let error = attachments.uploadError {
                        Text(error)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                }
                .font(.visionFootnote)
                .accessibilityElement(children: .combine)
            }
            list
        }
        .contentShape(Rectangle())
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .stroke(theme.primary, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .padding(-6)
                    .allowsHitTesting(false)
            }
        }
        .shareAnchor(share)
        .dropDestination(for: AttachmentDrop.self) { drops, _ in
            let files = drops.compactMap(\.file)
            if files.isEmpty { attachments.refuseFiles() }
            // A file dragged a little and let go of again is already here.
            add(files.filter { !attachments.holds($0) })
            return !files.isEmpty
        } isTargeted: { targeted in
            isDropTarget = targeted
        }
        .attachmentTarget(add)
        .fileImporter(
            isPresented: $isPickerPresented, allowedContentTypes: AttachmentIntake.acceptedTypes,
            allowsMultipleSelection: true
        ) { result in
            guard case .success(let urls) = result else { return }
            EventTask.start {
                let files = await AttachmentIntake.readAll(urls)
                await attachments.upload(files)
                if files.count < urls.count { attachments.refuseFiles() }
            }
        }
        .quickLookPreview(
            Binding(get: { attachments.previewURL }, set: { attachments.showPreview($0) }),
            in: attachments.previewURLs)
    }

    private func add(_ files: [AttachmentUpload]) {
        guard !files.isEmpty else { return }
        // lint:allow fire-and-forget-task an upload that started runs to its end
        Task { await attachments.upload(files) }
    }

    @ViewBuilder
    private var list: some View {
        if attachments.isLoading {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .accessibilityLabel(strings.t(.commonLoading))
        } else if attachments.loadFailed {
            Text(strings.t(.txPageAttachmentsError))
                .font(.visionFootnote)
                .foregroundStyle(theme.destructive)
        } else if let items = attachments.items, !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.id) { item in
                    attachmentRow(item)
                }
            }
            .task(id: items.map(\.id)) {
                await attachments.loadThumbnails {
                    await PreparedImageStore.thumbnailData($0, pixels: Self.thumbnailPixels)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(strings.t(.txPageNoAttachments))
                Text(strings.t(.txPageAttachmentsHint))
            }
            .font(.visionFootnote)
            .foregroundStyle(theme.tertiaryLabel)
        }
    }

    private func preview(_ item: OpenAPI.Attachment) async {
        await attachments.preview(item)
        model.reportAttachmentDownloadFailure()
    }

    /// The menu of a right click on a file.
    @ViewBuilder private func fileActions(_ item: OpenAPI.Attachment) -> some View {
        Button(strings.t(.contextMenuQuickLook), systemImage: "eye") {
            // lint:allow fire-and-forget-task ends with one read of the file
            Task { await preview(item) }
        }
        Button(strings.t(.commonShare), systemImage: "square.and.arrow.up") {
            // lint:allow fire-and-forget-task ends with one read of the file
            Task {
                guard let file = try? await attachments.localCopy(item) else { return }
                share.present([file])
            }
        }
        Button(strings.t(.txPageSaveAttachment), systemImage: "square.and.arrow.down") { download(item) }
            .disabled(attachments.downloadingId != nil)
        Divider()
        Button(strings.t(.commonDelete), systemImage: "trash", role: .destructive) {
            attachments.requestDelete(item)
        }
        .disabled(attachments.deletingId != nil)
    }

    private func download(_ item: OpenAPI.Attachment) {
        EventTask.start {
            await attachments.download(item)
            model.reportAttachmentDownloadFailure()
        }
    }

    /// The file as Finder, Mail and other apps take it. Its bytes are read when it is dropped.
    private func dragItem(_ item: OpenAPI.Attachment) -> NSItemProvider {
        let provider = NSItemProvider()
        // The type adds the extension.
        provider.suggestedName = (item.filename as NSString).deletingPathExtension
        let attachments = attachments
        provider.registerFileRepresentation(
            for: UTType(mimeType: item.mimeType) ?? .data, visibility: .all, openInPlace: false
        ) { completion in
            nonisolated(unsafe) let completion = completion  // lint:allow nonisolated-unsafe called once, from the task below; AppKit takes the answer on any thread
            // lint:allow fire-and-forget-task the drop must get an answer, so it runs to its end
            Task { @MainActor in
                do {
                    completion(try await attachments.localCopy(item), false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return nil
        }
        return provider
    }

    private func attachmentRow(_ item: OpenAPI.Attachment) -> some View {
        HStack(spacing: 8) {
            if TransactionAttachmentsModel.isImage(item) {
                Button {
                    EventTask.start { await preview(item) }
                } label: {
                    thumbnail(item)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.filename)
            } else {
                Image(systemName: "doc")
                    .frame(width: 32, height: 32)
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Button(item.filename) {
                    EventTask.start { await preview(item) }
                }
                .buttonStyle(.visionLink)
                .lineLimit(1)
                Text(TransactionAttachmentsModel.size(item.sizeBytes))
                    .font(.visionCaption)
                    .foregroundStyle(theme.tertiaryLabel)
            }
            Spacer(minLength: 0)
            Button {
                download(item)
            } label: {
                if attachments.downloadingId == item.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.down.circle")
                }
            }
            .buttonStyle(.vision(.ghost, size: .iconSm))
            .disabled(attachments.downloadingId != nil)
            .help(strings.t(.ariaDownloadAttachment, ["name": item.filename]))
            .accessibilityLabel(strings.t(.ariaDownloadAttachment, ["name": item.filename]))
            Button {
                attachments.requestDelete(item)
            } label: {
                if attachments.deletingId == item.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "trash")
                }
            }
            .buttonStyle(.vision(.ghost, size: .iconSm))
            .foregroundStyle(theme.destructive)
            .disabled(attachments.deletingId != nil)
            .help(strings.t(.ariaDeleteAttachment, ["name": item.filename]))
            .accessibilityLabel(strings.t(.ariaDeleteAttachment, ["name": item.filename]))
        }
        .contentShape(Rectangle())
        .contextMenu { fileActions(item) }
        .onDrag { dragItem(item) }
    }

    @ViewBuilder
    private func thumbnail(_ item: OpenAPI.Attachment) -> some View {
        if let data = attachments.thumbnails[item.id] {
            // 32 pt filled on Retina; decoded off the main actor, the muted tile shows meanwhile.
            // The id alone can come back for another file after a restored backup.
            PreparedDataImage(
                key: "attachment:\(item.id.rawValue):\(item.sizeBytes):\(item.createdAt.text)", data: data,
                pixels: Self.thumbnailPixels
            ) { image in
                image
                    .resizable()
                    .scaledToFill()
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } placeholder: {
                thumbnailPlaceholder
            }
        } else {
            thumbnailPlaceholder
        }
    }

    /// 32 pt filled on Retina, with room for a side twice as long as the other.
    private static let thumbnailPixels = 128

    private var thumbnailPlaceholder: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(theme.muted)
            .frame(width: 32, height: 32)
    }
}
