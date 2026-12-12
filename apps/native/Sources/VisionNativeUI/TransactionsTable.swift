import AppKit
import SwiftUI
import VisionNativeCore

/// `TransactionsTable` in server mode (`VirtualDataTable`): the search field with its
/// suggestions, Clear all and the column-filter chips, the sortable, filterable and
/// resizable header, the rows with their editors and menus, the infinite scroll and the
/// footer count.
struct TransactionsTableCard: View {
    let model: TransactionsModel
    let shell: NativeShellModel
    @State private var widths: [String: CGFloat] = [:]
    @State private var openFilter: String?
    @State private var tableWidth: CGFloat = 1000
    @State private var suggestionsOpen = false
    @State private var suggestions = TransactionSearchSuggestions(thisYear: 2026)
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedRow: TransactionID?
    /// The header filter button holding keyboard focus; it shows, as a focused web header does.
    @FocusState private var focusedFilter: String?
    @Environment(\.visionTheme) private var theme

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

    private var card: some View {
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
                searchBar
                    .zIndex(1)
                if !model.columnFilters.isEmpty { chips }
                // The web table keeps its columns' widths and scrolls sideways inside the card when
                // the window is narrower; the rows scroll vertically under the fixed header.
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 0) {
                        headerRow
                        Divider()
                        rowsList
                    }
                    .containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in
                        max(length, minimumTableWidth)
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                if model.isFetchingMore {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(strings.t(.tableLoadingMore))
                            .font(.footnote)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                Divider()
                Text(model.footer())
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
        }
        .onChange(of: model.focusRequest) { _, request in
            guard let request else { return }
            focusedRow = request
        }
        .onChange(of: focusedRow) { _, id in
            guard let id else { return }
            model.rowFocused(id)
        }
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.tertiaryLabel)
                    .accessibilityHidden(true)
                TextField(
                    strings.t(.txPageSearchPlaceholder),
                    text: Binding(get: { model.searchText }, set: { model.searchText = $0 })
                )
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .accessibilityLabel(strings.t(.txPageSearchPlaceholder))
                .onExitCommand { suggestionsOpen = false }
                .onSubmit { suggestionsOpen = false }
                if !model.searchText.isEmpty {
                    Button {
                        Task { await model.clearSearch() }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(theme.tertiaryLabel)
                    .visionTooltip(strings.t(.ariaClearSearch))
                    .accessibilityLabel(strings.t(.ariaClearSearch))
                }
            }
            // The web search input: full width, `h-9`, `border-input/70` on `bg-background/80`.
            .font(.callout)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 32)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                    .fill(Color(token: theme.palette.background, opacity: 0.8)))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                    .strokeBorder(Color(token: theme.palette.input, opacity: 0.7), lineWidth: 1))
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
                    .offset(y: 40)
                }
            }
            if model.canClearAll {
                Button {
                    Task { await model.clearAll() }
                } label: {
                    HStack(spacing: 6) {
                        Text(strings.t(.tableClearAll))
                        if model.columnFilters.count > 0 {
                            VisionBadge(text: String(model.columnFilters.count), tone: .primary, small: true)
                        }
                    }
                }
                .buttonStyle(.vision(.ghost, size: .sm))
            }
            Spacer(minLength: 0)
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
        HStack(spacing: 6) {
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
                    .visionTooltip(strings.t(.ariaClearNamedFilter, ["name": name]))
                    .accessibilityLabel(strings.t(.ariaClearNamedFilter, ["name": name]))
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(theme.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.chip)
                        .fill(theme.primary.opacity(0.1)))
            }
            Spacer(minLength: 0)
        }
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
            dataColumns, resized: widths.mapValues(Double.init), available: Double(tableWidth),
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
                    .font(.callout.weight(.medium))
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
                .font(.callout.weight(.medium))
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
                if column.sortable {
                    sortButton(column, title: title, hovered: hovered)
                    filterButton(column, title: title, hovered: hovered)
                } else {
                    Text(title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(theme.secondaryLabel)
                        .lineLimit(1)
                        .padding(.vertical, 11)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer(minLength: 0)
                ColumnResizeHandle(label: title, width: widthBinding(column, fitted: fitted))
            }
        }
    }

    private func sortButton(_ column: TransactionColumn, title: String, hovered: Bool) -> some View {
        let active = model.sort?.key == column.rawValue ? model.sort : nil
        return Button {
            Task { await model.toggleSort(column) }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Image(systemName: active.map { $0.ascending ? "arrow.up" : "arrow.down" } ?? "arrow.up.arrow.down")
                    .imageScale(.small)
                    .foregroundStyle(active == nil ? theme.tertiaryLabel : theme.primary)
                    .opacity(active == nil && !hovered ? 0.5 : 1)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(theme.secondaryLabel)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(Text(verbatim: TableAccessibility.sortValue(ascending: active?.ascending, strings: strings)))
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
        .visionTooltip(label)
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
            // `VirtualDataTable maxHeight={720}`: the header and search row stay put and the rows
            // scroll inside the card, drawn lazily; drawn rows near the end load the next page.
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        // The row and its divider are one lazy child, not two.
                        VStack(alignment: .leading, spacing: 0) {
                            TransactionRowView(
                                model: model, shell: shell, row: row, columns: columns, compact: isCompact,
                                widths: fitted, labels: labels, accountNames: accountNames,
                                isSelected: selectedId == row.id, isEditing: editingId == row.id,
                                checked: selection.contains(row.id), focusedRow: $focusedRow
                            )
                            .equatable()
                            Divider()
                        }
                    }
                }
            }
            .frame(maxHeight: Self.bodyMaxHeight)
        }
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
    var focusedRow: FocusState<TransactionID?>.Binding
    @Environment(\.visionTheme) private var theme

    /// What a row draws from its inputs. The model and shell are the same for every row of a
    /// card. The open, edited and checked states come in as values, so a selection change
    /// re-renders the rows it touches and no others; the editor's fields and the settings are
    /// observed by the body itself.
    nonisolated static func == (lhs: TransactionRowView, rhs: TransactionRowView) -> Bool {
        lhs.row == rhs.row && lhs.columns == rhs.columns && lhs.compact == rhs.compact
            && lhs.widths == rhs.widths && lhs.labels == rhs.labels && lhs.accountNames == rhs.accountNames
            && lhs.isSelected == rhs.isSelected && lhs.isEditing == rhs.isEditing && lhs.checked == rhs.checked
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    var body: some View {
        // The label formats the date and amount; it serves the row, its box and its Edit button.
        // The date and amount are formatted once here and shared by the cells and the label.
        let dateText = VisionFormat.appDate(row.date, format: settings.dateFormat)
        let amountLabel = MoneyText.text(row.amount, currency: row.displayCurrency, settings: settings, signed: false)
        let rowLabel = row.accessibilityLabel(labels, dateText: dateText, amountText: amountLabel)
        return HStack(spacing: 0) {
            checkbox(label: rowLabel)
                .frame(width: TransactionsTableCard.selectWidth, alignment: .leading)
            // The focusable part stops before the box and the Edit button: the web row selects on
            // its own focus only (`event.target === event.currentTarget`), so a click on a control
            // never focuses, and so never selects, the row. Before, the pencil's mouse-down
            // focused the row, which opened the inspector and swallowed the click.
            HStack(spacing: 0) {
                if compact {
                    summaryCell(dateText: dateText)
                        .padding(.trailing, 8)
                        .frame(minWidth: TransactionsTableCard.summaryWidth, maxWidth: .infinity, alignment: .leading)
                }
                ForEach(columns, id: \.self) { column in
                    cell(column, dateText: dateText)
                        .padding(.trailing, 8)
                        .frame(width: column == .category ? nil : width(column), alignment: alignment(column))
                        .frame(
                            minWidth: column == .category ? width(column) : nil,
                            maxWidth: column == .category ? .infinity : nil, alignment: alignment(column))
                }
            }
            .contentShape(Rectangle())
            // The system ring is off (it outlined the cells, not the row); this draws the
            // keyboard focus when no selection fill shows it, e.g. after the inspector closes
            // and focus returns to a row whose selection was cleared.
            .background { TransactionRowFocusRing(isSelected: isSelected) }
            .focusable(!isEditing)
            .focusEffectDisabled()
            .focused(focusedRow, equals: row.id)
            .onKeyPress(phases: .down) { press in
                guard !isEditing, let key = Self.rowKey(press.key) else { return .ignored }
                if let next = model.handleRowKey(key, from: row.id) { focusedRow.wrappedValue = next }
                return .handled
            }
            editCell(label: rowLabel)
                .frame(width: TransactionsTableCard.editWidth, alignment: .center)
        }
        .padding(.horizontal, 16)
        // `rowHeight={compact ? 128 : 57}` (TransactionsTable.tsx).
        .frame(minHeight: compact ? 128 : 57)
        .background(isSelected ? theme.primary.opacity(0.1) : Color.clear)
        // `TableRow`'s quiet hover band, under the selection fill so a hovered selected row reads
        // a shade stronger than a selected one.
        .rowHoverBand()
        .contentShape(Rectangle())
        .opacity(row.isActive ? 1 : 0.55)
        .onTapGesture(count: 2) {
            guard !isEditing else { return }
            model.startEditing(row)
        }
        .onTapGesture {
            click()
        }
        .contextMenu { contextMenu }
        .task { await model.rowAppeared(row.id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(rowLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    static func rowKey(_ key: SwiftUI.KeyEquivalent) -> TransactionRowKey? {
        if key == .upArrow { return .up }
        if key == .downArrow { return .down }
        if key == .return { return .open }
        if key == .space { return .quickLook }
        if key == .escape { return .close }
        return nil
    }

    /// A click selects the row for the inspector; Command toggles its box and Shift extends
    /// the box selection from the last toggled row.
    private func click() {
        guard !isEditing else { return }
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift) {
            model.extendSelection(to: row.id)
        } else if flags.contains(.command) {
            model.toggleSelection(row.id)
        } else {
            model.select(row.id)
        }
    }

    private func width(_ column: TransactionColumn) -> CGFloat {
        widths[column.rawValue] ?? CGFloat(column.width)
    }

    private func alignment(_ column: TransactionColumn) -> Alignment {
        switch column {
        case .amount, .runningBalance: return .trailing
        default: return .leading
        }
    }

    private func checkbox(label: String) -> some View {
        Button {
            model.toggleSelection(row.id)
        } label: {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .foregroundStyle(checked ? theme.primary : theme.tertiaryLabel)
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
                MoneyText(amount: balance, currency: row.displayCurrency, settings: settings, signed: false, colored: false)
                    .foregroundStyle(theme.secondaryLabel)
                    // A narrow column shrinks the figure a little, then the pointer shows all of it.
                    .minimumScaleFactor(0.85)
                    .help(MoneyText.text(balance, currency: row.displayCurrency, settings: settings, signed: false))
            } else {
                Text(verbatim: "—").foregroundStyle(theme.tertiaryLabel)
            }
        case .isActive: statusCell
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
            RecipientPicker(pickers: model.pickers, value: row.recipientId, strings: strings) { id in
                Task { await model.selectRecipient(row, recipientId: id) }
            }
        } else {
            VStack(alignment: .leading, spacing: 2) {
                Text(row.recipient(labels))
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .strikethrough(!row.isActive)
                if let memo = row.memo, !memo.isEmpty {
                    Text(memo)
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var categoryCell: some View {
        if isEditing {
            CategoryPicker(pickers: model.pickers, value: row.categoryId, strings: strings) { id in
                Task { await model.selectCategory(row, categoryId: id) }
            }
        } else {
            let uncategorised = row.isUncategorised(labels)
            HStack(spacing: 6) {
                TransactionCategoryDot(category: row.category(labels), uncategorised: uncategorised)
                Text(uncategorised ? strings.t(.txPageNeedsCategory) : row.category(labels))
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
                    .font(.caption)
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
            .onSubmit { Task { await model.saveEditing() } }
            .onExitCommand { model.cancelEditing() }
        } else {
            MoneyText(amount: row.amount, currency: row.displayCurrency, settings: settings)
                .fontWeight(.medium)
                .strikethrough(!row.isActive)
                .minimumScaleFactor(0.85)
                .help(MoneyText.text(row.amount, currency: row.displayCurrency, settings: settings))
        }
    }

    private var statusCell: some View {
        Button {
            Task { await model.toggleActive(row) }
        } label: {
            Text(row.isActive ? strings.t(.txPageStatusActive) : strings.t(.txPageStatusInactive))
                .font(.footnote.weight(.medium))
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
            .font(.footnote)
            .foregroundStyle(theme.secondaryLabel)
            if isEditing {
                VisionDateField(
                    day: model.rowEditor?.day, placeholder: strings.t(.txPageColDate), settings: settings,
                    strings: strings, calendar: model.calendar
                ) { day in
                    model.rowEditor?.day = day
                }
                RecipientPicker(pickers: model.pickers, value: row.recipientId, strings: strings) { id in
                    Task { await model.selectRecipient(row, recipientId: id) }
                }
                CategoryPicker(pickers: model.pickers, value: row.categoryId, strings: strings) { id in
                    Task { await model.selectCategory(row, categoryId: id) }
                }
            } else {
                Text(row.recipient(labels))
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .strikethrough(!row.isActive)
                HStack(spacing: 6) {
                    TransactionCategoryDot(category: row.category(labels), uncategorised: uncategorised)
                    Text(uncategorised ? strings.t(.txPageNeedsCategory) : row.category(labels))
                        .lineLimit(1)
                }
                if let memo = row.memo, !memo.isEmpty {
                    Text(memo)
                        .font(.footnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func editCell(label: String) -> some View {
        if isEditing {
            HStack(spacing: 4) {
                Button {
                    Task { await model.saveEditing() }
                } label: {
                    Image(systemName: "checkmark")
                }
                .buttonStyle(.vision(.ghost, size: .iconXs))
                .foregroundStyle(theme.primary)
                .disabled(model.rowEditor?.amountInvalid(format: settings.numberFormat) ?? false)
                .visionTooltip("\(strings.t(.ariaSave)): \(label)")
                .accessibilityLabel("\(strings.t(.ariaSave)): \(label)")
                Button {
                    model.cancelEditing()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.vision(.ghost, size: .iconXs))
                .foregroundStyle(theme.secondaryLabel)
                .visionTooltip("\(strings.t(.ariaCancel)): \(label)")
                .accessibilityLabel("\(strings.t(.ariaCancel)): \(label)")
            }
        } else {
            Button {
                model.startEditing(row)
            } label: {
                Image(systemName: "pencil")
            }
            .buttonStyle(.vision(.ghost, size: .iconXs))
            .foregroundStyle(theme.tertiaryLabel)
            .visionTooltip("\(strings.t(.ariaEdit)): \(label)")
            .accessibilityLabel("\(strings.t(.ariaEdit)): \(label)")
        }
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
                Task { await model.duplicate(row) }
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
            Task { await model.toggleActive(row) }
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
