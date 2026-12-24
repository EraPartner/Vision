import SwiftUI
import VisionNativeCore

private extension EnvironmentValues {
    @Entry var pickerListWidth: CGFloat = 336
}

/// One row of a searchable picker popover.
struct PickerOption: Identifiable {
    let id: String
    let title: String
    var detail: String?
    var depth = 0
    var isSelected = false
    /// The italic "none" row.
    var isNone = false
    /// A leading symbol in the accent colour in place of the check mark (a create row).
    var symbol: String?
    let pick: () -> Void
}

/// The closed face shared by the comboboxes: the label (or the placeholder in the tertiary
/// colour) and an up-down chevron, opening `content` in a popover.
struct PickerButton<Content: View>: View {
    let label: String?
    let placeholder: String
    var invalid = false
    var disabled = false
    /// The field's own name (From account, To account): two pickers on one form otherwise read
    /// the same placeholder or account name with nothing saying which field it is.
    var accessibilityName: String? = nil
    @Binding var isOpen: Bool
    @FocusState private var triggerFocused: Bool
    @Namespace private var triggerScope
    @Environment(\.resetFocus) private var resetFocus
    @State private var measuredWidth: CGFloat = 336
    @ViewBuilder let content: () -> Content
    @Environment(\.visionTheme) var theme

    /// The spoken name: the field's name when given, else the visible label or placeholder.
    static func spokenName(field: String?, label: String?, placeholder: String) -> String {
        field ?? label ?? placeholder
    }

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 6) {
                (label.map { Text(verbatim: $0).foregroundStyle(theme.foreground) }
                    ?? Text(verbatim: placeholder).visionPlaceholder(theme: theme))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.visionCaption.weight(.medium))
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.visionOutline)
        .disabled(disabled)
        // Keep one editable Tab stop even when keyboard navigation is disabled.
        .focusable(false)
        .focusable(!disabled, interactions: .edit)
        .focused($triggerFocused)
        .prefersDefaultFocus(!disabled, in: triggerScope)
        .focusScope(triggerScope)
        // Its own focus: inside a focused panel the inherited `isFocused` is true for every
        // control, which the button style ignores, so the trigger drew no ring at all (#61).
        // The outline style's own ring uses the same shape, so where both draw they coincide.
        .visionFocusRing(triggerFocused, cornerRadius: VisionControlMetrics.radius)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { measuredWidth = $0 }
        .onChange(of: isOpen) { _, open in
            if !open, !disabled { resetFocus(in: triggerScope) }
        }
        .onKeyPress(keys: [.space, .return, .downArrow]) { _ in
            isOpen = true
            return .handled
        }
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(invalid ? theme.destructive : Color.clear, lineWidth: 1)
        )
        .accessibilityLabel(Text(verbatim: Self.spokenName(field: accessibilityName, label: label, placeholder: placeholder)))
        .accessibilityValue(label ?? placeholder)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            content()
                .onExitCommand { isOpen = false }
                .environment(\.visionTheme, theme)
                .environment(\.pickerListWidth, min(480, max(280, measuredWidth)))
        }
    }
}

/// The popover body of a combobox (`Command`): a search field over a scrolling list with a
/// check mark on the selected row, or the empty text. Like cmdk, one row is active: the first
/// after each search, moved by the arrow keys or the pointer, highlighted, and chosen by Return.
struct PickerList: View {
    @Binding var search: String
    let searchPlaceholder: String
    let emptyText: String?
    let options: [PickerOption]
    @FocusState private var searchFocused: Bool
    @Environment(\.pickerListWidth) private var listWidth
    @State private var activeRow: String?
    /// True while the pointer made the last active-row change, so hover never scrolls the list.
    @State private var activeByPointer = false
    /// True while an arrow key made the last change: only those are announced.
    @State private var activeByKeyboard = false
    @Environment(\.visionTheme) var theme

