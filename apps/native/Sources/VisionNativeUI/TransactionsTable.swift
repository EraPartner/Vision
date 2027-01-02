import AppKit
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import VisionNativeCore

/// `TransactionsTable` in server mode (`VirtualDataTable`): the search field with its
/// suggestions, Reset table and the column-filter chips, the sortable, filterable and
/// resizable header, the rows with their editors and menus, the infinite scroll and the
/// footer count.
struct TransactionsTableCard: View {
    let model: TransactionsModel
    let shell: NativeShellModel
    /// The filter toolbar sits in the search row, with a fixed-width search field, when the card
    /// is wide enough for both (UI audit #77); otherwise the page shows it above the card.
    var toolbarInline = false
    /// The toolbar's one-row width, measured so the inline row is used only when it fits in the
    /// current language and with the current filter labels.
    @State private var toolbarIdealWidth: CGFloat = 0
    @State private var resetWidth: CGFloat = 0
    @State private var widths = ColumnWidths(name: "transactions")
    @State private var openFilter: String?
    @State private var tableWidth: CGFloat = 1000
    @State private var suggestionsOpen = false
    /// The row the list is asked to scroll to.
    @State private var scrollRequest: TransactionScrollRequest?
    /// The row that had the keyboard last. It and its neighbours keep their controls, so that the
    /// arrow keys find a row to go to.
    @State private var keyboardRow: TransactionID?
    @State private var liveRows = LiveRows<TransactionID>()
    @State private var suggestions = TransactionSearchSuggestions(thisYear: 2026)
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedRow: TransactionID?
    /// The header filter button holding keyboard focus; it shows, as a focused web header does.
    @FocusState private var focusedFilter: String?
    /// The header sort button holding keyboard focus; it shows its arrow and ring (#61).
    @FocusState private var focusedSort: TransactionColumn?
    @FocusState private var selectAllFocused: Bool
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityEnabled) private var isAssisted

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    /// The stacked layout below `TransactionsModel.compactWidth`.
    private var isCompact: Bool { Double(tableWidth) < TransactionsModel.compactWidth }

    var body: some View {
        // Measures the width the page offers: a sibling takes the proposal as is, while the
        // card's own size would follow rows that overflow it.
        VStack(spacing: 0) {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: 0)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { width in
                    tableWidth = width
                }
                .accessibilityHidden(true)
            card
        }
    }

    /// The search field's width beside the inline toolbar, and the card width that fits both.
    static let inlineSearchWidth: CGFloat = 320
    static let inlineToolbarMinimumWidth: CGFloat = 1240

    /// The toolbar shares the search row only when its one-row width, the search field and the
    /// row's insets fit the card; otherwise it sits above the search inside the card.
    private var inlineFits: Bool {
        let resetSpace = model.canClearAll ? resetWidth + 8 : 0
        return toolbarInline && toolbarIdealWidth > 0
            && toolbarIdealWidth + Self.inlineSearchWidth + resetSpace + 8 + 32 <= tableWidth
    }

    private var card: some View {
        cardContent
            // A match on a later page is found (A17-3).
            .task(id: model.columnFilters) { await model.fillNarrowed() }
    }

    private var cardContent: some View {
        AdminCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // VirtualDataTable's `actions`: a `CardHeader` row (`justify-end`, `flex-wrap
                // gap-2`) above the search row, shown while rows are selected.
                if model.showsBulkBar {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        TransactionBulkBar(model: model, shell: shell)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                }
                // Scopes of their own: both read the search text, so a typed character draws them
                // and not the table under them.
                ObservationScope {
                    if toolbarInline && !inlineFits {
                        TransactionsToolbar(model: model, strings: strings)
                            .padding(.horizontal, 16)
                            .padding(.top, 12)
                    }
                }
                ObservationScope { searchBar }
                    .zIndex(1)
                if !model.columnFilters.isEmpty { chips }
                // The web table keeps its columns' widths and scrolls sideways inside the card when
                // the window is narrower; the rows scroll vertically under the fixed header.
                ScrollView(.horizontal) {
                    // Scopes of their own: a page of rows arriving draws the rows and the box in
                    // the header, not the card.
                    VStack(alignment: .leading, spacing: 0) {
                        ObservationScope { headerRow }
                        Divider()
                        ObservationScope { rowsList }
                    }
                    .containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in
                        max(length, minimumTableWidth)
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                Divider()
                ObservationScope { footer }
            }
        }
        .background(alignment: .topLeading) {
            if toolbarInline {
                TransactionsToolbar(model: model, strings: strings)
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { toolbarIdealWidth = $0 }
                    .hidden()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .onChange(of: model.focusRequest) { _, request in
            guard let request else { return }
            moveFocus(to: request)
        }
        .onChange(of: model.columnResets) { widths.reset() }
        .onChange(of: focusedRow) { _, id in
            guard let id else { return }
            keyboardRow = id
            model.rowFocused(id)
        }
    }

    /// The count of rows. While more load it says so in the same line: a line of its own moved the
    /// card's lower edge twice for every page the scroll reached.
    private var footer: some View {
        Text(model.isFetchingMore ? strings.t(.tableLoadingMore) : model.footer())
            .font(.visionFootnote)
            .foregroundStyle(theme.secondaryLabel)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
    }

    /// Focus on a row that may not be drawn yet (Home, End, Page Up and Page Down): the list has to
    /// scroll to it first, because a lazy stack has no view to focus until then.
    private func moveFocus(to id: TransactionID) {
        keyboardRow = id
        focusedRow = id
        // lint:allow fire-and-forget-task ends after two short waits
        Task { @MainActor in
            await Task.yield()
            guard focusedRow != id else { return }
            // A row on screen that had no controls gets them with the next frame.
            try? await Task.sleep(for: .milliseconds(20))
            guard keyboardRow == id else { return }
            focusedRow = id
            await Task.yield()
            guard focusedRow != id else { return }
            scrollTo(id)
            try? await Task.sleep(for: .milliseconds(60))
            focusedRow = id
        }
    }

    /// The rows the keyboard can go to next: the one that has it, or the first row, and those beside it.
    static func keyboardRows(around id: TransactionID?, in rows: [TransactionRow]) -> Set<TransactionID> {
        let index = id.flatMap { id in rows.firstIndex { $0.id == id } } ?? 0
        return Set(rows[max(0, index - 1)..<min(rows.count, index + 2)].map(\.id))
    }

    private func scrollTo(_ id: TransactionID) {
        scrollRequest = TransactionScrollRequest(id: id, count: (scrollRequest?.count ?? 0) + 1)
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: 8) {
            if inlineFits {
                TransactionsToolbar(model: model, strings: strings)
                    .frame(minWidth: 0, maxWidth: .infinity)
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .frame(width: 14)
                    .foregroundStyle(theme.tertiaryLabel)
                    .accessibilityHidden(true)
                TextField(
                    strings.t(.txPageSearchPlaceholder),
                    text: Binding(get: { model.searchText }, set: { model.searchText = $0 }),
                    prompt: Text(strings.t(.txPageSearchPlaceholder)).visionPlaceholder(theme: theme)
                )
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .findTarget($searchFocused)
                .accessibilityLabel(strings.t(.txPageSearchPlaceholder))
                .onExitCommand { suggestionsOpen = false }
                .onSubmit { suggestionsOpen = false }
                if !model.searchText.isEmpty {
                    Button {
                        EventTask.start { await model.clearSearch() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(theme.tertiaryLabel)
                    .help(strings.t(.ariaClearSearch))
                    .accessibilityLabel(strings.t(.ariaClearSearch))
                }
            }
            .font(.visionCallout)
            .frame(maxWidth: inlineFits ? TransactionsTableCard.inlineSearchWidth : .infinity)
            .modifier(VisionFieldChromeModifier(isFocused: searchFocused))
            .overlay(alignment: .topLeading) {
                if suggestionsOpen {
                    TransactionSearchSuggestionsView(
                        state: $suggestions, query: model.searchText, strings: strings, settings: settings,
                        calendar: model.calendar,
                        apply: { parameters in
                            model.applyQuickFilter(parameters)
                            closeSuggestions()
                        },
                        close: closeSuggestions
                    )
                    .offset(y: VisionControlMetrics.fieldHeight + 4)
                }
            }
            if model.canClearAll {
                Button {
                    EventTask.start { await model.clearAll() }
                } label: {
                    HStack(spacing: 6) {
                        Text(strings.t(.txPageResetTable))
                        if model.columnFilters.count > 0 {
                            VisionBadge(text: String(model.columnFilters.count), tone: .primary, small: true)
                        }
                    }
                }
                .buttonStyle(.vision(.ghost, size: .sm))
                .fixedSize()
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { resetWidth = $0 }
            }
            if !inlineFits { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .onChange(of: searchFocused) { _, focused in
            if focused {
                suggestions = TransactionSearchSuggestions(thisYear: model.today.year)
                suggestionsOpen = true
            } else if suggestions.mode == .list {
                suggestionsOpen = false
            }
        }
    }

    private func closeSuggestions() {
        suggestionsOpen = false
        suggestions.mode = .list
    }

    private var chips: some View {
        FlowLayout(spacing: 6) {
            ForEach(model.columnFilters.filters) { filter in
                let name = TransactionColumn(rawValue: filter.key).map { strings.t($0.headerKey) } ?? filter.key
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    Text(verbatim: "\(name): \(filter.value)")
                        .lineLimit(1)
                    Button {
                        model.columnFilters.set(filter.key, to: "")
                    } label: {
                        Image(systemName: "xmark")
                            .imageScale(.small)
                    }
                    .buttonStyle(.borderless)
                    .help(strings.t(.ariaClearNamedFilter, ["name": name]))
                    .accessibilityLabel(strings.t(.ariaClearNamedFilter, ["name": name]))
                }
                .font(.visionFootnote.weight(.medium))
                .foregroundStyle(theme.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.chip)
                        .fill(theme.primary.opacity(0.1)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    // MARK: Columns

    /// The data columns: every column, or the stacked summary in place of Date, Payee,
    /// Category and Account.
    private var dataColumns: [TransactionColumn] {
        let shown = model.columns
        guard isCompact else { return shown }
        return shown.filter { ![.date, .recipient, .category, .bank].contains($0) }
    }

    /// The column widths that fit `tableWidth` (resized ones kept).
    private var fittedWidths: [String: CGFloat] {
        TransactionColumn.fittedWidths(
            dataColumns, resized: widths.values, available: Double(tableWidth),
            chrome: Double(Self.selectWidth + Self.editWidth + 32) + (isCompact ? Double(Self.summaryWidth) : 0)
        ).mapValues { CGFloat($0) }
    }

    /// The width under which the columns stop shrinking and the table scrolls sideways: the
    /// chrome plus every column at its fitted width.
    private var minimumTableWidth: CGFloat {
        let fitted = fittedWidths
        return Self.selectWidth + Self.editWidth + 32 + (isCompact ? Self.summaryWidth : 0)
            + dataColumns.reduce(0) { $0 + width($1, fitted: fitted) }
    }

    private func width(_ column: TransactionColumn, fitted: [String: CGFloat]) -> CGFloat {
        fitted[column.rawValue] ?? CGFloat(column.width)
    }

    private func widthBinding(_ column: TransactionColumn, fitted: [String: CGFloat]) -> Binding<CGFloat> {
        Binding(
            get: { width(column, fitted: fitted) },
            set: { widths[column.rawValue] = min(LocalDataTableMetrics.maximumWidth, max(CGFloat(column.minWidth), $0)) })
    }

    /// A double click on a divider: the column takes the width of its widest text or its heading.
    private func fit(_ column: TransactionColumn, title: String, fitted: [String: CGFloat]) {
        let rows = Array(model.visibleRows.prefix(ColumnWidths.measuredRows))
        let labels = model.labels
        let accountNames = model.accountNames
        let width = ColumnWidths.fitting(
            Group {
                Text(title).font(.visionCallout.weight(.medium)).padding(.trailing, LocalDataTableMetrics.headerControls)
                ForEach(rows) { row in
                    TransactionColumnText(
                        row: row, column: column, labels: labels, accountNames: accountNames, strings: strings,
                        settings: settings)
                }
            }
            .environment(\.visionTheme, theme))
        widthBinding(column, fitted: fitted).wrappedValue = width
        widths.save()
    }

    /// The category column takes the remaining width.
    private func isFlexible(_ column: TransactionColumn) -> Bool { column == .category }

    static let selectWidth: CGFloat = 32
    static let editWidth: CGFloat = 64
    /// The stacked summary column's `min-w-48` (192 pt); it takes the remaining width.
    static let summaryWidth: CGFloat = 192

    // MARK: Header

    private var headerRow: some View {
        // The fitted widths are solved once per pass, not once per header cell.
        let fitted = fittedWidths
        return HStack(spacing: 0) {
            selectAllBox
                .frame(width: Self.selectWidth, alignment: .leading)
            if isCompact {
                Text(strings.t(.txPageColRecipient))
                    .font(.visionCallout.weight(.medium))
                    .foregroundStyle(theme.secondaryLabel)
                    .padding(.vertical, 11)
                    .frame(minWidth: Self.summaryWidth, maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
            ForEach(dataColumns, id: \.self) { column in
                headerCell(column, fitted: fitted)
                    .frame(width: isFlexible(column) ? nil : width(column, fitted: fitted), alignment: .leading)
                    .frame(
                        minWidth: isFlexible(column) ? width(column, fitted: fitted) : nil,
                        maxWidth: isFlexible(column) ? .infinity : nil, alignment: .leading)
            }
            Text(strings.t(.tableEdit))
                .font(.visionCallout.weight(.medium))
                .foregroundStyle(theme.secondaryLabel)
                .frame(width: Self.editWidth, alignment: .center)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 16)
        .background(theme.foreground.opacity(0.03))
    }

    private var selectAllBox: some View {
        // Read once: each read scans the visible rows.
        let all = model.allSelected
        let some = !all && !model.selection.ids.isEmpty
        let symbol = all ? "checkmark.square.fill" : some ? "minus.square.fill" : "square"
        return Button {
            model.toggleSelectAll()
        } label: {
            Image(systemName: symbol)
                .foregroundStyle(all || some ? theme.primary : theme.tertiaryLabel)
        }
        .buttonStyle(.borderless)
        // It was a Tab stop with no visible focus (UI audit #61).
        .focused($selectAllFocused)
        .visionFocusRing(selectAllFocused, cornerRadius: 4)
        .accessibilityLabel(strings.t(.ariaSelectAll))
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(Text(verbatim: TableAccessibility.checkValue(checked: all, mixed: some, strings: strings)))
    }

    @ViewBuilder
    private func headerCell(_ column: TransactionColumn, fitted: [String: CGFloat]) -> some View {
        let title = strings.t(column.headerKey)
        // The hover lives in the header cell, so moving across the header redraws a cell and not
        // the card with its rows.
        HoverTracking { hovered in
            HStack(spacing: 4) {
                if column == .amount || column == .runningBalance { Spacer(minLength: 0) }
                if column.sortable, column == .amount || column == .runningBalance {
                    // Icons lead in a right-aligned column, so the title ends where its values end (#26).
                    filterButton(column, title: title, hovered: hovered)
                    sortButton(column, title: title, hovered: hovered, iconLeading: true)
                } else if column.sortable {
                    sortButton(column, title: title, hovered: hovered)
                    filterButton(column, title: title, hovered: hovered)
                } else {
                    Text(title)
                        .font(.visionCallout.weight(.medium))
                        .foregroundStyle(theme.secondaryLabel)
                        .lineLimit(1)
                        .padding(.vertical, 11)
                        .accessibilityAddTraits(.isHeader)
                }
                if column != .amount && column != .runningBalance { Spacer(minLength: 0) }
                ColumnResizeHandle(
                    label: strings.t(.ariaColumnWidth, ["header": title]), width: widthBinding(column, fitted: fitted), save: { widths.save() },
                    fit: { fit(column, title: title, fitted: fitted) }
                )
                    .padding(.leading, column == .amount || column == .runningBalance ? -4 : 0)
            }
        }
    }

    private func sortButton(
        _ column: TransactionColumn, title: String, hovered: Bool, iconLeading: Bool = false
    ) -> some View {
        let active = model.sort?.key == column.rawValue ? model.sort : nil
        let focused = focusedSort == column
        let icon = Image(systemName: active.map { $0.ascending ? "arrow.up" : "arrow.down" } ?? "arrow.up.arrow.down")
            .imageScale(.small)
            .foregroundStyle(active == nil ? theme.tertiaryLabel : theme.primary)
            .opacity(active == nil && !hovered && !focused ? 0 : 1)
            .accessibilityHidden(true)
        return Button {
            EventTask.start { await model.toggleSort(column) }
        } label: {
            HStack(spacing: 4) {
                if iconLeading { icon }
                Text(title)
                    .font(.visionCallout.weight(.medium))
                    .lineLimit(1)
                if !iconLeading { icon }
            }
            .foregroundStyle(theme.secondaryLabel)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedSort, equals: column)
        .visionFocusRing(focused, cornerRadius: 4)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(Text(verbatim: TableAccessibility.sortValue(ascending: active?.ascending, strings: strings)))
        // VoiceOver skips the filter button while it is invisible, so the heading opens the filter too.
        .accessibilityAction(named: Text(verbatim: strings.t(.ariaFilterColumn, ["header": title]))) {
            openFilter = column.rawValue
        }
    }

    private func filterButton(_ column: TransactionColumn, title: String, hovered: Bool) -> some View {
        let key = column.rawValue
        let hasFilter = !model.columnFilters.value(for: key).isEmpty
        let label = strings.t(.ariaFilterColumn, ["header": title])
        return Button {
            openFilter = key
        } label: {
            Image(systemName: hasFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .imageScale(.small)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(hasFilter ? theme.primary : theme.tertiaryLabel)
        .opacity(hasFilter || hovered || openFilter == key || focusedFilter == key ? 1 : 0)
        .focused($focusedFilter, equals: key)
        .visionFocusRing(focusedFilter == key, cornerRadius: 4)
        .help(label)
        .accessibilityLabel(label)
        .popover(
            isPresented: Binding(
                get: { openFilter == key },
                set: { presented in
                    if presented {
                        openFilter = key
                    } else if openFilter == key {
                        openFilter = nil
                    }
                }),
            arrowEdge: .bottom
        ) {
            ColumnFilterPopover(
                header: title,
                value: Binding(
                    get: { model.columnFilters.value(for: key) }, set: { model.columnFilters.set(key, to: $0) }),
                uniqueValues: openFilter == key ? model.filterValues(column) : [], strings: strings,
                close: { openFilter = nil }
            )
            .environment(\.visionTheme, theme)
        }
    }

    // MARK: Rows

    @ViewBuilder
    private var rowsList: some View {
        let rows = model.visibleRows
        if rows.isEmpty {
            emptyState
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
        } else {
            let fitted = fittedWidths
            // Resolved once per pass: each is rebuilt from the model on every read.
            let columns = dataColumns
            let labels = model.labels
            let accountNames = model.accountNames
            // The row states are read here, once per pass, and handed to the rows as values: a row
            // that read them itself re-rendered whenever any row was selected, checked or edited.
            let selectedId = model.selectedId
            let editingId = model.rowEditor?.id
            let selection = model.selection
            let reachable = Self.keyboardRows(around: keyboardRow, in: rows)
            // `VirtualDataTable maxHeight={720}`: the header and search row stay put and the rows
            // scroll inside the card, drawn lazily; drawn rows near the end load the next page.
            // Every row has the same height, and the list does for all of them what needs only their places.
            let areEven = !isCompact && editingId == nil && !isAssisted
            TransactionScroll(
                request: scrollRequest, topRowChanged: { model.scrollAnchor = $0 }, lastRowChanged: loadMore, shown: rows
            ) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        TransactionRowView(
                            model: model, shell: shell, row: row, columns: columns, compact: isCompact,
                            widths: fitted, labels: labels, accountNames: accountNames,
                            isSelected: selectedId == row.id, isEditing: editingId == row.id,
                            checked: selection.contains(row.id), isReachable: reachable.contains(row.id),
                            isAssisted: isAssisted, isEven: areEven, liveRows: liveRows, pointer: liveRows.part(row.id),
                            focusedRow: $focusedRow, moveFocus: moveFocus
                        )
                        .equatable()
                    }
                }
                .scrollTargetLayout()
                .modifier(EvenTransactionRows(rows: rows, isOn: areEven, liveRows: liveRows, model: model, shell: shell))
                .clicksWaitingRows(liveRows) { id in
                    TransactionRowView.click(id, in: model)
                    moveFocus(to: id)
                }
            }
            .task {
                // Set after the first layout pass: a lazy stack ignores a position set in
                // `onAppear`, before its rows exist (#64).
                let saved = model.returnPlace?.top ?? model.scrollAnchor
                guard let saved, rows.contains(where: { $0.id == saved }) else { return }
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled else { return }
                scrollTo(saved)
            }
            .frame(maxHeight: Self.bodyMaxHeight)
            .modifier(TransactionListCommands(model: model))
        }
    }

    /// The next page loads as the end comes near.
    private func loadMore(at last: TransactionID) {
        EventTask.start { await model.rowAppeared(last) }
    }

    /// `maxHeight` the Transactions screen gives its `VirtualDataTable`.
    static let bodyMaxHeight: CGFloat = 720

    @ViewBuilder
    private var emptyState: some View {
        switch model.emptyState {
        case .noFilterResults:
            VisionEmptyState(symbol: "line.3.horizontal.decrease", title: strings.t(.tableNoFilterResults)) {
                EmptyView()
            }
        case .noSearchResults:
            VisionEmptyState(
                symbol: "magnifyingglass", title: strings.t(.txPageEmpty),
                description: strings.t(.txPageEmptySearch)
            ) {
                EmptyView()
            }
        case .noTransactions:
            VisionEmptyState(
                symbol: "tray", title: strings.t(.txPageEmpty), description: strings.t(.transactionsNoTransactions)
            ) {
                Button(strings.t(.txPageImportLink)) {
                    shell.navigate(to: .importExport)
                }
                .buttonStyle(.visionOutline)
            }
        }
    }
}

struct TransactionScrollRequest: Equatable {
    let id: TransactionID
    /// Tells a second request for the same row from the first.
    let count: Int
}

/// The scroll view of the ledger's rows. It alone knows the row at the top: kept in the card, that
/// row changed with every row scrolled past, and each time the card, its header and the list of all
/// loaded rows were worked out again.
private struct TransactionScroll<Rows: View>: View {
    let request: TransactionScrollRequest?
    let topRowChanged: (TransactionID?) -> Void
    let lastRowChanged: (TransactionID) -> Void
    let shown: [TransactionRow]
    /// Made once by the card, so a new top row leaves the rows as they are.
    let rows: Rows
    @State private var top: TransactionID?

    init(
        request: TransactionScrollRequest?, topRowChanged: @escaping (TransactionID?) -> Void,
        lastRowChanged: @escaping (TransactionID) -> Void, shown: [TransactionRow], @ViewBuilder rows: () -> Rows
    ) {
        self.request = request
        self.topRowChanged = topRowChanged
        self.lastRowChanged = lastRowChanged
        self.shown = shown
        self.rows = rows()
    }

    var body: some View {
        ScrollView(.vertical) { rows }
            .scrollPosition(id: $top, anchor: .top)
            .onChange(of: request) { _, request in
                if let request { top = request.id }
            }
            .onChange(of: top) { _, id in topRowChanged(id) }
            .onScrollGeometryChange(for: TransactionID?.self) { [shown] scroll in
                // Near enough also where the rows are not equally high.
                let share = scroll.visibleRect.maxY / max(1, scroll.contentSize.height)
                return shown.isEmpty ? nil : shown[Int(min(1, max(0, share)) * CGFloat(shown.count - 1))].id
            } action: { _, id in
                if let id { lastRowChanged(id) }
            }
    }
}

/// Edit › Copy, Delete and Select All while the list has the focus. A view of its own, so a changed
/// selection redraws it and not the list.
private struct TransactionListCommands: ViewModifier {
    let model: TransactionsModel

    func body(content: Content) -> some View {
        let actions = model.menuActions
        content
            .onCopyCommand(perform: actions.contains(.copy) ? { [copied()] } : nil)
            .onDeleteCommand(perform: actions.contains(.delete) ? { perform(.delete) } : nil)
            .onCommand(#selector(NSResponder.selectAll(_:)), perform: model.rowEditor == nil ? { model.selectAll() } : nil)
    }

    private func perform(_ action: TransactionMenuAction) {
        EventTask.start { await model.perform(action) { _ in } }
    }

    /// The rows as a table for spreadsheets and as plain text for everything else.
    private func copied() -> NSItemProvider {
        let text = TransactionTable.text(model.commandRows, labels: model.labels, accountNames: model.accountNames)
        let provider = NSItemProvider(object: text as NSString)
        let data = Data(text.utf8)
        provider.registerDataRepresentation(for: .utf8TabSeparatedText, visibility: .all) { @Sendable completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
}

/// Rows on their way out of the window: a CSV file for the Finder and a table for a document.
nonisolated struct TransactionDrag: Transferable, Sendable {
    let text: String
    let csv: String
    let fileName: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { drag in
            SentTransferredFile(try HandedOutFiles.write(Data(drag.csv.utf8), name: drag.fileName))
        }
        ProxyRepresentation(exporting: \.text)
    }
}

/// The text of one cell alone, which a double click on a column's divider measures.
private struct TransactionColumnText: View {
    let row: TransactionRow
    let column: TransactionColumn
    let labels: TransactionLabels
    let accountNames: [AccountID: String]
    let strings: any Localizing
    let settings: NativeAppSettings

    var body: some View {
        content
            .lineLimit(1)
            .padding(.trailing, 8)
    }

    @ViewBuilder private var content: some View {
        switch column {
        case .date: Text(VisionFormat.appDate(row.date, format: settings.dateFormat)).monospacedDigit()
        case .recipient:
            Text(row.recipient(labels)).fontWeight(.medium)
            if let memo = row.memo { Text(memo).font(.visionFootnote) }
        case .category:
            // The dot and its gap come before the name.
            Text(CategoryPathText.display(row.category(labels))).padding(.leading, 16)
        case .bank: Text(row.accountLabel(accountNames))
        case .tags:
            HStack(spacing: 4) { ForEach(row.tags.prefix(3), id: \.id) { TagChip(slug: $0.slug, color: $0.color) } }
        case .currency: Text(row.displayCurrency.rawValue)
        case .amount:
            MoneyText(amount: row.amount, currency: row.displayCurrency, settings: settings, alignedCurrency: true, weight: .medium)
        case .runningBalance:
            if let balance = row.runningBalance {
                MoneyText(
                    amount: balance, currency: row.displayCurrency, settings: settings, signed: false, colored: false,
                    alignedCurrency: true)
            }
        case .isActive:
            Text(strings.t(row.isActive ? .txPageStatusActive : .txPageStatusInactive))
                .font(.visionFootnote.weight(.medium)).padding(.horizontal, 12)
        }
    }
}

/// One row: the select box, the cells (or the stacked summary), the Edit column, and while
/// editing the Date, Amount, Payee and Category editors with Save and Cancel.
struct TransactionRowView: View, Equatable {
    let model: TransactionsModel
    let shell: NativeShellModel
    let row: TransactionRow
    let columns: [TransactionColumn]
    let compact: Bool
    let widths: [String: CGFloat]
    /// The model's fallback labels and account names, shared by every row of a pass.
    let labels: TransactionLabels
    let accountNames: [AccountID: String]
    /// The open row (`selectedId`), the row being edited and the checked state, from the table.
    let isSelected: Bool
    let isEditing: Bool
    let checked: Bool
    /// The keyboard is on this row or can come to it.
    let isReachable: Bool
    /// An assistive technology is on: every row has its controls and its description.
    let isAssisted: Bool
    /// The list does what it can for the row (`EvenTransactionRows`).
    let isEven: Bool
    let liveRows: LiveRows<TransactionID>
    let pointer: LiveRow
    var focusedRow: FocusState<TransactionID?>.Binding
    /// Scrolls to a row and focuses it.
    let moveFocus: (TransactionID) -> Void
    @Environment(\.visionTheme) private var theme

    /// What a row draws from its inputs. The model and shell are the same for every row of a
    /// card. The open, edited and checked states come in as values, so a selection change
    /// re-renders the rows it touches and no others; the editor's fields and the settings are
    /// observed by the body itself.
    nonisolated static func == (lhs: TransactionRowView, rhs: TransactionRowView) -> Bool {
        lhs.row == rhs.row && lhs.columns == rhs.columns && lhs.compact == rhs.compact
            && lhs.widths == rhs.widths && lhs.labels == rhs.labels && lhs.accountNames == rhs.accountNames
            && lhs.isSelected == rhs.isSelected && lhs.isEditing == rhs.isEditing && lhs.checked == rhs.checked
            && lhs.isReachable == rhs.isReachable && lhs.isAssisted == rhs.isAssisted && lhs.isEven == rhs.isEven
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    var body: some View {
        // The date is formatted once here and shared by the cells and the label.
        let dateText = VisionFormat.appDate(row.date, format: settings.dateFormat)
        if isEven, !isSelected, !isReachable, !pointer.isLive, canBePicture {
            // Nearly every row that a scroll brings: each further view or modifier here costs as much as the picture.
            picture(dateText: dateText, isAlone: true)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if isEditing || isAssisted {
                        complete(dateText: dateText)
                    } else {
                        light(dateText: dateText)
                    }
                }
                .liveRow(pointer, id: row.id, in: liveRows, isOn: !isEven)
                .opacity(row.isActive ? 1 : TransactionRowPicture.inactiveOpacity)
                .modifier(TransactionRowFileDrop(row: row, model: model, shell: shell))
                Divider()
                    .padding(.horizontal, 16)
                    .opacity(TransactionRowPicture.dividerOpacity)
            }
        }
    }

    private var canBePicture: Bool {
        !compact && TransactionRowPicture.canShow(row, columns: columns, widths: widths, settings: settings)
    }

    private func picture(dateText: String, isHeld: Bool = false, isAlone: Bool = false) -> some View {
        TransactionRowPicture(
            row: row, columns: columns, widths: widths, labels: labels, accountNames: accountNames, dateText: dateText,
            settings: settings, strings: strings, checked: checked, isHeld: isHeld, isAlone: isAlone, pointer: pointer)
    }

    /// The row with everything in it: while it is edited, and for assistive technologies.
    private func complete(dateText: String) -> some View {
        // The label serves the row, its box and its Edit button.
        let label = label(dateText: dateText)
        return HStack(spacing: 0) {
            checkbox(label: label)
                .frame(width: TransactionsTableCard.selectWidth, alignment: .leading)
            keyboardArea { cells(dateText: dateText) }
            editCell(label: label)
                .frame(width: TransactionsTableCard.editWidth, alignment: .center)
        }
        .modifier(TransactionRowFrame(isSelected: isSelected, compact: compact, isEven: isEven))
        .modifier(gestures)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction { if !isEditing { model.select(row.id) } }
    }

    /// The row as text and pictures. Its controls lie over them while the pointer or the keyboard is
    /// on the row; a scroll builds rows without them.
    private func light(dateText: String) -> some View {
        let isHeld = isSelected || isReachable
        return resting(dateText: dateText, isHeld: isHeld)
            .overlay {
                WhileLive(row: pointer, always: isHeld) {
                    controls(dateText: dateText)
                } picture: {
                    EmptyView()
                }
            }
    }

    @ViewBuilder
    private func resting(dateText: String, isHeld: Bool) -> some View {
        if canBePicture {
            picture(dateText: dateText, isHeld: isHeld)
                .background(isSelected ? theme.primary.opacity(0.1) : Color.clear)
        } else {
            HStack(spacing: 0) {
                WhileLive(row: pointer, always: isHeld) {
                    Color.clear
                } picture: {
                    checkboxPicture
                }
                .frame(width: TransactionsTableCard.selectWidth, alignment: .leading)
                cells(dateText: dateText)
                WhileLive(row: pointer, always: isHeld) {
                    Color.clear
                } picture: {
                    VisionIconPicture(symbol: "pencil", size: .iconXs).opacity(TransactionEditButton.restingOpacity)
                }
                .frame(width: TransactionsTableCard.editWidth, alignment: .center)
            }
            .modifier(TransactionRowFrame(isSelected: isSelected, compact: compact, isEven: isEven))
        }
    }

    /// The controls of a light row, laid out as the row under them.
    private func controls(dateText: String) -> some View {
        let label = label(dateText: dateText)
        return HStack(spacing: 0) {
            checkbox(label: label)
                .frame(width: TransactionsTableCard.selectWidth, alignment: .leading)
            keyboardArea {
                HStack(spacing: 0) {
                    if compact {
                        Color.clear.frame(minWidth: TransactionsTableCard.summaryWidth, maxWidth: .infinity)
                    }
                    ForEach(columns, id: \.self) { column in
                        control(column)
                            .padding(.trailing, 8)
                            .modifier(TransactionCellFrame(column: column, width: width(column)))
                    }
                }
            }
            editCell(label: label)
                .frame(width: TransactionsTableCard.editWidth, alignment: .center)
        }
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
        .modifier(gestures)
    }

    private func cells(dateText: String) -> some View {
        HStack(spacing: 0) {
            if compact {
                summaryCell(dateText: dateText)
                    .padding(.trailing, 8)
                    .frame(minWidth: TransactionsTableCard.summaryWidth, maxWidth: .infinity, alignment: .leading)
            }
            ForEach(columns, id: \.self) { column in
                cell(column, dateText: dateText)
                    .padding(.trailing, 8)
                    .modifier(TransactionCellFrame(column: column, width: width(column)))
            }
        }
    }

    /// The focusable part stops before the box and the Edit button: the web row selects on its own
    /// focus only (`event.target === event.currentTarget`), so a click on a control never focuses,
    /// and so never selects, the row. Before, the pencil's mouse-down focused the row, which opened
    /// the inspector and swallowed the click.
    private func keyboardArea<Cells: View>(@ViewBuilder _ cells: () -> Cells) -> some View {
        cells()
            .contentShape(Rectangle())
            // The system ring is off (it outlined the cells, not the row); this draws the
            // keyboard focus when no selection fill shows it, e.g. after the inspector closes
            // and focus returns to a row whose selection was cleared.
            .background { TransactionRowFocusRing(isSelected: isSelected) }
            .focusable(!isEditing)
            .focusEffectDisabled()
            .focused(focusedRow, equals: row.id)
            .onKeyPress(phases: .down) { press in
                guard !isEditing, let key = Self.rowKey(press.key, modifiers: press.modifiers) else { return .ignored }
                if let next = model.handleRowKey(key, from: row.id) { moveFocus(next) }
                return .handled
            }
    }

    private var gestures: TransactionRowGestures<some View> {
        TransactionRowGestures(
            isEditing: isEditing, edit: { model.startEditing(row) }, click: { Self.click(row.id, in: model) }, drag: drag, menu: contextMenu)
    }

    private func label(dateText: String) -> String {
        let amount = MoneyText.text(row.amount, currency: row.displayCurrency, settings: settings, signed: false)
        return row.accessibilityLabel(labels, dateText: dateText, amountText: amount)
    }

    static func rowKey(_ key: SwiftUI.KeyEquivalent, modifiers: SwiftUI.EventModifiers) -> TransactionRowKey? {
        let extends = modifiers.contains(.shift)
        if key == .upArrow { return extends ? .extendUp : .up }
        if key == .downArrow { return extends ? .extendDown : .down }
        if key == .home { return .first }
        if key == .end { return .last }
        if key == .pageUp { return .pageUp }
        if key == .pageDown { return .pageDown }
        if key == .return { return .open }
        if key == .space { return .quickLook }
        if key == .escape { return .close }
        return nil
    }

    /// A click selects the row for the inspector; Command toggles its box and Shift extends
    /// the box selection from the last toggled row.
    static func click(_ id: TransactionID, in model: TransactionsModel) {
        guard model.rowEditor?.id != id else { return }
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift) {
            model.extendSelection(to: id)
        } else if flags.contains(.command) {
            model.toggleSelection(id)
        } else {
            model.select(id)
        }
    }

    /// This row, or every checked row when it is one of them.
    private func drag() -> TransactionDrag {
        let rows = model.dragRows(from: row)
        return TransactionDrag(
            text: TransactionTable.text(rows, labels: labels, accountNames: accountNames),
            csv: TransactionTable.csv(rows, labels: labels, accountNames: accountNames, strings: strings),
            fileName: strings.t(.navTransactions) + ".csv")
    }

    private func width(_ column: TransactionColumn) -> CGFloat {
        widths[column.rawValue] ?? CGFloat(column.width)
    }

    private var checkboxPicture: some View {
        Image(systemName: checked ? "checkmark.square.fill" : "square")
            .foregroundStyle(checked ? theme.primary : theme.tertiaryLabel)
    }

    private func checkbox(label: String) -> some View {
        Button {
            model.toggleSelection(row.id)
        } label: {
            checkboxPicture
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("\(strings.t(.ariaSelectTransaction)): \(label)")
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(Text(verbatim: TableAccessibility.checkValue(checked: checked, strings: strings)))
    }

    // MARK: Cells

    @ViewBuilder
    private func cell(_ column: TransactionColumn, dateText: String) -> some View {
        switch column {
        case .date: dateCell(dateText)
        case .recipient: recipientCell
        case .category: categoryCell
        case .bank:
            Text(row.accountLabel(accountNames))
                .lineLimit(1)
                .foregroundStyle(theme.secondaryLabel)
                .strikethrough(!row.isActive)
        case .tags: tagsCell
        case .currency:
            Text(row.displayCurrency.rawValue)
                .foregroundStyle(theme.secondaryLabel)
        case .amount: amountCell
        case .runningBalance:
            if let balance = row.runningBalance {
                MoneyText(amount: balance, currency: row.displayCurrency, settings: settings, signed: false, colored: false, alignedCurrency: true)
                    .foregroundStyle(theme.secondaryLabel)
                    // A narrow column shrinks the figure a little, then the pointer shows all of it.
                    .minimumScaleFactor(0.85)
            } else {
                Text(verbatim: "—").foregroundStyle(theme.tertiaryLabel)
            }
        case .isActive:
            if isEditing || isAssisted {
                statusCell
            } else {
                // The button itself lies over it while the row is live, and is drawn translucent.
                WhileLive(row: pointer, always: isSelected || isReachable) { Color.clear } picture: { statusCell }
            }
        }
    }

    /// What lies over a cell of a light row while it has its controls: the whole figure of a narrow
    /// column as a tooltip, and the status button.
    @ViewBuilder
    private func control(_ column: TransactionColumn) -> some View {
        switch column {
        case .amount:
            Color.clear.contentShape(Rectangle())
                .help(MoneyText.text(row.amount, currency: row.displayCurrency, settings: settings))
        case .runningBalance:
            if let balance = row.runningBalance {
                Color.clear.contentShape(Rectangle())
                    .help(MoneyText.text(balance, currency: row.displayCurrency, settings: settings, signed: false))
            } else {
                Color.clear
            }
        case .isActive: statusCell
        case .date, .recipient, .category, .bank, .tags, .currency: Color.clear
        }
    }

    @ViewBuilder
    private func dateCell(_ dateText: String) -> some View {
        if isEditing {
            VisionDateField(
                day: model.rowEditor?.day, placeholder: strings.t(.txPageColDate), settings: settings,
                strings: strings, calendar: model.calendar
            ) { day in
                model.rowEditor?.day = day
            }
        } else {
            Text(dateText)
                .monospacedDigit()
                .foregroundStyle(theme.secondaryLabel)
                .strikethrough(!row.isActive)
        }
    }

    @ViewBuilder
    private var recipientCell: some View {
        if isEditing {
            RecipientPicker(pickers: model.pickers, value: row.recipientId, required: true, strings: strings) { id in
                EventTask.start { await model.selectRecipient(row, recipientId: id) }
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.recipient(labels))
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .strikethrough(!row.isActive)
                if let memo = row.memo, !memo.isEmpty {
                    Text(memo)
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var categoryCell: some View {
        if isEditing {
            CategoryPicker(pickers: model.pickers, value: row.categoryId, payee: row.recipientId, strings: strings) { id in
                EventTask.start { await model.selectCategory(row, categoryId: id) }
            }
        } else {
            let uncategorised = row.isUncategorised(labels)
            HStack(spacing: 6) {
                TransactionCategoryDot(category: row.category(labels), uncategorised: uncategorised)
                Text(uncategorised ? strings.t(.txPageNeedsCategory) : formattedCategory)
                    .lineLimit(1)
                    .foregroundStyle(uncategorised ? theme.secondaryLabel : theme.foreground)
            }
        }
    }

    private var tagsCell: some View {
        HStack(spacing: 4) {
            ForEach(row.tags.prefix(3), id: \.id) { tag in
                TagChip(slug: tag.slug, color: tag.color)
            }
            if row.tags.count > 3 {
                Text(verbatim: "+\(row.tags.count - 3)")
                    .font(.visionCaption)
                    .foregroundStyle(theme.secondaryLabel)
            }
        }
    }

    @ViewBuilder
    private var amountCell: some View {
        if isEditing {
            let invalid = model.rowEditor?.amountInvalid(format: settings.numberFormat) ?? false
            TextField(
                LocaleNumber.placeholder(format: settings.numberFormat),
                text: Binding(
                    get: { model.rowEditor?.amountText ?? "" },
                    set: { model.rowEditor?.amountText = $0 })
            )
            .textFieldStyle(.vision)
            .multilineTextAlignment(.trailing)
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.sm)
                    .strokeBorder(invalid ? theme.destructive : Color.clear, lineWidth: 1))
            .accessibilityLabel(strings.t(.txPageColAmount))
            .accessibilityValue(Text(verbatim: invalid ? strings.t(.addTxnInvalidAmount) : ""))
            .onSubmit { saveRow() }
            .onExitCommand { model.cancelEditing() }
        } else {
            MoneyText(amount: row.amount, currency: row.displayCurrency, settings: settings, alignedCurrency: true, weight: .medium)
                .strikethrough(!row.isActive)
                .minimumScaleFactor(0.85)
        }
    }

    private var statusCell: some View {
        Button {
            EventTask.start { await model.toggleActive(row) }
        } label: {
            Text(row.isActive ? strings.t(.txPageStatusActive) : strings.t(.txPageStatusInactive))
                .font(.visionFootnote.weight(.medium))
        }
        .buttonStyle(.visionOutline)
        .controlSize(.small)
        .disabled(model.updatesInFlight > 0)
        .accessibilityAddTraits(row.isActive ? .isSelected : [])
    }

    /// The stacked cell of the compact layout: date, payee, account, category and memo.
    private func summaryCell(dateText: String) -> some View {
        let uncategorised = row.isUncategorised(labels)
        return VStack(alignment: .leading, spacing: 4) {
            Text(
                verbatim: [dateText, row.accountLabel(accountNames)]
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
            )
            .font(.visionFootnote)
            .foregroundStyle(theme.secondaryLabel)
            if isEditing {
                VisionDateField(
                    day: model.rowEditor?.day, placeholder: strings.t(.txPageColDate), settings: settings,
                    strings: strings, calendar: model.calendar
                ) { day in
                    model.rowEditor?.day = day
                }
                RecipientPicker(pickers: model.pickers, value: row.recipientId, required: true, strings: strings) { id in
                    EventTask.start { await model.selectRecipient(row, recipientId: id) }
                }
                CategoryPicker(pickers: model.pickers, value: row.categoryId, payee: row.recipientId, strings: strings) { id in
                    EventTask.start { await model.selectCategory(row, categoryId: id) }
                }
            } else {
                Text(row.recipient(labels))
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .strikethrough(!row.isActive)
                HStack(spacing: 6) {
                    TransactionCategoryDot(category: row.category(labels), uncategorised: uncategorised)
                    Text(uncategorised ? strings.t(.txPageNeedsCategory) : formattedCategory)
                        .lineLimit(1)
                }
                if let memo = row.memo, !memo.isEmpty {
                    Text(memo)
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func saveRow() {
        EventTask.start { await model.saveEditing() }
    }

    @ViewBuilder
    private func editCell(label: String) -> some View {
        if isEditing {
            HStack(spacing: 4) {
                Button(action: saveRow) {
                    Image(systemName: "checkmark")
                }
                .buttonStyle(.vision(.ghost, size: .iconXs))
                .foregroundStyle(theme.primary)
                .disabled(model.rowEditor?.amountInvalid(format: settings.numberFormat) ?? false)
                .help("\(strings.t(.ariaSave)): \(label)")
                .accessibilityLabel("\(strings.t(.ariaSave)): \(label)")
                Button {
                    model.cancelEditing()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.vision(.ghost, size: .iconXs))
                .foregroundStyle(theme.secondaryLabel)
                .help("\(strings.t(.ariaCancel)): \(label)")
                .accessibilityLabel("\(strings.t(.ariaCancel)): \(label)")
            }
        } else {
            TransactionEditButton(
                rowId: row.id, label: "\(strings.t(.ariaEdit)): \(label)", isSelected: isSelected, pointer: pointer,
                focusedRow: focusedRow
            ) { model.startEditing(row) }
        }
    }

    private var formattedCategory: String {
        CategoryPathText.display(row.category(labels))
    }

    // MARK: Context menu

    /// The row menu, in the web's order.
    @ViewBuilder
    private var contextMenu: some View {
        Button {
            model.select(row.id)
        } label: {
            Label(strings.t(.contextMenuInfo), systemImage: "info.circle")
        }
        Button {
            model.toggleQuickLook(row.id)
        } label: {
            Label(strings.t(.contextMenuQuickLook), systemImage: "eye")
        }
        Button {
            model.startEditing(row)
        } label: {
            Label(strings.t(.contextMenuEditInline), systemImage: "pencil")
        }
        if TransactionsModel.splitIsNative {
            Button {
                model.requestSplit(row)
            } label: {
                Label(strings.t(.splitDialogButtonTitle), systemImage: "person.2")
            }
        }
        if row.canDuplicate {
            Button {
                EventTask.start { await model.duplicate(row) }
            } label: {
                Label(strings.t(.contextMenuDuplicate), systemImage: "plus.square.on.square")
            }
        }
        if row.recipientId != nil {
            Button {
                model.showAllFrom(row)
            } label: {
                Label(
                    strings.t(.contextMenuShowAllFromRecipient, ["name": row.recipient(labels)]),
                    systemImage: "line.3.horizontal.decrease")
            }
        }
        Button {
            EventTask.start { await model.toggleActive(row) }
        } label: {
            Label(
                row.isActive ? strings.t(.contextMenuMarkInactive) : strings.t(.contextMenuMarkActive),
                systemImage: row.isActive ? "eye.slash" : "eye")
        }
        .disabled(model.updatesInFlight > 0)
        Divider()
        Button(role: .destructive) {
            model.requestDelete(row)
        } label: {
            Label(strings.t(.contextMenuDelete), systemImage: "trash")
        }
    }
}

/// A row's pencil, which strengthens under the pointer and with the focus. Both are read here, so a
/// pointer moving over the rows, or the arrow keys, redraw this button and not the cells of the row.
struct TransactionEditButton: View {
    static let restingOpacity = 0.48

    let rowId: TransactionID
    let label: String
    let isSelected: Bool
    let pointer: LiveRow
    var focusedRow: FocusState<TransactionID?>.Binding
    let edit: () -> Void
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme

    var body: some View {
        Button(action: edit) {
            Image(systemName: "pencil")
        }
        .buttonStyle(.vision(.ghost, size: .iconXs))
        .focused($focused)
        .foregroundStyle(theme.secondaryLabel)
        .opacity(pointer.inside || focused || isSelected || focusedRow.wrappedValue == rowId ? 1 : Self.restingOpacity)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// The insets, the height and the selection fill of a row.
private struct TransactionRowFrame: ViewModifier {
    let isSelected: Bool
    let compact: Bool
    /// The list finds the row by its place, so none may be higher than the others.
    let isEven: Bool
    @Environment(\.visionTheme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            // Let wrapped notes and inline editors increase the row height when needed.
            .frame(minHeight: compact ? 84 : TransactionRowPicture.height, maxHeight: isEven ? TransactionRowPicture.height : nil)
            .background(isSelected ? theme.primary.opacity(0.1) : Color.clear)
    }
}

/// The width of a cell: the column's, or for the category what the others leave.
private struct TransactionCellFrame: ViewModifier {
    let column: TransactionColumn
    let width: CGFloat

    func body(content: Content) -> some View {
        content.frame(minWidth: width, maxWidth: column == .category ? .infinity : width, alignment: alignment)
    }

    private var alignment: Alignment {
        switch column {
        case .amount, .runningBalance: return .trailing
        case .date, .recipient, .category, .bank, .tags, .currency, .isActive: return .leading
        }
    }
}

/// What a click, a double click, a right click and a drag do on a row.
private struct TransactionRowGestures<Menu: View>: ViewModifier {
    let isEditing: Bool
    let edit: () -> Void
    let click: () -> Void
    let drag: () -> TransactionDrag
    let menu: Menu

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                guard !isEditing else { return }
                edit()
            }
            .onTapGesture { click() }
            .contextMenu { menu }
            .modifier(TransactionRowDrag(isOn: !isEditing, drag: drag))
    }
}

/// A row can be dragged out of the window, except while its fields are being edited.
private struct TransactionRowDrag: ViewModifier {
    let isOn: Bool
    let drag: () -> TransactionDrag

    func body(content: Content) -> some View {
        if isOn { content.draggable(drag()) } else { content }
    }
}

/// What a list of equally high rows does for the row that the pointer or a drag is on, found by its place: the
/// hover fill, the controls and the place for a file. A scroll builds rows, and a row without all that costs a
/// third less.
private struct EvenTransactionRows: ViewModifier {
    static let height = TransactionRowPicture.height + 1
    let rows: [TransactionRow]
    /// Otherwise each row does it for itself.
    let isOn: Bool
    let liveRows: LiveRows<TransactionID>
    let model: TransactionsModel
    let shell: NativeShellModel
    @State private var places = EvenRowPlaces()

    func body(content: Content) -> some View {
        content
            .background(alignment: .top) {
                EvenRowMark(rows: isOn ? rows : [], places: places, place: \.hovered) { row in
                    RowHoverFill(row: liveRows.part(row.id)).opacity(row.isActive ? 1 : TransactionRowPicture.inactiveOpacity)
                }
            }
            // Comes again when the list scrolls under a resting pointer.
            .onContinuousHover { phase in
                switch phase {
                case .active(let point): hover(row(at: point))
                case .ended: hover(nil)
                }
            }
            .dropDestination(for: AttachmentDrop.self) { drops, point in
                guard let index = row(at: point) else { return false }
                return TransactionRowFileDrop.take(drops, for: rows[index], in: model, shell: shell)
            }
            .onDropSessionUpdated { session in
                let target = session.phase == .entering || session.phase == .active ? row(at: session.location) : nil
                if places.target != target { places.target = target }
            }
            .overlay(alignment: .top) {
                EvenRowMark(rows: rows, places: places, place: \.target) { _ in TransactionDropFrame() }
            }
    }

    private func row(at point: CGPoint) -> Int? {
        let index = Int(point.y / Self.height)
        return isOn && point.y >= 0 && index < rows.count ? index : nil
    }

    private func hover(_ index: Int?) {
        guard isOn else { return }
        if places.hovered != index { places.hovered = index }
        liveRows.pointer(on: index.map { rows[$0].id })
    }
}

@Observable @MainActor private final class EvenRowPlaces {
    var hovered: Int?
    /// The row that takes what is dragged.
    var target: Int?
}

/// Something over or under one of the equally high rows. It alone follows the pointer from row to row.
private struct EvenRowMark<Mark: View>: View {
    let rows: [TransactionRow]
    let places: EvenRowPlaces
    let place: KeyPath<EvenRowPlaces, Int?>
    @ViewBuilder let mark: (TransactionRow) -> Mark

    var body: some View {
        if let index = places[keyPath: place], rows.indices.contains(index) {
            mark(rows[index])
                .frame(height: TransactionRowPicture.height)
                .offset(y: CGFloat(index) * EvenTransactionRows.height)
        }
    }
}

/// A picture or PDF dropped on a row goes on its transaction. Any other file opens, as it does
/// anywhere else on the page.
private struct TransactionRowFileDrop: ViewModifier {
    let row: TransactionRow
    let model: TransactionsModel
    let shell: NativeShellModel
    @State private var isTarget = false

    func body(content: Content) -> some View {
        content
            .overlay { if isTarget { TransactionDropFrame() } }
            .dropDestination(for: AttachmentDrop.self) { drops, _ in
                Self.take(drops, for: row, in: model, shell: shell)
            } isTargeted: {
                isTarget = $0
            }
    }

    static func take(_ drops: [AttachmentDrop], for row: TransactionRow, in model: TransactionsModel, shell: NativeShellModel) -> Bool {
        let files = drops.compactMap(\.file)
        if !files.isEmpty {
            // lint:allow fire-and-forget-task an upload that started runs to its end
            Task { await model.attach(files, toRow: row) }
            return true
        }
        let others = drops.compactMap(\.address).filter { $0.isFileURL && OpenedFileKind(path: $0.path) != nil }
        guard !others.isEmpty else {
            model.refuseAttachments()
            return false
        }
        shell.openFiles(others)
        return true
    }
}

/// Around the row that takes what is dragged.
private struct TransactionDropFrame: View {
    @Environment(\.visionTheme) private var theme

    var body: some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
            .strokeBorder(theme.primary, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            .padding(2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The focused row's ring, read from the focusable cells' `isFocused`: an unselected row with
/// keyboard focus would otherwise show nothing.
private struct TransactionRowFocusRing: View {
    let isSelected: Bool
    @Environment(\.isFocused) private var isFocused
    @Environment(\.visionTheme) private var theme

    var body: some View {
        if TransactionRowFocusRing.shows(focused: isFocused, selected: isSelected) {
            RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                .strokeBorder(theme.primary.opacity(0.7), lineWidth: 2)
                .padding(.vertical, 2)
                .accessibilityHidden(true)
        }
    }

    static func shows(focused: Bool, selected: Bool) -> Bool { focused && !selected }
}
