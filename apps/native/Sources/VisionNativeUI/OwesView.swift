public import SwiftUI
public import VisionNativeCore

/// `/owes` (apps/frontend/src/pages/OwesPage.tsx) in SwiftUI: the total outstanding and the
/// people who owe you; a person opens their detail (`RecipientOwesDetail`) with Back, Export
/// CSV in the ••• menu, Settle all, the open splits with Record payment and the row menu
/// (Mark as settled, Delete split), and the Recent transactions table. Confirms are alerts;
/// Record payment is a dialog. Both present from this view, not from the detail inside the
/// scrolling page, so they centre over the screen.
public struct OwesView: View, Sendable {
    private let model: OwesModel
    private let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    public init(model: OwesModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    private var symbol: String {
        NavigationRegistry.matchItem(path: TransactionsScreen.owesPath)?.symbol ?? "dollarsign.circle"
    }

    public var body: some View {
        AdminPage {
            if let person = model.person {
                OwesPersonDetail(model: model, person: person, shell: shell)
            } else {
                summary
            }
        }
        .task { await model.appear() }
        .onDisappear { model.disappear() }
        .overlay(alignment: .bottom) {
            ActionNotice(
                notice: model.notice, strings: strings, actionTitle: nil, duration: OwesModel.noticeDuration,
                action: {}, clear: { model.clearNotice($0) }, bindsUndoShortcut: false)
        }
        .visionDialog(
            isPresented: Binding(
                get: { model.payment != nil },
                set: { presented in
                    if !presented { model.closePayment() }
                }),
            metrics: .init(maxWidth: nil, padding: 0, spacing: 0)
        ) {
            OwesPaymentSheet(model: model, shell: shell)
                .environment(\.visionTheme, theme)
                .environment(\.colorScheme, theme.colorScheme)
        }
        // `useConfirmDialog`. The buttons decide; the binding only reads.
        .visionAlert(
            title: model.confirmationText()?.title ?? "",
            message: model.confirmationText()?.message,
            isPresented: Binding(get: { model.confirmation != nil }, set: { _ in })
        ) {
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelConfirmation() }
            VisionDialogAction(model.confirmationText()?.action ?? "", role: confirmRole) {
                EventTask.start { await model.confirm() }
            }
        }
    }

    private var confirmRole: VisionDialogActionRole? {
        if case .deleteSplit? = model.confirmation { return .destructive }
        return nil
    }

    // MARK: Summary

