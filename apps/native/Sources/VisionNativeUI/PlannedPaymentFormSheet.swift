import SwiftUI
import VisionNativeCore

/// `PlannedPaymentForm` (apps/frontend/src/features/planned/PlannedPaymentForm.tsx) as a
/// sheet: New payment or Edit payment with every field of the web form. A blocked submit
/// shows the field errors and scrolls to and focuses the first invalid field; Return in a
/// text field submits; Cancel, the close button or Escape close without saving.
struct PlannedPaymentFormSheet: View {
    let model: PlannedPaymentsModel
    @Bindable var form: PlannedPaymentFormModel
    let shell: NativeShellModel
    @FocusState private var focused: PlannedFormField?
    @Environment(\.visionTheme) var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .callout) private var pairWidth: CGFloat = 390

    init(model: PlannedPaymentsModel, form: PlannedPaymentFormModel, shell: NativeShellModel) {
        self.model = model
        _form = Bindable(wrappedValue: form)
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var pickers: PickerDataModel { model.pickers }
    private var saving: Bool { model.actionLoading }

    var body: some View {
        VStack(spacing: 0) {
            VisionDialogHeader(
                title: strings.t(form.titleKey), closeLabel: strings.t(.commonClose),
                onClose: { model.dismissEditor() })
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background(theme.card)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    fields
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                }
                .clipped()
                .onChange(of: focused) { _, field in
                    if let field { proxy.scrollTo(field.rawValue) }
                }
                .onChange(of: form.isLoan) {
                    if let focused, focused != .maxOccurrences && focused != .customDays {
                        proxy.scrollTo(focused.rawValue, anchor: .center)
                    } else { proxy.scrollTo(NativeTextKey.plannedFormLoan, anchor: .top) }
                }
                .onChange(of: form.isRecurring) {
                    if let focused, focused != .maxOccurrences && focused != .customDays {
                        proxy.scrollTo(focused.rawValue, anchor: .center)
                    } else if !form.isLoan { proxy.scrollTo(NativeTextKey.plannedFormRecurring, anchor: .top) }
                }
                .onChange(of: form.showsCustomDays) {
                    if let focused, focused != .customDays {
                        proxy.scrollTo(focused.rawValue, anchor: .center)
                    } else if form.showsCustomDays { proxy.scrollTo(PlannedFormField.customDays.rawValue) }
                }
                .onChange(of: form.focusToken) {
                    guard let field = form.focusField else { return }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(field.rawValue, anchor: .center) }
                    focused = field
                }
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(theme.foreground)
        .task { await model.pickers.load() }
    }

    // MARK: Fields

    private var fields: some View {
        VStack(alignment: .leading, spacing: 20) {
            field("plannedForm.nameRequired2", error: .name) {
                TextField(strings.t(.plannedFormNamePlaceholder), text: $form.name)
                    .textFieldStyle(.vision)
                    .focused($focused, equals: .name)
                    .onSubmit(save)
            }
            VisionResponsiveColumns(weights: [3, 2], minimumPageWidth: pairWidth, spacing: 12) {
                field("plannedForm.amountRequired2", error: .amount) {
                    TextField(form.amountPlaceholder, text: $form.amount)
                        .textFieldStyle(.vision)
                        .focused($focused, equals: .amount)
                        .onSubmit(save)
                }
                .frame(maxWidth: .infinity)
                field("plannedForm.currency") {
                    VisionSelect(
                        selection: $form.currency,
                        options: currencyOptions.map { code in VisionSelectOption(value: code, title: code.rawValue) },
                        accessibilityLabel: strings.t(.plannedFormCurrency), expands: true)
                }
                .frame(width: 110, alignment: .leading)
            }
            directionField
            field("plannedForm.dueDate", error: .dueDate) {
                VisionDateField(
                    day: form.dueDate, placeholder: strings.t(.plannedFormPickDate),
                    invalid: form.visibleErrorKey(.dueDate) != nil,
                    accessibilityName: strings.t(.plannedFormDueDate), settings: settings, strings: strings,
                    calendar: model.calendar
                ) { day in form.setDueDate(day) }
                .focused($focused, equals: .dueDate)
            }
            field("plannedForm.recipient") {
                RecipientPicker(pickers: pickers, value: form.recipientId, disabled: saving, strings: strings) { id in
                    form.recipientId = id
                }
            }
            field("plannedForm.category") {
                CategoryPicker(
                    pickers: pickers, value: form.categoryId, disabled: saving, payee: form.recipientId, strings: strings
                ) { id in
                    form.categoryId = id
                }
            }
            field("txPage.field.tags") {
                TagField(
                    pickers: pickers, selected: form.tags, label: strings.t(.txPageFieldTags), strings: strings
                ) { tags in form.tags = tags }
            }
            field("plannedForm.bankAccountRequired", error: .bank) {
                AccountPicker(
                    pickers: pickers, value: form.bankAccount, placeholder: strings.t(.plannedFormBankPlaceholder),
                    invalid: form.visibleErrorKey(.bank) != nil,
                    accessibilityName: strings.t(.plannedFormBankAccountRequired), strings: strings
                ) { name, id in form.pickAccount(name: name, id: id) }
                .focused($focused, equals: .bank)
            }
            VStack(alignment: .leading, spacing: 0) {
                switchGroup(
                    "plannedForm.loan", help: "plannedForm.loanDesc", isOn: $form.isLoan, disabled: false)
                    .id(NativeTextKey.plannedFormLoan)
                if form.isLoan { loanFields }
                VisionListDivider()
                switchGroup(
                    "plannedForm.recurring",
                    help: form.isLoan ? "plannedForm.loanRequiresRecurring" : "plannedForm.recurringDesc",
                    isOn: Binding(get: { form.effectiveRecurring }, set: { form.isRecurring = $0 }), disabled: form.isLoan)
                    .id(NativeTextKey.plannedFormRecurring)
                if form.showsRecurrenceFields { recurrenceFields }
            }
            .background(groupBackground)
            field("plannedForm.notes", error: .notes) {
                TextEditor(text: $form.notes)
                    .focused($focused, equals: .notes)
                    .visionTextEditor()
                    .overlay(alignment: .topLeading) {
                        if form.notes.isEmpty {
                            Text(strings.t(.plannedFormNotesPlaceholder2))
                                .font(VisionControlMetrics.fieldFont)
                                .foregroundStyle(theme.tertiaryLabel)
                                .padding(.horizontal, VisionControlMetrics.fieldHorizontalPadding)
                                .padding(.vertical, VisionControlMetrics.textAreaVerticalPadding)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel(strings.t(.plannedFormNotes))
            }
            field("plannedForm.link", error: .link) {
                TextField(strings.t(.plannedFormLinkPlaceholder), text: $form.url)
                    .focused($focused, equals: .link)
                    .textFieldStyle(.vision)
                    .onSubmit(save)
                helpText("plannedForm.linkDesc")
            }
        }
    }

    /// The six offered currencies, plus a stored one outside them so an edit still shows it.
    private var currencyOptions: [CurrencyCode] {
        let offered = PlannedPaymentFormModel.currencies
        return offered.contains(form.currency) ? offered : offered + [form.currency]
    }

    private var directionField: some View {
        field("plannedForm.direction") {
            VisionSegmentedControl(
                selection: Binding(get: { form.effectiveDirection }, set: { form.direction = $0 }),
                options: [
                    VisionSegmentOption(
                        value: PlannedDirection.expense, title: strings.t(PlannedDirection.expense.labelKey),
                        systemImage: "arrow.down.right"),
                    VisionSegmentOption(
                        value: PlannedDirection.income, title: strings.t(PlannedDirection.income.labelKey),
                        systemImage: "arrow.up.right"),
                ]
            )
            .fillingWidth()
            .accessibilityLabel(strings.t(.plannedFormDirection))
            .disabled(form.isLoan)
            helpText(form.directionHelpKey)
        }
    }

    private var loanFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let original = form.initial, let schedule = original.wire.loanSchedule, !schedule.isEmpty {
                DisclosureGroup(strings.t(.plannedFormSavedSchedule)) {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(schedule, id: \.installmentNumber) { entry in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(VisionFormat.appDate(entry.dueDate.description, format: settings.dateFormat))
                                    Spacer()
                                    MoneyText(amount: entry.paymentAmount, currency: original.currency,
                                        settings: settings, signed: false, colored: false)
                                }
                                Text(strings.t(.plannedFormScheduleDetail, [
                                    "principal": scheduleAmount(entry.principalAmount, original.currency),
                                    "interest": scheduleAmount(entry.interestAmount, original.currency),
                                    "balance": scheduleAmount(entry.remainingPrincipal, original.currency),
                                ]))
                                .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                            }
                            VisionListDivider()
                        }
                    }.padding(.top, 8)
                }
            }
            field("plannedForm.loanType") {
                VisionSelect(
                    selection: $form.loanType,
                    options: [
                        VisionSelectOption(
                            value: OpenAPI.PlannedLoanType.amortizing,
                            title: strings.t(.plannedFormLoanTypeAmortizing)),
                        VisionSelectOption(
                            value: OpenAPI.PlannedLoanType.fixedPrincipal,
                            title: strings.t(.plannedFormLoanTypeFixedPrincipal)),
                        VisionSelectOption(
                            value: OpenAPI.PlannedLoanType.interestOnly,
                            title: strings.t(.plannedFormLoanTypeInterestOnly)),
                    ],
                    accessibilityLabel: strings.t(.plannedFormLoanType), expands: true)
            }
            VisionResponsiveColumns(weights: [1, 1], minimumPageWidth: pairWidth, spacing: 12) {
                field("plannedForm.loanPrincipal", error: .loanPrincipal) {
                    TextField(form.currency.rawValue, text: $form.loanPrincipal)
                        .textFieldStyle(.vision)
                        .accessibilityLabel("\(strings.t(.plannedFormLoanPrincipal)) (\(form.currency.rawValue))")
                        .focused($focused, equals: .loanPrincipal)
                        .onSubmit(save)
                }
                field("plannedForm.loanRate", error: .loanRate) {
                    TextField("", text: $form.loanRate)
                        .textFieldStyle(.vision)
                        .accessibilityLabel(strings.t(.plannedFormLoanRate))
                        .focused($focused, equals: .loanRate)
                        .onSubmit(save)
                }
            }
            VisionResponsiveColumns(weights: [1, 1], minimumPageWidth: pairWidth, spacing: 12) {
                field("plannedForm.loanTermMonths", error: .loanTerm) {
                    TextField("", text: $form.loanTermMonths)
                        .textFieldStyle(.vision)
                        .accessibilityLabel(strings.t(.plannedFormLoanTermMonths))
                        .focused($focused, equals: .loanTerm)
                        .onSubmit(save)
                }
                field("plannedForm.loanPaymentDay", error: .loanPaymentDay) {
                    TextField(form.loanPaymentDayPlaceholder, text: $form.loanPaymentDay)
                        .textFieldStyle(.vision)
                        .accessibilityLabel(strings.t(.plannedFormLoanPaymentDay))
                        .focused($focused, equals: .loanPaymentDay)
                        .onSubmit(save)
                }
            }
            if let plan = form.loanPreview { loanPreview(plan) }
        }
        .padding(12)
    }

    /// The schedule the fields describe, before saving (UI audit #162).
    private func loanPreview(_ plan: LoanRepaymentSchedule.Plan) -> some View {
        let currency = form.currency
        return VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(.plannedFormPreview)).font(.visionCallout.weight(.medium))
            // Only an annuity pays the same each month; the other kinds' regular amount is the
            // principal or interest part alone, so they show the first real payment instead.
            let level = form.loanType == .amortizing
            Text(strings.t(level ? .plannedFormPreviewSummary : .plannedFormPreviewSummaryFirst, [
                "payment": previewAmount(
                    level ? plan.regularPaymentAmount : plan.schedule.first?.paymentAmount ?? 0, currency),
                "date": plan.firstDueDate.map { VisionFormat.appDate($0, format: settings.dateFormat) } ?? "—",
                "interest": previewAmount(plan.totalInterest, currency),
            ]))
            .monospacedDigit()
            Text(strings.t(.plannedFormPreviewNote)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            DisclosureGroup(strings.t(.plannedFormPreviewSchedule, ["n": String(plan.schedule.count)])) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(plan.schedule, id: \.number) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(VisionFormat.appDate(entry.dueDate, format: settings.dateFormat))
                                Spacer()
                                Text(previewAmount(entry.paymentAmount, currency)).monospacedDigit()
                            }
                            Text(strings.t(.plannedFormScheduleDetail, [
                                "principal": previewAmount(entry.principalAmount, currency),
                                "interest": previewAmount(entry.interestAmount, currency),
                                "balance": previewAmount(entry.remainingPrincipal, currency),
                            ]))
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        }
                        VisionListDivider()
                    }
                }.padding(.top, 8)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: VisionControlMetrics.radius, style: .continuous)
                .fill(theme.foreground.opacity(0.04)))
        .accessibilityElement(children: .contain)
    }

    private func previewAmount(_ amount: Double, _ currency: CurrencyCode) -> String {
        // The calculator's figures are already rounded to cents; the text form keeps them exact.
        scheduleAmount(Decimal(string: JavaScriptNumberText.string(amount)) ?? 0, currency)
    }

    private func scheduleAmount(_ amount: Decimal, _ currency: CurrencyCode) -> String {
        MoneyText.text(amount, currency: currency, settings: settings, signed: false)
    }

    private var recurrenceFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("plannedForm.frequency") {
                VisionSelect(
                    selection: $form.frequency,
                    options: PlannedPaymentFormModel.frequencies.map { frequency in
                        VisionSelectOption(
                            value: frequency, title: strings.t("plannedForm.freq.\(frequency.rawValue)"))
                    },
                    accessibilityLabel: strings.t(.plannedFormFrequency), expands: true)
            }
            if form.showsCustomDays {
                field("plannedForm.repeatEvery", error: .customDays) {
                    TextField(strings.t(.plannedFormCustomDaysPlaceholder), text: $form.customDays)
                        .textFieldStyle(.vision)
                        .focused($focused, equals: .customDays)
                        .onSubmit(save)
                }
            }
            VisionResponsiveColumns(weights: [1, 1], minimumPageWidth: pairWidth, spacing: 12) {
                field("plannedForm.endDate") {
                    VisionDateField(
                        day: form.endDate, placeholder: strings.t(.plannedFormFreqNone), allowClear: true,
                        clearLabel: strings.t(.commonClear), accessibilityName: strings.t(.plannedFormEndDate),
                        settings: settings, strings: strings,
                        calendar: model.calendar
                    ) { day in form.endDate = day }
                }
                field("plannedForm.maxOccurrences", error: .maxOccurrences) {
                    TextField(strings.t(.plannedFormNoLimit), text: $form.maxOccurrences)
                        .focused($focused, equals: .maxOccurrences)
                        .textFieldStyle(.vision)
                        .accessibilityLabel(strings.t(.plannedFormMaxOccurrences))
                        .onSubmit(save)
                }
            }
            Text(strings.t(.plannedFormLimitsHint))
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
            if let dates = form.upcomingDates {
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings.t(.plannedFormUpcomingDates)).font(.visionCallout.weight(.medium))
                    Text(dates.isEmpty ? strings.t(.plannedFormNoDates)
                        : dates.map { $0.text(format: settings.dateFormat) }.joined(separator: " · "))
                        .font(.visionFootnote.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(12)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Text(strings.t(form.hintKey))
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.updatesFrequently)
            Button(strings.t(.commonCancel)) {
                form.resetErrors()
                model.dismissEditor()
            }
            .buttonStyle(.visionOutline)
            .keyboardShortcut(.cancelAction)
            Button(action: save) {
                HStack(spacing: 6) {
                    if saving {
                        ProgressView().controlSize(.small)
                    }
                    Text(strings.t(form.submitKey))
                }
            }
            .buttonStyle(.visionPrimary)
            .keyboardShortcut(.defaultAction)
            .disabled(saving || form.firstInvalidField != nil)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private func save() {
        Task { await model.saveEditor(strings: strings) }
    }

    // MARK: Pieces

    private var groupBackground: some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
            .fill(theme.foreground.opacity(0.04))
    }

    private func field<Content: View>(
        _ labelKey: String, error: PlannedFormField? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(labelKey == NativeTextKey.plannedFormLoanPrincipal.rawValue
                ? "\(strings.t(labelKey)) (\(form.currency.rawValue))" : strings.t(labelKey))
                .font(.visionCallout.weight(.medium))
                .foregroundStyle(theme.foreground)
            content()
            if let error, let key = form.visibleErrorKey(error)
                ?? (form.isDirty && form.firstInvalidField == error ? form.errorKey(error) : nil) {
                Text(strings.t(key))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.destructive)
            }
        }
        .id(error?.rawValue ?? labelKey)
    }

    private func helpText(_ key: String) -> some View {
        Text(strings.t(key))
            .font(.visionFootnote)
            .foregroundStyle(theme.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func switchGroup(_ labelKey: String, help: String, isOn: Binding<Bool>, disabled: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(strings.t(labelKey))
                    .font(.visionBody.weight(.medium))
                helpText(help)
            }
            Spacer(minLength: 0)
            Toggle(strings.t(labelKey), isOn: isOn)
                .labelsHidden()
                .toggleStyle(.visionSwitchLabelless)
                .accessibilityHint(strings.t(help))
                .disabled(disabled)
        }
        .padding(12)
    }
}
