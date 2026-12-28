import CoreTransferable
public import SwiftUI
import UniformTypeIdentifiers
public import VisionNativeCore

/// `/categories` (apps/frontend/src/pages/CategoriesPage.tsx) in SwiftUI: the category tree
/// as one list of rows with a disclosure chevron, the name linking to its transactions, the
/// subtree count, the Inactive badge, the description and a ••• menu (Edit, Merge category,
/// Mark inactive / active with an Undo notice, Delete). The View menu holds Show inactive and
/// Expand all / Collapse all; Add category is the one primary action.
public struct CategoriesView: View, Sendable {
    private let model: CategoriesModel
    private let shell: NativeShellModel
    @State private var selection = ListSelection<CategoryID>()
    @Environment(\.visionTheme) private var theme

    public init(model: CategoriesModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }

    static var symbol: String {
        NavigationRegistry.matchItem(path: CategoriesScreen.path)?.symbol ?? "tag"
    }

    public var body: some View {
        ScrollViewReader { proxy in page { proxy.scrollTo($0) } }
    }

    private func copiedText(_ rows: [CategoryTreeRow]) -> String {
        rows.map { CategoryTree.pathLabel($0.node) }.joined(separator: "\n")
    }

    private func page(reveal: @escaping (CategoryID) -> Void) -> some View {
        AdminPage {
            VisionPageHeader(
                title: strings.t(.categoriesTitle), subtitle: model.nodes == nil ? "" : model.subtitle,
                symbol: Self.symbol
            ) {
                if model.nodes != nil && model.error == nil {
                    viewMenu
                    Button {
                        model.openCreate()
                    } label: {
                        Label(strings.t(.formAddCategoryTitle), systemImage: "plus")
                    }
                    .buttonStyle(.visionPrimary)
                }
            }
            content(reveal: reveal)
        }
        .task { await model.appear() }
        .onDisappear { model.disappear() }
        .overlay(alignment: .bottom) {
            ActionNotice(
                notice: model.notice, strings: strings,
                actionTitle: model.notice.flatMap { model.actionTitle(for: $0) },
                duration: model.notice.map { model.duration(of: $0) } ?? CategoriesModel.noticeDuration,
                action: { EventTask.start { await model.undo() } },
                clear: { model.clearNotice($0) },
                bindsUndoShortcut: model.hasUndo)
        }
        .modifier(CategoryDialogs(model: model, shell: shell, theme: theme))
    }

    /// The View menu: Show inactive, then Expand all / Collapse all.
    private var viewMenu: some View {
        let tree = model.tree
        let allExpanded = tree.allExpanded(model.expanded)
        return Menu {
            Toggle(
                strings.t(.commonIncludeInactive),
                isOn: Binding(get: { model.showAll }, set: { model.setShowAll($0) }))
            Divider()
            Button {
                model.toggleExpandAll()
            } label: {
                Label(
                    strings.t(allExpanded ? "categoriesPage.collapseAll" : "categoriesPage.expandAll"),
                    systemImage: allExpanded ? "folder" : "folder.badge.plus")
            }
            .disabled(tree.branchIds.isEmpty)
        } label: {
            Label(strings.t(.txPageViewMenu), systemImage: "slider.horizontal.3")
        }
        .visionViewMenu()
        .accessibilityLabel(strings.t(.txPageViewMenu))
    }