    @ViewBuilder
    private var summary: some View {
        VisionPageHeader(title: strings.t(.owesPageTitle), subtitle: strings.t(.owesPageSubtitle), symbol: symbol)
        if model.isLoadingSummary {
            AdminCard {
                VStack(alignment: .leading, spacing: 10) {
                    SkeletonBar(width: nil, height: 64)
                    ForEach(0..<3, id: \.self) { _ in
                        SkeletonBar(width: nil, height: 56)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(strings.t(.commonLoading))
        } else {
            if model.summaryError != nil {
                OwesErrorCard(strings: strings) { await model.loadSummary(force: true) }
            }
            if model.showsTotalCard {
                AdminCard(padding: VisionPageLayout.padding) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(strings.t(.owesPageTotalOutstanding))
                                .visionFigureLabel()
                            let splitCount = (model.summary ?? []).reduce(0) { $0 + $1.splitCount }
                            let splitLabel = strings.t(splitCount == 1 ? .owesPageSplit : .owesPageSplits, ["n": String(splitCount)])
                            // The detail stays below the label in weight and size.
                            Text(model.peopleLabel() + " · " + splitLabel)
                                .font(.visionFootnote)
                                .foregroundStyle(theme.secondaryLabel)
                            if model.unconvertedCount > 0 {
                                Text(strings.tc("owesPage.fxUnavailable", model.unconvertedCount))
                                    .font(.visionFootnote)
                                    .foregroundStyle(theme.warning)
                            }
                        }
                        Spacer()
                        MoneyText(
                            amount: model.totalOutstanding, currency: model.defaultCurrency, settings: settings,
                            signed: false, colored: false, display: .largeTitle
                        )
                        .padding(.trailing, 16)
                    }
                }
            }
            let items = model.summary ?? []
            if items.isEmpty && model.summaryError == nil {
                AdminCard {
                    VisionEmptyState(
                        symbol: "person.2", title: strings.t(.owesPageNoDebts),
                        description: strings.t(.owesPageSplitToTrack)
                    ) {
                        EmptyView()
                    }
                }
            } else if !items.isEmpty {
                AdminCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.recipientId) { index, item in
                            if index > 0 { Divider().opacity(0.5) }
                            personRow(item)
                        }
                    }
                }
            }
        }
    }

    /// `ListRow` with a subtitle grid: the counts on the left and a short `h-1 w-24` progress bar
    /// beside them, then the remaining amount (`w-36`, `type-headline`) and the chevron.
    private func personRow(_ item: OpenAPI.SplitOwed) -> some View {
        Button {
            EventTask.start { await model.open(item) }
        } label: {
            HStack(spacing: 12) {
                PayeeMonogram(name: item.recipientName)
                VStack(alignment: .leading, spacing: 0) {
                    Text(item.recipientName)
                        .lineLimit(1)
                    // The counts keep their full line; in a narrow row the progress moves below
                    // them instead of truncating them (#17).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 16) {
                            personSubtitle(item).frame(maxWidth: .infinity, alignment: .leading)
                            personProgress(item)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            personSubtitle(item)
                            personProgress(item)
                        }
                    }
                }
                // Fills the row, so every person's monogram and name start at the same x; a
                // content-sized column centred each row on its own width.
                .frame(maxWidth: .infinity, alignment: .leading)
                MoneyText(
                    amount: item.remaining, currency: model.defaultCurrency, settings: settings, signed: false,
                    colored: false
                )
                .font(.headline)
                .frame(minWidth: Self.amountWidth, alignment: .trailing)
                Image(systemName: "chevron.right")
                    .frame(width: 12)
                    .imageScale(.small)
                    .foregroundStyle(theme.tertiaryLabel)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func personSubtitle(_ item: OpenAPI.SplitOwed) -> some View {
        // Wraps to a second line rather than cutting off the paid and total amounts.
        Text(model.personSubtitle(item))
            .font(.visionFootnote)
            .foregroundStyle(theme.secondaryLabel)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func personProgress(_ item: OpenAPI.SplitOwed) -> some View {
        if item.totalOwed > 0 {
            let fraction = OwesModel.progress(paid: item.totalPaid, of: item.totalOwed)
            let percent = VisionFormat.percent(
                Decimal(fraction) * 100, digits: 1, locale: settings.numberFormat.locale)
            VStack(alignment: .trailing, spacing: 4) {
                Text(percent).font(.visionCaption).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                ProgressView(value: fraction)
                    .progressViewStyle(.vision(height: Self.progressHeight))
                    .frame(width: Self.progressWidth)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(strings.t(.owesPageRepaymentProgress, ["recipient": item.recipientName]))
            .accessibilityValue(percent)
        }
    }

    /// `h-1`.
    static let progressHeight: CGFloat = 4
    /// `w-24`.
    static let progressWidth: CGFloat = 96
    /// `w-36`.
    static let amountWidth: CGFloat = 144
}

/// `PageError`: `common.loadFailedRetry` with Retry.
struct OwesErrorCard: View {
    let strings: any Localizing
    let retry: @MainActor () async -> Void
    @Environment(\.visionTheme) private var theme

    var body: some View {
        AdminCard {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(theme.destructive)
                    .accessibilityHidden(true)
                Text(strings.t(.commonLoadFailedRetry))
                Spacer()
                Button(strings.t(.commonRetry)) { EventTask.start { await retry() } }
                    .buttonStyle(.visionOutline)
                    .controlSize(.small)
            }
        }
    }
}

/// `RecipientOwesDetail`.
struct OwesPersonDetail: View {
    let model: OwesModel
    let person: OwesPerson
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var items: [OpenAPI.SplitOwedDetail] { model.splits ?? [] }

    /// `HandCoins`, the screen icon.
    static var symbol: String {
        NavigationRegistry.matchItem(path: TransactionsScreen.owesPath)?.symbol ?? "dollarsign.circle"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                model.back()
            } label: {
                Label(strings.t(.commonBack), systemImage: "chevron.left")
            }
            .buttonStyle(.vision(.ghost, size: .sm))
            VisionPageHeader(
                title: person.name, subtitle: strings.t(.owesPageOutstandingSplits), symbol: Self.symbol
            ) {
                HStack(spacing: 8) {
                    Menu {
                        Button {
                            EventTask.start { await model.exportCsv() }
                        } label: {
                            Label(
                                strings.t(model.isExporting ? "owesPage.export.loading" : "owesPage.export.button"),
                                systemImage: "arrow.down.doc")
                        }
                        .disabled(items.isEmpty || model.isExporting)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .visionMoreActionsMenu()
                    .help(strings.t(.owesPageMenu))
                    .accessibilityLabel(strings.t(.owesPageMenu))
                    Button(strings.t(model.isSettlingAll ? "owesPage.settleAll.loading" : "owesPage.settleAll.button")) {
                        model.requestSettleAll()
                    }
                    .buttonStyle(.visionOutline)
                    .disabled(items.isEmpty || model.isSettlingAll)
                }
            }
            content
        }
        .task(id: person.id) { await model.loadSplits() }
    }

    @ViewBuilder
    private var content: some View {
        if model.splitsError != nil && model.splits == nil {
            OwesErrorCard(strings: strings) { await model.loadSplits(force: true) }
        } else if model.isLoadingSplits {
            AdminCard {
                VStack(spacing: 10) {
                    ForEach(0..<3, id: \.self) { _ in
                        SkeletonBar(width: nil, height: 64)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(strings.t(.commonLoading))
        } else {
            if model.splitsError != nil {
                OwesErrorCard(strings: strings) { await model.loadSplits(force: true) }
            }
            if items.isEmpty {
                AdminCard {
                    VisionEmptyState(symbol: "checkmark", title: strings.t(.owesPageAllSettled)) {
                        EmptyView()
                    }
                }
            } else {
                AdminCard(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, split in
                            if index > 0 { Divider().opacity(0.5) }
                            splitRow(split)
                        }
                    }
                }
                OwesRecentTransactions(model: model, person: person, shell: shell)
            }
        }
    }

    /// `ListRow`: the transaction link (foreground, medium) with its date, the original amount and
    /// note, then a short progress bar with the paid / total figures; the remaining amount, Record
    /// payment and the row menu on the trailing side.
    private func splitRow(_ split: OpenAPI.SplitOwedDetail) -> some View {
        let title = model.title(split)
        let context = "\(title), \(model.dateText(split))"
        // One line when the details keep 260 pt; narrower, the balance and actions move under
        // the details instead of truncating the title and Record payment (#17).
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                splitDetails(split).frame(minWidth: 260, maxWidth: .infinity, alignment: .leading)
                splitBalance(split)
                splitActions(split, context: context)
            }
            VStack(alignment: .leading, spacing: 10) {
                splitDetails(split).frame(maxWidth: .infinity, alignment: .leading)
                HStack(alignment: .center, spacing: 12) {
                    splitBalance(split)
                    Spacer(minLength: 0)
                    splitActions(split, context: context)
                }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .contextMenu {
            Button(strings.t(.owesPageRecordPayment), systemImage: "banknote") { model.openPayment(split) }
            splitMenuItems(split)
        }
    }

    private func splitDetails(_ split: OpenAPI.SplitOwedDetail) -> some View {
        let title = model.title(split)
        let currency = model.currency(of: split)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button(title) {
                    model.openTransaction(split.transactionId, label: title)
                }
                .buttonStyle(.plain)
                .fontWeight(.medium)
                .foregroundStyle(theme.foreground)
                .lineLimit(1)
                Text(model.dateText(split))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(model.originalText(split))
                Text(strings.t(.owesPageShare, ["amount": model.money(split.amount, currency: currency)])
                    + " · " + strings.t(.owesPagePaid, ["amount": model.money(split.amountPaid, currency: currency)]))
                ProgressView(value: OwesModel.progress(paid: split.amountPaid, of: split.amount))
                    .progressViewStyle(.vision(height: OwesView.progressHeight))
                    .frame(maxWidth: OwesView.progressWidth)
                    .accessibilityLabel(strings.t(.owesPageRepaymentProgress, ["recipient": person.name]))
                if split.amountPaid > 0 {
                    SplitRepayments(model: model, split: split, strings: strings, settings: settings)
                        .id(split.amountPaid)
                }
            }
            .font(.visionFootnote.monospacedDigit())
            .foregroundStyle(theme.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
        }
    }

    private func splitBalance(_ split: OpenAPI.SplitOwedDetail) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(strings.t(.owesPageBalance)).visionFigureLabel()
            MoneyText(
                amount: split.remaining, currency: model.currency(of: split), settings: settings, signed: false,
                colored: false
            )
            .font(.headline)
        }.frame(minWidth: OwesView.amountWidth, alignment: .trailing)
    }

    @ViewBuilder private func splitActions(_ split: OpenAPI.SplitOwedDetail, context: String) -> some View {
        Button {
            model.openPayment(split)
        } label: {
            Label(strings.t(.owesPageRecordPayment), systemImage: "banknote")
        }
        .buttonStyle(.vision(.outline, size: .sm))
        .fixedSize()
        .accessibilityLabel("\(strings.t(.owesPageRecordPayment)): \(context)")
        splitMenu(split, context: context)
    }

    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private func splitMenuItems(_ split: OpenAPI.SplitOwedDetail) -> some View {
        Button {
            EventTask.start { await model.settle(split.id) }
        } label: {
            Label(strings.t(.owesPageMarkSettled), systemImage: "checkmark")
        }
        .disabled(model.settlePending)
        Divider()
        Button(role: .destructive) {
            model.requestDeleteSplit(split.id)
        } label: {
            Label(strings.t(.owesPageDeleteSplit), systemImage: "trash")
        }
        .disabled(model.deletePending)
    }

    private func splitMenu(_ split: OpenAPI.SplitOwedDetail, context: String) -> some View {
        Menu {
            splitMenuItems(split)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.vision(.ghost, size: .iconSm))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(strings.t(.owesPageRowMenu, ["name": context]))
    }
}

