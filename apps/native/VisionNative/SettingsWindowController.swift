import AppKit
import SwiftUI
import VisionNativeCore
import VisionNativeUI

/// The Settings window (ADR-294). The shell model says when it is open and on which section; this
/// puts it on screen, remembers its frame and tells the model when the person closes it.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private(set) var window: NSWindow?
    private weak var splitView: NSSplitView?
    private var model: NativeShellModel?
    /// The window is on its way out, so the model's own close must not close it again.
    private var isClosing = false
    /// Kept for a section that is built while the lock screen is up, as after a reload.
    private var isContentHidden = false
    private static let frameName: NSWindow.FrameAutosaveName = "VisionSettings"
    /// Keeps the title over the section, beside the list of sections.
    private static let sidebarEdge = NSToolbarItem.Identifier("sidebarEdge")

    /// Follows `model`, which replaces the previous graph's after a reload or a restore. An open
    /// window stays open when the new model still shows a section.
    func attach(_ model: NativeShellModel) {
        self.model = model
        model.onSettingsPresentation = { [weak self, weak model] isShown in
            guard let self, let model, model === self.model else { return }
            if isShown { show() } else { close() }
        }
        guard let window, window.isVisible else { return }
        if model.isPresentingNativeSettings {
            install(model, in: window)
            model.isSettingsFrontmost = window.isKeyWindow
        } else {
            close()
        }
    }

    /// The lock screen covers the main window; the settings are taken out of view with it.
    func setContentHidden(_ isHidden: Bool) {
        isContentHidden = isHidden
        window?.contentView?.isHidden = isHidden
    }

    private func show() {
        guard let model, model.isPresentingNativeSettings else { return }
        let window = window ?? makeWindow()
        if !window.isVisible { install(model, in: window) }
        window.makeKeyAndOrderFront(nil)
    }

    private func close() {
        guard let window, window.isVisible, !isClosing else { return }
        window.close()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: SettingsWindowRoot.defaultSize),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.toolbarStyle = .unified
        window.toolbar = NSToolbar(identifier: "settingsLoading")
        window.tabbingMode = .disallowed
        // A settings window has no full-size or minimized state of its own.
        window.standardWindowButton(.zoomButton)?.isEnabled = false
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.delegate = self
        if !window.setFrameUsingName(Self.frameName) { window.center() }
        window.setFrameAutosaveName(Self.frameName)
        self.window = window
        return window
    }

    private func install(_ model: NativeShellModel, in window: NSWindow) {
        let host = SettingsHostingView(rootView: SettingsWindowRoot(shell: model))
        host.sizingOptions = [.minSize]
        // The section's name becomes the window's title.
        host.sceneBridgingOptions = [.title]
        host.onSplitView = { [weak self] in self?.showToolbar(beside: $0) }
        host.isHidden = isContentHidden
        window.contentView = host
    }

    // MARK: - Toolbar

    /// With a toolbar the list of sections runs up to the window's top edge, as in System Settings.
    /// It holds no buttons.
    private func showToolbar(beside splitView: NSSplitView) {
        guard self.splitView !== splitView, let window else { return }
        self.splitView = splitView
        let toolbar = NSToolbar(identifier: "settings")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsDisplayModeCustomization = false
        window.toolbar = toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.sidebarEdge] }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [Self.sidebarEdge] }

    func toolbar(
        _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard identifier == Self.sidebarEdge, let splitView, splitView.window === window else { return nil }
        return NSTrackingSeparatorToolbarItem(identifier: identifier, splitView: splitView, dividerIndex: 0)
    }

    // MARK: - NSWindowDelegate

    /// A restore or a reload holds the settings until it is done.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard let model else { return true }
        return !model.isReloadingGraph && model.nativeSettings?.isSuspendedForRestore != true
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model?.isSettingsFrontmost = true
    }

    func windowWillClose(_ notification: Notification) {
        isClosing = true
        model?.isSettingsFrontmost = false
        model?.closeSettings()
        // Ends the section's reads and polls; the next opening builds it again.
        window?.contentView = NSView()
        isClosing = false
    }
}