    init(search: Binding<String>, searchPlaceholder: String, emptyText: String?, options: [PickerOption]) {
        _search = search
        self.searchPlaceholder = searchPlaceholder
        self.emptyText = emptyText
        self.options = options
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(searchPlaceholder, text: $search)
                .textFieldStyle(.vision)
                .focused($searchFocused)
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.upArrow) { move(-1) }
                .onSubmit {
                    options.first { $0.id == activeRow }?.pick()
                }
            if options.isEmpty, let emptyText {
                Text(emptyText)
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            ForEach(options) { option in
                                row(option).id(option.id)
                            }
                        }
                    }
                    .frame(maxHeight: 280)
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: activeRow) { _, id in
                        // Keyboard moves reveal the row with the least scroll (nil anchor).
                        defer { activeByPointer = false }
                        guard let id, !activeByPointer else { return }
                        proxy.scrollTo(id)
                        // Focus stays in the search field, so the highlighted row is spoken.
                        if activeByKeyboard, let option = options.first(where: { $0.id == id }) {
                            activeByKeyboard = false
                            AccessibilityNotification.Announcement(
                                PickerActiveRow.announcement(title: option.title, detail: option.detail)
                            ).post()
                        }
                    }
                }
            }
        }
        .padding(8)
        .frame(width: listWidth)
        .defaultFocus($searchFocused, true)
        .onAppear { activeRow = options.first?.id }
        .task {
            await Task.yield()
            guard !Task.isCancelled else { return }
            searchFocused = true
        }
        .onChange(of: search) { _, _ in activeRow = options.first?.id }
        .onChange(of: options.map(\.id)) { _, ids in activeRow = PickerActiveRow.kept(activeRow, in: ids) }
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        guard !options.isEmpty else { return .ignored }
        activeByKeyboard = true
        activeRow = PickerActiveRow.moved(activeRow, by: delta, in: options.map(\.id))
        return .handled
    }

    private func row(_ option: PickerOption) -> some View {
        Button(action: option.pick) {
            HStack(spacing: 8) {
                Image(systemName: option.symbol ?? "checkmark")
                    .imageScale(.small)
                    .foregroundStyle(option.symbol == nil ? theme.foreground : theme.primary)
                    .opacity(option.isSelected || option.symbol != nil ? 1 : 0)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .italic(option.isNone)
                        .foregroundStyle(
                            option.symbol != nil ? theme.primary : option.isNone ? theme.secondaryLabel : theme.foreground)
                        .lineLimit(2)
                    if let detail = option.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.visionFootnote)
                            .foregroundStyle(theme.secondaryLabel)
                            .lineLimit(2)
                    }
                }
                .padding(.leading, CGFloat(min(3, option.depth)) * 10)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // cmdk's `data-[selected=true]:bg-primary/10` marks the active row; the chosen value
        // keeps its check mark.
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.chip)
                .fill(option.id == activeRow ? theme.primary.opacity(0.10) : Color.clear))
        .onHover { hovering in
            guard hovering, activeRow != option.id else { return }
            activeByPointer = true
            activeRow = option.id
        }
        .accessibilityAddTraits(option.isSelected ? .isSelected : [])
    }
}

