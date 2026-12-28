public import SwiftUI
public import VisionNativeCore

/// `/recipients` (apps/frontend/src/pages/RecipientsPage.tsx) in SwiftUI: the server-paged
/// payees table with its search, sort, column filters and infinite scroll, the inline edit
/// (double-click or Edit: name, notes and the default category), each row's ••• menu (Edit,
/// Match rules, Unlink, Mark inactive / active with Undo, Delete), the View menu (Show
/// inactive, Uncategorized only), the More actions menu (Merge payees) and Add payee.
public struct RecipientsView: View, Sendable {
    private let model: RecipientsModel
    @State private var compactTable = false
    @State private var showSecondaryColumns = false
    private let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    public init(model: RecipientsModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }

    static var symbol: String {
        NavigationRegistry.matchItem(path: RecipientsScreen.path)?.symbol ?? "person.2"
    }

    public var body: some View {
        GeometryReader { viewport in
            page(viewportHeight: viewport.size.height)
        }
    }

    private func page(viewportHeight: CGFloat) -> some View {
        AdminPage {
            VisionPageHeader(
                title: strings.t(.recipientsPageTableTitle),
                subtitle: strings.t(.recipientsPageTableSubtitle, ["n": String(model.total)]),
                symbol: Self.symbol
            ) {
                if model.error == nil {
                    viewMenu
                    moreMenu
                    Button {
                        model.openAdd()
                    } label: {
                        Label(strings.t(.recipientsCreateButton), systemImage: "plus")
                    }
                    .buttonStyle(.visionPrimary)
                }
            }
            content(viewportHeight: viewportHeight)
        }
        .task { await model.appear() }
        // The inline category picker names categories from the shared tree.
        .task { await shell.transactions.pickers.load() }
        // The typed search reaches the URL (and the server) after the debounce.
        .task(id: model.searchText) {
            try? await Task.sleep(for: PickerDataModel.searchDebounce)
            guard !Task.isCancelled else { return }
            await model.commitSearch()
        }
        // Back, forward or a link changed the route's view, search or sort.
        .onChange(of: model.tableKey) { _, _ in
            EventTask.start { await model.load() }
        }
        .onAppear { shell.setLeaveGuard(model.leaveGuard) }
        .onDisappear {
            shell.removeLeaveGuard(id: RecipientsScreen.path)
            model.disappear()
        }
        .overlay(alignment: .bottom) {
            ActionNotice(
                notice: model.notice, strings: strings,
                actionTitle: model.notice.flatMap { model.actionTitle(for: $0) },
                duration: model.notice.map { model.duration(of: $0) } ?? RecipientsModel.noticeDuration,
                action: { EventTask.start { await model.performPendingAction() } },
                clear: { model.clearNotice($0) },
                bindsUndoShortcut: model.actionIsUndo)
        }
        .modifier(RecipientDialogs(model: model, shell: shell, theme: theme))
    }

    // MARK: Header

    /// The View menu: Show inactive and Uncategorized only.
    private var viewMenu: some View {
        Menu {
            if compactTable {
                Toggle(strings.t(.recipientsPageDetails), isOn: $showSecondaryColumns)
                Divider()
            }
            Toggle(
                strings.t(.commonIncludeInactive),
                isOn: Binding(get: { model.showAll }, set: { on in EventTask.start { await model.setShowAll(on) } }))
            Toggle(
                strings.t(.recipientsUncategorizedOnly),
                isOn: Binding(
                    get: { model.uncategorizedOnly }, set: { on in EventTask.start { await model.setUncategorizedOnly(on) } }))
        } label: {
            Label(strings.t(.txPageViewMenu), systemImage: "slider.horizontal.3")
        }
        .visionViewMenu()
        .accessibilityLabel(strings.t(.txPageViewMenu))
    }