    @ViewBuilder
    private func content(reveal: @escaping (CategoryID) -> Void) -> some View {
        if model.isLoading {
            AdminCard {
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonBar(width: 176, height: 22)
                    ForEach(0..<6, id: \.self) { _ in
                        SkeletonBar(width: nil, height: 40)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(strings.t(.commonLoading))
        } else if let error = model.error {
            AccountsErrorCard(
                message: strings.t(.categoriesPageError, ["msg": error.localizedDescription]),
                strings: strings
            ) {
                EventTask.start { await model.retry() }
            }
        } else {
            let rows = model.rows
            AdminCard(padding: 0) {
                if rows.isEmpty {
                    VisionEmptyState(symbol: Self.symbol, title: strings.t(.categoriesPageEmpty)) { EmptyView() }
                } else {
                    let tree = model.tree
                    let expanded = model.expanded
                    let palette = shell.statistics?.model.categoryListPalette ?? [:]
                    SelectableRows(
                        rows: rows, selection: selection, text: copiedText, name: { CategoryTree.pathLabel($0.node) }, open: { model.openEdit($0.node) },
                        delete: { if !model.isDeleting, !$0.isBranch { model.requestDelete($0.node) } },
                        sideways: { model.outlineStep(from: $0.id, opens: $1) }, reveal: reveal
                    ) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                if index > 0 { Divider().opacity(0.5) }
                                CategoryTreeRowView(
                                    model: model, row: row, tree: tree, isExpanded: expanded.contains(row.id),
                                    strings: strings, rootHue: palette[row.node.id]
                                )
                                .onTapGesture(count: 2) { model.openEdit(row.node) }
                                .onTapGesture { selection.click(row.id, in: rows.map(\.id)) }
                                .modifier(RowSelectionFill(id: row.id, selection: selection))
                                .modifier(CategoryRowMove(node: row.node, model: model))
                            }
                        }
                    }
                    .overlay { ListFocusRing(selection: selection) }
                }
            }
        }
    }
}

/// Drags a category onto another one to put it there, as folders move in a Mac outline. Dragged out
/// of the window it is the category's name.
private struct CategoryRowMove: ViewModifier {
    let node: OpenAPI.CategoryNode
    let model: CategoriesModel
    @State private var isTarget = false
    @Environment(\.visionTheme) private var theme

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTarget {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.sm, style: .continuous)
                        .strokeBorder(theme.primary, lineWidth: 2)
                        .padding(2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .draggable(CategoryDrag(id: node.id, name: CategoryTree.pathLabel(node)))
            .dropDestination(for: CategoryDrag.self) { drops, _ in
                guard let drop = drops.first, model.canMove(drop.id, under: node.id) else { return false }
                // lint:allow fire-and-forget-task a write that started runs to its end
                Task { await model.move(drop.id, under: node.id) }
                return true
            } isTargeted: {
                isTarget = $0
            }
    }
}

nonisolated private struct CategoryDrag: Codable, Transferable, Sendable {
    let id: CategoryID
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "com.vaultvoyager.vision.category"))
        ProxyRepresentation(exporting: \.name)
    }
}

/// One row of the tree: indentation, the chevron on branches, the name link (bold for roots,
/// secondary for children, struck through when inactive), the subtree count, the Inactive
/// badge, the description and the ••• menu.
struct CategoryTreeRowView: View {
    let model: CategoriesModel
    let row: CategoryTreeRow
    let tree: CategoryTree
    let isExpanded: Bool
    let strings: any Localizing
    let rootHue: Int?
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var node: OpenAPI.CategoryNode { row.node }
    private var label: String { CategoryTree.pathLabel(node) }