/// Load only when the user expands a partially repaid split.
private struct SplitRepayments: View {
    let model: OwesModel
    let split: OpenAPI.SplitOwedDetail
    let strings: any Localizing
    let settings: NativeAppSettings
    @State private var expanded = false
    @State private var rows: [OpenAPI.SplitPayment]?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        DisclosureGroup(strings.t(.plannedPageHistoryTitle), isExpanded: $expanded) {
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    if let rows {
                        if rows.isEmpty { Text(strings.t(.plannedPageHistoryEmpty)) }
                        ForEach(rows, id: \.id) { row in
                            VStack(alignment: .leading) {
                                LabeledContent(VisionFormat.appDate(row.paidAt.description, format: settings.dateFormat)) {
                                    MoneyText(amount: row.amount, currency: split.transactionCurrency,
                                        settings: settings, signed: false, colored: false)
                                }
                                if let note = row.note, !note.isEmpty { Text(note) }
                            }
                        }
                    } else if failed {
                        Text(strings.t(.plannedPageHistoryLoadFailed))
                        Button(strings.t(.commonRetry)) { retry += 1 }
                    } else { ProgressView(strings.t(.plannedPageHistoryLoading)) }
                }
                .task(id: retry) {
                    failed = false
                    do {
                        let result = try await model.repayments(splitId: split.id)
                        if !Task.isCancelled { rows = result }
                    } catch {
                        if !Task.isCancelled { failed = true }
                    }
                }
            }
        }
    }
}

