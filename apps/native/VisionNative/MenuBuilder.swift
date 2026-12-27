import AppKit
import VisionNativeCore

/// Carries a `MenuCommand` on an `NSMenuItem`.
final class MenuCommandBox: NSObject {
    let command: MenuCommand

    init(_ command: MenuCommand) {
        self.command = command
        super.init()
    }
}

/// Turns the `ApplicationMenu` model into AppKit menus. Standard items get AppKit's own actions,
/// sent through the responder chain and validated by whoever answers them; everything else calls
/// the shell controller, which also says what is dimmed, ticked or named differently.
@MainActor
final class MenuController: NSObject, NSMenuItemValidation, NSMenuDelegate {
    weak var shell: ShellController?
    private weak var recentFilesMenu: NSMenu?
    /// A menu validates every item as it opens; they share one look at the shell.
    private var openingContext: MenuContext?

    @objc func performMenuCommand(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? MenuCommandBox else { return }
        shell?.run(box.command)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let shell, let box = menuItem.representedObject as? MenuCommandBox else { return true }
        guard !AppLock.shared.isLocked || box.command == .showApp else { return false }
        let context = openingContext ?? shell.menuContext
        if openingContext == nil {
            openingContext = context
            // lint:allow fire-and-forget-task runs once this menu pass has ended
            Task { [weak self] in self?.openingContext = nil }
        }
        let state = ApplicationMenu.state(of: box.command, in: context)
        menuItem.state = state.isChecked ? .on : .off
        if let key = state.titleKey { menuItem.title = shell.strings.t(key) }
        return state.isEnabled
    }