    var body: some View {
        HStack(spacing: 8) {
            if row.isBranch {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { model.toggleExpanded(node.id) }
                } label: {
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.vision(.ghost, size: .iconXs))
                .foregroundStyle(theme.secondaryLabel)
                .accessibilityLabel(
                    strings.t(.ariaSubcategories, ["name": label]))
                .accessibilityValue(Text(verbatim: VisionDisclosureState.spoken(expanded: isExpanded, strings: strings)))
            } else {
                Color.clear
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            }
            if row.level == 0 {
                let slot = CategoryColorSlots.Slot(palette: rootHue ?? CategoryColorSlots.base(node.name), shade: 0)
                Image(systemName: row.isBranch ? (isExpanded ? "folder.fill" : "folder") : "tag.fill")
                    .foregroundStyle(node.isActive ? StatisticsCategoryDonut.color(slot, theme: theme) : theme.secondaryLabel)
                    .frame(width: 20)
                    .accessibilityHidden(true)
            }
            Button {
                model.openTransactions(node)
            } label: {
                Text(node.name)
                    .fontWeight(row.level == 0 ? .semibold : .regular)
                    .foregroundStyle(nameColor)
                    .strikethrough(!node.isActive)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help(label)
            .accessibilityAddTraits(.isLink)
            if !node.isActive {
                VisionBadge(text: strings.t(.categoriesPageStatusInactive), tone: .muted, small: true)
            }
            if let description = node.description, !description.isEmpty {
                Text(description)
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 200, alignment: .leading)
            }
            Spacer(minLength: 8)
            if row.isBranch {
                Text(String(tree.subtreeCount(node.id)))
                    .font(.visionCallout.monospacedDigit()).foregroundStyle(theme.secondaryLabel)
                    .frame(minWidth: 32, alignment: .trailing)
            }
            rowMenu
        }
        .padding(.leading, CGFloat(row.level) * 20 + 12)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .contextMenu { rowActions }
        .modifier(RowAccessibility(name: label) { model.openEdit(node) })
    }

    private var nameColor: Color {
        if !node.isActive { return theme.secondaryLabel }
        return row.level == 0 ? theme.foreground : theme.secondaryLabel
    }

    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private var rowActions: some View {
        Button {
            model.openEdit(node)
        } label: {
            Label(strings.t(.commonEdit), systemImage: "pencil")
        }
        Button {
            model.openMerge(node)
        } label: {
            Label(strings.t(.categoriesPageMergeTitle), systemImage: "arrow.triangle.merge")
        }
        .disabled(!tree.canMerge(node))
        Button {
            EventTask.start { await model.toggleStatus(node) }
        } label: {
            Label(
                strings.t(node.isActive ? "categoriesPage.markInactive" : "categoriesPage.markActive"),
                systemImage: node.isActive ? "eye.slash" : "eye")
        }
        .disabled(model.isTogglingStatus)
        Divider()
        Button(role: .destructive) {
            model.requestDelete(node)
        } label: {
            Label {
                Text(strings.t(.commonDelete))
                if row.isBranch {
                    // The web helper line: `type-footnote text-label-secondary`.
                    Text(strings.t(.categoriesPageDeleteChildrenFirst))
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
            } icon: {
                Image(systemName: "trash")
            }
        }
        .disabled(model.isDeleting || row.isBranch)
    }

    /// The ••• menu: Edit, Merge category, Mark inactive / active, then Delete.
    private var rowMenu: some View {
        Menu {
            rowActions
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(.vision(.ghost, size: .iconSm))
        .menuIndicator(.hidden)
        .fixedSize()
        .help(strings.t(.categoriesPageRowMenu, ["name": label]))
        .accessibilityLabel(strings.t(.categoriesPageRowMenu, ["name": label]))
    }
}

/// The dialogs of `/categories`: Add / Edit category, Merge category and the Delete category
/// alert.
struct CategoryDialogs: ViewModifier {
    let model: CategoriesModel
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
    private static var metrics: VisionDialogMetrics {
        VisionDialogMetrics(maxWidth: AccountDialogFrame<EmptyView, EmptyView>.defaultWidth, padding: 0, spacing: 0)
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
            .visionDialog(
                isPresented: binding({ model.form != nil }, close: { model.closeForm() }), metrics: Self.metrics
            ) {
                themed(CategoryNodeSheet(model: model, shell: shell))
            }
            .visionDialog(
                isPresented: binding({ model.merge != nil }, close: { model.closeMerge() }), metrics: Self.metrics
            ) {
                themed(CategoryMergeSheet(model: model, shell: shell))
            }
    }

    private func themed(_ sheet: some View) -> some View {
        sheet
            .environment(\.visionTheme, theme)
            .environment(\.colorScheme, theme.colorScheme)
            .environment(\.accountDialogHosted, true)
    }
}

/// `CategoryNodeDialog`: Name, Parent category and Description.
struct CategoryNodeSheet: View {
    let model: CategoriesModel
    let shell: NativeShellModel
    @FocusState private var nameFocused: Bool
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }

    var body: some View {
        if let form = model.form {
            let missingName = form.body == nil
            AccountDialogFrame(title: strings.t(form.titleKey), closeLabel: strings.t(.commonClose), width: 448) {
                AccountField(label: strings.t(.categoriesPageNodeName)) {
                    TextField(
                        "", text: Binding(get: { model.form?.name ?? "" }, set: { model.form?.setName($0) })
                    )
                    .textFieldStyle(.vision)
                    .focused($nameFocused)
                    .onSubmit(submit)
                    .accessibilityLabel(strings.t(.categoriesPageNodeName))
                    if missingName {
                        Text(strings.t(.validationRequired))
                            .font(.visionFootnote)
                            .foregroundStyle(form.showsNameError ? theme.destructive : theme.secondaryLabel)
                    }
                }
                AccountField(label: strings.t(.categoriesPageParent)) {
                    VisionSelect(
                        selection: Binding(
                            get: { ParentChoice(model.form?.parentId) },
                            set: { model.form?.parentId = $0.parentId }),
                        options: parentOptions,
                        accessibilityLabel: strings.t(.categoriesPageParent), expands: true)
                }
                AccountField(label: strings.t(.addCatDescriptionOptional)) {
                    TextEditor(
                        text: Binding(get: { model.form?.description ?? "" }, set: { model.form?.setDescription($0) })
                    )
                    .visionTextEditor(minHeight: 64)
                    .frame(maxHeight: 120)
                    .accessibilityLabel(strings.t(.addCatDescriptionOptional))
                }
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
                .disabled(model.isSavingForm || missingName)
            }
            .defaultFocus($nameFocused, true)
            .task {
                await Task.yield()
                guard !Task.isCancelled else { return }
                nameFocused = true
            }
            .onChange(of: model.nameFocusRequest) { _, _ in nameFocused = true }
        }
    }

    /// The parent select's choices: the root, or one category.
    private enum ParentChoice: Hashable {
        case root
        case node(CategoryID)

        init(_ id: CategoryID?) { self = id.map { .node($0) } ?? .root }

        var parentId: CategoryID? {
            switch self {
            case .root: return nil
            case .node(let id): return id
            }
        }
    }

    private var parentOptions: [VisionSelectOption<ParentChoice>] {
        var options = [VisionSelectOption(value: ParentChoice.root, title: strings.t(.categoriesPageRoot))]
        for node in model.parentOptions {
            options.append(VisionSelectOption(value: ParentChoice.node(node.id), title: CategoryTree.pathLabel(node)))
        }
        return options
    }

    private func submit() {
        EventTask.start { await model.submitForm() }
    }
}

