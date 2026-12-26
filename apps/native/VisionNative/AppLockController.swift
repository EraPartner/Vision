import AppKit
import LocalAuthentication
import SwiftUI
import VisionNativeCore

/// Covers the window while `AppLock` is locked and asks for Touch ID or the Mac password
/// (ADR-285). The shell view is hidden, not only covered, so VoiceOver and other accessibility
/// clients cannot read it.
@MainActor
final class AppLockController {
    private let lock: AppLock
    private let model: LaunchModel
    private weak var window: NSWindow?
    private weak var container: NSView?
    private let contentVisibilityChanged: @MainActor () -> Void
    private var cover: NSView?
    /// Sheets, popovers and panels that were open when the window locked, with their opacity.
    private var veiled: [(window: NSWindow, alpha: CGFloat)] = []
    private var keyMonitor: Any?  // lint:allow explicit-any the token type of NSEvent.addLocalMonitorForEvents
    private var observers: [any NSObjectProtocol] = []
    /// The open prompt. Kept because a released context cancels its own prompt.
    private var authentication: LAContext?
    /// The prompt opens by itself once per lock; after a cancel the Unlock button asks again.
    private var hasPrompted = false

    init(lock: AppLock, model: LaunchModel, contentVisibilityChanged: @escaping @MainActor () -> Void) {
        self.lock = lock
        self.model = model
        self.contentVisibilityChanged = contentVisibilityChanged
    }

    func attach(window: NSWindow, container: NSView) {
        self.window = window
        self.container = container
        lock.onChange = { [weak self] in self?.lockDidChange() }
        observers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.promptOnReturn() }
            })
        observers.append(
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.promptOnReturn() }
            })
        if lock.isLocked {
            lockDidChange()
            promptOnReturn()
        }
    }

    private func lockDidChange() {
        if lock.isLocked { show() } else { hide() }
        contentVisibilityChanged()
    }

    private func show() {
        guard cover == nil, let window, let container else { return }
        hasPrompted = false
        let cover = NSHostingView(
            rootView: AppLockView(model: model) { [weak self] in self?.authenticate() })
        cover.sizingOptions = []
        cover.frame = container.bounds
        cover.autoresizingMask = [.width, .height]
        container.addSubview(cover)
        self.cover = cover
        window.makeFirstResponder(nil)
        veiled = NSApp.windows.filter { $0 !== window && $0.isVisible }.map { ($0, $0.alphaValue) }
        for entry in veiled {
            entry.window.alphaValue = 0
            entry.window.ignoresMouseEvents = true
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let pass = MainActor.assumeIsolated { self?.passesWhileLocked(event) ?? true }  // lint:allow assume-isolated framework callback the system guarantees on MainActor, runtime-checked hop
            return pass ? event : nil
        }
    }

    private func hide() {
        cover?.removeFromSuperview()
        cover = nil
        for entry in veiled {
            entry.window.alphaValue = entry.alpha
            entry.window.ignoresMouseEvents = false
        }
        veiled = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Quit, Hide, Minimize and Close still work; Return and Space unlock, also while a sheet
    /// keeps clicks from the window under it. Every other key stops here.
    private func passesWhileLocked(_ event: NSEvent) -> Bool {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if event.modifierFlags.contains(.command) { return ["q", "h", "m", "w"].contains(key) }
        if ["\r", "\u{3}", " "].contains(key) { authenticate() }
        return false
    }

    private func promptOnReturn() {
        guard lock.isLocked, !hasPrompted, NSApp.isActive, window?.isVisible == true else { return }
        authenticate()
    }

    private func authenticate() {
        guard lock.isLocked, authentication == nil else { return }
        let context = LAContext()
        authentication = context
        hasPrompted = true
        let reason = model.strings.t("app.lockReason", fallback: "show your finances")
        // The reply runs on a private queue, so the closure must not inherit the main actor.
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) {
            @Sendable [weak self] success, error in
            // A Mac without a password has nothing to ask for, so the lock cannot hold.
            let opens = success || (error as? LAError)?.code == .passcodeNotSet
            Task { @MainActor in
                self?.authentication = nil
                if opens { self?.lock.unlock() }
            }
        }
    }
}

/// The lock screen, in the launch screen's colours.
private struct AppLockView: View {
    let model: LaunchModel
    let unlock: () -> Void

    var body: some View {
        let foreground = Color.hsl(model.palette.foreground)
        ZStack {
            Color.hsl(model.palette.base).ignoresSafeArea()
            VStack(spacing: 14) {
                VisionMark().fill(foreground).frame(width: 44, height: 44).accessibilityHidden(true)
                Text(model.strings.t("app.lockTitle", fallback: "Vision is locked"))
                    .font(.title2.weight(.semibold)).foregroundStyle(foreground)
                Button(model.strings.t("app.lockUnlock", fallback: "Unlock"), systemImage: "touchid", action: unlock)
                    .controlSize(.large)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .environment(\.colorScheme, model.palette.isLight ? .light : .dark)
    }
}