/// `RecentRecipientTransactionsTable`: the person's transactions, newest first, ten at a time
/// as the table scrolls; search, column filters and sort work on the loaded rows.
struct OwesRecentTransactions: View {
    let model: OwesModel
    let person: OwesPerson
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    var body: some View {
        Group {
            if !model.recentLoaded {
                AdminCard {
                    VStack(spacing: 8) {
                        ForEach(0..<3, id: \.self) { _ in
                            SkeletonBar(width: nil, height: 36)
                        }
                    }
                }
            } else if model.recentError != nil && model.recent.isEmpty {
                OwesErrorCard(strings: strings) { await model.loadRecent(force: true) }
            } else if model.recent.isEmpty {
                AdminCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(strings.t(.owesPageRecentTransactionsTitle))
                            .font(Font.visionTitle3)
                            .accessibilityAddTraits(.isHeader)
                        VisionEmptyState(symbol: OwesPersonDetail.symbol, title: strings.t(.owesPageNoRecentTransactions)) {
                            EmptyView()
                        }
                    }
                }
            } else {
                AdminCard(padding: 0) {
                    LocalDataTable(
                        title: strings.t(.owesPageRecentTransactionsTitle),
                        subtitle: strings.t(.owesPageRecentTransactionsSubtitle, ["name": person.name]),
                        columns: columns, rows: model.recentRows, totalCount: model.recent.count,
                        query: Binding(get: { model.recentQuery }, set: { model.recentQuery = $0 }),
                        filterValues: { key in model.recentFilterValues(key) }, strings: strings, savesWidthsAs: "owesRecent",
                        serverTotal: model.recentTotal, isFetchingMore: model.isFetchingMoreRecent,
                        hasMore: model.recentHasMore
                    ) {
                        Text(strings.t(.owesPageNoRecentTransactions))
                            .foregroundStyle(theme.secondaryLabel)
                    }
                    .rowAppeared { id in EventTask.start { await model.recentRowAppeared(id) } }
                    // `RecentRecipientTransactionsTable`: `VirtualDataTable maxHeight={320}`.
                    .bodyMaxHeight(320)
                    .selectableRows { row, key in row.rawValue(key) }
                    .task(id: model.recentQuery) { await model.fillNarrowedRecent() }
                }
            }
        }
        .task(id: person.id) { await model.loadRecent() }
    }

    private var columns: [LocalDataColumn<OwesRecentRow>] {
        [
            LocalDataColumn(key: "date", title: strings.t(.txPageColDate), width: 120, minWidth: 100) { row in
                Text(row.date.isEmpty ? "—" : VisionFormat.appDate(row.date, format: settings.dateFormat))
                    .monospacedDigit()
            },
            LocalDataColumn(
                key: "description", title: strings.t(.txPageFieldDescription), width: 180, minWidth: 180,
                flexible: true
            ) { row in
                Button(row.description) {
                    model.openTransaction(row.id, label: row.description)
                }
                .buttonStyle(.visionLink)
                .lineLimit(1)
            },
            LocalDataColumn(key: "category", title: strings.t(.txPageColCategory), width: 180, minWidth: 180) { row in
                Text(row.category).lineLimit(1)
            },
            LocalDataColumn(
                key: "amount", title: strings.t(.txPageColAmount), width: 120, minWidth: 100, alignment: .trailing
            ) { row in
                MoneyText(amount: row.amount, currency: row.currency, settings: settings)
            },
            LocalDataColumn(
                key: "bankAccount", title: strings.t(.txPageFieldBankAccount), width: 160, minWidth: 160
            ) { row in
                Text(row.bankAccount).lineLimit(1)
            },
        ]
    }
}

