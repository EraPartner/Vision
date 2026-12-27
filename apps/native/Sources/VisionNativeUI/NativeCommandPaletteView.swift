public import SwiftUI
public import VisionNativeCore

/// An overlay over the retained native route. Root owns the scrim, presentation and
/// action dispatch, so opening the palette never remounts the underlying screen.
public struct NativeCommandPaletteView: View, Sendable {
    let model: NativeCommandPaletteModel
    let shell: NativeShellModel
    @State private var selectedID: String?  // lint:allow raw-id view selection key of mixed kinds, not an API entity
    @State private var selectionWasMoved = false
    /// True while the pointer made the last selection change: hover highlights in place and never
    /// scrolls the row away from the pointer.
    @State private var selectedByPointer = false
    @FocusState private var searchFocused: Bool
    /// The list's natural height, so the panel fits its content up to `CommandList`'s `max-h-[320px]`.
    @State private var listContentHeight: CGFloat = 0
    @Environment(\.visionTheme) private var theme

    public init(model: NativeCommandPaletteModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var groups: [NativeCommandPaletteGroup] { model.groups(strings: shell.strings) }
    private var entries: [NativeCommandPaletteEntry] { groups.flatMap(\.entries) }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(theme.tertiaryLabel).accessibilityHidden(true)
                TextField(
                    shell.strings.t(.commandPalettePlaceholder),
                    text: Binding(get: { model.query }, set: { model.query = $0 })
                ).textFieldStyle(.plain).font(.visionBody).focused($searchFocused)
                    .accessibilityLabel(shell.strings.t(.commandPalettePlaceholder))
                    .onKeyPress { press in
                        switch press.key {
                        case .downArrow: return move(1, modifiers: press.modifiers)
                        case .upArrow: return move(-1, modifiers: press.modifiers)
                        case .home:
                            selectionWasMoved = true
                            selectedID = entries.first?.id
                            return .handled
                        case .end:
                            selectionWasMoved = true
                            selectedID = entries.last?.id
                            return .handled
                        default:  // lint:allow switch-default KeyEquivalent is a struct: any key can come
                            guard press.modifiers.contains(.control) else { return .ignored }
                            switch press.characters.lowercased() {
                            case "n", "j": return move(1, modifiers: press.modifiers)
                            case "p", "k": return move(-1, modifiers: press.modifiers)
                            default: return .ignored
                            }
                        }
                    }
                    .onKeyPress(.return) {
                        guard let entry = entries.first(where: { $0.id == selectedID }) else { return .ignored }
                        model.activate(entry)
                        return .handled
                    }
                Button(shell.strings.t(.commonClose), systemImage: "xmark") { model.close() }
                    .labelStyle(.iconOnly).buttonStyle(.vision(.ghost, size: .iconSm))
                    .foregroundStyle(theme.secondaryLabel)
                    .keyboardShortcut(.cancelAction)
            }.padding(.horizontal, 16).frame(height: 48)
            Divider().overlay(theme.border.opacity(0.5))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if entries.isEmpty {
                            Text(shell.strings.t(.commandPaletteNoResults))
                                .font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                                .frame(maxWidth: .infinity).padding(32)
                        }
                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(group.title).font(.caption2.weight(.medium)).tracking(1.4)
                                        .textCase(.uppercase)
                                        .foregroundStyle(theme.secondaryLabel.opacity(0.8))
                                        .accessibilityAddTraits(.isHeader)
                                    Spacer(minLength: 0)
                                    // The recent pages stay on this device; one click forgets them (#303).
                                    // lint:allow string-literal-compare the palette's own id of the recent pages
                                    if group.id == "recent" {
                                        Button(shell.strings.t(.commandPaletteClearRecent)) { model.clearRecents() }
                                            .buttonStyle(.borderless).font(.visionFootnote)
                                            .foregroundStyle(theme.secondaryLabel)
                                            .focusable(false)
                                    }
                                }
                                .padding(.horizontal, 12).padding(.bottom, 4)
                                ForEach(group.entries) { entry in
                                    entryRow(entry).id(entry.id)
                                }
                            }
                        }
                    }.padding(8)
                        .padding(.bottom, 6)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listContentHeight = $0 }
                }.frame(height: listContentHeight > 0 ? min(listContentHeight, 320) : 320)
                    .onChange(of: selectedID) { _, id in
                        // Keyboard moves reveal the row with the least scroll (the web's
                        // `scrollIntoView({ block: "nearest" })`); a nil anchor scrolls only if needed.
                        defer { selectedByPointer = false }
                        guard let id, !selectedByPointer else { return }
                        proxy.scrollTo(id)
                        // Focus stays in the search field, so the highlighted command is spoken.
                        if selectionWasMoved, let entry = entries.first(where: { $0.id == id }) {
                            AccessibilityNotification.Announcement(
                                PickerActiveRow.announcement(title: entry.title, detail: entry.hint)
                            ).post()
                        }
                    }
            }
        }.frame(maxWidth: .infinity)
            // The shell's glass dialog supplies the surface, border and shadow.
            .foregroundStyle(theme.foreground)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(shell.strings.t(.commandPaletteOpenLabel))
            .onKeyPress(.escape) {
                model.close()
                return .handled
            }
            .task {
                searchFocused = true
                selectionWasMoved = false
                selectedID = entries.first?.id
            }
            .onChange(of: model.query) { _, _ in
                selectionWasMoved = false
                selectedID = entries.first?.id
            }
            .onChange(of: entries.map(\.id)) { _, ids in
                if !selectionWasMoved || (selectedID.map({ !ids.contains($0) }) ?? true) { selectedID = ids.first }
            }
    }
    private func entryRow(_ entry: NativeCommandPaletteEntry) -> some View {
        Button {
            model.activate(entry)
        } label: {
            HStack(spacing: 12) {
                VisionSymbol(entry.symbol, size: 13).frame(width: 20).foregroundStyle(theme.secondaryLabel)
                    .accessibilityHidden(true)
                Text(entry.title).lineLimit(1)
                if let quote = entry.quote, let name = quote.name, !name.isEmpty {
                    Text(name).font(.visionCaption).foregroundStyle(theme.secondaryLabel).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let quote = entry.quote { quoteReadout(quote) }
                if let hint = entry.hint {
                    switch entry.action {
                    case .settings, .shortcuts, .newTransaction:
                        ShortcutKeycaps(keys: hint.map { String($0) })
                    case .navigate where entry.quote == nil && hint.hasPrefix("G "):
                        ShortcutKeycaps(keys: hint.split(separator: " ").map(String.init))
                    case .navigate, .theme, .copy:
                        Text(hint).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                }
            }.padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    selectedID == entry.id ? theme.primary.opacity(0.12) : Color.clear,
                    in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                )
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .onHover { hover in
                if hover, selectedID != entry.id {
                    selectionWasMoved = true
                    selectedByPointer = true
                    selectedID = entry.id
                }
            }
            .accessibilityAddTraits(selectedID == entry.id ? .isSelected : [])
    }
    private func quoteReadout(_ quote: ResearchQuote) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let price = quote.price {
                Text(quotePrice(price, currency: quote.currency))
            }
            if let rawChange = quote.changePercent {
                let change = VisionFormat.displayValue(rawChange, fractionDigits: 2)
                Text(
                    (change > 0 ? "+" : "")
                        + VisionFormat.percent(change, digits: 2, locale: shell.settings.numberFormat.locale)
                ).font(.visionCaption).foregroundStyle(change == 0 ? theme.secondaryLabel : (change > 0 ? theme.gain : theme.loss))
            }
        }.monospacedDigit()
    }
    private func quotePrice(_ price: Decimal, currency: String) -> String {
        ResearchMoney.text(price, currency: currency, locale: shell.settings.numberFormat.locale, fractionDigits: 2)
    }
    private func move(_ delta: Int, modifiers: EventModifiers = []) -> KeyPress.Result {
        let ids = entries.map(\.id)
        guard !ids.isEmpty else { return .ignored }
        selectionWasMoved = true
        if modifiers.contains(.command) {
            selectedID = delta > 0 ? ids.last : ids.first
            return .handled
        }
        if modifiers.contains(.option),
            let currentGroup = groups.firstIndex(where: { $0.entries.contains { $0.id == selectedID } }),
            groups.indices.contains(currentGroup + delta)
        {
            selectedID = groups[currentGroup + delta].entries.first?.id
            return .handled
        }
        let current = selectedID.flatMap { ids.firstIndex(of: $0) } ?? (delta > 0 ? -1 : ids.count)
        selectedID = ids[min(max(current + delta, 0), ids.count - 1)]
        return .handled
    }
}
