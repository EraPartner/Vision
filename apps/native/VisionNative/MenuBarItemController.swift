import AppKit
import SwiftUI
import VisionNativeCore
import VisionNativeUI

/// Vision's icon in the menu bar (`MenuBarMenu`), while Settings › Behavior has it on.
@MainActor
final class MenuBarItemController: NSObject, NSMenuDelegate {
    weak var shell: ShellController?
    private var item: NSStatusItem?
    private var visibility: NSKeyValueObservation?
    private var isOpen = false

    func setShown(_ isShown: Bool) {
        guard isShown != (item != nil) else { return }
        guard isShown else {
            visibility = nil
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = VisionMenuBarIcon.image
        item.button?.setAccessibilityLabel(shell?.appDisplayName)
        // Dragged off the menu bar with ⌘ held, it is off in Settings too.
        item.behavior = .removalAllowed
        item.isVisible = true
        visibility = item.observe(\.isVisible, options: [.new]) { [weak self] _, change in
            guard change.newValue == false else { return }
            Task { @MainActor in self?.shell?.menuBarItemWasRemoved() }  // lint:allow fire-and-forget-task one hop to the main actor; nothing to cancel
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        fill(menu)
    }

    /// The payments are read again when the menu opens, because the window may be closed for days.
    func menuWillOpen(_ menu: NSMenu) {
        isOpen = true
        // lint:allow fire-and-forget-task the open menu cannot wait, and a closed one is not filled
        Task { [weak self, weak menu] in
            guard let shell = self?.shell, await shell.refreshUpcomingPayments(), let self, let menu, self.isOpen
            else { return }
            self.fill(menu)
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
    }

    private func fill(_ menu: NSMenu) {
        guard let shell else { return }
        let filled = shell.menuBarMenu()
        menu.removeAllItems()
        for entry in filled.items {
            filled.removeItem(entry)
            menu.addItem(entry)
        }
    }
}
