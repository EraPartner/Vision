import SwiftUI
import VisionNativeCore

/// `SplitTransactionDialog` as a sheet: the total, what the transaction is already split
/// into, the Equal split / Others pay all / Custom amounts control with its summary, a card
/// per person (payee, amount owed for custom, note, remove), Add person, and Split. Return
/// in a field splits; Escape or Cancel closes.
struct TransactionSplitSheet: View {
    let model: TransactionsModel
    let form: SplitDialogModel
    let shell: NativeShellModel
    /// The panel takes the content's height (`.fitContent`, which scrolls the whole panel when
    /// needed); otherwise it has a fixed height and only the people list scrolls between the
    /// pinned header and footer.
    var fitsContent = false
    @Environment(\.visionTheme) private var theme

    /// The people should fit without scrolling: up to this many rows the panel sizes to them.
    static let fittingEntryLimit = 3

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var format: NumberFormat { settings.numberFormat }

    var body: some View {
        VStack(spacing: 0) {
            VisionDialogHeader(
                title: strings.t(.splitDialogButtonTitle),
                closeLabel: strings.t(.commonClose), onClose: { model.dismissSplit() })
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 4)
            Text(verbatim: [
                form.row.recipient(model.labels), form.row.accountLabel(model.accountNames),
                VisionFormat.appDate(form.row.date, format: settings.dateFormat),
            ].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.visionCallout)
                .foregroundStyle(theme.secondaryLabel)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 4)
            Text(strings.t(.splitDialogTotal, ["amount": money(form.absoluteAmount)]))
                .font(.visionTitle3.monospacedDigit())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 8)
            Divider()
            if fitsContent {
                content
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
            } else {
                ScrollView {
                    content
                        .padding(.horizontal, 24)
                        .padding(.vertical, 16)
                }
            }
            Divider()
            if form.validEntries.isEmpty || form.hasNonPositiveShare(format: format) {
                Text(strings.t(form.validEntries.isEmpty ? .splitDialogSelectPerson : .splitDialogPositiveShares))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .padding(.horizontal, 24)
                    .padding(.top, 10)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: fitsContent ? nil : .infinity)
        .foregroundStyle(theme.foreground)
        .task { await form.load() }
        .task { await model.pickers.load() }
    }

    private func money(_ amount: Decimal) -> String {
        // A whole-number display preference must not hide a remainder cent before saving.
        MoneyTextCache.shared.text(
            amount, currency: form.currency, locale: settings.numberFormat.locale,
            fractionDigits: max(2, settings.showDecimalPlaces), signed: false)
    }

    // MARK: Content

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !form.isLoadingExisting {
                existingNote
                if form.exceedsTotal(format: format) {
                    note(
                        strings.t(.splitDialogExceedsTotal, ["remaining": money(form.remainingCapacity)]),
                        symbol: "exclamationmark.triangle", tint: theme.destructive)
                }
            } else if form.existingFailed {
                OwesErrorCard(strings: strings) { await form.load() }
            }
            VisionSegmentedControl(
                selection: Binding(get: { form.splitType }, set: { form.setSplitType($0) }),
                options: SplitType.allCases.map { type in
                    VisionSegmentOption(value: type, title: strings.t(type.labelKey))
                }
            )
            .accessibilityLabel(strings.t(.splitDialogSplitType))
            summary
            ForEach(Array(form.entries.enumerated()), id: \.element.id) { index, entry in
                card(entry, number: index + 1)
            }
            Button {
                form.addEntry()
            } label: {
                Label(strings.t(.splitDialogAddPerson), systemImage: "plus")
            }
            .buttonStyle(.vision(.outline, size: .sm))
            if form.splitType == .custom && !form.validEntries.isEmpty {
                let allocated = form.customTotal(format: format)
                Text(
                    strings.t(
                        "splitDialog.othersOwe",
                        ["x": money(allocated), "total": money(form.absoluteAmount)])
                )
                .font(.visionCallout)
                .foregroundStyle(theme.secondaryLabel)
                if !form.isLoadingExisting && !form.hasNonPositiveShare(format: format) && !form.exceedsTotal(format: format) {
                    Text(strings.t(.splitDialogRemainingAfter, ["amount": money(form.remainingCapacity - allocated)]))
                        .font(.headline.monospacedDigit())
                }
            }
        }
    }

    /// Already split into …, or not split yet.
    private var existingNote: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(
                form.existing.isEmpty
                    ? strings.t(.splitDialogNotSplitYet) : strings.tc("splitDialog.alreadySplit", form.existing.count))
            if !form.existingRecipientNames.isEmpty {
                Text(strings.t(.splitDialogExistingRecipients, ["recipients": form.existingRecipientNames]))
                    .foregroundStyle(theme.secondaryLabel)
            }
            ForEach(form.existing, id: \.id) { split in
                Text(
                    strings.t(
                        "splitDialog.existingSplitLine",
                        [
                            "recipient": split.recipientName.flatMap { $0.isEmpty ? nil : $0 }
                                ?? strings.t(.txPageFieldUnknown),
                            "amount": money(split.amount),
                        ])
                )
                .foregroundStyle(theme.secondaryLabel)
            }
        }
        .font(.visionCallout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.control).fill(theme.muted))
    }

    private func note(_ text: String, symbol: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.visionCallout)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.control).fill(tint.opacity(0.08)))
    }

    @ViewBuilder
    private var summary: some View {
        if form.splitType == .equal && !form.validEntries.isEmpty {
            Group {
                if let share = form.uniformEqualShare {
                    Text(strings.t(.splitDialogEachPays, ["amount": money(share), "n": String(form.totalPeople)]))
                } else {
                    Text(strings.t(
                        .splitDialogOthersOwe,
                        ["x": money(form.newSplitTotal(format: format)), "total": money(form.absoluteAmount)]))
                }
            }
            .font(.visionCallout)
            .foregroundStyle(theme.secondaryLabel)
        }
        if form.splitType == .full && !form.validEntries.isEmpty {
            Text(
                strings.tc(
                    "splitDialog.othersPayAllSummary", form.validEntries.count, ["amount": money(form.absoluteAmount)])
            )
            .font(.visionCallout)
            .foregroundStyle(theme.secondaryLabel)
        }
    }

    private func card(_ entry: SplitEntry, number: Int) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number, format: .number)
                .font(.visionFootnote.weight(.semibold).monospacedDigit())
                .foregroundStyle(theme.secondaryLabel)
                .frame(width: 26, height: 26)
                .background(theme.foreground.opacity(0.06), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                RecipientPicker(pickers: model.pickers, value: entry.recipientId, strings: strings) { id in
                    form.setRecipient(entry.id, to: id)
                }
                .accessibilityLabel("\(strings.t(.recipientsPageColRecipient)) \(number)")
                if let share = form.automaticShare(for: entry.id) {
                    Text(strings.t(.splitDialogOwes, ["amount": money(share)]))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
                if form.splitType == .custom {
                    TextField(
                        strings.t(.splitDialogAmountOwed),
                        text: Binding(get: { entry.amount }, set: { form.setAmount(entry.id, to: $0) })
                    )
                    .textFieldStyle(.vision)
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .onSubmit(submit)
                    .accessibilityLabel("\(strings.t(.splitDialogAmountOwed)) \(number)")
                }
                TextField(
                    strings.t(.splitDialogNoteOptional),
                    text: Binding(get: { entry.note }, set: { form.setNote(entry.id, to: $0) })
                )
                .textFieldStyle(.vision)
                .onSubmit(submit)
                .accessibilityLabel("\(strings.t(.splitDialogNoteOptional)) \(number)")
            }
            if form.entries.count > 1 {
                Button {
                    form.removeEntry(entry.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.vision(.ghost, size: .iconSm))
                .foregroundStyle(theme.secondaryLabel)
                .help(strings.t(.ariaRemoveEntry))
                .accessibilityLabel("\(strings.t(.ariaRemoveEntry)) \(number)")
            } else {
                Image(systemName: "trash")
                    .frame(width: 28)
                    .hidden()
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .fill(theme.foreground.opacity(0.04)))
    }

    // MARK: Footer

    private var footer: some View {
        VisionDialogFooter {
            Button(strings.t(.commonCancel)) {
                model.dismissSplit()
            }
            .buttonStyle(.visionOutline)
            .keyboardShortcut(.cancelAction)
            Button(action: submit) {
                HStack(spacing: 6) {
                    if form.isPending {
                        ProgressView().controlSize(.small)
                    }
                    Text(strings.t(form.isPending ? "splitDialog.splitting" : "splitDialog.split"))
                }
            }
            .buttonStyle(.visionPrimary)
            .keyboardShortcut(.defaultAction)
            .disabled(!form.canSubmit(format: format))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private func submit() {
        EventTask.start { await model.submitSplit() }
    }
}
