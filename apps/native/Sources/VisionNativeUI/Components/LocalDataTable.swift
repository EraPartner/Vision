import SwiftUI
import VisionNativeCore

/// One column of `LocalDataTable`: its raw key, its header (empty for an untitled column)
/// and its cell.
struct LocalDataColumn<Row>: Identifiable {
    let key: String
    let title: String
    /// The starting width (`defaultWidth`), or the minimum of the flexible column.
    let width: CGFloat
    let minWidth: CGFloat
    /// The column that takes the remaining width (`minWidth` only on the web).
    var flexible = false
    var alignment: Alignment = .leading
    /// A plain header label for a column that neither sorts nor filters (the web's `table.edit`
    /// header of the inline-edit column).
    var plainHeader: String?
    /// A titled column that only labels its cells, as the "#" rank column: a plain header
    /// without the sort and filter buttons or the resize handle.
    var sortable = true
    /// Inset to align a label with the text after a leading monogram in the row.
    var headerInset: CGFloat = 0
    let cell: (Row) -> AnyView

    init<Cell: View>(
        key: String, title: String, width: CGFloat, minWidth: CGFloat, flexible: Bool = false,
        alignment: Alignment = .leading, plainHeader: String? = nil, sortable: Bool = true, headerInset: CGFloat = 0,
        @ViewBuilder cell: @escaping (Row) -> Cell
    ) {
        self.key = key
        self.title = title
        self.width = width
        self.minWidth = minWidth
        self.flexible = flexible
        self.alignment = alignment
        self.plainHeader = plainHeader
        self.sortable = sortable
        self.headerInset = headerInset
        self.cell = { row in AnyView(cell(row)) } // lint:allow any-view the table's single type-erasure point
    }

    var id: String { key }
    /// Titled columns sort, filter and resize.
    var isTitled: Bool { !title.isEmpty }
}