/// `CategoryMergeDialog`: the source card, Merge into, and the selection summary.
struct CategoryMergeSheet: View {
    let model: CategoriesModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }

    var body: some View {
        if let draft = model.merge {
            AccountDialogFrame(
                title: strings.t(.categoriesPageMergeTitle), description: strings.t(.categoriesPageMergeDescription),
                closeLabel: strings.t(.commonClose),
                width: 448
            ) {
                AdminCard(padding: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.t(.categoriesPageMergeSourceLabel))
                            .font(.visionFootnote)
                            .foregroundStyle(theme.secondaryLabel)
                        Text(CategoryTree.pathLabel(draft.source))
                            .fontWeight(.medium)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                AccountField(label: strings.t(.categoriesPageMergeTarget)) {
                    VisionSelect(
                        selection: Binding<CategoryID?>(get: { model.merge?.targetId }, set: { model.merge?.targetId = $0 }),
                        entries: model.mergeTargets.map {
                            VisionSelectEntry.option(VisionSelectOption(value: $0.id, title: CategoryTree.pathLabel($0)))
                        },
                        placeholder: "—", accessibilityLabel: strings.t(.categoriesPageMergeTarget), expands: true)
                }
                if let summary = model.mergeSummary {
                    Text(summary)
                        .font(.visionCallout)
                        .foregroundStyle(theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                Spacer()
                Button(strings.t(.commonCancel)) { model.closeMerge() }
                    .keyboardShortcut(.cancelAction)
                Button {
                    EventTask.start { await model.confirmMerge() }
                } label: {
                    HStack(spacing: 6) {
                        if draft.isMerging { ProgressView().controlSize(.small) }
                        Text(strings.t(.categoriesPageMergeConfirm))
                    }
                }
                .buttonStyle(.visionPrimary)
                .keyboardShortcut(.defaultAction)
                .disabled(!draft.canMerge)
            }
        }
    }
}
