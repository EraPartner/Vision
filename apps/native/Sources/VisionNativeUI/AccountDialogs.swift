import SwiftUI
import VisionNativeCore

/// Every dialog of `/accounts` and `/accounts/:id`, attached once per screen: the Add / Edit
/// account sheet, Reconcile balance, Set opening balance, Merge account, Close account,
/// Transfer portfolio lots and the Delete account? alert. Only one is up at a time (Delete's
/// 409 opens Close once the alert is gone).
struct AccountDialogs: ViewModifier {
    let model: AccountsModel
    let shell: NativeShellModel
    let theme: VisionTheme

    private var strings: any Localizing { shell.strings }

    /// The Delete alert's copy, kept through the exit motion once the model has cleared it.
    private struct DeleteCopy {
        let title: String
        let message: String
        let action: String
    }
    @State private var deleteCopy: DeleteCopy?
    private var shownDeleteCopy: DeleteCopy? {
        if let text = model.deleteText() {
            return DeleteCopy(title: text.title, message: text.message, action: text.action)
        }
        return deleteCopy
    }

    /// The dialog content pads and sizes itself (`AccountDialogFrame`), so the host adds nothing.
    private static func metrics(width: CGFloat = AccountDialogFrame<EmptyView, EmptyView>.defaultWidth)
        -> VisionDialogMetrics
    {
        VisionDialogMetrics(maxWidth: width, padding: 0, spacing: 0)
    }

    private func binding(_ isUp: @escaping () -> Bool, close: @escaping () -> Void) -> Binding<Bool> {
        Binding(
            get: { isUp() },
            set: { presented in
                if !presented { close() }
            })
    }

    func body(content: Content) -> some View {
        content
            // `useConfirmDialog`. The buttons decide; the binding only reads.
            .visionAlert(
                title: shownDeleteCopy?.title ?? "",
                message: shownDeleteCopy?.message,
                isPresented: Binding(get: { model.pendingDelete != nil }, set: { _ in })
            ) {
                VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelDelete() }
                VisionDialogAction(shownDeleteCopy?.action ?? "", role: .destructive) {
                    EventTask.start { await model.confirmDelete() }
                }
            }
            .onChange(of: model.pendingDelete != nil, initial: true) { _, isUp in
                if isUp, let text = model.deleteText() {
                    deleteCopy = DeleteCopy(title: text.title, message: text.message, action: text.action)
                }
            }
            // `SheetContent sm:max-w-[470px]`, `p-0`: the add / edit account form is a right sheet.
            .visionSideSheet(
                isPresented: binding({ model.form != nil }, close: { model.closeForm() }),
                metrics: .sideSheet(maxWidth: AccountFormSheet.dialogWidth)
            ) {
                themed(AccountFormSheet(model: model, shell: shell))
            }
            .visionDialog(
                isPresented: binding({ model.reconcile != nil }, close: { model.closeReconcile() }),
                metrics: Self.metrics()
            ) {
                themed(ReconcileSheet(model: model, shell: shell))
            }
            .visionDialog(
                isPresented: binding({ model.opening != nil }, close: { model.closeOpeningBalance() }),
                metrics: Self.metrics()
            ) {
                themed(OpeningBalanceSheet(model: model, shell: shell))
            }
            .visionDialog(
                isPresented: binding({ model.merge != nil }, close: { model.closeMerge() }), metrics: Self.metrics()
            ) {
                themed(MergeAccountSheet(model: model, shell: shell))
            }
            .visionDialog(
                isPresented: binding({ model.close != nil }, close: { model.closeCloseDialog() }),
                metrics: Self.metrics()
            ) {
                themed(CloseAccountSheet(model: model, shell: shell))
            }
            .visionDialog(
                isPresented: binding({ model.transfer != nil }, close: { model.closeTransfer() }),
                metrics: Self.metrics()
            ) {
                themed(BrokerTransferSheet(model: model, shell: shell))
            }
    }

    private func themed(_ sheet: some View) -> some View {
        sheet
            .environment(\.visionTheme, theme)
            .environment(\.colorScheme, theme.colorScheme)
            .environment(\.accountDialogHosted, true)
    }
}

extension EnvironmentValues {
    /// Set where an `AccountDialogFrame` sits in a `visionDialog` whose host scrolls and pads it
    /// (`DialogContent`'s `overflow-y-auto`): the frame then skips its own scroll view and fills the
    /// panel's width. Unset (a system `.sheet`), the frame scrolls its body and sizes itself.
    @Entry var accountDialogHosted: Bool = false
}

/// The `DialogContent` frame the account, category and recipient dialogs share: the web
/// header (title, description, close X), a scrolling body and a right-aligned footer, with
/// `p-6` padding and the `gap-5` rhythm. Footer buttons default to the outline style; the
/// primary action sets `.visionPrimary` itself.
struct AccountDialogFrame<Content: View, Footer: View>: View {
    /// `sm:max-w-md`.
    static var defaultWidth: CGFloat { 448 }