    func makeMenu(title: String, entries: [MenuEntry]) -> NSMenu {
        let menu = NSMenu(title: title)
        for entry in entries {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .header(let title):
                menu.addItem(.sectionHeader(title: title))
            case .item(let model):
                menu.addItem(makeItem(model))
            case .submenu(let submenuTitle, let role, let children):
                let item = NSMenuItem(title: submenuTitle, action: nil, keyEquivalent: "")
                let submenu = makeMenu(title: submenuTitle, entries: children)
                item.submenu = submenu
                menu.addItem(item)
                switch role {
                case .services: NSApp.servicesMenu = submenu
                case .window: NSApp.windowsMenu = submenu
                case .help: NSApp.helpMenu = submenu
                case .recentFiles:
                    submenu.delegate = self
                    recentFilesMenu = submenu
                case .plain: break
                }
            }
        }
        return menu
    }

    private func makeItem(_ model: MenuItemModel) -> NSMenuItem {
        let item = NSMenuItem(title: model.title, action: nil, keyEquivalent: model.keyEquivalent?.key ?? "")
        if let key = model.keyEquivalent { item.keyEquivalentModifierMask = Self.flags(key.modifiers) }
        if let symbol = model.symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        if model.isHidden {
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
        }
        if model.command == .importFromDevice {
            // macOS lists the devices here, and dims the item while nothing takes a picture or PDF.
            item.identifier = NSMenuItem.importFromDeviceIdentifier
        } else if let action = Self.standardAction(model.command) {
            item.action = action
        } else {
            item.target = self
            item.action = #selector(performMenuCommand(_:))
            item.representedObject = MenuCommandBox(model.command)
        }
        return item
    }

    static func flags(_ modifiers: KeyModifiers) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        return flags
    }

    // MARK: Open Recent

    /// The recent files, newest first, then Clear Menu: the list macOS also shows in the Dock menu.
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === recentFilesMenu, let shell else { return }
        menu.removeAllItems()
        // The names of statements and backups are not for a locked window.
        let files = AppLock.shared.isLocked ? [] : NSDocumentController.shared.recentDocumentURLs
        for file in files {
            let item = NSMenuItem(
                title: FileManager.default.displayName(atPath: file.path), action: #selector(openRecentFile(_:)),
                keyEquivalent: "")
            item.target = self
            item.representedObject = file
            let icon = NSWorkspace.shared.icon(forFile: file.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
            menu.addItem(item)
        }
        if !files.isEmpty { menu.addItem(.separator()) }
        let clear = NSMenuItem(
            title: shell.strings.t(.menuClearRecent), action: #selector(NSDocumentController.clearRecentDocuments(_:)),
            keyEquivalent: "")
        clear.target = files.isEmpty ? nil : NSDocumentController.shared
        if files.isEmpty { clear.action = nil }
        menu.addItem(clear)
    }

    @objc private func openRecentFile(_ sender: NSMenuItem) {
        guard !AppLock.shared.isLocked, let file = sender.representedObject as? URL else { return }
        shell?.openFiles([file])
    }

    // MARK: Standard items

    /// AppKit's action for a standard item; `nil` for one the shell performs.
    private static func standardAction(_ command: MenuCommand) -> Selector? {
        switch command {
        case .hide: return #selector(NSApplication.hide(_:))
        case .hideOthers: return #selector(NSApplication.hideOtherApplications(_:))
        case .showAll: return #selector(NSApplication.unhideAllApplications(_:))
        case .quit: return #selector(NSApplication.terminate(_:))
        case .bringAllToFront: return #selector(NSApplication.arrangeInFront(_:))
        case .pageSetup: return #selector(NSApplication.runPageLayout(_:))
        case .closeWindow: return #selector(NSWindow.performClose(_:))
        case .minimize: return #selector(NSWindow.performMiniaturize(_:))
        case .zoom: return #selector(NSWindow.performZoom(_:))
        case .toggleFullScreen: return #selector(NSWindow.toggleFullScreen(_:))
        case .customizeToolbar: return #selector(NSWindow.runToolbarCustomizationPalette(_:))
        // NSWindow answers both with the window's UndoManager and names the change in the title.
        case .undo: return Selector(("undo:"))
        case .redo: return Selector(("redo:"))
        case .cut: return #selector(NSText.cut(_:))
        case .copy: return #selector(NSText.copy(_:))
        case .paste: return #selector(NSText.paste(_:))
        case .pasteAndMatchStyle: return #selector(NSTextView.pasteAsPlainText(_:))
        case .delete: return #selector(NSText.delete(_:))
        case .selectAll: return #selector(NSText.selectAll(_:))
        case .text(let text): return textAction(text)
        case .action, .openExternal, .transaction, .back, .forward, .find, .open, .createReport, .backUpNow,
            .importFromDevice, .checkForUpdates, .about, .showApp, .reload, .resetZoom, .zoomIn, .zoomOut, .print:
            return nil
        }
    }

    /// The text view being edited answers these; without one they are dimmed.
    private static func textAction(_ command: TextCommand) -> Selector {
        switch command {
        case .showSpelling: return #selector(NSText.showGuessPanel(_:))
        case .checkSpelling: return #selector(NSText.checkSpelling(_:))
        case .checkSpellingWhileTyping: return #selector(NSTextView.toggleContinuousSpellChecking(_:))
        case .showSubstitutions: return #selector(NSTextView.orderFrontSubstitutionsPanel(_:))
        case .smartCopyPaste: return #selector(NSTextView.toggleSmartInsertDelete(_:))
        case .smartQuotes: return #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:))
        case .smartDashes: return #selector(NSTextView.toggleAutomaticDashSubstitution(_:))
        case .smartLinks: return #selector(NSTextView.toggleAutomaticLinkDetection(_:))
        case .textReplacement: return #selector(NSTextView.toggleAutomaticTextReplacement(_:))
        case .makeUpperCase: return #selector(NSStandardKeyBindingResponding.uppercaseWord(_:))
        case .makeLowerCase: return #selector(NSStandardKeyBindingResponding.lowercaseWord(_:))
        case .capitalize: return #selector(NSStandardKeyBindingResponding.capitalizeWord(_:))
        case .startSpeaking: return #selector(NSTextView.startSpeaking(_:))
        case .stopSpeaking: return #selector(NSTextView.stopSpeaking(_:))
        }
    }
}