    /// More actions: Merge payees.
    private var moreMenu: some View {
        Menu {
            Button {
                EventTask.start { await model.openMerge() }
            } label: {
                Label(strings.t(.mergeTitle), systemImage: "link")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .visionMoreActionsMenu()
        .help(strings.t(.recipientsPageMenu))
        .accessibilityLabel(strings.t(.recipientsPageMenu))
    }

    // MARK: Content

    @ViewBuilder
    private func content(viewportHeight: CGFloat) -> some View {
        if model.isLoading {
            AdminCard {
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonBar(width: 240, height: 28)
                    ForEach(0..<8, id: \.self) { _ in
                        SkeletonBar(width: nil, height: 40)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(strings.t(.commonLoading))
        } else if let error = model.error {
            AccountsErrorCard(
                message: strings.t(.recipientsPageError, ["msg": error.localizedDescription]),
                strings: strings
            ) {
                EventTask.start { await model.retry() }
            }
        } else {
            AdminCard(padding: 0) {
                table(viewportHeight: viewportHeight)
            }
            if model.loadMoreFailed {
                loadMoreAlert
            }
        }
    }

    /// The table chrome's query: search and column filters change at once (the search
    /// reaches the server after the debounce); a sort or Clear all goes through the model.
    private var queryBinding: Binding<LocalTableQuery> {
        Binding(
            get: { model.tableQuery },
            set: { next in
                let current = model.tableQuery
                guard next != current else { return }
                let clearsAll = current.showsClearAll && !next.showsClearAll
                guard next.sort == current.sort, !clearsAll else {
                    EventTask.start { await model.apply(next) }
                    return
                }
                if next.filters != current.filters {
                    for filter in current.filters where next.filter(for: filter.key).isEmpty {
                        model.setColumnFilter(filter.key, to: "")
                    }
                    for filter in next.filters {
                        model.setColumnFilter(filter.key, to: filter.value)
                    }
                }
                if next.search != current.search {
                    model.searchText = next.search
                    // The × clears at once; typing waits for the debounce.
                    if next.search.isEmpty { EventTask.start { await model.commitSearch() } }
                }
            })
    }

    private func table(viewportHeight: CGFloat) -> some View {
        LocalDataTable(
            title: "", subtitle: "", columns: columns, rows: model.shownRows, totalCount: model.rows?.count ?? 0,
            query: queryBinding, filterValues: { model.filterValues($0) }, strings: strings, savesWidthsAs: "payees",
            serverTotal: model.total, isFetchingMore: model.isFetchingMore, hasMore: model.hasMore
        ) {
            VisionEmptyState(
                symbol: Self.symbol, title: strings.t(.recipientsPageEmpty),
                description: strings.t(.recipientsPageTableSubtitle, ["n": "0"])
            ) {
                EmptyView()
            }
        }
        .rowAppeared { id in EventTask.start { await model.rowAppeared(id) } }
        .rowDoubleClicked { payee in
            if model.editingId != payee.id { model.startEditing(payee) }
        }
        .rowContextMenu { payee in if !isEditing(payee) { rowActions(payee) } }
        .rowDeleted { payee in if !model.isDeleting { model.requestDelete(payee) } }
        .selectableRows(where: { !isEditing($0) }) { payee, key in
            key == PayeeColumns.status
                ? .text(strings.t(payee.isActive ? .recipientsPageStatusActive : .recipientsPageStatusInactive))
                : PayeeColumns.value(payee, key: key, none: "")
        }
        .searchPlaceholder(strings.t(.recipientsPageSearch))
        // Reserve room for the page heading, controls and column header above the scrolling rows.
        .bodyMaxHeight(max(240, viewportHeight - 280))
        // 1094 = the six columns' natural widths (1062) plus the table's 16 pt side insets.
        .onGeometryChange(for: Bool.self) { $0.size.width < 1094 } action: { compactTable = $0 }
    }

    /// `recipientsPage.loadMoreFailed` with Retry.
    private var loadMoreAlert: some View {
        AdminCard(ring: theme.destructive) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(theme.destructive)
                    .accessibilityHidden(true)
                Text(strings.t(.recipientsPageLoadMoreFailed))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(strings.t(.commonRetry)) {
                    EventTask.start { await model.loadMore() }
                }
                .buttonStyle(.visionOutline)
                .disabled(model.isFetchingMore)
            }
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Columns

    private var columns: [LocalDataColumn<OpenAPI.Recipient>] {
        let all: [LocalDataColumn<OpenAPI.Recipient>] = [
            LocalDataColumn(
                key: PayeeColumns.name, title: strings.t(.recipientsPageColRecipient), width: 260, minWidth: 200,
                flexible: true, headerInset: 32
            ) { payee in nameCell(payee) },
            LocalDataColumn(
                key: PayeeColumns.account, title: strings.t(.recipientsPageColAccount), width: 200, minWidth: 120
            ) { payee in accountCell(payee) },
            LocalDataColumn(
                key: PayeeColumns.category, title: strings.t(.recipientsPageColCategory), width: 200, minWidth: 160
            ) { payee in categoryCell(payee) },
            LocalDataColumn(
                key: PayeeColumns.notes, title: strings.t(.recipientsPageColNotes), width: 220, minWidth: 120
            ) { payee in notesCell(payee) },
            LocalDataColumn(
                key: PayeeColumns.status, title: strings.t(.recipientsPageColStatus), width: 110, minWidth: 90
            ) { payee in
                if payee.isActive {
                    Text(strings.t(.recipientsPageStatusActive)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                } else {
                    VisionBadge(text: strings.t(.recipientsPageStatusInactive), tone: .secondary, small: true)
                }
            },
            LocalDataColumn(
                key: "actions", title: "", width: 72, minWidth: 72, alignment: .trailing,
                plainHeader: strings.t(.tableEdit)
            ) { payee in
                actionsCell(payee)
            },
        ]
        // Editing needs every field, including normally collapsed details.
        guard compactTable else { return all }
        let secondary = [PayeeColumns.category, PayeeColumns.account, PayeeColumns.notes]
        // Mid-table, a trailing actions column would butt against the next column's header
        // (Dutch "Bewerken" touched "Gebruikelijke rekening"), so it starts at its leading edge.
        let leading = all.map { column in
            var column = column
            // lint:allow string-literal-compare the key of the actions column
            if column.key == "actions" { column.alignment = .leading }
            return column
        }
        let primary = leading.filter { !secondary.contains($0.key) }
        guard showSecondaryColumns || model.editingId != nil else { return primary }
        return primary + leading.filter { secondary.contains($0.key) }
    }

    private func isEditing(_ payee: OpenAPI.Recipient) -> Bool {
        model.editingId == payee.id
    }

    @ViewBuilder
    private func nameCell(_ payee: OpenAPI.Recipient) -> some View {
        if isEditing(payee) {
            ObservationScope {
                TextField(
                    strings.t(.recipientsPageColRecipient),
                    text: Binding(get: { model.editing?.name ?? "" }, set: { model.editing?.name = $0 })
                )
                .textFieldStyle(.vision)
                .onSubmit { EventTask.start { await model.saveEditing() } }
                .onExitCommand { model.cancelEditing() }
                .accessibilityLabel("\(strings.t(.recipientsPageColRecipient)): \(payee.name)")
            }
        } else {
            HStack(spacing: 6) {
                PayeeMonogram(name: payee.name)
                let name = Text(payee.name)
                    .fontWeight(.medium)
                    .foregroundStyle(payee.isActive ? theme.foreground : theme.secondaryLabel)
                    .strikethrough(!payee.isActive)
                WhileRowIsLive {
                    Button {
                        model.openTransactions(payee)
                    } label: {
                        name.lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help(payee.name)
                    .accessibilityAddTraits(.isLink)
                } picture: {
                    name.lineLimit(1)
                }
                if let count = payee.aliasCount, count > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "person.2")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                        VisionBadge(text: String(count), tone: .secondary, small: true)
                    }
                    .foregroundStyle(theme.secondaryLabel)
                    .fixedSize()
                }
                if payee.primaryRecipientId != nil {
                    VisionBadge(text: "→ \(payee.primaryRecipientName ?? "")", tone: .outline, small: true)
                        .help(payee.primaryRecipientName ?? "")
                        .layoutPriority(-1)
                }
            }
        }
    }

    private func accountCell(_ payee: OpenAPI.Recipient) -> some View {
        // `primary_bank_account || t("recipientsPage.none")`.
        let account = payee.primaryBankAccount.flatMap { $0.isEmpty ? nil : $0 }
        // A missing value reads "—" like the other tables; VoiceOver still says "None" (#34).
        let text = Text(account ?? "—")
            .font(.visionCallout.monospaced())
            .foregroundStyle(theme.secondaryLabel)
            .strikethrough(!payee.isActive)
        return WhileRowIsLive {
            text.lineLimit(1).truncationMode(.middle)
                .accessibilityLabel(account ?? strings.t(.recipientsPageNone))
                .textSelection(.enabled)
        } picture: {
            text.lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder
    private func categoryCell(_ payee: OpenAPI.Recipient) -> some View {
        if isEditing(payee) {
            CategoryPicker(
                pickers: shell.transactions.pickers, value: payee.defaultCategoryId, strings: strings
            ) { categoryId in
                EventTask.start { await model.setDefaultCategory(payee, to: categoryId) }
            }
            .accessibilityLabel("\(strings.t(.recipientsPageColCategory)): \(payee.name)")
        } else {
            VisionBadge(text: model.categoryText(payee), tone: .outline)
                .opacity(payee.defaultCategoryName == nil ? 0.7 : 1)
        }
    }

    @ViewBuilder
    private func notesCell(_ payee: OpenAPI.Recipient) -> some View {
        if isEditing(payee) {
            ObservationScope {
                TextField(
                    strings.t(.recipientsPageColNotes),
                    text: Binding(get: { model.editing?.notes ?? "" }, set: { model.editing?.notes = $0 })
                )
                .textFieldStyle(.vision)
                .onSubmit { EventTask.start { await model.saveEditing() } }
                .onExitCommand { model.cancelEditing() }
                .accessibilityLabel("\(strings.t(.recipientsPageColNotes)): \(payee.name)")
            }
        } else {
            let notes = payee.notes ?? ""
            let text = Text(notes.isEmpty ? "—" : notes)
                .font(.visionCallout)
                .foregroundStyle(theme.secondaryLabel)
                .strikethrough(!payee.isActive)
            WhileRowIsLive { text.lineLimit(1).help(notes) } picture: { text.lineLimit(1) }
        }
    }

    @ViewBuilder
    private func actionsCell(_ payee: OpenAPI.Recipient) -> some View {
        if isEditing(payee) {
            HStack(spacing: 4) {
                Button {
                    EventTask.start { await model.saveEditing() }
                } label: {
                    Image(systemName: "checkmark")
                }
                .buttonStyle(.vision(.ghost, size: .iconXs))
                .foregroundStyle(theme.primary)
                .help(strings.t(.ariaSave))
                .accessibilityLabel(strings.t(.ariaSave))
                Button {
                    model.cancelEditing()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.vision(.ghost, size: .iconXs))
                .foregroundStyle(theme.secondaryLabel)
                .help(strings.t(.ariaCancel))
                .accessibilityLabel(strings.t(.ariaCancel))
            }
        } else {
            WhileRowIsLive { rowMenu(payee) } picture: { VisionIconPicture(symbol: "ellipsis", size: .iconXs) }
        }
    }

    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private func rowActions(_ payee: OpenAPI.Recipient) -> some View {
        Button {
            model.startEditing(payee)
        } label: {
            Label(strings.t(.commonEdit), systemImage: "pencil")
        }
        Divider()
        Button {
            EventTask.start { await model.openRules(payee) }
        } label: {
            Label(strings.t(.recipientPatternsTitle), systemImage: "text.magnifyingglass")
        }
        if payee.primaryRecipientId != nil {
            Button {
                EventTask.start { await model.unmerge(payee) }
            } label: {
                Label(strings.t(.recipientsPageUnmerge), systemImage: "arrow.triangle.branch")
            }
            .disabled(model.isUnmerging)
        }
        Button {
            EventTask.start { await model.toggleStatus(payee) }
        } label: {
            Label(
                strings.t(payee.isActive ? "recipientsPage.markInactive" : "recipientsPage.markActive"),
                systemImage: payee.isActive ? "eye.slash" : "eye")
        }
        .disabled(model.isTogglingStatus)
        Divider()
        Button(role: .destructive) {
            model.requestDelete(payee)
        } label: {
            Label(strings.t(.commonDelete), systemImage: "trash")
        }
        .disabled(model.isDeleting)
    }

    /// The ••• menu: Edit, Match rules, Unlink (aliases), Mark inactive / active, Delete.
    private func rowMenu(_ payee: OpenAPI.Recipient) -> some View {
        Menu {
            rowActions(payee)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.vision(.ghost, size: .iconXs))
        .menuIndicator(.hidden)
        .fixedSize()
        .help(strings.t(.recipientsPageRowMenu, ["name": payee.name]))
        .accessibilityLabel(strings.t(.recipientsPageRowMenu, ["name": payee.name]))
    }
}

/// The dialogs of `/recipients`: the Delete payee alert and the Add payee, Merge payees and
/// Match rules sheets.
struct RecipientDialogs: ViewModifier {
    let model: RecipientsModel
    let shell: NativeShellModel
    let theme: VisionTheme

    private var strings: any Localizing { shell.strings }

    func body(content: Content) -> some View {
        content
            // `useConfirmDialog`, destructive. The buttons decide; the binding only reads.
            .visionAlert(
                title: model.deleteText()?.title ?? "",
                message: model.deleteText()?.message,
                isPresented: Binding(get: { model.pendingDelete != nil }, set: { _ in })
            ) {
                VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelDelete() }
                VisionDialogAction(model.deleteText()?.action ?? "", role: .destructive) {
                    EventTask.start { await model.confirmDelete() }
                }
            }
            .visionDialog(
                isPresented: Binding(
                    get: { model.add != nil },
                    set: { presented in
                        if !presented { model.closeAdd() }
                    }),
                metrics: VisionDialogMetrics(maxWidth: 448, padding: 0, spacing: 0)
            ) {
                themed(PayeeAddSheet(model: model, shell: shell))
            }
            // Escape and a click outside keep the selection; only Cancel resets it.
            .visionDialog(
                isPresented: Binding(
                    get: { model.merge.isOpen },
                    set: { presented in
                        if !presented { model.merge.dismiss() }
                    }),
                metrics: VisionDialogMetrics(maxWidth: 512, padding: 0, spacing: 0)
            ) {
                themed(PayeeMergeSheet(merge: model.merge, shell: shell))
            }
            .visionDialog(
                isPresented: Binding(
                    get: { model.rules != nil },
                    set: { presented in
                        if !presented { model.closeRules() }
                    }),
                metrics: VisionDialogMetrics(maxWidth: 672, padding: 0, spacing: 0)
            ) {
                themed(MatchRulesSheet(model: model, shell: shell))
            }
    }

    private func themed(_ sheet: some View) -> some View {
        sheet
            .environment(\.visionTheme, theme)
            .environment(\.colorScheme, theme.colorScheme)
            .environment(\.accountDialogHosted, true)
    }
}

/// `AddRecipientDialog`: Name and Notes (optional).
struct PayeeAddSheet: View {
    let model: RecipientsModel
    let shell: NativeShellModel
    @FocusState private var nameFocused: Bool
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }

    var body: some View {
        if let draft = model.add {
            let missingName = draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            AccountDialogFrame(
                title: strings.t(.formAddRecipientTitle), closeLabel: strings.t(.commonClose), width: 448
            ) {
                AccountField(label: strings.t(.formAddRecipientName)) {
                    TextField(
                        strings.t(.addRecNamePlaceholder),
                        text: Binding(get: { model.add?.name ?? "" }, set: { model.add?.setName($0) })
                    )
                    .textFieldStyle(.vision)
                    .focused($nameFocused)
                    .onSubmit(submit)
                    .accessibilityLabel(strings.t(.formAddRecipientName))
                    if missingName {
                        Text(strings.t(.formNameRequired))
                            .font(.visionFootnote)
                            .foregroundStyle(draft.showsNameError ? theme.destructive : theme.secondaryLabel)
                    }
                }
                AccountField(label: strings.t(.addRecNotesOptional)) {
                    TextEditor(text: Binding(get: { model.add?.notes ?? "" }, set: { model.add?.setNotes($0) }))
                        .visionTextEditor(minHeight: 64)
                        .visionTextEditorPlaceholder(
                            strings.t(.addRecNotesPlaceholder), shown: (model.add?.notes ?? "").isEmpty)
                        .frame(maxHeight: 120)
                        .accessibilityLabel(strings.t(.addRecNotesOptional))
                }
            } footer: {
                Spacer()
                Button(strings.t(.commonCancel)) { model.closeAdd() }
                    .keyboardShortcut(.cancelAction)
                Button(action: submit) {
                    HStack(spacing: 6) {
                        if draft.isSaving { ProgressView().controlSize(.small) }
                        Text(strings.t(.recipientsCreateButton))
                    }
                }
                .buttonStyle(.visionPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.isSaving || missingName)
            }
            .defaultFocus($nameFocused, true)
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                nameFocused = true
            }
            .onChange(of: model.addFocusRequest) { _, _ in nameFocused = true }
        }
    }

    private func submit() {
        EventTask.start { await model.submitAdd() }
    }
}

/// `MergeRecipientsDialog`: 1. the payee to keep, 2. the payees to merge into it.
struct PayeeMergeSheet: View {
    let merge: PayeeMergeState
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }

    var body: some View {
        AccountDialogFrame(
            title: strings.t(.mergeTitle), description: strings.t(.mergeDescription),
            closeLabel: strings.t(.commonClose), width: 512
        ) {
            if merge.loadFailed {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(theme.destructive)
                        .accessibilityHidden(true)
                    Text(strings.t(.mergeLoadFailed))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button(strings.t(.commonRetry)) {
                        EventTask.start { await merge.retryList() }
                    }
                    .buttonStyle(.visionOutline)
                    .controlSize(.small)
                    .disabled(merge.isLoadingList)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .fill(theme.destructive.opacity(0.08)))
            }
            AccountField(label: strings.t(.mergePrimaryRecipient)) {
                primaryStep
            }
            if merge.primaryId != nil {
                AccountField(label: strings.t(.mergeSelectAliases, ["n": String(merge.aliasIds.count)])) {
                    aliasStep
                }
            }
        } footer: {
            Spacer()
            Button(strings.t(.mergeCancel)) { merge.cancel() }
            Button {
                EventTask.start { await merge.confirm() }
            } label: {
                HStack(spacing: 6) {
                    if merge.isMerging { ProgressView().controlSize(.small) }
                    Text(merge.confirmTitle(strings))
                }
            }
            // No Return shortcut: a merge cannot be undone in full, and Return in a search field
            // picks a payee (A18-3).
            .buttonStyle(.visionPrimary)
            .disabled(!merge.canMerge)
        }
        .frame(minHeight: 420)
        .onExitCommand { merge.dismiss() }
        .task { await merge.loadList() }
    }