    let title: String
    var description: String?
    let closeLabel: String
    var width: CGFloat = AccountDialogFrame.defaultWidth
    /// A right sheet (`SheetContent p-0 gap-0`): the body scrolls between the header and a footer
    /// pinned to the bottom under a `border-border/50` rule, `px-6 py-4`.
    var pinsFooter = false
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer
    @Environment(\.visionTheme) private var theme
    @Environment(\.accountDialogHosted) private var hosted
    @Environment(\.visionDismissDialog) private var dismissDialog
    @Environment(\.dismiss) private var dismissSheet

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VisionDialogHeader(
                title: title, description: description, closeLabel: closeLabel,
                onClose: {
                    dismissDialog()
                    dismissSheet()
                }
            )
            .padding([.horizontal, .top], 24)
            .padding(.bottom, pinsFooter ? 0 : 20)
            if pinsFooter {
                ScrollView { fields.padding(.vertical, 20) }
                Divider().overlay(theme.border.opacity(0.5))
                HStack(spacing: 8) {
                    footer()
                }
                .buttonStyle(.visionOutline)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            } else if hosted {
                fields
            } else {
                ScrollView { fields }
            }
            if !pinsFooter {
                HStack(spacing: 8) {
                    footer()
                }
                .buttonStyle(.visionOutline)
                .padding([.horizontal, .bottom], 24)
                .padding(.top, 20)
            }
        }
        .frame(
            minWidth: hosted ? nil : width, idealWidth: hosted ? nil : width,
            maxWidth: hosted ? CGFloat.infinity : nil, minHeight: hosted ? nil : 240,
            maxHeight: pinsFooter ? CGFloat.infinity : nil, alignment: .topLeading
        )
        .foregroundStyle(theme.foreground)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            content()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A label over a control, with an optional hint.
