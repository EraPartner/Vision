import SwiftUI
import VisionNativeCore

/// `LinkTransactionDialog` (apps/frontend/src/features/planned/LinkTransactionDialog.tsx):
/// Mark {name} as paid. The filters refetch the candidates (debounced); the search and the
/// amount match filter them locally; a chosen row shows the date the payment is recorded on.
struct PlannedLinkSheet: View {
    let model: PlannedPaymentsModel
    @Bindable var link: PlannedLinkModel
    let shell: NativeShellModel
    @FocusState private var toleranceFocused: Bool
    @State private var filtersOpen = false
    @Environment(\.visionTheme) var theme

    init(model: PlannedPaymentsModel, link: PlannedLinkModel, shell: NativeShellModel) {
        self.model = model
        _link = Bindable(wrappedValue: link)
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var calendar: Calendar { model.calendar }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField(strings.t(.plannedPageLinkSearchPlaceholder), text: $link.search)
                        .textFieldStyle(.vision)
                        .accessibilityLabel(strings.t(.plannedPageLinkSearchPlaceholder))
                    DisclosureGroup(strings.t(.plannedPageLinkFilters), isExpanded: $filtersOpen) {
                        filters.padding(.top, 8)
                    }
                    if !filtersOpen {
                        let query = link.filters
                        let details = [
                            query.bankAccount, query.recipientName,
                            query.startDate.isEmpty ? "" : strings.t(.importPageStartDate) + " "
                                + VisionFormat.appDate(query.startDate, format: settings.dateFormat),
                            query.endDate.isEmpty ? "" : strings.t(.importPageEndDate) + " "
                                + VisionFormat.appDate(query.endDate, format: settings.dateFormat),
                            query.matchAmount ? strings.t(.plannedPageLinkMatchAmount) + " ±"
                                + VisionFormat.plain(query.amountTolerancePct) + "%" : "",
                            query.active ? strings.t(.plannedPageLinkActiveOnly) : "",
                            query.uncategorised ? strings.t(.plannedPageLinkUncategorised) : ""
                        ].filter { !$0.isEmpty }
                        Text(details.joined(separator: " · ")).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    }
                    if link.filters.matchAmount {
                        Text(strings.t(.plannedPageLinkRangeHint, [
                            "amount": BalancePrivacy.amount(
                                VisionFormat.decimal(
                                    link.amountTolerance, fractionDigits: 2, locale: settings.numberFormat.locale))
                        ]))
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    }
                    candidates
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
            if link.selectedTransaction == nil && !link.visibleCandidates.isEmpty {
                Text(strings.t(.plannedLinkChooseMatch))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .padding(.horizontal, 24)
            }
            if let selected = link.selectedTransaction {
                Divider()
                VisionResponsiveColumns(weights: [1, 1], minimumPageWidth: 480, spacing: 16, loneChildSpans: false) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(link.payment.name).font(.visionCallout.weight(.medium))
                        if let currency = link.payment.wire.currency {
                            MoneyText(amount: link.payment.amount, currency: currency, settings: settings)
                        } else {
                            unknownAmount(link.payment.amount)
                        }
                        if let account = link.payment.wire.bankAccount, !account.isEmpty {
                            Text(account).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        }
                        if !link.payment.dueDate.isEmpty {
                            Text(strings.t(.plannedPageLinkDueOn, [
                                "date": VisionFormat.appDate(link.payment.dueDate, format: settings.dateFormat)
                            ])).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        }
                    }.accessibilityElement(children: .combine)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(PlannedLinkModel.title(selected, strings: strings)).font(.visionCallout.weight(.medium))
                        candidateAmount(selected)
                        if let account = selected.bankAccount, !account.isEmpty {
                            Text(account).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        }
                        Text(strings.t(.plannedPageLinkRecordedOn, ["date": recordedDate(selected)]))
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    }.accessibilityElement(children: .combine)
                }
                .padding(.horizontal, 24).padding(.vertical, 12)
                let reasons = matchingFields(selected)
                if !reasons.isEmpty {
                    Text(reasons.joined(separator: " · "))
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        .padding(.horizontal, 24).padding(.bottom, 10)
                }
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(theme.foreground)
        .task { await link.resolveCluster() }
        .task(id: link.filters.requestKey) {
            try? await Task.sleep(for: PlannedLinkModel.debounce)
            guard !Task.isCancelled else { return }
            await link.load()
        }
    }

    @ViewBuilder private func candidateAmount(_ transaction: OpenAPI.Transaction) -> some View {
        if let currency = transaction.currency {
            VStack(alignment: .trailing, spacing: 2) {
                MoneyText(amount: transaction.amount, currency: currency, settings: settings)
                if let expected = link.payment.wire.currency, currency != expected {
                    Text(strings.t(.plannedPageLinkOtherCurrency)).font(.visionCaption).foregroundStyle(theme.warning)
                }
            }
        } else {
            unknownAmount(transaction.amount)
        }
    }

    private func unknownAmount(_ amount: Decimal) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(
                BalancePrivacy.amount(
                    VisionFormat.decimal(amount, fractionDigits: 2, locale: settings.numberFormat.locale))
            )
                .monospacedDigit()
            Text(strings.t(.plannedPageLinkUnknownCurrency)).font(.visionCaption).foregroundStyle(theme.warning)
        }
    }

    private func matchingFields(_ transaction: OpenAPI.Transaction) -> [String] {
        let expected = link.payment.wire
        var fields: [String] = []
        if let currency = expected.currency, transaction.currency == currency, transaction.amount == expected.amount {
            fields.append(strings.t(.plannedPageLinkSameAmount))
        }
        if let account = expected.accountId, transaction.accountId == account {
            fields.append(strings.t(.plannedPageLinkSameAccount))
        }
        if let recipient = expected.recipientId, transaction.recipientId == recipient {
            fields.append(strings.t(.plannedPageLinkSameRecipient))
        }
        if transaction.transactionDate == expected.plannedDate {
            fields.append(strings.t(.plannedPageLinkSameDate))
        }
        return fields
    }

    // MARK: Header

    private var header: some View {
        VisionDialogHeader(
            title: strings.t(.plannedPageLinkTitle, ["name": link.payment.name]), description: description,
            closeLabel: strings.t(.commonClose), onClose: { model.dismissLinkDialog() })
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 4)
    }

    /// The intro, then "Due on {date}." when the payment has a due date.
    private var description: String {
        let intro = strings.t(.plannedPageLinkIntro)
        guard !link.payment.dueDate.isEmpty else { return intro }
        let due = strings.t(
            "plannedPage.link.dueOn",
            ["date": VisionFormat.appDate(link.payment.dueDate, format: settings.dateFormat)])
        return "\(intro) \(due)."
    }

    // MARK: Filters

    private var filters: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                labeled("importPage.startDate") {
                    VisionDateField(
                        day: link.day(link.filters.startDate, calendar: calendar),
                        placeholder: strings.t(.plannedPageLinkPickDate), allowClear: true,
                        clearLabel: strings.t(.commonClear), settings: settings, strings: strings, calendar: calendar
                    ) { day in link.setStartDate(day) }
                }
                labeled("importPage.endDate") {
                    VisionDateField(
                        day: link.day(link.filters.endDate, calendar: calendar),
                        placeholder: strings.t(.plannedPageLinkPickDate), allowClear: true,
                        clearLabel: strings.t(.commonClear), settings: settings, strings: strings, calendar: calendar
                    ) { day in link.setEndDate(day) }
                }
            }
            HStack(alignment: .top, spacing: 12) {
                labeled("importPage.bankAccount") {
                    TextField(
                        strings.t(.importPageBankAccount),
                        text: Binding(get: { link.filters.bankAccount }, set: { link.setBankAccount($0) })
                    )
                    .textFieldStyle(.vision)
                }
                labeled("recipientsPage.col.recipient") {
                    TextField(
                        strings.t(.recipientsPageSearch),
                        text: Binding(get: { link.filters.recipientName }, set: { link.setRecipientName($0) })
                    )
                    .textFieldStyle(.vision)
                    if link.includesLinked {
                        Text(strings.t(.plannedPageLinkIncludesLinked))
                            .font(.visionFootnote)
                            .foregroundStyle(theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            FlowLayout(spacing: 14) {
                Toggle(
                    strings.t(.plannedPageLinkUncategorised),
                    isOn: Binding(get: { link.filters.uncategorised }, set: { link.setUncategorised($0) }))
                Toggle(
                    strings.t(.plannedPageLinkActiveOnly),
                    isOn: Binding(get: { link.filters.active }, set: { link.setActiveOnly($0) }))
                HStack(spacing: 6) {
                    Toggle(
                        strings.t(.plannedPageLinkMatchAmount),
                        isOn: Binding(get: { link.filters.matchAmount }, set: { link.setMatchAmount($0) }))
                    TextField(
                        "", text: Binding(get: { link.toleranceInput }, set: { link.setToleranceInput($0) })
                    )
                    .textFieldStyle(.vision)
                    .frame(width: 52)
                    .multilineTextAlignment(.trailing)
                    .focused($toleranceFocused)
                    .disabled(!link.filters.matchAmount)
                    .accessibilityLabel(strings.t(.importPageToleranceAriaLabel))
                    .onSubmit { link.commitTolerance() }
                    .onChange(of: toleranceFocused) { _, focused in
                        if !focused { link.commitTolerance() }
                    }
                    Text(verbatim: "%")
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
            .toggleStyle(.visionCheckbox)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .fill(theme.foreground.opacity(0.04)))
    }

    // MARK: Candidates

    private var candidates: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.t(.plannedPageLinkCandidates))
                .font(.visionCaption.weight(.semibold))
                .foregroundStyle(theme.secondaryLabel)
                .accessibilityAddTraits(.isHeader)
            let suggested = Set(model.suggestions
                .filter { $0.planned?.id == link.payment.id }
                .flatMap { $0.candidates ?? [] }
                .compactMap(\.id))
            let visible = link.visibleCandidates
            let rows = visible.filter { suggested.contains($0.id) } + visible.filter { !suggested.contains($0.id) }
            if link.isLoading {
                placeholder("plannedPage.link.loading")
            } else if let error = link.loadError {
                HStack(spacing: 12) {
                    Text(error).foregroundStyle(theme.destructive)
                    Button(strings.t(.commonRetry)) {
                        Task { await link.load() }  // lint:allow fire-and-forget-task one read, ends by itself
                    }
                    .buttonStyle(.visionOutline)
                }
            } else if rows.isEmpty {
                placeholder("plannedPage.link.empty")
            } else {
                List(
                    selection: Binding(
                        get: { link.selectedTransactionId },
                        set: { id in
                            if let id { link.select(id) }
                        })
                ) {
                    ForEach(rows, id: \.id) { transaction in
                        candidateRow(transaction, suggested: suggested.contains(transaction.id))
                            .tag(transaction.id)
                    }
                }
                .listStyle(.bordered)
                .frame(height: min(256, CGFloat(rows.count) * 46 + 8))
                .accessibilityLabel(strings.t(.plannedPageLinkCandidates))
            }
            if link.isLimited && !link.isLoading {
                Text(strings.t(.plannedPageLinkLimited, ["count": String(PlannedLinkModel.candidateLimit)]))
                    .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            }
        }
    }

    private func candidateRow(_ transaction: OpenAPI.Transaction, suggested: Bool) -> some View {
        let isSelected = transaction.id == link.selectedTransactionId
        return HStack(spacing: 12) {
            Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                .foregroundStyle(isSelected ? Color.primary : theme.tertiaryLabel)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(PlannedLinkModel.title(transaction, strings: strings))
                        .fontWeight(.medium).lineLimit(1).truncationMode(.tail)
                    if suggested {
                        VisionBadge(text: strings.t(.plannedLikelyMatch), tone: .secondary, small: true)
                    }
                }
                let detail = PlannedLinkModel.detail(transaction, format: settings.dateFormat)
                if !detail.isEmpty {
                    Text(detail)
                        .font(.visionFootnote)
                        .foregroundStyle(isSelected ? Color.primary : theme.secondaryLabel)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 8)
            Group {
                if isSelected, let currency = transaction.currency {
                    // Inherit the system selection foreground while preserving the explicit sign.
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(MoneyText.text(transaction.amount, currency: currency, settings: settings, signed: true))
                            .monospacedDigit()
                        if let expected = link.payment.wire.currency, currency != expected {
                            Text(strings.t(.plannedPageLinkOtherCurrency)).font(.visionCaption)
                        }
                    }
                } else {
                    candidateAmount(transaction)
                }
            }
            .fontWeight(.semibold)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func placeholder(_ key: String) -> some View {
        Text(strings.t(key))
            .foregroundStyle(theme.secondaryLabel)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                    .strokeBorder(theme.border.opacity(0.6), lineWidth: 1))
    }

    private func recordedDate(_ transaction: OpenAPI.Transaction) -> String {
        VisionFormat.appDate(transaction.transactionDate, format: settings.dateFormat)
    }

    // MARK: Footer

    private var footer: some View {
        VisionDialogFooter {
            Button(strings.t(.commonCancel)) {
                model.dismissLinkDialog()
            }
            .buttonStyle(.visionOutline)
            .keyboardShortcut(.cancelAction)
            Button {
                Task { await model.executeLink(strings: strings) }
            } label: {
                HStack(spacing: 6) {
                    if link.isExecuting {
                        ProgressView().controlSize(.small)
                    }
                    Text(strings.t(.plannedPageLinkLinkAndExecute))
                }
            }
            .buttonStyle(.visionPrimary)
            .keyboardShortcut(.defaultAction)
            .disabled(!link.canExecute || model.actionLoading)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    // MARK: Pieces

    private func labeled<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(key))
                .font(.visionCallout.weight(.medium))
                .foregroundStyle(theme.foreground)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