    @ViewBuilder
    private var primaryStep: some View {
        if merge.showsLoading {
            SkeletonBar(width: nil, height: 36)
                .accessibilityLabel(strings.t(.commonLoading))
        }
        if let primary = merge.primary {
            HStack(spacing: 8) {
                Image(systemName: "checkmark")
                    .foregroundStyle(theme.gain)
                    .accessibilityHidden(true)
                Text(primary.name)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button {
                    merge.clearPrimary()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.vision(.ghost, size: .iconXs))
                .foregroundStyle(theme.secondaryLabel)
                .help(strings.t(.ariaClearSelection))
                .accessibilityLabel(strings.t(.ariaClearSelection))
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .strokeBorder(theme.border, lineWidth: 1))
        } else if merge.payees != nil && !merge.loadFailed {
            PayeeSearchList(
                search: Binding(get: { merge.primarySearch }, set: { merge.primarySearch = $0 }),
                placeholder: strings.t(.mergeSearchPrimary), emptyText: strings.t(.mergeNoResults),
                payees: merge.primaryOptions, maxHeight: 140, strings: strings,
                isChecked: nil, select: { merge.selectPrimary($0.id) })
        }
    }

    @ViewBuilder
    private var aliasStep: some View {
        let selected = merge.selectedAliases
        if !selected.isEmpty {
            FlowLayout(spacing: 4) {
                ForEach(selected) { payee in
                    Button {
                        merge.toggleAlias(payee.id)
                    } label: {
                        HStack(spacing: 4) {
                            Text(payee.name)
                                .lineLimit(1)
                            Image(systemName: "xmark")
                                .imageScale(.small)
                                .accessibilityHidden(true)
                        }
                        .font(.visionCaption.weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(theme.foreground.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(strings.t(.mergeRemoveAlias, ["name": payee.name]))
                }
            }
        }
        PayeeSearchList(
            search: Binding(get: { merge.aliasSearch }, set: { merge.aliasSearch = $0 }),
            placeholder: strings.t(.mergeSearchAliases), emptyText: strings.t(.mergeNoResults),
            payees: merge.aliasOptions, maxHeight: 180, strings: strings,
            isChecked: { merge.aliasIds.contains($0.id) }, select: { merge.toggleAlias($0.id) })
    }
}

/// A search field over a scrolling list of payees (`Command` with `CommandInput`): aliases
/// read `merge.aliasOf`; with `isChecked`, each row shows its check.
struct PayeeSearchList: View {
    @Binding var search: String
    let placeholder: String
    let emptyText: String
    let payees: [OpenAPI.Recipient]
    let maxHeight: CGFloat
    let strings: any Localizing
    let isChecked: ((OpenAPI.Recipient) -> Bool)?
    let select: (OpenAPI.Recipient) -> Void
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(theme.tertiaryLabel)
                    .accessibilityHidden(true)
                TextField(placeholder, text: $search)
                    .textFieldStyle(.plain)
                    // Return picks the one payee left by the search.
                    .onSubmit {
                        guard !search.isEmpty, payees.count == 1, let only = payees.first,
                            isChecked?(only) != true
                        else { return }
                        select(only)
                    }
                    .accessibilityLabel(placeholder)
            }
            .padding(8)
            Divider()
            if payees.isEmpty {
                Text(emptyText)
                    .font(.visionCallout)
                    .foregroundStyle(theme.secondaryLabel)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(payees) { payee in
                            row(payee)
                        }
                    }
                    .padding(4)
                }
                .frame(maxHeight: maxHeight)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .strokeBorder(theme.border, lineWidth: 1))
    }

    private func row(_ payee: OpenAPI.Recipient) -> some View {
        let checked = isChecked?(payee) ?? false
        return Button {
            select(payee)
        } label: {
            HStack(spacing: 6) {
                if isChecked != nil {
                    Image(systemName: "checkmark")
                        .imageScale(.small)
                        .opacity(checked ? 1 : 0)
                        .accessibilityHidden(true)
                }
                Text(payee.name)
                    .foregroundStyle(payee.primaryRecipientId != nil ? theme.secondaryLabel : theme.foreground)
                    .lineLimit(1)
                if payee.primaryRecipientId != nil {
                    Text(strings.t(.mergeAliasOf, ["name": payee.primaryRecipientName ?? ""]))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(checked ? AccessibilityTraits.isSelected : [])
    }
}

/// `RecipientPatternsDialog`: the payee's rules with their Active switch and ••• menu (Edit,
/// Delete), the inline add / edit form with Preview, and Add pattern. The Delete pattern
/// alert is attached inside the sheet.
struct MatchRulesSheet: View {
    let model: RecipientsModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }

    var body: some View {
        if let state = model.rules {
            AccountDialogFrame(
                title: strings.t(.recipientPatternsTitle),
                description: "\(state.recipientName) — \(strings.t(.recipientPatternsSubtitle))",
                closeLabel: strings.t(.commonClose), width: 672
            ) {
                if state.loadFailed {
                    OwesErrorCard(strings: strings) { await model.reloadRules() }
                }
                if let patterns = state.patterns {
                    if state.showsEmpty {
                        VisionEmptyState(symbol: "text.magnifyingglass", title: strings.t(.recipientPatternsEmpty)) {
                            EmptyView()
                        }
                        .padding(.vertical, 12)
                    } else if !patterns.isEmpty {
                        AdminCard(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(patterns.enumerated()), id: \.element.id) { index, rule in
                                    if index > 0 { Divider() }
                                    ruleRow(rule, state: state)
                                }
                            }
                        }
                    }
                    if let form = state.form {
                        MatchRuleFormCard(model: model, form: form, state: state, strings: strings)
                    } else {
                        Button {
                            model.startNewRule()
                        } label: {
                            Label(strings.t(.recipientPatternsAddBtn), systemImage: "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.visionOutline)
                    }
                } else if !state.loadFailed {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .accessibilityLabel(strings.t(.commonLoading))
                }
            } footer: {
                Spacer()
                Button(strings.t(.commonClose)) { model.closeRules() }
                    .keyboardShortcut(.cancelAction)
            }
            .frame(minHeight: 360)
            // Attached inside the sheet so it presents over it.
            .visionAlert(
                title: strings.t(.recipientPatternsDeleteTitle),
                message: strings.t(.recipientPatternsDeleteDesc),
                isPresented: Binding(get: { model.rules?.pendingDelete != nil }, set: { _ in })
            ) {
                VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelRuleDelete() }
                VisionDialogAction(strings.t(.recipientPatternsDeleteConfirm), role: .destructive) {
                    EventTask.start { await model.confirmRuleDelete() }
                }
            }
        }
    }

    private func ruleRow(_ rule: OpenAPI.RecipientPattern, state: MatchRulesState) -> some View {
        let kindLabel = MatchRuleKind(rule.patternKind).map { strings.t($0.labelKey) } ?? rule.patternKind.rawValue
        return HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(rule.pattern)
                        .font(.visionCallout.monospaced())
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    VisionBadge(text: kindLabel, tone: .outline, small: true)
                    if rule.caseSensitive {
                        VisionBadge(text: "Aa", tone: .outline, small: true)
                            .help(strings.t(.recipientPatternsCaseSensitive))
                            .accessibilityLabel(strings.t(.recipientPatternsCaseSensitive))
                    }
                    if rule.source != .user {
                        VisionBadge(text: strings.t(.recipientPatternsSource, of: rule.source.rawValue), tone: .secondary, small: true)
                    }
                    if rule.needsReview == true {
                        VisionBadge(text: strings.t(.recipientPatternsNeedsReview), tone: .warning, small: true)
                            .help(strings.t(.recipientPatternsNeedsReviewHint))
                            .accessibilityLabel(strings.t(.recipientPatternsNeedsReviewHint))
                    }
                }
                if let notes = rule.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
            Spacer(minLength: 8)
            Toggle(
                strings.t(.recipientPatternsActiveFor, ["pattern": rule.pattern]),
                isOn: Binding(get: { rule.isActive }, set: { _ in EventTask.start { await model.toggleRule(rule) } })
            )
            .toggleStyle(.visionSwitchLabelless)
            .labelsHidden()
            .disabled(state.isSaving)
            .accessibilityLabel(strings.t(.recipientPatternsActiveFor, ["pattern": rule.pattern]))
            Menu {
                Button {
                    model.editRule(rule)
                } label: {
                    Label(strings.t(.commonEdit), systemImage: "pencil")
                }
                Divider()
                Button(role: .destructive) {
                    model.requestRuleDelete(rule)
                } label: {
                    Label(strings.t(.commonDelete), systemImage: "trash")
                }
                .disabled(state.isDeleting)
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.button)
            .buttonStyle(.vision(.ghost, size: .iconXs))
            .menuIndicator(.hidden)
            .fixedSize()
            .help(strings.t(.recipientPatternsRowMenu, ["pattern": rule.pattern]))
            .accessibilityLabel(strings.t(.recipientPatternsRowMenu, ["pattern": rule.pattern]))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(state.editingId == rule.id ? theme.primary.opacity(0.12) : Color.clear)
        .opacity(rule.isActive ? 1 : 0.6)
        .accessibilityElement(children: .contain)
    }
}