struct AccountField<Control: View>: View {
    let label: String
    var hint: String?
    @ViewBuilder var control: () -> Control
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.visionCallout.weight(.medium))
                .foregroundStyle(theme.foreground)
            control()
            if let hint {
                Text(hint)
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A tinted callout (`Alert`).
struct AccountCallout<Content: View>: View {
    let tint: Color
    var symbol = "exclamationmark.triangle"
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .fill(tint.opacity(0.08)))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(tint.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - Add / Edit account

/// `AddAccountDialog`: Name, Display name, Institution, Currency, Type, the create-only
/// Opening balance with its As of date, and the Advanced section (Owner, Liquidity,
/// Spendable, Include in net worth).
struct AccountFormSheet: View {
    static var dialogWidth: CGFloat { 470 }

    let model: AccountsModel
    let shell: NativeShellModel
    @FocusState private var focus: Field?
    @Environment(\.visionTheme) private var theme

    private enum Field: Hashable {
        case name
        case openingBalance
        case openingDate
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    var body: some View {
        if let form = model.form {
            AccountDialogFrame(
                title: strings.t(form.titleKey), closeLabel: strings.t(.commonClose), width: Self.dialogWidth,
                pinsFooter: true
            ) {
                fields(form)
            } footer: {
                Spacer()
                Button(strings.t(.commonCancel)) { model.closeForm() }
                    .keyboardShortcut(.cancelAction)
                Button(action: submit) {
                    HStack(spacing: 6) {
                        if model.isSavingForm { ProgressView().controlSize(.small) }
                        Text(strings.t(form.submitKey))
                    }
                }
                .buttonStyle(.visionPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(model.isSavingForm || !form.canSubmit)
            }
            .onAppear { focus = .name }
            .onChange(of: model.formFocusRequest) { _, _ in
                switch model.formFocus {
                case .openingBalance?: focus = .openingBalance
                case .openingDate?: focus = .openingDate
                case nil: break
                }
            }
        }
    }

    private func submit() {
        EventTask.start { await model.submitForm() }
    }

    @ViewBuilder
    private func fields(_ form: AccountFormDraft) -> some View {
        AccountField(label: strings.t(.accountsFieldName), hint: strings.t(.accountsFieldNameHint)) {
            TextField(
                strings.t(.accountsFieldNamePlaceholder),
                text: Binding(get: { model.form?.name ?? "" }, set: { model.form?.setName($0) })
            )
            .textFieldStyle(.vision)
            .focused($focus, equals: .name)
            .onSubmit(submit)
            .accessibilityLabel(strings.t(.accountsFieldName))
        }
        AccountField(label: strings.t(.accountsFieldDisplayName)) {
            TextField(
                strings.t(.accountsFieldDisplayNamePlaceholder),
                text: Binding(get: { model.form?.displayName ?? "" }, set: { model.form?.setDisplayName($0) })
            )
            .textFieldStyle(.vision)
            .onSubmit(submit)
            .accessibilityLabel(strings.t(.accountsFieldDisplayName))
        }
        HStack(alignment: .top, spacing: 12) {
            AccountField(label: strings.t(.accountsFieldInstitution)) {
                TextField(
                    "",
                    text: Binding(get: { model.form?.institution ?? "" }, set: { model.form?.setInstitution($0) })
                )
                .textFieldStyle(.vision)
                .onSubmit(submit)
                .accessibilityLabel(strings.t(.accountsFieldInstitution))
            }
            AccountField(label: strings.t(.accountsFieldCurrency)) {
                VisionSelect(
                    selection: Binding(get: { model.form?.currency ?? LedgerCurrency.eur }, set: { model.form?.currency = $0 }),
                    options: AccountOptions.currencies(including: form.currency).map {
                        VisionSelectOption(value: $0, title: $0.rawValue)
                    },
                    accessibilityLabel: strings.t(.accountsFieldCurrency), expands: true
                )
                .frame(width: 110)
            }
        }
        AccountField(label: strings.t(.accountsFieldType)) {
            VisionSelect(
                selection: Binding(
                    get: { model.form?.type ?? AccountKind.checking.type }, set: { model.form?.setType($0) }),
                options: AccountKind.allCases.map {
                    VisionSelectOption(value: $0.type, title: strings.t($0.labelKey))
                },
                accessibilityLabel: strings.t(.accountsFieldType), expands: true
            )
        }
        if form.showsOpeningBalance {
            openingFields(form)
        }
        DisclosureGroup(
            isExpanded: Binding(get: { model.form?.showAdvanced ?? false }, set: { model.form?.showAdvanced = $0 })
        ) {
            advanced(form)
                .padding(.top, 8)
        } label: {
            Text(strings.t(.accountsAdvanced))
                .font(.visionCallout.weight(.medium))
        }
    }

    @ViewBuilder
    private func openingFields(_ form: AccountFormDraft) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AccountField(label: strings.t(form.openingLabelKey)) {
                TextField(
                    strings.t(.accountsOpeningBalanceCreatePlaceholder),
                    text: Binding(get: { model.form?.openingBalance ?? "" }, set: { model.form?.setOpeningBalance($0) })
                )
                .textFieldStyle(.vision)
                .focused($focus, equals: .openingBalance)
                .onSubmit(submit)
                .accessibilityLabel(strings.t(form.openingLabelKey))
                if form.showsOpeningError {
                    Text(strings.t(.accountsOpeningBalanceInvalid))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.destructive)
                }
            }
            AccountField(label: strings.t(.accountsOpeningBalanceDateLabel)) {
                VisionDateField(
                    day: form.openingDate, placeholder: strings.t(.accountsOpeningBalanceDateLabel), allowClear: true,
                    invalid: form.showsOpeningDateError, settings: settings, strings: strings,
                    calendar: model.calendar
                ) { day in
                    model.form?.openingDate = day
                }
                .focused($focus, equals: .openingDate)
                if form.showsOpeningDateError {
                    Text(strings.t(.validationRequired))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.destructive)
                }
            }
            .frame(width: 170)
        }
        Text(strings.t(.accountsOpeningBalanceCreateHint))
            .font(.visionFootnote)
            .foregroundStyle(theme.secondaryLabel)
    }

    @ViewBuilder
    private func advanced(_ form: AccountFormDraft) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            AccountField(label: strings.t(.accountsFieldOwner), hint: strings.t(.accountsFieldOwnerHint)) {
                VisionSelect(
                    selection: Binding(get: { model.form?.owner ?? .me }, set: { model.form?.owner = $0 }),
                    options: AccountOptions.owners.map {
                        VisionSelectOption(value: $0, title: strings.t(.accountsOwner, of: $0.rawValue))
                    },
                    accessibilityLabel: strings.t(.accountsFieldOwner), expands: true
                )
            }
            AccountField(label: strings.t(.accountsFieldLiquidityClass), hint: strings.t(.accountsFieldLiquidityHint)) {
                VisionSelect(
                    selection: Binding(
                        get: { model.form?.liquidityClass ?? .liquid }, set: { model.form?.setLiquidityClass($0) }),
                    options: AccountOptions.liquidityClasses.map {
                        VisionSelectOption(value: $0, title: strings.t(.accountsLiquidity, of: $0.rawValue))
                    },
                    accessibilityLabel: strings.t(.accountsFieldLiquidityClass), expands: true
                )
            }
            Toggle(
                isOn: Binding(get: { model.form?.spendable ?? false }, set: { model.form?.setSpendable($0) })
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(strings.t(.accountsFieldSpendable))
                    Text(strings.t(.accountsFieldSpendableHint))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
            .toggleStyle(.visionSwitch)
            Toggle(
                strings.t(.accountsFieldInNetWorth),
                isOn: Binding(get: { model.form?.inNetWorth ?? true }, set: { model.form?.inNetWorth = $0 })
            )
            .toggleStyle(.visionSwitch)
        }
    }
}

// MARK: - Reconcile balance

/// `ReconcileDialog`: the statement and computed figures, a new statement reading with its
/// date and Save reading, the live Difference, the backdated warning, the three resolutions
/// and Show transactions since.
struct ReconcileSheet: View {
    private enum Resolution {
        case accept, adjustment, opening

