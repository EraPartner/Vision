import AppKit
import SwiftUI

/// One line of a pop-up menu.
enum VisionPopUpItem {
    case option(title: String, isDisabled: Bool, swatch: Color?)
    case header(String)
    case separator
}

/// What a pop-up button offers. The lines are asked for when the menu opens, so a page with many
/// fields over a long list (the categories of an import) builds no menu that nobody opens.
struct VisionPopUpSource {
    let count: Int
    /// The line that holds the current value; nil shows `placeholder`.
    let selected: Int?
    let placeholder: String
    let item: (Int) -> VisionPopUpItem
    let choose: (Int) -> Void

    /// The words of the current value, or the placeholder.
    var title: String {
        if let selected, case .option(let title, _, _) = item(selected) { return title }
        return placeholder
    }
}

/// The system pop-up button under a `VisionSelect`: its menu, its keys, its type to select and its
/// VoiceOver role. It draws nothing itself; `VisionSelect` draws Vision's field in its place.
struct VisionPopUpButton: NSViewRepresentable {
    let source: VisionPopUpSource
    let label: String?
    @Binding var isFocused: Bool
    @Binding var isHovered: Bool

    func makeNSView(context: Context) -> VisionPopUpControl { VisionPopUpControl(source: source) }

    func updateNSView(_ view: VisionPopUpControl, context: Context) {
        view.apply(source)
        view.isEnabled = context.environment.isEnabled
        view.setAccessibilityLabel(label)
        view.onFocus = { isFocused = $0 }
        view.onHover = { isHovered = $0 }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: VisionPopUpControl, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: nsView.intrinsicContentSize)
    }
}

final class VisionPopUpControl: NSPopUpButton, NSMenuDelegate {
    var onFocus: (Bool) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }
    private var source: VisionPopUpSource
    /// All lines are in the menu; otherwise it holds the current value alone.
    private var isFilled = false
    private var isOpen = false
    /// The line of the placeholder.
    private static let noLine = -1

    init(source: VisionPopUpSource) {
        self.source = source
        super.init(frame: .zero, pullsDown: false)
        isBordered = false
        isTransparent = true
        focusRingType = .none
        autoenablesItems = false
        menu?.delegate = self
        showCurrentValue()
        addTrackingArea(
            NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func apply(_ source: VisionPopUpSource) {
        self.source = source
        if !isOpen { showCurrentValue() }
    }

    // MARK: The menu

    /// The menu of a closed button: the current value only.
    private func showCurrentValue() {
        let title = source.title
        let line = source.selected ?? Self.noLine
        toolTip = source.selected == nil ? nil : title
        if !isFilled, let shown = selectedItem, shown.tag == line, shown.title == title { return }
        removeAllItems()
        isFilled = false
        let item = makeItem(title: title, line: line)
        menu?.addItem(item)
        select(item)
    }

    /// Fills in the other lines around the current one, which stays: it is the line AppKit puts over
    /// the button.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isFilled else { return }
        isFilled = true
        menu.minimumWidth = bounds.width
        let current = menu.items.first
        // A field without a value opens on its choices, without the placeholder between them.
        if source.selected == nil { current?.isHidden = true }
        var position = source.selected == nil ? menu.items.count : 0
        for line in 0..<source.count {
            if line != source.selected { menu.insertItem(makeLine(line), at: position) }
            position += 1
        }
        if let selected = source.selected, let current { decorate(current, line: selected) }
    }

    func menuWillOpen(_ menu: NSMenu) { isOpen = true }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
        // The chosen item sends its action after this, and it carries its own line.
        // lint:allow fire-and-forget-task one hop after the menu closes; nothing to cancel
        Task { @MainActor [weak self] in
            guard let self, !isOpen else { return }
            showCurrentValue()
        }
    }

    private func makeLine(_ line: Int) -> NSMenuItem {
        switch source.item(line) {
        case .separator: return .separator()
        case .header(let title): return .sectionHeader(title: title)
        case .option(let title, _, _):
            let item = makeItem(title: title, line: line)
            decorate(item, line: line)
            return item
        }
    }

    private func makeItem(title: String, line: Int) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(choose(_:)), keyEquivalent: "")
        item.target = self
        item.tag = line
        return item
    }

    private func decorate(_ item: NSMenuItem, line: Int) {
        guard case .option(_, let isDisabled, let swatch) = source.item(line) else { return }
        item.isEnabled = !isDisabled
        item.image = swatch.map(Self.dot)
    }

    private static func dot(_ color: Color) -> NSImage {
        let fill = NSColor(color)
        return NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            fill.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
    }

    @objc private func choose(_ item: NSMenuItem) {
        guard item.tag != Self.noLine else { return }
        source.choose(item.tag)
    }

    /// The menu has no shortcuts. Without this, every ⌘ key pressed in the window would fill the menu
    /// of every field on the page to look for one.
    override func performKeyEquivalent(with event: NSEvent) -> Bool { false }

    // MARK: Focus and pointer

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocus(false) }
        return resigned
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
}