/// The inline add / edit form of Match rules: Pattern with Preview, Kind, Priority, Notes and
/// Case sensitive, then Cancel and Save.
struct MatchRuleFormCard: View {
    let model: RecipientsModel
    let form: MatchRuleForm
    let state: MatchRulesState
    let strings: any Localizing
    @FocusState private var patternFocused: Bool
    @Environment(\.visionTheme) private var theme

    var body: some View {
        AdminCard(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                AccountField(label: strings.t(.recipientPatternsPatternLabel)) {
                    HStack(spacing: 8) {
                        TextField(
                            strings.t(.recipientPatternsPatternPlaceholder),
                            text: Binding(
                                get: { model.rules?.form?.pattern ?? "" }, set: { model.rules?.setPattern($0) })
                        )
                        .textFieldStyle(.vision)
                        .font(.visionBody.monospaced())
                        .focused($patternFocused)
                        .onSubmit(save)
                        .accessibilityLabel(strings.t(.recipientPatternsPatternLabel))
                        Button {
                            EventTask.start { await model.previewRule() }
                        } label: {
                            HStack(spacing: 6) {
                                if state.isPreviewing {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "eye")
                                }
                                Text(strings.t(.recipientPatternsPreviewBtn))
                            }
                        }
                        .buttonStyle(.visionOutline)
                        .disabled(!form.canSave || state.isPreviewing)
                    }
                    if let count = state.previewCount {
                        Text(
                            count > 0
                                ? strings.t(.recipientPatternsPreviewCount, ["n": String(count)])
                                : strings.t(.recipientPatternsPreviewZero)
                        )
                        .font(.visionFootnote)
                        .foregroundStyle(count > 0 ? theme.primary : theme.secondaryLabel)
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    AccountField(label: strings.t(.recipientPatternsKindLabel)) {
                        VisionSelect(
                            selection: Binding(
                                get: { model.rules?.form?.kind ?? .literalPrefix }, set: { model.rules?.setKind($0) }),
                            options: MatchRuleKind.allCases.map { kind in
                                VisionSelectOption(value: kind, title: strings.t(kind.labelKey))
                            },
                            accessibilityLabel: strings.t(.recipientPatternsKindLabel), expands: true)
                    }
                    AccountField(label: strings.t(.recipientPatternsPriorityLabel)) {
                        TextField(
                            "",
                            text: Binding(
                                get: { model.rules?.form?.priorityText ?? "" }, set: { model.rules?.setPriority($0) })
                        )
                        .textFieldStyle(.vision)
                        .frame(width: 90)
                        .onSubmit(save)
                        .accessibilityLabel(strings.t(.recipientPatternsPriorityLabel))
                    }
                }
                AccountField(label: strings.t(.recipientPatternsNotesLabel)) {
                    TextField(
                        strings.t(.recipientPatternsNotesPlaceholder),
                        text: Binding(get: { model.rules?.form?.notes ?? "" }, set: { model.rules?.setNotes($0) })
                    )
                    .textFieldStyle(.vision)
                    .onSubmit(save)
                    .accessibilityLabel(strings.t(.recipientPatternsNotesLabel))
                }
                Toggle(
                    strings.t(.recipientPatternsCaseSensitive),
                    isOn: Binding(
                        get: { model.rules?.form?.caseSensitive ?? false }, set: { model.rules?.setCaseSensitive($0) })
                )
                .toggleStyle(.visionSwitch)
                HStack(spacing: 8) {
                    Spacer()
                    Button(strings.t(.commonCancel)) { model.cancelRuleForm() }
                        .buttonStyle(.visionOutline)
                    Button(action: save) {
                        HStack(spacing: 6) {
                            if state.isSaving { ProgressView().controlSize(.small) }
                            Text(strings.t(.recipientPatternsSaveBtn))
                        }
                    }
                    .buttonStyle(.visionPrimary)
                    .disabled(!form.canSave || !form.priorityIsValid || state.isSaving)
                }
            }
        }
        .onAppear { patternFocused = true }
    }

    private func save() {
        EventTask.start { await model.saveRule() }
    }
}