/// The Record payment dialog: the amount (prefilled with the remaining amount) and Record
/// payment; an amount of zero or less shows `owesPage.recordDialog.invalidAmount`.
struct OwesPaymentSheet: View {
    let model: OwesModel
    let shell: NativeShellModel
    @FocusState private var amountFocused: Bool
    @Environment(\.visionTheme) private var theme

    init(model: OwesModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: strings.t(.owesPageRecordDialogTitle), closeLabel: strings.t(.commonClose),
                onClose: { model.closePayment() })
            VStack(alignment: .leading, spacing: 6) {
                Text(strings.t(.owesPageRecordDialogAmount))
                    .font(.visionCallout.weight(.medium))
                    .foregroundStyle(theme.foreground)
                TextField(
                    strings.t(.owesPageRecordDialogPlaceholder),
                    text: Binding(get: { model.payment?.amountText ?? "" }, set: { model.setPaymentAmount($0) })
                )
                .textFieldStyle(.vision)
                .focused($amountFocused)
                .onSubmit(submit)
                .accessibilityLabel(strings.t(.owesPageRecordDialogAmount))
                if model.payment?.invalid == true {
                    Text(strings.t(.owesPageRecordDialogInvalidAmount))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.destructive)
                }
                if let payment = model.payment {
                    Text(strings.t(.owesPageRecordDialogRemaining, ["amount": model.money(payment.remaining, currency: payment.currency)]))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
            VisionDialogFooter {
                Button(strings.t(.owesPageRecordDialogCancel)) { model.closePayment() }
                    .buttonStyle(.visionOutline)
                    .keyboardShortcut(.cancelAction)
                Button(action: submit) {
                    Text(
                        strings.t(
                            model.isRecording ? "owesPage.recordDialog.recording" : "owesPage.recordDialog.submit"))
                }
                .buttonStyle(.visionPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(model.isRecording)
            }
        }
        .visionDialogPadding()
        .frame(minWidth: 384, idealWidth: 384)
        .foregroundStyle(theme.foreground)
        .onAppear { amountFocused = true }
    }

    private func submit() {
        EventTask.start { await model.submitPayment() }
    }
}
