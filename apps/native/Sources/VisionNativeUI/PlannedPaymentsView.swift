public import SwiftUI
public import VisionNativeCore

/// `/planned` (apps/frontend/src/pages/PlannedPaymentsPage.tsx, ADR-183) in SwiftUI: the
/// header with View, More actions and Add payment, the Next 7 days strip with Estimated
/// monthly, and the payments table with its row menus; Delete asks in an alert and Payment
/// history opens as a sheet.
public struct PlannedPaymentsView: View {
    private let model: PlannedPaymentsModel
    private let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var stripWidth: CGFloat = VisionBreakpoint.lg
    @ScaledMetric(relativeTo: .caption) private var minimumDayWidth: CGFloat = 142
    @State private var selectedDay: Date?
    @FocusState private var focusedDay: Date?

    public init(model: PlannedPaymentsModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var showAll: Bool {
        if case .plannedPayments(let showAll, _) = shell.destination { return showAll }
        return false
    }
    private var focus: Destination.PlannedFocus? {
        if case .plannedPayments(_, let focus) = shell.destination { return focus }
        return nil
    }

    /// What the list depends on: the `show_all` view, the route's focus and the default currency.
    private struct LoadKey: Equatable {
        let showAll: Bool
        let focus: Destination.PlannedFocus?
        let currency: CurrencyCode
    }

    public var body: some View {
        AdminPage {
            content
        }
        .task(id: LoadKey(showAll: showAll, focus: focus, currency: LedgerCurrency.display(settings))) {
            await model.appear(showAll: showAll, focus: focus, defaultCurrency: LedgerCurrency.display(settings))
        }
        .task { await model.loadSuggestions() }
        .task { await model.recurring.load() }
        // The recurring panel names categories from the category tree.
        .task { await model.pickers.load() }
        .onAppear { shell.setLeaveGuard(model.leaveGuard) }
        .onDisappear {
            shell.removeLeaveGuard(id: PlannedPaymentsRoute.path)
            model.disappear()
        }
        .overlay(alignment: .bottom) {
            ActionNotice(
                notice: model.notice, strings: strings,
                actionTitle: model.notice.flatMap { model.undo?.noticeID == $0.id ? strings.t(.commonUndo) : nil },
                duration: model.notice.map { model.duration(of: $0) } ?? PlannedPaymentsModel.noticeDuration,
                action: { Task { await model.undoToggle() } },
                clear: { model.clearNotice($0) })
        }
        // `useConfirmDialog`, destructive. The buttons decide; the binding only reads.
        .visionAlert(
            title: strings.t(.plannedPageDeleteTitle),
            message: strings.t(.plannedPageDeleteDesc),
            isPresented: Binding(get: { model.pendingDelete != nil }, set: { _ in })
        ) {
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelDelete() }
            VisionDialogAction(strings.t(.plannedPageDeleteConfirm), role: .destructive) {
                Task { await model.confirmDelete() }
            }
        }
        .visionDialog(
            isPresented: Binding(
                get: { model.isHistoryPresented },
                set: { presented in
                    if !presented { model.closeHistory() }
                }),
            metrics: .init(maxWidth: nil, padding: 0, spacing: 0)
        ) {
            PlannedHistorySheet(model: model, shell: shell)
                .environment(\.visionTheme, theme)
                .environment(\.colorScheme, theme.colorScheme)
        }
        // The planned-payment sheet (`SheetContent sm:max-w-[470px]`, `p-0`): Escape and the close
        // button leave without saving.
        .visionSideSheet(
            item: Binding(
                get: { model.editor },
                set: { form in
                    if form == nil { model.dismissEditor() }
                }),
            metrics: .sideSheet(maxWidth: 470)
        ) { form in
            PlannedPaymentFormSheet(model: model, form: form, shell: shell)
                .environment(\.visionTheme, theme)
                .environment(\.colorScheme, theme.colorScheme)
        }
        .visionDialog(
            item: Binding(
                get: { model.link },
                set: { link in
                    if link == nil { model.dismissLinkDialog() }
                }),
            metrics: .init(
                maxWidth: 672, height: .fraction(DesignTokens.Overlay.dialogMaxHeightFraction), padding: 0,
                spacing: 0)
        ) { link in
            PlannedLinkSheet(model: model, link: link, shell: shell)
                .environment(\.visionTheme, theme)
                .environment(\.colorScheme, theme.colorScheme)
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading {
            header(withActions: false)
            loadingState
        } else if let error = model.error {
            errorState(error)
        } else {
            header(withActions: true)
            stripCard
            // Likely matches, changed amounts and detected patterns share one review card (#151).
            AdminSectionedCard {
                matchSuggestions
                recurringDetection
            }
            if let focus { focusBar(focus) }
            AdminCard(padding: 0) {
                table
            }
        }
    }

    // MARK: Header

    private var symbol: String {
        NavigationRegistry.matchItem(path: PlannedPaymentsRoute.path)?.symbol ?? "calendar.badge.clock"
    }

    @ViewBuilder
    private func header(withActions: Bool) -> some View {
        if withActions {
            VisionPageHeader(title: strings.t(.plannedPageTitle), subtitle: strings.t(.plannedPageSubtitle), symbol: symbol) {
                HStack(spacing: 8) {
                    viewMenu
                    moreActions
                    addButton
                }
            }
        } else {
            VisionPageHeader(title: strings.t(.plannedPageTitle), subtitle: strings.t(.plannedPageSubtitle), symbol: symbol)
        }
    }

    /// `txPage.view.menu`: one checkbox item, Include paused (`show_all`).
    private var viewMenu: some View {
        Menu {
            Toggle(strings.t(.plannedPageIncludePaused), isOn: Binding(get: { showAll }, set: { setShowAll($0) }))
        } label: {
            Label(strings.t(.txPageViewMenu), systemImage: "slider.horizontal.3")
        }
        .visionViewMenu()
        .accessibilityLabel(strings.t(.txPageViewMenu))
    }

    /// `plannedPage.menu`: Payment history.
    private var moreActions: some View {
        Menu {
            Button {
                model.openHistory()
            } label: {
                Label(strings.t(.plannedPageHistoryTitle), systemImage: "clock.arrow.circlepath")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .visionMoreActionsMenu()
        .help(strings.t(.plannedPageMenu))
        .accessibilityLabel(strings.t(.plannedPageMenu))
    }

    private var addButton: some View {
        Button {
            model.openEditor(for: nil, settings: settings)
        } label: {
            Label(strings.t(.plannedPageNewPayment), systemImage: "plus")
        }
        .buttonStyle(.visionPrimary)
    }

    /// `setShowAll`: replaces the current entry and keeps a summary figure's focus.
    private func setShowAll(_ value: Bool) {
        shell.replace(with: .plannedPayments(showAll: value, focus: focus))
    }

    // MARK: Summary focus

    /// #75: the direction and due window a Home total opened, with the difference between
    /// listed payments and counted occurrences, and a way back to the whole list.
    private func focusBar(_ focus: Destination.PlannedFocus) -> some View {
        var parts: [String] = []
        switch focus.direction {
        case .incoming?: parts.append(strings.t(.plannedPageFocusIncoming))
        case .outgoing?: parts.append(strings.t(.plannedPageFocusOutgoing))
        case nil: break
        }
        let from = focus.from.map { VisionFormat.appDate($0, format: settings.dateFormat) }
        let through = focus.through.map { VisionFormat.appDate($0, format: settings.dateFormat) }
        if let from, let through {
            parts.append(strings.t(.plannedPageFocusWindow, ["from": from, "through": through]))
        }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                focusSummary(parts.joined(separator: " · "), from: from, through: through)
                Spacer(minLength: 0)
                focusClearButton
            }
            VStack(alignment: .leading, spacing: 8) {
                focusSummary(parts.joined(separator: " · "), from: from, through: through)
                focusClearButton
            }
        }
    }

    private func focusSummary(_ title: String, from: String?, through: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: "line.3.horizontal.decrease.circle")
                .font(.visionCallout.weight(.medium))
            if let from, let through {
                Text(strings.t(.plannedPageFocusNote, ["from": from, "through": through]))
                    .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var focusClearButton: some View {
        Button(strings.t(.plannedPageFocusClear)) {
            shell.replace(with: .plannedPayments(showAll: showAll))
        }
        .buttonStyle(.visionOutline)
    }

    // MARK: Loading and error

    private var loadingState: some View {
        VStack(alignment: .leading, spacing: 20) {
            AdminCard {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 8) {
                            SkeletonBar(width: 112, height: 12)
                            SkeletonBar(width: 224, height: 16)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 8) {
                            SkeletonBar(width: 80, height: 12)
                            SkeletonBar(width: 96, height: 28)
                        }
                    }
                    LazyVGrid(columns: dayColumns, spacing: 8) {
                        ForEach(0..<PlannedStrip.windowDays, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                                .fill(theme.muted)
                                .frame(height: 104)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
                }
            }
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .fill(theme.muted)
                .frame(height: 300)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.t(.commonLoading))
        .accessibilityAddTraits(.updatesFrequently)
    }

    /// `PageError`: `common.error`, the message and Retry.
    private func errorState(_ error: APIError) -> some View {
        let message = APIErrorMessage.text(error, strings: strings)
        return VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .font(.title)
                .foregroundStyle(theme.destructive)
                .accessibilityHidden(true)
            Text(strings.t(.commonError))
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.visionCallout)
                .foregroundStyle(theme.secondaryLabel)
                .multilineTextAlignment(.center)
            // A contract violation names the endpoint and field, as the Home and Net worth
            // errors do; the generic message alone cannot be traced to a cause.
            if case .contract = error, let detail = error.errorDescription {
                Text(detail)
                    .font(.visionCaption)
                    .foregroundStyle(theme.secondaryLabel)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
            }
            Button(strings.t(.commonRetry)) {
                Task { await model.retry() }
            }
            .buttonStyle(.visionOutline)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .accessibilityElement(children: .contain)
        .task(id: message) {
            AccessibilityNotification.Announcement("\(strings.t(.commonError)). \(message)").post()
        }
    }