        var submitKey: NativeTextKey {
            switch self {
            case .accept: .accountsReconcileAcceptSubmit
            case .adjustment: .accountsReconcileAdjustSubmit
            case .opening: .accountsReconcileBackfillSubmit
            }
        }
    }
    @State private var choice: Resolution?
    let model: AccountsModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    var body: some View {
        if let draft = model.reconcile {
            let busy = draft.pendingAction != nil
            let todayYmd = model.today.ymd
            let backdated = draft.isBackdated(today: todayYmd)
            AccountDialogFrame(
                title: strings.t(.accountsReconcileTitle),
                description: strings.t(.accountsReconcileDescription, ["name": AccountKinds.label(draft.account)]),
                closeLabel: strings.t(.commonClose),
                width: 448
            ) {
                figures(draft, busy: busy)
                if backdated, let readingDate = draft.readingDate {
                    AccountCallout(tint: theme.warning) {
                        Text(
                            strings.t(
                                .accountsReconcileBackdatedWarning, ["date": readingDate.text(format: settings.dateFormat)])
                        )
                        .font(.visionFootnote)
                        .fixedSize(horizontal: false, vertical: true)
                        sinceButton(draft, emphasized: true, busy: busy)
                    }
                }
                resolutions(draft, busy: busy)
            } footer: {
                Spacer()
                Button(strings.t(.commonCancel)) { model.closeReconcile() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(busy)
                if let choice {
                    Button(strings.t(choice.submitKey)) {
                        EventTask.start {
                            guard model.reconcile == draft else { return }
                            switch choice {
                            case .accept: await model.resolve(.accept)
                            case .adjustment: await model.resolve(.adjustment)
                            case .opening: await model.backfillOpening()
                            }
                        }
                    }
                    .buttonStyle(.visionPrimary)
                    .disabled(busy || (choice == .opening ? !draft.canBackfill : draft.readingBlocksResolution))
                }
            }
            .onChange(of: draft) { _, next in
                if next.pendingAction == nil { choice = nil }
            }
        }
    }

    private func money(_ amount: Decimal, _ currency: CurrencyCode, signed: Bool = false) -> String {
        model.money(amount, currency: currency, signed: signed)
    }

    @ViewBuilder
    private func figures(_ draft: ReconcileDraft, busy: Bool) -> some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 8) {
                if draft.showsCurrencyPicker {
                    AccountField(label: strings.t(.accountsReconcileCurrencyLabel)) {
                        VisionSelect(
                            selection: Binding(
                                get: { model.reconcile?.selectedCurrency ?? draft.defaultCurrency },
                                set: { model.reconcile?.selectCurrency($0) }),
                            options: draft.availableCurrencies.map { VisionSelectOption(value: $0, title: $0.rawValue) },
                            accessibilityLabel: strings.t(.accountsReconcileCurrencyLabel), expands: true
                        )
                        .disabled(busy)
                    }
                }
                row(strings.t(.accountsReconcileStatementLabel),
                    draft.storedStatementDate == nil ? "—" : money(draft.statement, draft.selectedCurrency))
                // Both figures carry their source on the right, in one case and style (#124).
                let statementCaption = draft.storedStatementDate.map {
                    strings.t(.accountsProvenanceStatement, ["date": VisionFormat.appDate($0, format: settings.dateFormat)])
                }
                if let statementCaption {
                    Text(statementCaption)
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                row(strings.t(.accountsReconcileComputedLabel), money(draft.computed, draft.account.currency))
                if !draft.baseIsComputed {
                    row(
                        strings.t(.accountsReconcileReconcilableLabel, ["currency": draft.selectedCurrency.rawValue]),
                        money(draft.base, draft.selectedCurrency))
                }
                Divider()
                HStack {
                    Text(strings.t(.accountsReconcileDeltaLabel))
                        .fontWeight(.medium)
                    Spacer()
                    Text(draft.previewDrift.map { money($0, draft.selectedCurrency, signed: true) } ?? "—")
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(draft.previewIsZero || draft.previewDrift == nil ? theme.secondaryLabel : theme.destructive)
                }
                if draft.hasReading {
                    Text(strings.t(.accountsReconcileDeltaPreview))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
                if draft.sinceDate != nil && !draft.isBackdated(today: model.today.ymd) {
                    sinceButton(draft, emphasized: false, busy: busy)
                }
                // A provenance that only repeats the statement caption says nothing new here.
                if let provenance = model.provenance(draft.account), provenance != statementCaption {
                    Text(provenance)
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                if !draft.baseIsComputed {
                    Text(strings.t(.accountsReconcileReconcilableHint, ["currency": draft.selectedCurrency.rawValue]))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                PreviousReadings(model: model, draft: draft, strings: strings, settings: settings)
                    .id(draft.selectedCurrency)
                Divider()
                HStack(alignment: .top, spacing: 12) {
                    AccountField(label: strings.t(.accountsReconcileReadingLabel)) {
                        TextField(
                            money(draft.statement, draft.selectedCurrency),
                            text: Binding(get: { model.reconcile?.reading ?? "" }, set: { model.reconcile?.setReading($0) })
                        )
                        .textFieldStyle(.vision)
                        .disabled(busy)
                        .accessibilityLabel(strings.t(.accountsReconcileReadingLabel))
                        .multilineTextAlignment(.trailing)
                        .monospacedDigit()
                    }
                    AccountField(label: strings.t(.accountsReconcileReadingDateLabel)) {
                        VisionDateField(
                            day: draft.readingDate, placeholder: strings.t(.accountsReconcileReadingDateLabel),
                            allowClear: true, disabled: busy, settings: settings, strings: strings,
                            calendar: model.calendar
                        ) { day in
                            model.reconcile?.readingDate = day
                        }
                    }
                    .frame(width: 170)
                }
                if draft.readingInvalid {
                    Text(strings.t(.accountsReconcileReadingInvalid))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.destructive)
                }
                if draft.readingNeedsDate {
                    Text(strings.t(.accountsReconcileReadingNeedsDate))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.warning)
                }
                Text(strings.t(.accountsReconcileReadingHint))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    EventTask.start { await model.saveReading() }
                } label: {
                    HStack(spacing: 6) {
                        if draft.pendingAction == .saveReading { ProgressView().controlSize(.small) }
                        Text(strings.t(.accountsReconcileReadingSubmit))
                    }
                }
                .buttonStyle(.visionOutline)
                .disabled(busy || !draft.canSaveReading)
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(theme.secondaryLabel)
            Spacer()
            Text(value)
                .fontWeight(.medium)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private func resolutions(_ draft: ReconcileDraft, busy: Bool) -> some View {
        let blocked = busy || draft.readingBlocksResolution
        resolution(.accept, title: strings.t(.accountsReconcileAcceptTitle),
            description: strings.t(.accountsReconcileAcceptDescription), disabled: blocked)
        resolution(.adjustment, title: strings.t(.accountsReconcileAdjustTitle),
            description: strings.t(.accountsReconcileAdjustDescription), disabled: blocked)
        if draft.canBackfill {
            let date = VisionFormat.appDate(draft.backfillDate(today: model.today.ymd), format: settings.dateFormat)
            resolution(.opening, title: strings.t(.accountsReconcileBackfillTitle) + " · " + date,
                description: strings.t(.accountsReconcileBackfillDescription, [
                    "balance": money(draft.backfillBalance, draft.selectedCurrency),
                ]), disabled: busy)
        }
    }

    private func resolution(_ method: Resolution, title: String, description: String, disabled: Bool) -> some View {
        let selected = choice == method
        return Button {
            choice = method
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? theme.primary : theme.secondaryLabel)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.visionCallout.weight(.semibold))
                    Text(description).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .background((selected ? theme.primary : theme.foreground).opacity(selected ? 0.09 : 0.04),
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sinceButton(_ draft: ReconcileDraft, emphasized: Bool, busy: Bool) -> some View {
        Button {
            model.showSince()
        } label: {
            Label(
                strings.t(
                    .accountsReconcileShowSince, ["date": VisionFormat.appDate(draft.sinceDate ?? "", format: settings.dateFormat)]),
                systemImage: "line.3.horizontal.decrease")
        }
        .modifier(SinceButtonStyle(emphasized: emphasized))
        .disabled(busy)
    }
}

private struct PreviousReadings: View {
    let model: AccountsModel
    let draft: ReconcileDraft
    let strings: any Localizing
    let settings: NativeAppSettings
    @State private var readings: [OpenAPI.Account.StatementBalancesItem]?
    @State private var loaded = false

    var body: some View {
        DisclosureGroup(strings.t(.accountsReconcileHistory)) {
            VStack(alignment: .leading, spacing: 6) {
                if !loaded {
                    ProgressView().controlSize(.small)
                } else if let readings {
                    Text(strings.t(readings.isEmpty ? .accountsReconcileHistoryEmpty : .accountsReconcileHistoryHint))
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    ForEach(readings.indices, id: \.self) { index in
                        let item = readings[index]
                        HStack {
                            Text(VisionFormat.appDate(item.balanceDate.description, format: settings.dateFormat))
                            Spacer(minLength: 8)
                            Text(VisionFormat.currency(
                                item.balance, code: item.currency, locale: settings.numberFormat.locale,
                                fractionDigits: item.balance == NetWorthAccountRow.cents(item.balance) ? 2 : 4))
                        }.monospacedDigit().accessibilityElement(children: .combine)
                    }
                } else {
                    Text(strings.t(.accountsReconcileHistoryUnavailable))
                }
            }
            .font(.visionFootnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: [String(draft.account.id.rawValue), draft.storedStatementDate ?? "", String(describing: draft.statement)]) {
                loaded = false
                let values = await model.previousReadings(for: draft)
                guard !Task.isCancelled else { return }
                readings = values
                loaded = true
            }
        }
        .font(.visionCallout)
    }
}

/// Show transactions since: emphasized inside the backdated warning, quiet in the footer.
private struct SinceButtonStyle: ViewModifier {
    let emphasized: Bool

    func body(content: Content) -> some View {
        if emphasized {
            content.buttonStyle(.visionOutline)
        } else {
            content.buttonStyle(.visionGhost).controlSize(.small)
        }
    }
}

// MARK: - Set opening balance

/// `OpeningBalanceDialog`: the amount in the anchor currency and its As of date.
struct OpeningBalanceSheet: View {
    let model: AccountsModel
    let shell: NativeShellModel
    @FocusState private var amountFocused: Bool

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    var body: some View {
        if let draft = model.opening {
            AccountDialogFrame(
                title: strings.t(.accountsOpeningBalanceTitle),
                description: strings.t(.accountsOpeningBalanceDescription, ["name": draft.accountName]),
                closeLabel: strings.t(.commonClose)
            ) {
                AccountField(label: "\(strings.t(.accountsOpeningBalanceBalanceLabel)) (\(draft.currency))") {
                    TextField(
                        LocaleNumber.placeholder(format: settings.numberFormat),
                        text: Binding(get: { model.opening?.balance ?? "" }, set: { model.opening?.balance = $0 })
                    )
                    .textFieldStyle(.vision)
                    .focused($amountFocused)
                    .onSubmit(submit)
                    .accessibilityLabel(strings.t(.accountsOpeningBalanceBalanceLabel))
                }
                AccountField(label: strings.t(.accountsOpeningBalanceDateLabel)) {
                    VisionDateField(
                        day: draft.date, placeholder: strings.t(.accountsOpeningBalanceDateLabel), allowClear: true,
                        settings: settings, strings: strings, calendar: model.calendar
                    ) { day in
                        model.opening?.date = day
                    }
                }
            } footer: {
                Spacer()
                Button(strings.t(.commonCancel)) { model.closeOpeningBalance() }
                    .keyboardShortcut(.cancelAction)
                Button(action: submit) {
                    HStack(spacing: 6) {
                        if draft.isSaving { ProgressView().controlSize(.small) }
                        Text(strings.t(.accountsOpeningBalanceSubmit))
                    }
                }
                .buttonStyle(.visionPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canSubmit)
            }
            .onAppear { amountFocused = true }
        }
    }

    private func submit() {
        EventTask.start { await model.submitOpeningBalance() }
    }
}

// MARK: - Merge account

/// `MergeAccountDialog`: the survivor select over every other account, the merge preview,
/// the irreversible warning, the type mismatch note and the acknowledgement.
struct MergeAccountSheet: View {
    let model: AccountsModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    var body: some View {
        if let draft = model.merge {
            let candidates = model.mergeCandidates
            let target = candidates.first { $0.id == draft.targetId }
            AccountDialogFrame(
                title: strings.t(.accountsMergeTitle),
                description: strings.t(.accountsMergeDescription, ["source": AccountKinds.label(draft.source)]),
                closeLabel: strings.t(.commonClose)
            ) {
                AccountField(label: strings.t(.accountsMergeTargetLabel)) {
                    VisionSelect(
                        selection: Binding<AccountID?>(
                            get: { model.merge?.targetId },
                            set: { id in
                                guard let id else { return }
                                EventTask.start { await model.selectMergeTarget(id) }
                            }),
                        entries: candidates.map {
                            VisionSelectEntry.option(VisionSelectOption(value: $0.id, title: AccountKinds.label($0)))
                        },
                        placeholder: strings.t(.accountsMergeTargetPlaceholder),
                        accessibilityLabel: strings.t(.accountsMergeTargetLabel), expands: true
                    )
                }
                if let target {
                    preview(draft, target: target)
                }
                AccountCallout(tint: theme.destructive) {
                    Text(
                        target.map { target in
                            strings.t(
                                .accountsMergeWarning, ["source": AccountKinds.label(draft.source), "target": AccountKinds.label(target)])
                        } ?? strings.t(.accountsMergeIrreversible)
                    )
                    .font(.visionCallout)
                    .fixedSize(horizontal: false, vertical: true)
                }
                if let target, target.type != draft.source.type {
                    Text(
                        strings.t(
                            .accountsMergeTypeMismatch, [
                                "sourceType": strings.t(.accountsType, of: draft.source.type.rawValue),
                                "targetType": strings.t(.accountsType, of: target.type.rawValue),
                            ])
                    )
                    .font(.visionCallout)
                    .foregroundStyle(theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
                }
                Toggle(
                    isOn: Binding(get: { model.merge?.acknowledged ?? false }, set: { model.setMergeAcknowledged($0) })
                ) {
                    Text(strings.t(.accountsMergeAcknowledge))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.visionCheckbox)
                .disabled(!draft.canAcknowledge)
            } footer: {
                Spacer()
                Button(strings.t(.commonCancel)) { model.closeMerge() }
                    .keyboardShortcut(.cancelAction)
                Button(role: .destructive) {
                    EventTask.start { await model.confirmMerge() }
                } label: {
                    HStack(spacing: 6) {
                        if draft.isMerging { ProgressView().controlSize(.small) }
                        Text(strings.t(.accountsMergeConfirm))
                    }
                }
                .buttonStyle(.visionDestructive)
                .disabled(!draft.canMerge)
            }
        }
    }

    /// The custody records that block the merge (Astra consolidated C3), newest first.
    private func custodyBlockers(_ custody: AccountMergePreview.Custody) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(model.mergeCustodySummary(custody), systemImage: "xmark.octagon")
                .foregroundStyle(theme.destructive)
                .fixedSize(horizontal: false, vertical: true)
            // Adjustments and transfers draw ids from one sequence, so an id is unique across both.
            ForEach(custody.records, id: \.id) { record in
                Text(verbatim: model.mergeCustodyLine(record))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if custody.unlisted > 0 {
                Text(strings.t(.accountsMergePreviewCustodyMore, ["count": model.count(custody.unlisted)]))
            }
        }
        .font(.visionFootnote)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func preview(_ draft: MergeDraft, target: OpenAPI.Account) -> some View {
        AdminCard(padding: 12) {
            switch draft.preview {
            case .failed?:
                VStack(alignment: .leading, spacing: 8) {
                    Text(strings.t(.accountsMergePreviewFailed))
                        .foregroundStyle(theme.destructive)
                    Button(strings.t(.commonRetry)) { EventTask.start { await model.retryMergePreview() } }
                        .buttonStyle(.visionOutline)
                        .controlSize(.small)
                }
            case .loaded(let data)?:
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.mergeSummary(data, target: target))
                        .fixedSize(horizontal: false, vertical: true)
                    if data.projectedBalanceIncomplete {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(strings.t(.accountsMergePreviewIncomplete))
                            ForEach(data.excludedParts, id: \.currency) { part in
                                Text(verbatim: "\(model.money(part.balance, currency: part.currency)) \(strings.t(.accountsBalanceExcluded))")
                            }
                        }
                        .font(.visionFootnote)
                        .foregroundStyle(theme.warning)
                    }
                    if data.stampsInterleaved || data.balancesOnBoth {
                        Label(
                            strings.t(
                                data.stampsInterleaved
                                    ? .accountsMergePreviewInterleaved : .accountsMergePreviewNewestBalance),
                            systemImage: "exclamationmark.triangle"
                        )
                            .fixedSize(horizontal: false, vertical: true)
                            .font(.visionFootnote)
                            .foregroundStyle(theme.warning)
                    }
                    if data.openingBalancesCollide {
                        Label(strings.t(.accountsMergePreviewOpeningBalances), systemImage: "xmark.octagon")
                            .font(.visionFootnote)
                            .foregroundStyle(theme.destructive)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if data.custody.blocksMerge {
                        custodyBlockers(data.custody)
                    }
                }
            case .loading?, nil:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(strings.t(.accountsMergePreviewLoading))
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
        }
    }
}

// MARK: - Portfolio lot destination

/// `PortfolioLotRetagChoice`: Portfolio lots with the count and the destination select
/// (Keep on the closed account, Move to Unassigned, each other active broker account).
struct LotDestinationChoice: View {
    let eligibleCount: Int
    let destinations: [OpenAPI.Account]
    let selection: LotDestination?
    let allowKeep: Bool
    var placeholder: String?
    var disabled = false
    let strings: any Localizing
    let onChange: (LotDestination) -> Void
    @Environment(\.visionTheme) private var theme

    private var destinationEntries: [VisionSelectEntry<LotDestination>] {
        var entries: [VisionSelectEntry<LotDestination>] = []
        if allowKeep {
            entries.append(
                .option(VisionSelectOption(value: LotDestination.keep, title: strings.t(.accountsClosePortfolioKeep))))
        }
        entries.append(
            .option(
                VisionSelectOption(value: LotDestination.unassigned, title: strings.t(.accountsClosePortfolioUnassigned))))
        for account in destinations {
            entries.append(
                .option(VisionSelectOption(value: LotDestination.account(account.id), title: AccountKinds.label(account))))
        }
        return entries
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(strings.t(.accountsClosePortfolioLots))
                    .fontWeight(.medium)
                Text(strings.t(.accountsClosePortfolioLotsCount, ["count": String(eligibleCount)]))
                    .font(.visionCaption)
                    .foregroundStyle(theme.secondaryLabel)
            }
            VisionSelect(
                selection: Binding<LotDestination?>(
                    get: { selection },
                    set: { next in
                        if let next { onChange(next) }
                    }),
                entries: destinationEntries, placeholder: placeholder ?? "",
                accessibilityLabel: strings.t(.accountsClosePortfolioDestination), expands: true
            )
            .disabled(disabled)
        }
    }
}

// MARK: - Close account

/// `CloseAccountDialog`: the portfolio lot choice of a broker account, the residual warning
/// with Zero the account balance, and Close account.
struct CloseAccountSheet: View {
    let model: AccountsModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }

