import SwiftUI
import VisionNativeCore

/// One choosable item of a `VisionSelect` (`SelectItem`).
struct VisionSelectOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var isDisabled = false
    /// A 12 pt dot before the title, in the trigger and the list (`h-3 w-3 rounded-full`).
    var swatch: Color?
    var id: Value { value }
}

/// What a `VisionSelect` list holds: items, `SelectLabel` group headings and `SelectSeparator` rules.
enum VisionSelectEntry<Value: Hashable> {
    case option(VisionSelectOption<Value>)
    case label(String)
    case separator
}

/// The `Select` (components/ui/select.tsx). The trigger is the input chrome (`h-9 rounded-control
/// border-input/70 bg-background/80 px-3 type-body`, hover/focus states and ring, one line of text
/// and a 16 pt `chevron.down` at 60%). The list is a popover of `glass-thick rounded-card p-1.5`
/// (`VisionGlassSurface(.thick)`), `max-h-96`, at least the trigger width and `min-w-[8rem]`; items
/// are `rounded-[card-6px] py-1.5 pl-8 pr-2 type-body`, the focused row `bg-primary/10`, the chosen
/// one marked with a primary check at the left, `data-[disabled]:opacity-50`.
///
/// Keyboard, as Radix: Return/Space on the trigger opens the list focused on the chosen item; Up and
/// Down move (skipping disabled items), Return selects, Escape closes, typing a letter jumps to the
/// next item starting with it. Hovering a row focuses it. `selection` nil shows `placeholder`
/// (`placeholder:text-label-tertiary`).
///
///     VisionSelect(selection: $currency, options: codes.map { .init(value: $0, title: $0) })
struct VisionSelect<Value: Hashable>: View {
    let selection: Binding<Value?>
    let entries: [VisionSelectEntry<Value>]
    var placeholder = ""
    /// The accessibility label of the trigger (the visible name lives in a `Label` next to it).
    var accessibilityLabel: String?
    /// `w-full`: the trigger fills the available width instead of fitting its title.
    var expands = false

    @Environment(\.visionTheme) private var theme
    @State private var isOpen = false
    @State private var triggerWidth: CGFloat = 0
    @FocusState private var triggerFocused: Bool

    init(
        selection: Binding<Value?>, entries: [VisionSelectEntry<Value>], placeholder: String = "",
        accessibilityLabel: String? = nil, expands: Bool = false
    ) {
        self.selection = selection
        self.entries = entries
        self.placeholder = placeholder
        self.accessibilityLabel = accessibilityLabel
        self.expands = expands
    }

    /// Picker-like: a non-optional selection over plain options.
    init(
        selection: Binding<Value>, options: [VisionSelectOption<Value>], placeholder: String = "",
        accessibilityLabel: String? = nil, expands: Bool = false
    ) {
        self.init(
            selection: Binding<Value?>(
                get: { selection.wrappedValue },
                set: { if let value = $0 { selection.wrappedValue = value } }),
            entries: options.map { .option($0) }, placeholder: placeholder,
            accessibilityLabel: accessibilityLabel, expands: expands)
    }

    private var selectedSwatch: Color? {
        for case .option(let option) in entries where option.value == selection.wrappedValue {
            return option.swatch
        }
        return nil
    }

    private var selectedTitle: String? {
        for case .option(let option) in entries where option.value == selection.wrappedValue {
            return option.title
        }
        return nil
    }

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            trigger
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { triggerWidth = $0 }
        .accessibilityValue(selectedTitle ?? placeholder)
        .visionAccessibilityLabel(accessibilityLabel)
        .focused($triggerFocused)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VisionSelectList(
                entries: entries, selection: selection, minWidth: max(triggerWidth, VisionSelectList<Value>.minWidth),
                dismiss: {
                    isOpen = false
                    triggerFocused = true
                })
        }
    }

    private var trigger: some View {
        // The trigger's own focus: a focused page or panel container makes the inherited
        // `isFocused` true for every field, so the chrome would never tell them apart (#61).
        VisionFieldChrome(isFocused: triggerFocused) {
            HStack(spacing: 8) {
                if let swatch = selectedSwatch {
                    Circle().fill(swatch).frame(width: 12, height: 12).accessibilityHidden(true)
                }
                (selectedTitle.map { Text(verbatim: $0).foregroundStyle(theme.foreground) }
                    ?? Text(verbatim: placeholder).visionPlaceholder(theme: theme))
                    .font(VisionControlMetrics.fieldFont)
                    .lineLimit(1)
                    .help(selectedTitle ?? "")
                if expands { Spacer(minLength: 0) }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.visionCaption.weight(.medium))
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: expands ? .infinity : nil, alignment: .leading)
        }
    }
}