/// The table chrome of `VirtualDataTable` for rows that are all loaded: the title and
/// subtitle, the search field with its clear button, Clear all with the filter count, the
/// filter chips, header buttons that cycle the sort, the column filter popovers, resize
/// handles (drag, or the arrow keys by 10 pt), the rows and the count footer. With a server
/// total it pages like `VirtualDataTable`'s server mode: drawn rows near the end ask for the
/// next page, "Loading more…" shows while it loads, and the footer counts the server total.
struct LocalDataTable<Row: Identifiable, Empty: View>: View where Row.ID: Sendable {
    let title: String
    let subtitle: String
    let columns: [LocalDataColumn<Row>]
    let rows: [Row]
    /// The rows before search and filters, for the footer.
    let totalCount: Int
    @Binding var query: LocalTableQuery
    let filterValues: (String) -> [String]
    let strings: any Localizing
    let empty: () -> Empty
    /// The server's total, when rows load page by page.
    var serverTotal: Int?
    var isFetchingMore = false
    var hasMore = false
    /// A row was drawn (the infinite scroll's trigger).
    var onRowAppear: ((Row.ID) -> Void)?
    /// A row was double-clicked (the inline edit's trigger).
    var onRowDoubleClick: ((Row) -> Void)?
    /// The search field's placeholder; `table.searchAllColumns` when `nil`.
    var searchPrompt: String?
    /// A short list drops the search field and the count footer (the web `Table` has neither);
    /// they return once a search or filter is active.
    var isMinimal = false
    /// `maxHeight` of `VirtualDataTable`: the rows scroll inside the table below the header.
    var maxBodyHeight: CGFloat?
    /// A right click on a row; the same actions as the row's own menu.
    var rowMenu: ((Row) -> AnyView)?
    /// The value of a row under a column's key. With it, rows are chosen and copied.
    var rowValue: ((Row, String) -> TableRawValue)?
    var isSelectable: (Row) -> Bool = { _ in true }
    /// ⌫ on the chosen row.
    var onRowDelete: ((Row) -> Void)?
    /// Scrolls the page to a row, for a table whose rows scroll with it.
    var revealOnPage: ((Row.ID) -> Void)?
    @State private var selection = ListSelection<Row.ID>()
    @State private var liveRows = LiveRows<Row.ID>()
    @State private var openFilter: String?
    @State private var widths: ColumnWidths
    /// The filter button keyboard focus is on: it shows like a hovered one (Transactions does
    /// the same), so a Tab onto it never lands on an invisible control.
    @FocusState private var focusedFilter: String?
    @FocusState private var focusedSort: String?
    @FocusState private var searchFocused: Bool
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityEnabled) private var isAssisted

    init(
        title: String, subtitle: String, columns: [LocalDataColumn<Row>], rows: [Row], totalCount: Int,
        query: Binding<LocalTableQuery>, filterValues: @escaping (String) -> [String], strings: any Localizing,
        savesWidthsAs name: String? = nil, serverTotal: Int? = nil, isFetchingMore: Bool = false, hasMore: Bool = false,
        @ViewBuilder empty: @escaping () -> Empty
    ) {
        self.serverTotal = serverTotal
        self.isFetchingMore = isFetchingMore
        self.hasMore = hasMore
        self.title = title
        self.subtitle = subtitle
        self.columns = columns
        self.rows = rows
        self.totalCount = totalCount
        _query = query
        self.filterValues = filterValues
        self.strings = strings
        self.empty = empty
        _widths = State(initialValue: ColumnWidths(name: name))
    }

    /// The infinite scroll's trigger: called as each row is drawn.
    func rowAppeared(_ action: @escaping (Row.ID) -> Void) -> Self {
        var copy = self
        copy.onRowAppear = action
        return copy
    }

    /// A double-click on a row starts its inline edit.
    func rowDoubleClicked(_ action: @escaping (Row) -> Void) -> Self {
        var copy = self
        copy.onRowDoubleClick = action
        return copy
    }

    /// The menu a right click on a row opens.
    func rowContextMenu<Items: View>(@ViewBuilder _ menu: @escaping (Row) -> Items) -> Self {
        var copy = self
        copy.rowMenu = { AnyView(menu($0)) }  // lint:allow any-view the menu of a row, erased like its cells
        return copy
    }

    /// Rows are chosen by a click or the arrow keys, and ⌘C copies them with the column titles.
    /// - Parameters:
    ///   - isSelectable: false for a row that is being edited, whose clicks belong to its fields.
    ///   - value: what a column of a row holds, for the copy.
    func selectableRows(
        where isSelectable: @escaping (Row) -> Bool = { _ in true }, value: @escaping (Row, String) -> TableRawValue
    ) -> Self {
        var copy = self
        copy.rowValue = value
        copy.isSelectable = isSelectable
        return copy
    }

    /// ⌫, or Edit › Delete, on the chosen row.
    func rowDeleted(_ action: @escaping (Row) -> Void) -> Self {
        var copy = self
        copy.onRowDelete = action
        return copy
    }

    /// The page scrolls the rows, so it also scrolls to the one the keyboard moved to.
    func revealsRows(_ reveal: @escaping (Row.ID) -> Void) -> Self {
        var copy = self
        copy.revealOnPage = reveal
        return copy
    }

    /// A short list shows only the header and rows, like the web `Table`.
    func minimalChrome(_ minimal: Bool) -> Self {
        var copy = self
        copy.isMinimal = minimal
        return copy
    }

    private var showsChrome: Bool { !isMinimal || !query.search.isEmpty || query.showsClearAll }

    /// The rows scroll inside the table once they are taller than `height`.
    func bodyMaxHeight(_ height: CGFloat) -> Self {
        var copy = self
        copy.maxBodyHeight = height
        return copy
    }

    /// A server search names what it looks through (`serverMode.search.placeholder`).
    func searchPlaceholder(_ text: String) -> Self {
        var copy = self
        copy.searchPrompt = text
        return copy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A page whose header already names the table passes no title.
            if !title.isEmpty || !subtitle.isEmpty { heading }
            if showsChrome { toolbar }
            if !query.filters.isEmpty { chips }
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 0) {
                    headerRow
                    Divider()
                    if let maxBodyHeight {
                        ScrollViewReader { proxy in
                            keyboardList {
                                proxy.scrollTo($0)
                            } content: {
                                ScrollView(.vertical) { bodyRows }
                            }
                        }
                        .frame(maxHeight: maxBodyHeight)
                        .overlay { ListFocusRing(selection: selection) }
                    } else {
                        keyboardList {
                            revealOnPage?($0)
                        } content: {
                            bodyRows
                        }
                        .overlay { ListFocusRing(selection: selection) }
                    }
                }
                .containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in
                    max(length, minimumTableWidth)
                }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            if showsChrome && (hasMore || rows.count != totalCount || (serverTotal ?? totalCount) != totalCount) {
                Divider()
                footer
            }
        }
    }

    /// The rows as one keyboard stop. It goes around their own scroll view, so giving it the keyboard
    /// never scrolls them.
    @ViewBuilder private func keyboardList<Rows: View>(
        reveal: @escaping (Row.ID) -> Void, @ViewBuilder content: () -> Rows
    ) -> some View {
        if rowValue == nil {
            content()
        } else {
            SelectableRows(
                rows: rows, selection: selection, text: copiedText, name: name, open: onRowDoubleClick, delete: onRowDelete,
                reveal: reveal, content: content)
        }
    }

    @ViewBuilder private var bodyRows: some View {
        if rows.isEmpty {
            empty()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        } else {
            // Resolved once per pass, for every row.
            let places = columns.map { LocalDataTableCell(column: $0, width: width(of: $0)) }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    // The row and its divider are one lazy child, not two.
                    VStack(alignment: .leading, spacing: 0) {
                        LocalDataTableRow(
                            row: row, cells: places, selection: selection, liveRows: liveRows, menu: rowMenu,
                            name: isAssisted || PerfTry.fullRows.isOn ? name(row) : nil, open: onRowDoubleClick)
                        Divider().padding(.horizontal, 16).opacity(0.65)
                    }
                    .onAppear { onRowAppear?(row.id) }
                }
            }
            // The clicks of all rows, once: on each row they were a good part of what a scroll builds.
            .contentShape(Rectangle())
            .simultaneousGesture(
                TapGesture(count: 2).onEnded { if let row = pointedRow { onRowDoubleClick?(row) } },
                including: onRowDoubleClick == nil ? .subviews : .all
            )
            .gesture(
                TapGesture().onEnded { if let row = pointedRow { click(row) } },
                including: rowValue == nil ? .subviews : .all)
            // The end of the loaded rows. A row's `onAppear` fires once, so a page that was not
            // asked for then (the rows appeared together, or a reload dropped the request) was
            // never asked for again and the table stopped short of the total. This marker gets a
            // new identity with every page, so reaching the end asks again until nothing is left.
            if hasMore, let last = rows.last, let onRowAppear {
                Color.clear.frame(height: 1)
                    .id(rows.count)
                    .onAppear { onRowAppear(last.id) }
                    .accessibilityHidden(true)
            }
            if isFetchingMore {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(strings.t(.tableLoadingMore))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
        }
    }

    /// The first text of a row: the payee, the holding, the day.
    private func name(_ row: Row) -> String {
        for column in columns where column.isTitled {
            if case .text(let text)? = rowValue?(row, column.key), !text.isEmpty { return text }
        }
        return ""
    }

    private func copiedText(_ rows: [Row]) -> String {
        let shown = columns.filter(\.isTitled)
        return TransactionTable.text(
            titles: shown.map(\.title),
            rows: rows.map { row in shown.map { rowValue?(row, $0.key) ?? .none } })
    }

    // MARK: Heading and toolbar

    private var heading: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.visionTitle3)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle)
                .font(.visionCallout)
                .foregroundStyle(theme.secondaryLabel)
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 12)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .frame(width: 14)
                    .foregroundStyle(theme.tertiaryLabel)
                    .accessibilityHidden(true)
                let prompt = searchPrompt ?? strings.t(.tableSearchAllColumns)
                TextField(prompt, text: $query.search, prompt: Text(prompt).visionPlaceholder(theme: theme))
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .findTarget($searchFocused)
                    .accessibilityLabel(prompt)
                if !query.search.isEmpty {
                    Button {
                        query.search = ""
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
            .frame(maxWidth: .infinity)
            .modifier(VisionFieldChromeModifier(isFocused: searchFocused))
            if !hasMore && rows.count == totalCount && (serverTotal ?? totalCount) == totalCount {
                Text(totalCount, format: .number)
                    .font(.visionFootnote.monospacedDigit())
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityLabel(strings.t(.tableLoadedOf, ["loaded": String(totalCount), "total": String(totalCount)]))
            }
            if query.showsClearAll {
                Button {
                    query.clearAll()
                } label: {
                    HStack(spacing: 6) {
                        Text(strings.t(.tableClearAll))
                        if query.activeFilterCount > 0 {
                            VisionBadge(text: String(query.activeFilterCount), tone: .primary, small: true)
                        }
                    }
                }
                .buttonStyle(.borderless)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.top, title.isEmpty && subtitle.isEmpty ? 16 : 0)
        .padding(.bottom, 12)
    }

    private var chips: some View {
        FlowLayout(spacing: 6) {
            ForEach(query.filters) { filter in
                let name = columns.first(where: { $0.key == filter.key })?.title ?? filter.key
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    Text(verbatim: "\(name): \(filter.value)")
                        .lineLimit(1)
                    Button {
                        query.setFilter(filter.key, to: "")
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

    // MARK: Header

    private var minimumTableWidth: CGFloat {
        columns.reduce(32) { $0 + width(of: $1) }
    }

    private func width(of column: LocalDataColumn<Row>) -> CGFloat {
        widths[column.key] ?? column.width
    }

    private func widthBinding(_ column: LocalDataColumn<Row>) -> Binding<CGFloat> {
        Binding(
            get: { width(of: column) },
            set: { widths[column.key] = min(LocalDataTableMetrics.maximumWidth, max(column.minWidth, $0)) })
    }

    /// A double click on a divider: the column takes the width of its widest cell or its heading.
    private func fit(_ column: LocalDataColumn<Row>) {
        let cells = ColumnWidths.fitting(
            Group {
                Text(column.title).font(.visionCallout.weight(.medium)).padding(.trailing, LocalDataTableMetrics.headerControls)
                ForEach(rows.prefix(ColumnWidths.measuredRows)) { column.cell($0).padding(.trailing, 8) }
            }
            .environment(\.visionTheme, theme))
        widthBinding(column).wrappedValue = cells
        widths.save()
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            ForEach(columns) { column in
                headerCell(column)
                    .padding(.leading, column.headerInset)
                    .frame(width: column.flexible ? nil : width(of: column), alignment: column.alignment)
                    .frame(
                        minWidth: column.flexible ? width(of: column) : nil,
                        maxWidth: column.flexible ? .infinity : nil, alignment: column.alignment)
            }
        }
        .padding(.horizontal, 16)
        .background(theme.foreground.opacity(0.03))
    }

    @ViewBuilder
    private func headerCell(_ column: LocalDataColumn<Row>) -> some View {
        if column.isTitled, !column.sortable {
            Text(column.title)
                .font(.visionCallout.weight(.medium))
                .foregroundStyle(theme.secondaryLabel)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: column.alignment)
                .padding(.trailing, 8)
                .padding(.vertical, 11)
                .accessibilityAddTraits(.isHeader)
        } else if column.isTitled {
            // The hover lives in the header cell, so moving across the header redraws a cell and
            // not the whole table with its rows.
            HoverTracking { hovered in
                HStack(spacing: 4) {
                    // A numeric (trailing) column's heading sits over its figures; the filter
                    // control moves to the leading side so it never pushes the heading off them.
                    if column.alignment.horizontal == .trailing {
                        Spacer(minLength: 0)
                        filterButton(column, hovered: hovered)
                        sortButton(column, hovered: hovered)
                    } else {
                        sortButton(column, hovered: hovered)
                        filterButton(column, hovered: hovered)
                        Spacer(minLength: 0)
                    }
                    ColumnResizeHandle(
                        label: strings.t(.ariaColumnWidth, ["header": column.title]), width: widthBinding(column), save: { widths.save() }, fit: { fit(column) }
                    )
                        .padding(.leading, column.alignment.horizontal == .trailing ? -4 : 0)
                }
            }
        } else if let label = column.plainHeader {
            Text(label)
                .font(.visionFootnote.weight(.medium))
                .foregroundStyle(theme.secondaryLabel)
                .lineLimit(1)
                .padding(.vertical, 11)
                .padding(.trailing, 8)
        } else {
            Color.clear.frame(height: 1)
        }
    }

    private func sortButton(_ column: LocalDataColumn<Row>, hovered: Bool) -> some View {
        let active = query.sort?.key == column.key ? query.sort : nil
        // In a trailing column the arrow leads, so the heading ends where its figures end (#26).
        let iconLeading = column.alignment.horizontal == .trailing
        let icon = Image(systemName: active.map { $0.ascending ? "arrow.up" : "arrow.down" } ?? "arrow.up.arrow.down")
            .imageScale(.small)
            .foregroundStyle(active == nil ? theme.tertiaryLabel : theme.primary)
            .opacity(active == nil && !hovered && focusedSort != column.key ? 0 : 1)
            .accessibilityHidden(true)
        return Button {
            query.toggleSort(column.key)
        } label: {
            HStack(spacing: 4) {
                if iconLeading { icon }
                Text(column.title)
                    .font(.visionCallout.weight(.medium))
                    .lineLimit(1)
                if !iconLeading { icon }
            }
            .foregroundStyle(theme.secondaryLabel)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedSort, equals: column.key)
        .visionFocusRing(focusedSort == column.key, cornerRadius: 4)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(Text(verbatim: TableAccessibility.sortValue(ascending: active?.ascending, strings: strings)))
        // VoiceOver skips the filter button while it is invisible, so the heading opens the filter too.
        .accessibilityAction(named: Text(verbatim: strings.t(.ariaFilterColumn, ["header": column.title]))) {
            openFilter = column.key
        }
    }

    private func filterButton(_ column: LocalDataColumn<Row>, hovered: Bool) -> some View {
        let hasFilter = !query.filter(for: column.key).isEmpty
        let label = strings.t(.ariaFilterColumn, ["header": column.title])
        return Button {
            openFilter = column.key
        } label: {
            Image(systemName: hasFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease")
                .imageScale(.small)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(hasFilter ? theme.primary : theme.tertiaryLabel)
        .opacity(
            LocalDataTableMetrics.showsFilterButton(
                hasFilter: hasFilter, hovered: hovered, open: openFilter == column.key,
                focused: focusedFilter == column.key) ? 1 : 0
        )
        .focused($focusedFilter, equals: column.key)
        .help(label)
        .accessibilityLabel(label)
        .popover(isPresented: filterPresented(column.key), arrowEdge: .bottom) {
            ColumnFilterPopover(
                header: column.title,
                value: Binding(
                    get: { query.filter(for: column.key) }, set: { query.setFilter(column.key, to: $0) }),
                uniqueValues: openFilter == column.key ? filterValues(column.key) : [], strings: strings,
                close: { openFilter = nil }
            )
            .environment(\.visionTheme, theme)
        }
    }

    private func filterPresented(_ key: String) -> Binding<Bool> {
        Binding(
            get: { openFilter == key },
            set: { presented in
                if presented {
                    openFilter = key
                } else if openFilter == key {
                    openFilter = nil
                }
            })
    }

    // MARK: Rows

    private var pointedRow: Row? {
        liveRows.hoveredId.flatMap { id in rows.first { $0.id == id } }
    }

    private func click(_ row: Row) {
        guard isSelectable(row) else { return }
        selection.click(row.id, in: rows.map(\.id))
    }

    // MARK: Footer

    /// `table.shownOfFiltered` while search or filters hide rows, else `table.loadedOf`.
    private var footer: some View {
        let total = serverTotal ?? totalCount
        var text =
            rows.count != totalCount
            ? strings.t(.tableShownOfFiltered, ["shown": String(rows.count), "total": String(total)])
            : strings.t(.tableLoadedOf, ["loaded": String(totalCount), "total": String(total)])
        if serverTotal != nil && hasMore { text += " · " + strings.t(.tableScrollForMore) }
        return Text(text)
            .font(.visionFootnote)
            .foregroundStyle(theme.secondaryLabel)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
    }
}

/// A column as the rows of one pass draw it.
private struct LocalDataTableCell<Row>: Identifiable {
    let column: LocalDataColumn<Row>
    let width: CGFloat

    var id: String { column.key }
}

/// One row of a `LocalDataTable`: its cells, the hover band and the fill of a chosen row.
private struct LocalDataTableRow<Row: Identifiable>: View where Row.ID: Sendable {
    let row: Row
    let cells: [LocalDataTableCell<Row>]
    let selection: ListSelection<Row.ID>
    let liveRows: LiveRows<Row.ID>
    let menu: ((Row) -> AnyView)?
    /// The row's name while an assistive technology is on, else nil.
    let name: String?
    let open: ((Row) -> Void)?
    @State private var pointer = LiveRow()

    var body: some View {
        let content = HStack(spacing: 0) {
            ForEach(cells) { cell in
                cell.column.cell(row)
                    .padding(.trailing, 8)
                    .padding(.vertical, 11)
                    .frame(
                        minWidth: cell.width, maxWidth: cell.column.flexible ? .infinity : cell.width,
                        alignment: cell.column.alignment)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .modifier(LiveCells(row: pointer, id: row.id, selection: selection, always: name != nil))
        .liveRow(pointer, id: row.id, in: liveRows)
        .modifier(RowSelectionFill(id: row.id, selection: selection))
        if let name {
            withMenu(content.modifier(RowAccessibility(name: name, open: open.map { open in { open(row) } })))
        } else {
            withMenu(content)
        }
    }

    @ViewBuilder private func withMenu(_ content: some View) -> some View {
        if let menu {
            content.contextMenu {
                WhileLive(row: pointer, always: name != nil) { menu(row) } picture: { EmptyView() }
            }
        } else {
            content
        }
    }
}

/// Tells the cells of a row whether they show their controls.
private struct LiveCells<ID: Hashable & Sendable>: ViewModifier {
    let row: LiveRow
    let id: ID
    let selection: ListSelection<ID>
    let always: Bool

    func body(content: Content) -> some View {
        content.environment(\.rowIsLive, always || row.isLive || selection.rows.ids.contains(id))
    }
}

/// Hands its content whether the pointer is over it. The hover state belongs to this small view,
/// so a pointer moving over a header never invalidates the table that contains it.
struct HoverTracking<Content: View>: View {
    @State private var hovered = false
    private let content: (Bool) -> Content

    init(@ViewBuilder content: @escaping (Bool) -> Content) {
        self.content = content
    }

    var body: some View {
        content(hovered)
            .onHover { inside in
                if hovered != inside { hovered = inside }
            }
    }
}

/// The resize separator at a header's trailing edge: drag it, double-click it to fit the column to
/// its contents, or focus it and press the left or right arrow.
struct ColumnResizeHandle: View {
    let label: String
    @Binding var width: CGFloat
    /// The width is final: a drag ended or a key was pressed.
    let save: () -> Void
    let fit: () -> Void
    @State private var dragStart: CGFloat?
    @State private var hovering = false
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme

    /// The divider strengthens under the pointer, while dragging and on focus, like the web handle.
    private var strong: Bool { focused || hovering || dragStart != nil }

    /// `width` clamps to the column's minimum and `MAX_COLUMN_WIDTH` itself.
    init(label: String, width: Binding<CGFloat>, save: @escaping () -> Void, fit: @escaping () -> Void) {
        self.label = label
        _width = width
        self.save = save
        self.fit = fit
    }

    private func step(_ change: CGFloat) {
        width += change
        save()
    }

    var body: some View {
        Rectangle()
            // `hover:bg-primary/50`, `focus-visible:bg-primary/70`, `active:bg-primary`.
            .fill(dragStart != nil ? theme.primary : focused ? theme.primary.opacity(0.7) : hovering ? theme.primary.opacity(0.5) : theme.border)
            .frame(width: strong ? 2 : 1, height: 16)
            .frame(width: 8, height: 28)
            // The web handle's 24 pt (`w-6`) grab area around the 8 pt slot it occupies.
            .contentShape(Rectangle().inset(by: -8))
            .pointerStyle(.columnResize)
            .onHover { inside in if hovering != inside { hovering = inside } }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        let start = dragStart ?? width
                        if dragStart == nil { dragStart = start }
                        width = start + drag.translation.width
                    }
                    .onEnded { _ in
                        dragStart = nil
                        save()
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded(fit))
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.leftArrow) {
                step(-LocalDataTableMetrics.resizeStep)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                step(LocalDataTableMetrics.resizeStep)
                return .handled
            }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(Text(verbatim: String(Int(width))))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(LocalDataTableMetrics.resizeStep)
                case .decrement: step(-LocalDataTableMetrics.resizeStep)
                @unknown default: break
                }
            }
    }
}

enum LocalDataTableMetrics {
    /// The arrow-key step of a focused resize handle (`handleResizeKeyDown`).
    static let resizeStep: CGFloat = 10
    /// The sort arrow, the filter button and the divider beside a heading.
    static let headerControls: CGFloat = 52
    /// `MAX_COLUMN_WIDTH`.
    static let maximumWidth: CGFloat = 2000

    /// A column's filter button shows while it filters, is hovered, has its popover open or has
    /// keyboard focus; otherwise it is hidden but still a tab stop.
    static func showsFilterButton(hasFilter: Bool, hovered: Bool, open: Bool, focused: Bool) -> Bool {
        hasFilter || hovered || open || focused
    }
}

/// The spoken states of table controls, in the app language (they were English literals and
/// `1`/`0`/`mixed`).
enum TableAccessibility {
    /// "Sorted ascending", "Sorted descending", or nothing for an unsorted column.
    static func sortValue(ascending: Bool?, strings: any Localizing) -> String {
        guard let ascending else { return "" }
        return strings.t(ascending ? .ariaSortAscending : .ariaSortDescending)
    }

    /// A checkbox's state: checked, partly checked (some rows of a select-all), or not checked.
    static func checkValue(checked: Bool, mixed: Bool = false, strings: any Localizing) -> String {
        strings.t(checked ? .ariaChecked : mixed ? .ariaMixed : .ariaUnchecked)
    }
}