    // MARK: Next 7 days

    /// Keep all eight dates in complete rows, based on the space inside the card.
    private var dayColumns: [GridItem] {
        let count = [8, 4, 2].first { columns in
            CGFloat(columns) * (minimumDayWidth + 8) - 8 <= stripWidth
        } ?? 1
        return Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: count)
    }

    private var stripCard: some View {
        let strip = model.strip
        let monthly = model.estimatedMonthly
        let windowTotal = model.windowTotal
        return AdminCard(padding: VisionPageLayout.padding) {
            VStack(alignment: .leading, spacing: 16) {
                VisionResponsiveColumns(weights: [3, 2], minimumPageWidth: 650, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(strings.t(.plannedPageNext7Title))
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(dueCountLabel(strip.dueCount))
                                .font(.headline)
                            if strip.dueCount > 0 {
                                Text(verbatim: "·").foregroundStyle(theme.tertiaryLabel)
                                if let windowTotal {
                                    FinancialInspector(shell: shell, source: .schedule(model, monthly: false))
                                    MoneyText(
                                        amount: windowTotal.net, currency: LedgerCurrency.display(settings),
                                        settings: settings
                                    )
                                    .font(.headline)
                                } else {
                                    SkeletonBar(width: 80, height: 14)
                                        .accessibilityLabel(strings.t(.commonLoading))
                                }
                            }
                        }
                        Text(strip.rangeText(strings, format: settings.dateFormat))
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        if let windowTotal, windowTotal.unconvertedCount > 0 {
                            fxWarning(windowTotal.unconvertedCount)
                        }
                    }
                    let stacked = stripWidth + 2 * VisionPageLayout.padding < 650
                    VStack(alignment: stacked ? .leading : .trailing, spacing: 4) {
                        HStack(spacing: 4) {
                            Label(strings.t(.plannedPageEstMonthly), systemImage: "repeat")
                                .font(.visionCaption.weight(.medium))
                                .foregroundStyle(theme.secondaryLabel)
                            if monthly != nil { FinancialInspector(shell: shell, source: .schedule(model, monthly: true)) }
                        }
                        if let monthly {
                            MoneyText(
                                amount: monthly.total, currency: LedgerCurrency.display(settings), settings: settings,
                                display: .title2)
                        } else {
                            SkeletonBar(width: 96, height: 28)
                                .accessibilityLabel(strings.t(.commonLoading))
                        }
                        if let monthly, monthly.unconvertedCount > 0 {
                            fxWarning(monthly.unconvertedCount)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: stacked ? .leading : .trailing)
                }
                let columns = dayColumns
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(strip.buckets) { bucket in
                        dayTile(bucket) { direction in
                            let step: Int
                            switch direction {
                            case .left: step = -1
                            case .right: step = 1
                            case .up: step = -columns.count
                            case .down: step = columns.count
                            @unknown default: return
                            }
                            let index = bucket.offset + step
                            guard strip.buckets.indices.contains(index) else { return }
                            let next = strip.buckets[index].date
                            focusedDay = next
                            selectedDay = next
                        }
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
                if strip.dueCount == 0 {
                    HStack(spacing: 10) {
                        Image(systemName: "calendar.badge.checkmark")
                            .foregroundStyle(theme.success)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(strings.t(.plannedPageNext7EmptyTitle))
                                .font(.visionBody.weight(.medium))
                            Text(strings.t(.plannedPageNext7EmptyDesc))
                                .font(.visionFootnote)
                                .foregroundStyle(theme.secondaryLabel)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                            .strokeBorder(theme.border.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
            }
        }
    }

    /// `plannedPage.fxUnavailable`.
    private func fxWarning(_ count: Int) -> some View {
        Label(strings.tc("plannedPage.fxUnavailable", count), systemImage: "exclamationmark.circle")
            .font(.visionFootnote)
            .foregroundStyle(theme.warning)
    }

    private func dueCountLabel(_ count: Int) -> String {
        strings.tc("plannedPage.next7.dueCount", count)
    }

    private func dayTile(_ bucket: PlannedDayBucket, move: @escaping (MoveCommandDirection) -> Void) -> some View {
        let isToday = bucket.isToday
        let weekday = LanguageLocale.shortWeekday(bucket.date, language: strings.language, calendar: model.calendar)
        let selected = selectedDay == bucket.date
        let date = VisionFormat.appDate(bucket.date, format: settings.dateFormat, timeZone: model.calendar.timeZone)
        let count = dueCountLabel(bucket.dueCount)
        // An empty day has nothing to expand: no chevron, and a click does nothing, while the
        // tile stays focusable so the arrow keys still walk the week.
        let expandable = !bucket.items.isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                guard expandable else { return }
                selectedDay = selected ? nil : bucket.date
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(isToday ? strings.t(.plannedPageNext7Today) : weekday)
                        .font(.visionCaption.weight(.medium))
                        .foregroundStyle(isToday ? theme.primary : theme.secondaryLabel)
                    if expandable {
                        Image(systemName: selected ? "chevron.up" : "chevron.down")
                            .font(.caption2).foregroundStyle(theme.secondaryLabel)
                    }
                    Spacer(minLength: 0)
                    Text(verbatim: String(bucket.day))
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(isToday ? theme.primary : theme.foreground)
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focusedDay, equals: bucket.date)
            .onMoveCommand(perform: move)
            .accessibilityLabel("\(weekday), \(date), \(count)")
            .accessibilityValue(expandable ? VisionDisclosureState.spoken(expanded: selected, strings: strings) : "")
            .accessibilityAddTraits(selected ? .isSelected : [])
            if selected {
                Text(count).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    .accessibilityHidden(true)
            }
            ForEach(selected ? bucket.items : bucket.shown) { payment in
                dayItem(payment, selected: selected)
            }
            if bucket.overflow > 0 && !selected {
                Button {
                    selectedDay = bucket.date
                    focusedDay = bucket.date
                } label: {
                    Text(strings.t(.plannedPageNext7More, ["n": String(bucket.overflow)]))
                        .font(.visionCaption.weight(.medium))
                }
                .buttonStyle(.visionLink)
                .padding(.horizontal, 4)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .fill(
                    isToday
                        ? theme.primary.opacity(0.07)
                        : bucket.items.isEmpty ? Color.clear : theme.foreground.opacity(0.03)))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .strokeBorder(
                    selected ? theme.primary : isToday ? theme.primary.opacity(0.45) : theme.border.opacity(bucket.items.isEmpty ? 0.4 : 0.6),
                    lineWidth: selected ? 2 : 1))
        .accessibilityElement(children: .contain)
    }

    /// A strip item: opens the sheet for the payment (`plannedPage.next7.itemTitle`).
    /// `hover:bg-primary/10` and `group-hover/item:text-primary`: the payment under the pointer
    /// tints at once, which tells apart two or three payments sharing a day.
    private func dayItem(_ payment: PlannedPayment, selected: Bool) -> some View {
        HoverTracking { hovered in dayItemButton(payment, hovered: hovered, selected: selected) }
    }

    private func dayItemButton(_ payment: PlannedPayment, hovered: Bool, selected: Bool) -> some View {
        let account = selected ? payment.wire.bankAccount : nil
        return Button {
            model.openEditor(for: payment, settings: settings)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .top, spacing: 3) {
                    if payment.isExecuted {
                        Image(systemName: "checkmark.circle.fill")
                            .imageScale(.small)
                            .foregroundStyle(theme.success)
                            .accessibilityHidden(true)
                    }
                    Group {
                        if selected { Text(payment.name) }
                        else { Text(payment.name).lineLimit(2, reservesSpace: true) }
                    }
                        .font(.visionCaption)
                        .strikethrough(payment.isExecuted)
                        .foregroundStyle(
                            payment.isExecuted ? theme.secondaryLabel : hovered ? theme.primary : theme.foreground)
                        .multilineTextAlignment(.leading)
                }
                if let account, !account.isEmpty {
                    Text(account).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                        .multilineTextAlignment(.leading)
                }
                MoneyText(amount: payment.amount, currency: payment.currency, settings: settings)
                    .font(.visionCaption.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.chip, style: .continuous)
                    .fill(theme.primary.opacity(hovered ? 0.1 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(strings.t(.plannedPageNext7ItemTitle, ["name": payment.name]))
        .accessibilityLabel(strings.t(.plannedPageNext7ItemTitle, ["name": payment.name]))
        // The amount and the paid mark are drawn but were not spoken.
        .accessibilityValue(
            Text(verbatim: [
                account,
                MoneyText.text(payment.amount, currency: payment.currency, settings: settings),
                payment.isExecuted ? strings.t(.plannedPageStatusPaid) : nil,
            ].compactMap { $0 }.joined(separator: ", ")))
    }

    // MARK: Suggestions

    private var matchSuggestions: some View {
        PlannedMatchSuggestionsBanner(model: model, strings: strings, settings: settings)
    }

    private var recurringDetection: some View {
        PlannedRecurringPanel(model: model, strings: strings, settings: settings)
    }

    // MARK: Table

    private var queryBinding: Binding<LocalTableQuery> {
        Binding(get: { model.table }, set: { model.table = $0 })
    }

    private var table: some View {
        LocalDataTable(
            title: strings.t(.plannedPageTableTitle),
            // The rows of the current view, so a summary focus (#75) counts what it lists.
            subtitle: strings.t(.plannedPageTableSubtitle, ["n": String(model.tablePayments.count)]),
            columns: columns, rows: model.visibleRows, totalCount: model.tablePayments.count, query: queryBinding,
            filterValues: { key in PlannedColumn(rawValue: key).map { model.filterValues($0) } ?? [] },
            strings: strings, savesWidthsAs: "planned"
        ) {
            emptyState
        }
        // `PlannedPaymentsTable` keeps `VirtualDataTable`'s default `maxHeight` (600).
        .bodyMaxHeight(600)
        .rowContextMenu { payment in rowActions(payment).disabled(model.actionLoading) }
        .rowDoubleClicked { payment in model.openEditor(for: payment, settings: settings) }
        .rowDeleted { payment in if !model.actionLoading { model.requestDelete(payment) } }
        .selectableRows { payment, key in
            // Copied as it reads in the list, not as yes or no.
            key == PlannedColumn.recurrence.rawValue ? .text(payment.recurrenceText(strings)) : payment.rawValue(key)
        }
        .onChange(of: TableValueDisplay(settings), initial: true) { _, display in model.tableDisplay = display }
    }

    @ViewBuilder
    private var emptyState: some View {
        switch model.emptyState {
        case .noFilterResults:
            VisionEmptyState(symbol: "magnifyingglass", title: strings.t(.tableNoFilterResults)) {
                EmptyView()
            }
        case .noPayments:
            VisionEmptyState(
                symbol: symbol, title: strings.t(.plannedPageEmpty), description: strings.t(.plannedPageEmptyDesc)
            ) {
                addButton
            }
        case .allPaused:
            VisionEmptyState(
                symbol: symbol, title: strings.t(.plannedPageEmptyFiltered),
                description: strings.t(.plannedPageEmptyFilteredDesc)
            ) {
                Button(strings.t(.plannedPageIncludePaused)) { setShowAll(true) }
                    .buttonStyle(.visionOutline)
            }
        }
    }

    private func title(_ column: PlannedColumn) -> String {
        column.headerKey.map { strings.t($0) } ?? ""
    }

    private var columns: [LocalDataColumn<PlannedPayment>] {
        [
            LocalDataColumn(
                key: PlannedColumn.payment.rawValue, title: title(.payment), width: 220, minWidth: 200, flexible: true
            ) { payment in paymentCell(payment) },
            LocalDataColumn(
                key: PlannedColumn.amount.rawValue, title: title(.amount), width: 152, minWidth: 124,
                alignment: .trailing
            ) {
                payment in
                MoneyText(amount: payment.amount, currency: payment.currency, settings: settings)
                    .fontWeight(.semibold)
            },
            // 150 pt fits the Dutch "Vervaldatum" beside the sort arrow, filter and resize handle.
            LocalDataColumn(key: PlannedColumn.dueDate.rawValue, title: title(.dueDate), width: 150, minWidth: 60) {
                payment in
                PlannedDueBadge(state: model.dueState(payment), strings: strings, format: settings.dateFormat)
            },
            LocalDataColumn(
                key: PlannedColumn.recurrence.rawValue, title: title(.recurrence), width: 170, minWidth: 60
            ) { payment in recurrenceCell(payment) },
            // 190 pt fits a "FINANCE:INVESTMENTS" chip; the payment column still takes the rest.
            LocalDataColumn(key: PlannedColumn.category.rawValue, title: title(.category), width: 190, minWidth: 140) {
                payment in categoryCell(payment)
            },
            // 204 pt fits the Dutch "Markeren als betaald" button without truncation.
            LocalDataColumn(key: PlannedColumn.status.rawValue, title: "", width: 204, minWidth: 152) { payment in
                statusCell(payment).padding(.trailing, 12)
            },
            LocalDataColumn(
                key: PlannedColumn.actions.rawValue, title: "", width: 54, minWidth: 54, alignment: .trailing
            ) { payment in rowMenu(payment) },
        ]
    }

    private func paymentCell(_ payment: PlannedPayment) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                FinancialInspector(shell: shell, source: .payment(payment))
                Text(payment.name)
                    .fontWeight(.medium)
                    .strikethrough(payment.isStruckThrough)
                    .foregroundStyle(payment.isStruckThrough ? theme.secondaryLabel : theme.foreground)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .paymentCalendarDrag(payment)
                if payment.isLoan {
                    VisionBadge(text: strings.t(.plannedPageLoanBadge), tone: .secondary, small: true)
                }
                if !payment.isActive {
                    VisionBadge(text: strings.t(.plannedPageStatusPaused), tone: .muted, small: true)
                }
                if let url = payment.safeURL {
                    let label = "\(strings.t(.plannedPageOpenLink)): \(payment.name)"
                    Button {
                        openURL(url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .imageScale(.small)
                    }
                    .buttonStyle(.vision(.ghost, size: .iconXs))
                    .foregroundStyle(theme.secondaryLabel)
                    .help(label)
                    .accessibilityLabel(label)
                }
            }
            if let recipient = payment.recipient, !recipient.isEmpty {
                Text(verbatim: "→ \(recipient)")
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func recurrenceCell(_ payment: PlannedPayment) -> some View {
        if payment.showsRepeat {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: "repeat")
                        .imageScale(.small)
                        .foregroundStyle(theme.secondaryLabel)
                        .accessibilityHidden(true)
                    Text(payment.recurrenceText(strings))
                }
                if let executed = payment.executedText(strings) {
                    Text(executed)
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: "repeat").imageScale(.small).hidden().accessibilityHidden(true)
                Text(payment.recurrenceText(strings))
            }
            .foregroundStyle(theme.secondaryLabel)
        }
    }

    @ViewBuilder
    private func categoryCell(_ payment: PlannedPayment) -> some View {
        if let category = payment.category, !category.isEmpty {
            VisionBadge(text: CategoryPathText.display(category), tone: .outline)
        } else {
            Text(verbatim: "—")
                .foregroundStyle(theme.tertiaryLabel)
        }
    }

    /// Mark as paid, or the Paid badge that links to the transaction.
    @ViewBuilder
    private func statusCell(_ payment: PlannedPayment) -> some View {
        let linked = strings.t(.plannedPageExecuteLinked, ["n": String(payment.executedTransactionId?.rawValue ?? 0)])
        if payment.isExecuted {
            if let route = payment.linkedTransactionRoute {
                Button {
                    shell.navigate(to: route)
                } label: {
                    VisionBadge(text: linked, tone: .success)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isLink)
            } else {
                VisionBadge(text: linked, tone: .success)
            }
        } else {
            Button(strings.t(.plannedPageExecuteButton)) {
                model.openLinkDialog(for: payment, numberFormat: settings.numberFormat)
            }
            .buttonStyle(.visionOutline)
            .controlSize(.small)
            .disabled(!model.canMarkAsPaid(payment))
            .accessibilityLabel("\(strings.t(.plannedPageExecuteButton)): \(payment.name)")
        }
    }

    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private func rowActions(_ payment: PlannedPayment) -> some View {
        Button {
            model.openEditor(for: payment, settings: settings)
        } label: {
            Label(strings.t(.commonEdit), systemImage: "pencil")
        }
        Button {
            Task { await model.toggleActive(payment) }
        } label: {
            Label(
                strings.t(payment.isActive ? "plannedPage.pause" : "plannedPage.resume"),
                systemImage: payment.isActive ? "pause" : "play")
        }
        if PaymentCalendarFile.isAvailable(payment) {
            Button {
                if !PaymentCalendarDrag(payment: payment).openInCalendar() { model.calendarDidFail() }
            } label: {
                Label(strings.t(.plannedPageAddToCalendar), systemImage: "calendar.badge.plus")
            }
        }
        Divider()
        Button(role: .destructive) {
            model.requestDelete(payment)
        } label: {
            Label(strings.t(.commonDelete), systemImage: "trash")
        }
    }

    /// `plannedPage.rowMenu`: Edit, Pause or Resume, then Delete.
    private func rowMenu(_ payment: PlannedPayment) -> some View {
        let label = strings.t(.plannedPageRowMenu, ["name": payment.name])
        return Menu {
            rowActions(payment)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.vision(.ghost, size: .iconXs))
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.actionLoading)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// `ExecutionHistoryDialog`: every execution of the loaded payments with its transaction,
/// newest first; a partial failure offers Retry.
struct PlannedHistorySheet: View {
    let model: PlannedPaymentsModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) var theme

    private var strings: any Localizing { shell.strings }
    private var history: PlannedHistoryModel { model.history }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: strings.t(.plannedPageHistoryTitle), closeLabel: strings.t(.commonClose),
                onClose: { model.closeHistory() })
            if history.failed && !history.isLoading {
                HStack(spacing: 12) {
                    Text(strings.t(.plannedPageHistoryLoadFailed))
                    Spacer(minLength: 0)
                    Button(strings.t(.commonRetry)) {
                        Task { await history.load(payments: model.payments) }
                    }
                    .buttonStyle(.visionOutline)
                    .controlSize(.small)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                        .fill(theme.warning.opacity(0.05)))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                        .strokeBorder(theme.warning.opacity(0.3), lineWidth: 1))
                .accessibilityElement(children: .contain)
            }
            if history.isLoading {
                Text(strings.t(.plannedPageHistoryLoading))
                    .foregroundStyle(theme.secondaryLabel)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
            } else if history.entries.isEmpty {
                if !history.failed {
                    Text(strings.t(.plannedPageHistoryEmpty))
                        .foregroundStyle(theme.secondaryLabel)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                }
            } else {
                entriesTable
            }
            VisionDialogFooter {
                Button(strings.t(.commonClose)) {
                    model.closeHistory()
                }
                .buttonStyle(.visionOutline)
                .keyboardShortcut(.cancelAction)
            }
        }
        .visionDialogPadding()
        .frame(minWidth: 0, idealWidth: 896, maxWidth: 896, minHeight: 320)
        .foregroundStyle(theme.foreground)
        .task(id: model.payments) {
            await history.load(payments: model.payments)
        }
    }

    private var entriesTable: some View {
        ScrollView {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 0) {
                GridRow {
                    headerText("plannedPage.history.colExecutedOn")
                    headerText("plannedPage.history.colPlanned")
                    // `<Table>` is `w-full`: this column takes the spare width.
                    headerText("plannedPage.history.colTransaction")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    headerText("plannedPage.col.amount")
                        .gridColumnAlignment(.trailing)
                }
                .padding(.vertical, 8)
                ForEach(history.entries) { entry in
                    Divider().gridCellUnsizedAxes(.horizontal)
                    entryRow(entry)
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(maxHeight: 460)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .strokeBorder(theme.border.opacity(0.6), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.t(.plannedPageHistoryTitle))
    }

    private func headerText(_ key: String) -> some View {
        Text(strings.t(key))
            .font(.visionCaption.weight(.medium))
            .foregroundStyle(theme.secondaryLabel)
            .accessibilityAddTraits(.isHeader)
    }

    private func entryRow(_ entry: PlannedHistoryModel.Entry) -> some View {
        let format = shell.settings.dateFormat
        let executed = VisionFormat.appDate(entry.executionDate, format: format)
        return GridRow {
            Text(executed.isEmpty ? "—" : executed)
                .foregroundStyle(theme.secondaryLabel)
                .monospacedDigit()
            Text(entry.plannedPaymentName)
                .fontWeight(.medium)
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title(strings))
                    .lineLimit(1)
                Text(entry.detail(format: format))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                MoneyText(
                    amount: entry.amount, currency: entry.currency ?? LedgerCurrency.display(shell.settings),
                    settings: shell.settings
                )
                .fontWeight(.semibold)
                Button {
                    model.closeHistory()
                    shell.navigate(to: entry.route)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                }
                .buttonStyle(.vision(.ghost, size: .iconSm))
                .help(strings.t(.plannedPageHistoryOpenTransaction))
                .accessibilityLabel(strings.t(.plannedPageHistoryOpenTransaction))
                Button {
                    Task {  // lint:allow fire-and-forget-task a started unlink must finish; the model shows its error
                        await model.unlink(
                            id: entry.plannedPaymentId, name: entry.plannedPaymentName, transactionId: entry.transactionId)
                    }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.vision(.ghost, size: .iconSm))
                .disabled(model.actionLoading)
                .help(strings.t(.plannedPageHistoryUnlink))
                .accessibilityLabel(strings.t(.plannedPageHistoryUnlink))
            }
            .gridColumnAlignment(.trailing)
        }
        .padding(.vertical, 8)
    }
}