/// The popover content of a `VisionSelect`: `SelectContent` + `SelectViewport` + items.
///
/// A long list makes only its visible rows. A row that is not made cannot take focus, so there the
/// list itself holds the focus and the keys, and `active` marks the row they are on.
private struct VisionSelectList<Value: Hashable>: View {
    let entries: [VisionSelectEntry<Value>]
    let selection: Binding<Value?>
    let minWidth: CGFloat
    let dismiss: () -> Void

    @Environment(\.visionTheme) private var theme
    @FocusState private var focused: Int?
    @FocusState private var listFocused: Bool
    @State private var active: Int?
    /// True while a key made the last change of `active`: only those scroll and are spoken.
    @State private var activeByKeyboard = false
    @State private var contentHeight: CGFloat = 0
    @State private var typed = SelectTypeahead()

    /// `min-w-[8rem]`.
    static var minWidth: CGFloat { 128 }
    /// `max-h-96`.
    private static var maxHeight: CGFloat { 384 }
    /// `p-1.5`.
    private let padding: CGFloat = 6

    private var isLong: Bool { LongList.isLong(entries.count) }

    var body: some View {
        Group {
            if isLong { longList } else { shortList }
        }
        .frame(minWidth: minWidth)
        .frame(height: isLong ? Self.maxHeight : contentHeight > 0 ? min(contentHeight, Self.maxHeight) : nil)
        .background(
            VisionGlassSurface(material: .thick, cornerRadius: CGFloat(DesignTokens.Radius.card))
        )
        .presentationBackground(.clear)
        .onExitCommand(perform: dismiss)
        .task { if isLong { listFocused = true } else { focused = initialFocus } }
    }

