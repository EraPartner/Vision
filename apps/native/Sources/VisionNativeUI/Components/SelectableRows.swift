import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VisionNativeCore

/// The rows chosen in one list. Only the rows, the focus ring and the list's commands read it, so a
/// changed selection never rebuilds the table around them.
@Observable @MainActor final class ListSelection<ID: Hashable & Sendable> {
    var rows = RowSelection<ID>()
    /// The list has the keyboard: its selection is drawn in the accent colour, else in grey.
    fileprivate(set) var isActive = false
    /// Counts clicks, each of which gives the list the keyboard.
    fileprivate var clicks = 0

    /// A click on a row, with the modifier keys of a Mac list.
    func click(_ id: ID, in ids: [ID]) {
        let flags = NSEvent.modifierFlags
        rows.click(id, toggles: flags.contains(.command), extends: flags.contains(.shift), in: ids)
        clicks += 1
    }
}

/// A list of rows that takes the keyboard as one stop: the arrow keys, Home, End, Page Up and Page
/// Down choose a row, ⇧ extends, Return opens, Escape lets go, and the Edit menu's Copy, Delete and
/// Select All act on the chosen rows. In an outline, the left and right arrows close and open a row.
struct SelectableRows<Row: Identifiable, Content: View>: View where Row.ID: Sendable {
    let rows: [Row]
    let selection: ListSelection<Row.ID>
    /// The chosen rows as text for the pasteboard.
    let text: ([Row]) -> String
    /// What VoiceOver says when the arrow keys choose a row.
    let name: (Row) -> String
    let open: ((Row) -> Void)?
    let delete: ((Row) -> Void)?
    /// The right (true) and left arrow on a row of an outline: the row to go to, if any.
    var sideways: ((Row, Bool) -> Row.ID?)?
    /// Scrolls a row into view.
    let reveal: (Row.ID) -> Void
    @ViewBuilder let content: Content
    @FocusState private var focused: Bool

    var body: some View {
        let chosen = chosen
        content
            .focusable(!rows.isEmpty)
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(phases: [.down, .repeat], action: press)
            .onCopyCommand(perform: chosen.isEmpty ? nil : { [copied(chosen)] })
            .onDeleteCommand(perform: deletes(chosen))
            .onCommand(#selector(NSResponder.selectAll(_:))) { selection.rows.selectAll(in: rows.map(\.id)) }
            .onChange(of: selection.clicks) { focused = true }
            .onChange(of: focused) { selection.isActive = focused }
    }

    private var chosen: [Row] {
        selection.rows.isEmpty ? [] : rows.filter { selection.rows.ids.contains($0.id) }
    }

    private func press(_ press: KeyPress) -> KeyPress.Result {
        // A field inside a row keeps its keys.
        guard !(NSApp.keyWindow?.firstResponder is NSText) else { return .ignored }
        if press.modifiers.isDisjoint(with: [.command, .option, .control]), let step = Self.step(press.key) {
            if let id = selection.rows.move(step, extends: press.modifiers.contains(.shift), in: rows.map(\.id)) {
                go(to: id)
            }
            return .handled
        }
        if let sideways, chosen.count == 1, press.key == .leftArrow || press.key == .rightArrow {
            if let id = sideways(chosen[0], press.key == .rightArrow) {
                selection.rows.click(id, in: rows.map(\.id))
                go(to: id)
            }
            return .handled
        }
        if press.key == .escape, !selection.rows.isEmpty {
            selection.rows.clear()
            return .handled
        }
        if press.key == .return, let open, chosen.count == 1 {
            open(chosen[0])
            return .handled
        }
        return .ignored
    }

    /// The keyboard stays on the list, so VoiceOver does not notice the row on its own.
    private func go(to id: Row.ID) {
        reveal(id)
        guard let row = rows.first(where: { $0.id == id }) else { return }
        let name = name(row)
        if !name.isEmpty { AccessibilityNotification.Announcement(name).post() }
    }

    private static func step(_ key: SwiftUI.KeyEquivalent) -> RowSelection<Row.ID>.Step? {
        if key == .upArrow { return .up }
        if key == .downArrow { return .down }
        if key == .home { return .first }
        if key == .end { return .last }
        if key == .pageUp { return .pageUp }
        if key == .pageDown { return .pageDown }
        return nil
    }

    private func deletes(_ chosen: [Row]) -> (() -> Void)? {
        guard let delete, chosen.count == 1 else { return nil }
        return { delete(chosen[0]) }
    }

    /// The rows as a table for spreadsheets and as plain text for everything else.
    private func copied(_ chosen: [Row]) -> NSItemProvider {
        let text = text(chosen)
        let provider = NSItemProvider(object: text as NSString)
        let data = Data(text.utf8)
        provider.registerDataRepresentation(for: .utf8TabSeparatedText, visibility: .all) { @Sendable completion in
            completion(data, nil)
            return nil
        }
        return provider
    }
}

/// The fill of a chosen row, the one the transaction list has. Only the rows on screen exist, so a
/// changed selection redraws a handful of fills.
struct RowSelectionFill<ID: Hashable & Sendable>: ViewModifier {
    let id: ID
    let selection: ListSelection<ID>
    @Environment(\.visionTheme) private var theme

    func body(content: Content) -> some View {
        let isChosen = selection.rows.ids.contains(id)
        content
            .background(isChosen ? fill : .clear)
            .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private var fill: Color {
        selection.isActive ? theme.primary.opacity(0.1) : theme.foreground.opacity(0.06)
    }
}

/// A row as VoiceOver finds it: a group named after the row, whose press does what a double click does.
struct RowAccessibility: ViewModifier {
    let name: String
    let open: (() -> Void)?

    func body(content: Content) -> some View {
        let row = content.accessibilityElement(children: .contain).accessibilityLabel(name)
        if let open { row.accessibilityAction { open() } } else { row }
    }
}

/// Shows that the keyboard is on a list in which nothing is chosen yet.
struct ListFocusRing<ID: Hashable & Sendable>: View {
    let selection: ListSelection<ID>

    var body: some View {
        Color.clear
            .visionFocusRing(selection.isActive && selection.rows.isEmpty, cornerRadius: DesignTokens.Radius.sm)
            .padding(2)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