/// cmdk's active-item rules: the arrow keys step without wrapping (cmdk's `loop` is off), and a
/// list change keeps the active row while it is still listed, else activates the first.
nonisolated enum PickerActiveRow {
    /// What VoiceOver hears when the arrow keys move the highlight: the row and its detail.
    static func announcement(title: String, detail: String?) -> String {
        [title, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    static func moved(_ activeRow: String?, by delta: Int, in ids: [String]) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current = activeRow.flatMap({ ids.firstIndex(of: $0) }) else {
            return delta > 0 ? ids.first : ids.last
        }
        return ids[min(max(current + delta, 0), ids.count - 1)]
    }
    static func kept(_ activeRow: String?, in ids: [String]) -> String? {
        if let activeRow, ids.contains(activeRow) { return activeRow }
        return ids.first
    }
}

/// `RecipientCombobox`: "No payee" and the include-inactive recipients (or only the active
/// ones), the first page unsearched and a server search (debounced) while typing. With
/// `onCreate` (`allowCreate`), a typed name no listed payee has offers "Add {name}" first.
struct RecipientPicker: View {
    let pickers: PickerDataModel
    let value: RecipientID?
    var disabled = false
    var invalid = false
    var required = false
    /// `active`: only the active payees.
    var activeOnly = false
    let strings: any Localizing
    let onSelect: (RecipientID?) -> Void
    /// The create row's action, with the trimmed name.
    var onCreate: ((String) -> Void)?
    @State var isOpen = false
    @State var search = ""

    var body: some View {
        PickerButton(
            label: pickers.recipientName(value),
            placeholder: strings.t(value == nil && !invalid && !required ? .comboboxRecipientNone : .comboboxRecipientPlaceholder),
            invalid: invalid, disabled: disabled, isOpen: $isOpen
        ) {
            PickerList(
                search: $search, searchPlaceholder: strings.t(.comboboxRecipientSearch), emptyText: nil,
                options: options
            )
            .task(id: search) {
                try? await Task.sleep(for: PickerDataModel.searchDebounce)
                guard !Task.isCancelled else { return }
                await pickers.searchRecipients(search)
            }
        }
        .task(id: value) { await pickers.resolveRecipient(value) }
        .onChange(of: isOpen) { _, open in
            if !open { search = "" }
        }
    }

    private var listed: [OpenAPI.Recipient] {
        activeOnly ? pickers.activeRecipients(matching: search) : pickers.recipients(matching: search)
    }

    private var options: [PickerOption] {
        let shown = listed
        var options: [PickerOption] = []
        if let onCreate, let name = PickerDataModel.creatableName(search, listed: shown) {
            options.append(
                PickerOption(
                    id: "create", title: strings.t(.comboboxRecipientCreate, ["name": name]), symbol: "plus"
                ) {
                    isOpen = false
                    onCreate(name)
                })
        }
        if !required {
            options.append(
                PickerOption(id: "none", title: strings.t(.comboboxRecipientNone), isSelected: value == nil, isNone: true) {
                    pick(nil)
                })
        }
        for recipient in shown {
            options.append(
                PickerOption(
                    id: String(recipient.id.rawValue), title: recipient.name, isSelected: recipient.id == value
                ) {
                    pick(recipient.id)
                })
        }
        return options
    }

    private func pick(_ id: RecipientID?) {
        onSelect(id)
        isOpen = false
    }
}

/// `CategoryCombobox`: "No category" and the active categories by their full path, filtered
/// locally while typing.
struct CategoryPicker: View {
    let pickers: PickerDataModel
    let value: CategoryID?
    var disabled = false
    /// The first entry's title where clearing does not mean "No category".
    var noneTitle: String?
    /// The transaction's payee: without a category of its own, a transaction counts in the
    /// payee's default category, so the first entry says that when there is one.
    var payee: RecipientID?
    let strings: any Localizing
    let onSelect: (CategoryID?) -> Void
    @State var isOpen = false
    @State var search = ""

    var body: some View {
        PickerButton(
            label: value.flatMap { id in
                pickers.activeCategories.first(where: { $0.id == id }).map { CategoryPathText.display($0.path.joined(separator: ":")) }
            },
            placeholder: value == nil ? emptyTitle : strings.t(.comboboxCategoryPlaceholder),
            disabled: disabled, isOpen: $isOpen
        ) {
            PickerList(
                search: $search, searchPlaceholder: strings.t(.comboboxCategorySearch),
                emptyText: strings.t(.comboboxCategoryEmpty), options: options)
        }
        .task(id: payee) { await pickers.resolveRecipient(payee) }
        .onChange(of: isOpen) { _, open in
            if !open { search = "" }
        }
    }

    /// What no choice means: the payee's default category, or none.
    private var emptyTitle: String {
        strings.t(pickers.hasDefaultCategory(payee) ? .importReviewCategoryFromPayee : .comboboxCategoryNone)
    }

    private var options: [PickerOption] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        var options: [PickerOption] = []
        if query.isEmpty {
            options.append(
                PickerOption(
                    id: "none", title: noneTitle ?? emptyTitle, isSelected: value == nil,
                    isNone: true
                ) {
                    pick(nil)
                })
        }
        for node in pickers.activeCategories {
            let label = PickerDataModel.label(node)
            guard query.isEmpty || "\(label) \(node.id.rawValue)".lowercased().contains(query) else { continue }
            options.append(
                PickerOption(
                    id: String(node.id.rawValue), title: CategoryPathText.display(node.path.last ?? label),
                    detail: node.path.count > 1 ? CategoryPathText.display(node.path.dropLast().joined(separator: ":")) : nil,
                    depth: max(0, node.path.count - 1), isSelected: node.id == value
                ) {
                    pick(node.id)
                })
        }
        return options
    }

    private func pick(_ id: CategoryID?) {
        onSelect(id)
        isOpen = false
    }
}

/// `AccountCombobox`: the active accounts by display name (the account name beside it when
/// it differs), filtered locally; it always picks an existing account.
struct AccountPicker: View {
    let pickers: PickerDataModel
    /// The selected account's name.
    let value: String
    let placeholder: String
    var invalid = false
    var disabled = false
    /// See `PickerButton.accessibilityName`.
    var accessibilityName: String? = nil
    let strings: any Localizing
    let onPick: (String, AccountID) -> Void
    @State var isOpen = false
    @State var search = ""

    var body: some View {
        PickerButton(
            label: pickers.accountLabel(name: value), placeholder: placeholder, invalid: invalid, disabled: disabled,
            accessibilityName: accessibilityName, isOpen: $isOpen
        ) {
            PickerList(
                search: $search, searchPlaceholder: strings.t(.comboboxAccountSearch),
                emptyText: strings.t(.comboboxAccountEmpty), options: options)
        }
        .onChange(of: isOpen) { _, open in
            if !open { search = "" }
        }
    }

    private var options: [PickerOption] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let selected = value.trimmingCharacters(in: .whitespaces).lowercased()
        return pickers.accounts.compactMap { account in
            let display = account.displayName.flatMap { $0.isEmpty ? nil : $0 }
            let haystack = "\(display ?? "") \(account.name) \(account.id.rawValue)".lowercased()
            guard query.isEmpty || haystack.contains(query) else { return nil }
            return PickerOption(
                id: String(account.id.rawValue), title: display ?? account.name,
                detail: display != nil && display != account.name ? account.name : nil,
                isSelected: account.name.trimmingCharacters(in: .whitespaces).lowercased() == selected
            ) {
                onPick(account.name, account.id)
                search = ""
                isOpen = false
            }
        }
    }
}