    private var shortList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(entries.indices, id: \.self) { index in
                    row(index)
                }
            }
            .padding(padding)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
    }

    private var longList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    widthOfAllRows
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(entries.indices, id: \.self) { index in
                            row(index)
                        }
                    }
                }
                .padding(padding)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($listFocused)
            .onMoveCommand { direction in move(direction, from: active) }
            .onKeyPress(keys: [.return, .space]) { _ in
                guard let active, case .option(let option) = entries[active], !option.isDisabled else {
                    return .ignored
                }
                choose(option)
                return .handled
            }
            .onKeyPress(characters: .alphanumerics) { press in
                typeahead(press.characters, from: active)
            }
            .onAppear {
                active = initialFocus
                if let active { proxy.scrollTo(active, anchor: .center) }
            }
            .onChange(of: active) { _, index in
                defer { activeByKeyboard = false }
                guard activeByKeyboard, let index else { return }
                proxy.scrollTo(index)
                // The focus stays on the list, so the row the keys reach is spoken.
                if case .option(let option) = entries[index] {
                    AccessibilityNotification.Announcement(option.title).post()
                }
            }
        }
    }

    /// The popover takes the width of its widest row, which a lazy list does not know: hidden
    /// copies of the rows that can be the widest give it, at no height.
    private var widthOfAllRows: some View {
        let options = entries.compactMap { entry -> VisionSelectOption<Value>? in
            if case .option(let option) = entry { return option }
            return nil
        }
        let hasSwatch = options.contains { $0.swatch != nil }
        return ForEach(LongList.widest(options.map(\.title)), id: \.self) { title in
            optionLabel(title: title, swatch: hasSwatch ? .clear : nil)
                .frame(height: 0)
                .hidden()
                .accessibilityHidden(true)
        }
    }

    private var initialFocus: Int? {
        entries.indices.first { index in
            if case .option(let option) = entries[index] { return !option.isDisabled && option.value == selection.wrappedValue }
            return false
        } ?? enabledIndices.first
    }

    private var enabledIndices: [Int] {
        entries.indices.filter { index in
            if case .option(let option) = entries[index] { return !option.isDisabled }
            return false
        }
    }

    @ViewBuilder
    private func row(_ index: Int) -> some View {
        switch entries[index] {
        case .option(let option):
            optionRow(option, index: index)
        case .label(let text):
            // `py-1.5 pl-8 pr-2 eyebrow`
            Text(text)
                .font(VisionFonts.body(CGFloat(DesignTokens.Typography.caption.size), weight: 600, relativeTo: .caption))
                .foregroundStyle(theme.secondaryLabel)
                .padding(.vertical, 6)
                .padding(.leading, 32)
                .padding(.trailing, 8)
                .accessibilityAddTraits(.isHeader)
        case .separator:
            // `-mx-1 my-1 h-px bg-border/60`
            Rectangle()
                .fill(Color(token: theme.palette.border, opacity: 0.6))
                .frame(height: 1)
                .padding(.vertical, 4)
                .padding(.horizontal, -4)
                .accessibilityHidden(true)
        }
    }

    private func optionRow(_ option: VisionSelectOption<Value>, index: Int) -> some View {
        let radius = CGFloat(DesignTokens.Radius.card) - padding
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let isChosen = option.value == selection.wrappedValue
        return Button {
            choose(option)
        } label: {
            ZStack(alignment: .leading) {
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.primary)
                    .frame(width: 16)
                    .padding(.leading, 8)
                    .opacity(isChosen ? 1 : 0)
                    .accessibilityHidden(true)
                optionLabel(title: option.title, swatch: option.swatch)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 6)
            .background(shape.fill(theme.primary.opacity((isLong ? active : focused) == index ? 0.1 : 0)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .disabled(option.isDisabled)
        .opacity(option.isDisabled ? VisionControlMetrics.disabledOpacity : 1)
        .focused($focused, equals: index)
        .onHover { if $0 && !option.isDisabled { reach(index, byKeyboard: false) } }
        .onMoveCommand { direction in move(direction, from: index) }
        .onKeyPress(.return) {
            guard !option.isDisabled else { return .ignored }
            choose(option)
            return .handled
        }
        .onKeyPress(characters: .alphanumerics) { press in
            typeahead(press.characters, from: index)
        }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func optionLabel(title: String, swatch: Color?) -> some View {
        HStack(spacing: 8) {
            if let swatch {
                Circle().fill(swatch).frame(width: 12, height: 12).accessibilityHidden(true)
            }
            Text(title)
                .font(VisionControlMetrics.fieldFont)
                .foregroundStyle(theme.foreground)
                // A long option wraps rather than being cut.
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 32)
        .padding(.trailing, 8)
    }

    /// Moves the highlight to a row: the focus itself, or `active` in a long list.
    private func reach(_ index: Int?, byKeyboard: Bool = true) {
        guard isLong else {
            focused = index
            return
        }
        guard active != index else { return }
        activeByKeyboard = byKeyboard
        active = index
    }

    private func choose(_ option: VisionSelectOption<Value>) {
        selection.wrappedValue = option.value
        dismiss()
    }

    private func move(_ direction: MoveCommandDirection, from index: Int?) {
        let enabled = enabledIndices
        guard !enabled.isEmpty else { return }
        switch direction {
        case .up: reach(enabled.last { $0 < index ?? .min } ?? enabled.last)
        case .down: reach(enabled.first { $0 > index ?? -1 } ?? enabled.first)
        default: break
        }
    }

    /// Radix typeahead: quick successive letters build a prefix, a pause starts over, and one
    /// letter repeated cycles through the items starting with it.
    private func typeahead(_ character: String, from index: Int?) -> KeyPress.Result {
        let search = typed.append(character, at: Date())
        let candidates: [(index: Int, title: String)] = enabledIndices.compactMap { candidate in
            if case .option(let option) = entries[candidate] { return (candidate, option.title) }
            return nil
        }
        guard let match = SelectTypeahead.match(search, in: candidates, current: index) else { return .ignored }
        reach(match)
        return .handled
    }
}

/// Radix Select's typeahead buffer and match rule (`useTypeaheadSearch`, `findNextItem`).
struct SelectTypeahead {
    /// Radix clears the search one second after the last key.
    static let reset: TimeInterval = 1
    private(set) var search = ""
    private var last: Date?

    /// Adds a typed character and returns the search to match.
    mutating func append(_ character: String, at now: Date) -> String {
        if let last, now.timeIntervalSince(last) > Self.reset { search = "" }
        last = now
        search += character
        return search
    }

    /// The first item from the current one (after it, for a single or repeated letter) whose
    /// title starts with the search, wrapping around.
    static func match(_ search: String, in items: [(index: Int, title: String)], current: Int?) -> Int? {
        guard let first = search.first else { return nil }
        let repeated = search.allSatisfy { $0 == first }
        let needle = repeated ? String(first) : search
        let start = current.flatMap { current in items.firstIndex { $0.index == current } } ?? 0
        var ordered = Array(items[start...] + items[..<start])
        if needle.count == 1, let current { ordered.removeAll { $0.index == current } }
        return ordered.first {
            $0.title.range(of: needle, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
        }?.index
    }
}
