import SwiftUI
import VisionNativeCore

/// `AddTransactionSheet` (ADR-181) as a sheet: the Expense / Income / Transfer control, the
/// large amount with its sign and currency, the payee (with "Add {name}"), category and
/// account, or the From and To accounts of a transfer, the Today / Yesterday / Other date
/// control, the description and the comment. A blocked submit reveals the field errors and
/// focuses the first; Return or ⌘Return adds, Escape or Cancel closes and keeps the form.
struct TransactionAddSheet: View {
    let model: TransactionsModel
    let form: AddTransactionModel
    let shell: NativeShellModel
    @FocusState private var focused: AddTransactionField?
    @FocusState private var amountFocused: Bool
    @State private var ledger: [OpenAPI.Account] = []
    @State private var readAt: Date?
    @State private var isDropTarget = false
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: TransactionsModel, form: AddTransactionModel, shell: NativeShellModel) {
        self.model = model
        self.form = form
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var pickers: PickerDataModel { model.pickers }
    private var draft: AddTransactionDraft { form.draft }
    private var errors: [AddTransactionField: String] { form.visibleErrors(format: settings.numberFormat) }

    var body: some View {
        VStack(spacing: 0) {
            VisionDialogHeader(
                title: strings.t(.formAddTransactionTitle), closeLabel: strings.t(.commonClose),
                onClose: { model.dismissAdd() })
            .padding(.horizontal, 24)
            .padding(.top, 24)
            ScrollViewReader { proxy in
                ScrollView {
                    fields
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                }
                .onChange(of: form.focusRequest) { _, request in
                    guard let request else { return }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(Optional(request), anchor: .center) }
                    if request == .amount {
                        amountFocused = true
                    } else {
                        focused = request
                    }
                    form.focusHandled()
                }
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(theme.foreground)
        .contentShape(Rectangle())
        .dropDestination(for: AttachmentDrop.self) { drops, _ in
            let files = drops.compactMap(\.file)
            if files.isEmpty { form.refuseFiles() }
            addReceipts(files)
            return !files.isEmpty
        } isTargeted: { targeted in
            isDropTarget = targeted
        }
        .attachmentTarget(addReceipts)
        .task { await model.pickers.load() }
        .task { await form.refreshUsualCategory() }
        .onAppear { amountFocused = true }
    }

    // MARK: Fields

    private func directionSymbol(_ kind: TransactionKind) -> String {
        switch kind {
        case .income: return "plus"
        case .expense: return "minus"
        case .transfer: return "arrow.left.arrow.right"
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionSegmentedControl(
                selection: Binding(get: { draft.kind }, set: { form.setKind($0) }),
                options: TransactionKind.allCases.map { kind in
                    VisionSegmentOption(value: kind, title: strings.t(kind.labelKey), systemImage: directionSymbol(kind))
                }
            )
            .frame(maxWidth: 400)
            .frame(maxWidth: .infinity)
            .accessibilityLabel(strings.t(.addTxnKind))
            amountRow
            TransactionAddReceipts(model: model, form: form, strings: strings, isDropTarget: isDropTarget)
            if draft.kind == .transfer {
                field("addTxn.fromAccount", error: .account) {
                    AccountPicker(
                        pickers: pickers, value: draft.accountName,
                        placeholder: strings.t(.addTxnFromAccount), invalid: errors[.account] != nil,
                        accessibilityName: strings.t(.addTxnFromAccount), strings: strings
                    ) { name, id in form.pickAccount(name: name, id: id) }
                    .focused($focused, equals: .account)
                    .accessibilityHint(errorText(.account))
                }
                Button {
                    form.swapTransferAccounts()
                } label: {
                    Label(strings.t(.addTxnSwapAccounts), systemImage: "arrow.up.arrow.down")
                }
                .buttonStyle(.vision(.ghost, size: .sm))
                .disabled(!form.canSwapTransferAccounts)
                .frame(maxWidth: .infinity)
                field("addTxn.toAccount", error: .toAccount) {
                    AccountPicker(
                        pickers: pickers, value: draft.toAccountName,
                        placeholder: strings.t(.addTxnToAccount), invalid: errors[.toAccount] != nil,
                        accessibilityName: strings.t(.addTxnToAccount), strings: strings
                    ) { name, id in form.pickToAccount(name: name, id: id) }
                    .focused($focused, equals: .toAccount)
                    .accessibilityHint(errorText(.toAccount))
                }
                transferPreview
                    .task(id: [draft.accountId, draft.toAccountId]) {
                        ledger = []
                        readAt = nil
                        guard draft.accountId != nil || draft.toAccountId != nil else { return }
                        let result = try? await model.transferAccounts()
                        guard !Task.isCancelled else { return }
                        ledger = result ?? []
                        readAt = Date()
                    }
            } else {
                field(form.recipientLabelKey, error: .recipient) {
                    RecipientPicker(
                        pickers: pickers, value: draft.recipientId, invalid: errors[.recipient] != nil,
                        required: true, activeOnly: true, strings: strings,
                        onSelect: { id in EventTask.start { await form.selectRecipient(id) } },
                        onCreate: { name in EventTask.start { await model.createRecipientForAdd(named: name) } })
                    .focused($focused, equals: .recipient)
                    .accessibilityHint(errorText(.recipient))
                    if let name = form.suggestedPayee {
                        // The shop on the receipt is not a payee yet.
                        Button {
                            // lint:allow fire-and-forget-task a submitted write must finish
                            Task { await model.createRecipientForAdd(named: name) }
                        } label: {
                            Label(strings.t(.comboboxRecipientCreate, ["name": name]), systemImage: "plus")
                                .lineLimit(1)
                        }
                        .buttonStyle(.vision(.ghost, size: .sm))
                    }
                }
                field("addTxn.categoryOptional") {
                    CategoryPicker(pickers: pickers, value: draft.categoryId, payee: draft.recipientId, strings: strings) { id in
                        form.selectCategory(id)
                    }
                    if form.categoryAuto, let source = form.usualCategorySource {
                        Text(
                            strings.t(
                                "addTxn.usualCategory",
                                ["name": source.name, "category": source.defaultCategoryName ?? ""])
                        )
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                    }
                }
                field("addTxn.bankAccount", error: .account) {
                    AccountPicker(
                        pickers: pickers, value: draft.accountName,
                        placeholder: strings.t(.addTxnBankAccountPlaceholder), invalid: errors[.account] != nil,
                        strings: strings
                    ) { name, id in form.pickAccount(name: name, id: id) }
                    .focused($focused, equals: .account)
                    .accessibilityHint(errorText(.account))
                }
            }
            dateField
            field("addTxn.descMemo") {
                TextField(
                    strings.t(.addTxnDescPlaceholder), text: Binding(get: { draft.memo }, set: { form.setMemo($0) })
                )
                .textFieldStyle(.vision)
                .onSubmit(submit)
            }
            field("addTxn.commentOptional") {
                TextEditor(text: Binding(get: { draft.comment }, set: { form.setComment($0) }))
                    .visionTextEditor()
                    .visionTextEditorPlaceholder(strings.t(.addTxnCommentPlaceholder), shown: draft.comment.isEmpty)
                    .accessibilityLabel(strings.t(.addTxnCommentOptional))
            }
            if form.duplicateDetected {
                duplicatePrompt
            }
        }
    }

    private var transferPreview: some View {
        let code = draft.currencyText.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let currency = code.isEmpty ? form.defaultCurrency : CurrencyCode(rawValue: code)
        let amount = form.magnitude(format: settings.numberFormat)
        let paired = form.canSwapTransferAccounts && (amount ?? 0) > 0
        return VStack(alignment: .leading, spacing: 8) {
            if let currency, draft.accountId != nil || draft.toAccountId != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if paired { Text(strings.t(.addTxnTransferPreview)).font(.visionCallout.weight(.medium)) }
                    if let id = draft.accountId {
                        transferLine(id, name: draft.accountName, change: paired ? amount.map { -$0 } : nil, currency: currency)
                    }
                    if let id = draft.toAccountId, id != draft.accountId {
                        if draft.accountId != nil { VisionListDivider() }
                        transferLine(id, name: draft.toAccountName, change: paired ? amount : nil, currency: currency)
                    }
                    if paired { Text(strings.t(.addTxnPreviewHint)).font(.visionCaption).foregroundStyle(theme.secondaryLabel) }
                }.visionInsetPanel(padding: 12)
            }
        }
    }

    private func transferLine(_ id: AccountID, name: String, change: Decimal?, currency: CurrencyCode) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name)
                Spacer(minLength: 8)
                if let change {
                    MoneyText(amount: change, currency: currency, settings: settings, signed: true, colored: false)
                }
            }
            if let readAt {
                if let account = ledger.first(where: { $0.id == id }),
                    let balance = TransactionsModel.transferBalance(account, currency: currency) {
                    let time = readAt.formatted(date: .omitted, time: .standard)
                    LabeledContent(strings.t(.addTxnBalanceAt, ["time": time])) {
                        MoneyText(amount: balance, currency: currency, settings: settings, signed: false, colored: false)
                    }.font(.visionFootnote)
                    if let change {
                        if let projected = TransactionsModel.projectedBalance(
                            account, currency: currency, change: change, postingDate: draft.date, today: form.currentDay
                        ) {
                            LabeledContent(strings.t(.addTxnPreviewAfter)) {
                                MoneyText(amount: projected, currency: currency, settings: settings, signed: false, colored: false)
                            }.font(.visionFootnote)
                        } else {
                            Text(strings.t(.addTxnProjectionUnknown)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        }
                    }
                } else {
                    Text(strings.t(.addTxnBalanceMissing, ["currency": currency.rawValue]))
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// The sign, the large amount and the currency code.
    private var amountRow: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: draft.kind.signGlyph.isEmpty ? " " : draft.kind.signGlyph)
                    .font(.visionLargeTitle)
                    .frame(width: 26)
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityHidden(true)
                TextField(
                    LocaleNumber.placeholder(format: settings.numberFormat),
                    text: Binding(get: { draft.amount }, set: { form.setAmount($0) })
                )
                .textFieldStyle(.plain)
                .font(.visionLargeTitle.monospacedDigit())
                .multilineTextAlignment(.leading)
                .frame(minWidth: 132, idealWidth: 168, maxWidth: 240)
                .focused($amountFocused)
                .onSubmit(submit)
                .accessibilityLabel(strings.t(.formAddTransactionAmount))
                TextField(
                    strings.t(.addTxnCurrencyPlaceholder),
                    text: Binding(get: { draft.currencyText }, set: { form.setCurrency($0) })
                )
                .textFieldStyle(.vision)
                .frame(width: 110)
                .focused($focused, equals: .currency)
                .onSubmit(submit)
                .accessibilityLabel(strings.t(.accountsFieldCurrency))
            }
            .frame(maxWidth: .infinity)
            ForEach([AddTransactionField.amount, .currency], id: \.self) { field in
                if let key = errors[field] {
                    Text(strings.t(key))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.destructive)
                }
            }
        }
        .id(Optional(AddTransactionField.amount))
    }

    private var dateField: some View {
        field("form.addTransaction.date", error: .date) {
            HStack(spacing: 8) {
                VisionSegmentedControl(
                    selection: Binding(get: { form.dateChoice }, set: { form.setDateChoice($0) }),
                    options: AddTransactionDateChoice.allCases.map { choice in
                        VisionSegmentOption(value: choice, title: strings.t(choice.labelKey))
                    }
                )
                .fixedSize()
                .accessibilityLabel(strings.t(.formAddTransactionDate))
                .focused($focused, equals: .date)
                if form.dateChoice == .other {
                    VisionDateField(
                        day: form.day, placeholder: strings.t(.plannedPageLinkPickDate),
                        invalid: errors[.date] != nil, settings: settings, strings: strings, calendar: model.calendar
                    ) { day in form.setCustomDay(day) }
                    .frame(minWidth: 140)
                }
            }
            if draft.kind != .transfer, let anchor = form.backdatedAnchorDate {
                Text(
                    strings.t(
                        "addTxn.backdatedBeforeAnchor",
                        ["date": VisionFormat.appDate(anchor, format: settings.dateFormat)])
                )
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var duplicatePrompt: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(theme.destructive)
                .accessibilityHidden(true)
            Text(strings.t(.addTxnDuplicatePrompt))
                .font(.visionCallout)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(strings.t(.addTxnAddAnyway)) {
                EventTask.start { await model.submitAdd(allowDuplicate: true) }
            }
            .buttonStyle(.visionOutline)
            .controlSize(.small)
            .disabled(form.isPending)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .fill(theme.destructive.opacity(0.08)))
    }

    /// The field's visible error, read with its picker (`aria-describedby`).
    private func errorText(_ field: AddTransactionField) -> String {
        errors[field].map { strings.t($0) } ?? ""
    }

    private func field<Content: View>(
        _ labelKey: String, error: AddTransactionField? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(labelKey))
                .font(.visionCallout.weight(.medium))
                .foregroundStyle(theme.foreground)
            content()
            if let error, let key = errors[error] {
                Text(strings.t(key))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.destructive)
            }
        }
        .id(error)
    }

    // MARK: Footer

    private var footer: some View {
        let issues = form.errors(format: settings.numberFormat)
        let hint = form.hintKey == NativeTextKey.addTxnHintReady.rawValue
            ? AddTransactionField.allCases.compactMap { issues[$0] }.first ?? form.hintKey : form.hintKey
        return HStack(spacing: 12) {
            Text(strings.t(hint))
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.updatesFrequently)
            Button(strings.t(.commonCancel)) {
                model.dismissAdd()
            }
            .buttonStyle(.visionOutline)
            .keyboardShortcut(.cancelAction)
            Button(action: submit) {
                HStack(spacing: 6) {
                    if form.isPending {
                        ProgressView().controlSize(.small)
                    }
                    Label(strings.t(draft.kind.submitKey), systemImage: directionSymbol(draft.kind))
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .buttonStyle(.visionPrimary)
            .keyboardShortcut(.defaultAction)
            .disabled(form.isPending || !issues.isEmpty)
            // ⌘Return adds from any field, the comment included.
            Button("", action: submit)
                .keyboardShortcut(SwiftUI.KeyEquivalent.return, modifiers: .command)
                .frame(width: 0, height: 0)
                .opacity(0)
                .accessibilityHidden(true)
                .disabled(form.isPending || !issues.isEmpty)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private func addReceipts(_ files: [AttachmentUpload]) {
        guard !files.isEmpty else { return }
        // lint:allow fire-and-forget-task ends with the reading; the form keeps the files
        Task { await model.addReceipts(files) }
    }

    private func submit() {
        EventTask.start { await model.submitAdd() }
    }
}
