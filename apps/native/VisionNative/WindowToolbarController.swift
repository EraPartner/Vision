import AppKit
import VisionNativeCore

/// The main window's toolbar: Back and Forward beside the sidebar, and the buttons the user adds with
/// View › Customize Toolbar….
@MainActor
final class WindowToolbarController: NSObject, NSToolbarDelegate, NSToolbarItemValidation, NSMenuDelegate {
    weak var shell: ShellController?
    private weak var window: NSWindow?
    private weak var splitView: NSSplitView?
    /// The toolbar validates its buttons in one go; they share one look at the shell.
    private var context: MenuContext?

    /// Back and Forward as one button with two halves.
    private static let navigation = NSToolbarItem.Identifier("navigation")
    /// Keeps the buttons to the right of the sidebar while it is resized.
    private static let sidebarEdge = NSToolbarItem.Identifier("sidebarEdge")
    private static let buttons = WindowToolbarItem.allCases.filter { $0 != .back && $0 != .forward }

    /// The empty toolbar of the launch screen, so the window's buttons do not move when the shell
    /// appears.
    func attach(to window: NSWindow) {
        self.window = window
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        window.toolbar = NSToolbar(identifier: "launch")
    }

    /// The shell laid out its sidebar, for the first time or again after a reload.
    func show(beside splitView: NSSplitView) {
        guard self.splitView !== splitView else { return }
        self.splitView = splitView
        reload()
    }

    /// Builds the toolbar again: after a language change, and for another sidebar.
    func reload() {
        guard let window, splitView != nil else { return }
        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsDisplayModeCustomization = false
        toolbar.allowsUserCustomization = true
        toolbar.autosavesConfiguration = true
        window.toolbar = toolbar
        toolbar.validateVisibleItems()
    }

    /// The page changed without an event in this window.
    func validate() {
        window?.toolbar?.validateVisibleItems()
    }

    // MARK: Items

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.sidebarEdge, Self.navigation, .flexibleSpace]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [Self.sidebarEdge, Self.navigation] + Self.buttons.map { NSToolbarItem.Identifier($0.rawValue) }
            + [.flexibleSpace, .space]
    }

    /// The buttons stay beside the sidebar, whatever the user moves.
    // lint:allow dead-declaration AppKit calls it
    func toolbarImmovableItemIdentifiers(_ toolbar: NSToolbar) -> Set<NSToolbarItem.Identifier> {
        [Self.sidebarEdge]
    }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        switch identifier {
        case Self.sidebarEdge:
            guard let splitView, splitView.window === window else { return nil }
            return NSTrackingSeparatorToolbarItem(identifier: identifier, splitView: splitView, dividerIndex: 0)
        case Self.navigation:
            let group = WindowToolbarGroup(itemIdentifier: identifier)
            group.canPress = { [weak self] in self?.validateToolbarItem($0) ?? false }
            group.subitems = [makeButton(.back), makeButton(.forward)]
            for half in group.subitems { half.autovalidates = false }
            group.isNavigational = true
            group.visibilityPriority = .high
            let title = group.subitems.map(\.label).joined(separator: "/")
            group.label = title
            group.paletteLabel = title
            return group
        default:  // lint:allow switch-default toolbar identifiers are strings
            return WindowToolbarItem(rawValue: identifier.rawValue).map(makeButton)
        }
    }

    private func makeButton(_ item: WindowToolbarItem) -> NSToolbarItem {
        let button = item.history.map(makeHistoryButton) ?? NSToolbarItem(itemIdentifier: .init(item.rawValue))
        let title = shell.map { item.title($0.strings) } ?? ""
        button.label = title
        button.paletteLabel = title
        button.toolTip = title
        button.isBordered = true
        button.image = NSImage(systemSymbolName: item.symbol(in: MenuContext()), accessibilityDescription: title)
        button.target = self
        button.action =
            switch item {
            // A group may send its own object along, which does not say which half was pressed.
            case .back: #selector(goBack)
            case .forward: #selector(goForward)
            case .newTransaction, .search, .hideBalances, .importFile, .report, .backUp, .refresh, .print:
                #selector(pressButton(_:))
            }
        return button
    }

    // MARK: History menus

    /// A click goes one page back or forward; holding the button shows the pages, as in Finder.
    private func makeHistoryButton(_ direction: NativeNavigationHistory.Direction) -> NSToolbarItem {
        let item: WindowToolbarItem = direction == .back ? .back : .forward
        let button = NSMenuToolbarItem(itemIdentifier: .init(item.rawValue))
        button.showsIndicator = false
        let menu = NSMenu()
        menu.identifier = NSUserInterfaceItemIdentifier(item.rawValue)
        menu.delegate = self
        button.menu = menu
        return button
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let shell, let raw = menu.identifier?.rawValue, let item = WindowToolbarItem(rawValue: raw),
            let direction = item.history, !AppLock.shared.isLocked
        else { return }
        for visit in shell.shellModel.historyItems(direction) {
            let row = NSMenuItem(title: visit.title, action: #selector(goToVisit(_:)), keyEquivalent: "")
            row.target = self
            row.tag = visit.delta
            row.image = visit.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            menu.addItem(row)
        }
    }

    @objc private func goToVisit(_ sender: NSMenuItem) {
        guard let shell, !shell.shellModel.isReloadingGraph, !AppLock.shared.isLocked else { return }
        shell.shellModel.goToVisit(sender.tag)
        validate()
    }

    @objc private func goBack() { run(.back) }
    @objc private func goForward() { run(.forward) }

    @objc private func pressButton(_ sender: NSToolbarItem) {
        guard let item = WindowToolbarItem(rawValue: sender.itemIdentifier.rawValue) else { return }
        run(item)
    }

    private func run(_ item: WindowToolbarItem) {
        shell?.run(item.command)
        validate()
    }

    func validateToolbarItem(_ button: NSToolbarItem) -> Bool {
        guard let shell, let item = WindowToolbarItem(rawValue: button.itemIdentifier.rawValue),
            !AppLock.shared.isLocked
        else { return false }
        let context = self.context ?? shell.menuContext
        if self.context == nil {
            self.context = context
            Task { [weak self] in self?.context = nil }  // lint:allow fire-and-forget-task drops the shared look after this turn; nothing to cancel
        }
        if item == .hideBalances {
            button.image = NSImage(
                systemSymbolName: item.symbol(in: context), accessibilityDescription: button.label)
        }
        return ApplicationMenu.state(of: item.command, in: context).isEnabled
    }
}

/// AppKit validates a group, not the buttons in it, and a button with a menu always counts as usable.
private final class WindowToolbarGroup: NSToolbarItemGroup {
    var canPress: @MainActor (NSToolbarItem) -> Bool = { _ in false }

    override func validate() {
        for half in subitems { half.isEnabled = canPress(half) }
    }
}