    var body: some View {
        if let draft = model.close {
            AccountDialogFrame(
                title: strings.t(.accountsCloseTitle, ["name": AccountKinds.label(draft.account)]),
                description: strings.t(.accountsCloseDescription),
                closeLabel: strings.t(.commonClose)
            ) {
                if draft.isPortfolio {
                    lots(draft)
                }
                if !draft.residualParts.isEmpty {
                    AccountCallout(tint: theme.warning) {
                        Text(strings.t(.accountsCloseResidual, ["balance": model.residualLabel(draft)]))
                            .fixedSize(horizontal: false, vertical: true)
                        Toggle(isOn: Binding(get: { model.close?.zeroOut ?? true }, set: { model.close?.zeroOut = $0 })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(strings.t(.accountsCloseZeroOut))
                                Text(strings.t(.accountsCloseZeroOutHint))
                                    .font(.visionFootnote)
                                    .foregroundStyle(theme.secondaryLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.visionCheckbox)
                        .accessibilityLabel(strings.t(.accountsCloseZeroOut))
                    }
                }
            } footer: {
                Spacer()
                Button(strings.t(.commonCancel)) { model.closeCloseDialog() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    EventTask.start { await model.confirmClose() }
                } label: {
                    HStack(spacing: 6) {
                        if draft.isClosing { ProgressView().controlSize(.small) }
                        Text(strings.t(.accountsCloseConfirm))
                    }
                }
                .buttonStyle(.visionPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canClose)
            }
        }
    }

    @ViewBuilder
    private func lots(_ draft: CloseDraft) -> some View {
        switch draft.lotPreview {
        case .loading?:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(strings.t(.accountsClosePortfolioLoading))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
            }
        case .failed?:
            Text(strings.t(.accountsClosePortfolioUnavailable))
                .font(.visionFootnote)
                .foregroundStyle(theme.warning)
        case .loaded(let preview)?:
            if preview.eligibleCount > 0 {
                AdminCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        LotDestinationChoice(
                            eligibleCount: preview.eligibleCount, destinations: draft.destinations,
                            selection: draft.lotChoice, allowKeep: true, strings: strings
                        ) { choice in
                            model.setCloseLotChoice(choice)
                        }
                        if preview.isOverLimit {
                            Text(strings.t(.accountsClosePortfolioOverLimit, ["limit": String(preview.limit)]))
                                .font(.visionFootnote)
                                .foregroundStyle(theme.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        case nil:
            EmptyView()
        }
    }
}

// MARK: - Transfer portfolio lots

/// `BrokerTransferDialog`: the lot preview, the destination accounts, the destination
/// select and Transfer lots; after a transfer, the receipt and Close.
struct BrokerTransferSheet: View {
    let model: AccountsModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }

    var body: some View {
        if let draft = model.transfer {
            AccountDialogFrame(
                title: strings.t(.portfolioBrokerTransferTitle, ["name": AccountKinds.label(draft.account)]),
                description: strings.t(.portfolioBrokerTransferDescription),
                closeLabel: strings.t(.commonClose)
            ) {
                content(draft)
            } footer: {
                Spacer()
                if draft.receipt != nil {
                    Button(strings.t(.commonClose)) { model.closeTransfer() }
                        .buttonStyle(.visionPrimary)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(strings.t(.commonCancel)) { model.closeTransfer() }
                        .keyboardShortcut(.cancelAction)
                    Button {
                        EventTask.start { await model.confirmTransfer() }
                    } label: {
                        HStack(spacing: 6) {
                            if draft.isTransferring {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.left.arrow.right")
                            }
                            Text(strings.t(.portfolioBrokerTransferConfirm))
                        }
                    }
                    .buttonStyle(.visionPrimary)
                    .disabled(!draft.canTransfer)
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ draft: BrokerTransferDraft) -> some View {
        if let receipt = draft.receipt {
            AccountCallout(tint: theme.success, symbol: "checkmark.circle") {
                Text(strings.t(.portfolioBrokerTransferReceipt))
                    .fontWeight(.medium)
                Text(strings.t(.portfolioBrokerTransferReceiptCount, ["count": String(receipt.movedCount)]))
            }
        } else if draft.preview.isLoading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(strings.t(.portfolioBrokerTransferLoading))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
            }
        } else if draft.preview.isFailed {
            AccountCallout(tint: theme.warning) {
                Text(strings.t(.portfolioBrokerTransferUnavailable))
                Button(strings.t(.commonRetry)) { EventTask.start { await model.loadTransferPreview() } }
                    .buttonStyle(.visionOutline)
                    .controlSize(.small)
            }
        } else if draft.preview.value?.eligibleCount == 0 {
            Text(strings.t(.portfolioBrokerTransferEmpty))
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
        } else if draft.accounts.isLoading {
            Text(strings.t(.portfolioBrokerTransferAccountsLoading))
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
        } else if draft.accounts.isFailed {
            AccountCallout(tint: theme.warning) {
                Text(strings.t(.portfolioBrokerTransferAccountsFailed))
                    .fixedSize(horizontal: false, vertical: true)
                Button(strings.t(.commonRetry)) { EventTask.start { await model.loadTransferAccounts() } }
                    .buttonStyle(.visionOutline)
                    .controlSize(.small)
            }
        } else if let preview = draft.preview.value {
            LotDestinationChoice(
                eligibleCount: preview.eligibleCount, destinations: draft.destinations, selection: draft.destination,
                allowKeep: false, placeholder: strings.t(.portfolioBrokerTransferChooseDestination),
                disabled: draft.isOverLimit, strings: strings
            ) { destination in
                model.setTransferDestination(destination)
            }
            if draft.isOverLimit {
                Text(strings.t(.portfolioBrokerTransferOverLimit, ["limit": String(preview.limit)]))
                    .font(.visionCaption)
                    .foregroundStyle(theme.warning)
            }
        }
    }
}
