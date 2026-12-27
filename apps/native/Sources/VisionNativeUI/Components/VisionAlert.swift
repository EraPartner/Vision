import AppKit
public import SwiftUI
import VisionNativeCore

// The system alert behind `visionAlert` and `visionConfirmationDialog`: an `NSAlert` sheet on the
// window, with its keyboard, VoiceOver and "Reduce motion" behaviour.
//
// It is not SwiftUI's `.alert`. That one clears its binding on its own terms, and most of Vision's
// confirm actions read the pending item in a task after the button was pressed. Here the order is
// fixed: the button's action runs, then the binding is cleared.

// MARK: - Actions

/// The role of a `VisionDialogAction`, mirroring `ButtonRole` for the two roles alerts use.
public enum VisionDialogActionRole: Sendable {
    /// Cancel; it answers Escape.
    case cancel
    /// An action that loses data.
    case destructive
}

/// One button of an alert or confirmation dialog. List the Cancel first and the action the alert is
/// about last: the last one takes the alert's leading place.
///
/// A plain action answers Return unless `isDefault` is `false`; give it `false` when a dialog
/// has several such actions. A destructive action (delete, discard, leave without saving) never
/// answers Return unless `isDefault` is `true`: Return must not confirm data loss by default.
public struct VisionDialogAction: Sendable {
    let title: String
    let role: VisionDialogActionRole?
    let isDefault: Bool?
    private(set) var isEnabled = true
    let action: @MainActor () -> Void

    public init(
        _ title: String, role: VisionDialogActionRole? = nil, isDefault: Bool? = nil,
        action: @escaping @MainActor () -> Void = {}
    ) {
        self.title = title
        self.role = role
        self.isDefault = isDefault
        self.action = action
    }

    /// The action greyed out while `disabled`, like `View.disabled(_:)`.
    public func disabled(_ disabled: Bool) -> VisionDialogAction {
        var copy = self
        copy.isEnabled = !disabled
        return copy
    }

    /// The key that answers an action: Escape for Cancel, Return for a plain action, none for a
    /// destructive one unless asked.
    static func shortcut(role: VisionDialogActionRole?, isDefault: Bool?) -> KeyboardShortcut? {
        switch role {
        case .cancel: return .cancelAction
        case .destructive: return isDefault == true ? .defaultAction : nil
        case nil: return (isDefault ?? true) ? .defaultAction : nil
        }
    }

    /// `shortcut` as an `NSButton` key equivalent.
    var keyEquivalent: String {
        Self.shortcut(role: role, isDefault: isDefault).map { String($0.key.character) } ?? ""
    }
}

/// Builds the actions of an alert, with `if` and `for` like a view builder.
@resultBuilder
public enum VisionDialogActionBuilder: Sendable {
    // lint:allow dead-declaration the result builder calls it
    public static func buildExpression(_ action: VisionDialogAction) -> [VisionDialogAction] { [action] }
    // lint:allow dead-declaration the result builder calls it
    public static func buildBlock(_ parts: [VisionDialogAction]...) -> [VisionDialogAction] { parts.flatMap(\.self) }
    // lint:allow dead-declaration the result builder calls it
    public static func buildOptional(_ part: [VisionDialogAction]?) -> [VisionDialogAction] { part ?? [] }
    public static func buildEither(first part: [VisionDialogAction]) -> [VisionDialogAction] { part }
    public static func buildEither(second part: [VisionDialogAction]) -> [VisionDialogAction] { part }
    // lint:allow dead-declaration the result builder calls it
    public static func buildArray(_ parts: [[VisionDialogAction]]) -> [VisionDialogAction] { parts.flatMap(\.self) }
}

// MARK: - The alert

/// The text and buttons of one alert.
struct VisionAlertContent {
    let title: String
    let message: String?
    let actions: [VisionDialogAction]

    /// A question about a file, with the file's name on its own line.
    static func message(_ text: String, file path: String?) -> String {
        [text, path.map { URL(fileURLWithPath: $0).lastPathComponent }].compactMap { $0 }.joined(separator: "\n\n")
    }

    /// `NSAlert` places its first button in the leading place, so the actions go in last to first.
    var buttonOrder: [VisionDialogAction] { actions.reversed() }

    /// The action of the button an alert was answered with; nil when the alert was closed from code.
    func action(for response: NSApplication.ModalResponse) -> VisionDialogAction? {
        let index = response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return buttonOrder.indices.contains(index) ? buttonOrder[index] : nil
    }

    func makeAlert() -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = actions.contains { $0.role == .destructive } ? .warning : .informational
        for _ in actions { alert.addButton(withTitle: "") }
        apply(to: alert)
        return alert
    }

    /// Writes the texts and button states, on a new alert and on one that is up when they change.
    func apply(to alert: NSAlert) {
        alert.messageText = title
        alert.informativeText = message ?? ""
        for (button, action) in zip(alert.buttons, buttonOrder) {
            button.title = action.title
            button.hasDestructiveAction = action.role == .destructive
            button.keyEquivalent = action.keyEquivalent
            button.isEnabled = action.isEnabled
        }
    }
}

/// The alert of one `visionAlert` while it is wanted: this view exists as long as the binding asks
/// for the alert, puts it up when it joins a window and takes it down when it goes.
final class VisionAlertView: NSView {
    private var content: VisionAlertContent
    private var close: () -> Void
    private var alert: NSAlert?
    private weak var parent: NSWindow?
    /// A button was pressed. The alert stays down although the binding may still ask for it until
    /// the action's task has started.
    private var isAnswered = false
    /// How long an answered question may still be asked for before it is asked again.
    private static let grace: Duration = .milliseconds(300)

    init(content: VisionAlertContent, close: @escaping () -> Void) {
        self.content = content
        self.close = close
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A sheet cannot start inside the layout pass that inserts this view.
        // lint:allow fire-and-forget-task one hop out of the layout pass; nothing to cancel
        Task { @MainActor [weak self] in self?.present() }
    }

    func update(content: VisionAlertContent, close: @escaping () -> Void) {
        self.close = close
        guard !isAnswered else { return }
        self.content = content
        guard let alert, alert.buttons.count == content.actions.count else { return }
        content.apply(to: alert)
    }

    private func present() {
        guard alert == nil, !isAnswered, let window, !content.actions.isEmpty else { return }
        let alert = content.makeAlert()
        alert.window.appearance = window.appearance
        self.alert = alert
        parent = window
        alert.beginSheetModal(for: window) { [weak self] response in self?.answer(response) }
    }

    /// Runs the pressed button's action, then clears the binding. A model that did not act and
    /// still asks after a moment is asking again: without that, the alert could never return.
    func answer(_ response: NSApplication.ModalResponse) {
        alert = nil
        guard let action = content.action(for: response) else { return }
        isAnswered = true
        action.action()
        close()
        // lint:allow fire-and-forget-task ends after the grace time; the view is held weakly
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.grace)
            self?.isAnswered = false
            self?.present()
        }
    }

    /// The model took the question back before it was answered.
    func withdraw() {
        guard let alert, let parent else { return }
        self.alert = nil
        parent.endSheet(alert.window, returnCode: .abort)
    }
}

private struct VisionAlertAnchor: NSViewRepresentable {
    let content: VisionAlertContent
    let close: () -> Void

    func makeNSView(context: Context) -> VisionAlertView { VisionAlertView(content: content, close: close) }
    func updateNSView(_ view: VisionAlertView, context: Context) { view.update(content: content, close: close) }
    static func dismantleNSView(_ view: VisionAlertView, coordinator: Void) { view.withdraw() }
}

/// Puts the alert's anchor in the tree while the binding asks for it. The texts and actions of an
/// alert that is not up are not built.
private struct VisionAlertPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let content: () -> VisionAlertContent

    func body(content page: Content) -> some View {
        page.background {
            if isPresented {
                VisionAlertAnchor(content: content()) { isPresented = false }
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct VisionItemAlertPresenter<Item: Identifiable>: ViewModifier {
    @Binding var item: Item?
    let content: (Item) -> VisionAlertContent

    func body(content page: Content) -> some View {
        page.background {
            if let current = item {
                VisionAlertAnchor(content: content(current)) { item = nil }
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                    // Another item is another question, not new words for the one on screen.
                    .id(current.id)
            }
        }
    }
}

// MARK: - Modifiers

extension View {
    /// A system alert over the window. Escape answers with the Cancel action.
    ///
    ///     .visionAlert(title: title, message: message, isPresented: $confirmDelete) {
    ///         VisionDialogAction(cancel, role: .cancel)
    ///         VisionDialogAction(delete, role: .destructive) { model.delete() }
    ///     }
    public func visionAlert(
        title: String, message: String? = nil, isPresented: Binding<Bool>,
        @VisionDialogActionBuilder actions: @escaping () -> [VisionDialogAction]
    ) -> some View {
        modifier(
            VisionAlertPresenter(isPresented: isPresented) {
                VisionAlertContent(title: title, message: message, actions: actions())
            })
    }

    /// An alert driven by an optional item.
    public func visionAlert<Item: Identifiable>(
        title: String, message: @escaping (Item) -> String? = { _ in nil }, item: Binding<Item?>,
        @VisionDialogActionBuilder actions: @escaping (Item) -> [VisionDialogAction]
    ) -> some View {
        modifier(
            VisionItemAlertPresenter(item: item) { current in
                VisionAlertContent(title: title, message: message(current), actions: actions(current))
            })
    }

    /// `visionAlert` for a question the person asked for with a command, such as a delete.
    public func visionConfirmationDialog(
        title: String, message: String? = nil, isPresented: Binding<Bool>,
        @VisionDialogActionBuilder actions: @escaping () -> [VisionDialogAction]
    ) -> some View {
        visionAlert(title: title, message: message, isPresented: isPresented, actions: actions)
    }

    /// `visionConfirmationDialog` driven by an optional item.
    public func visionConfirmationDialog<Item: Identifiable>(
        title: String, message: @escaping (Item) -> String? = { _ in nil }, item: Binding<Item?>,
        @VisionDialogActionBuilder actions: @escaping (Item) -> [VisionDialogAction]
    ) -> some View {
        visionAlert(title: title, message: message, item: item, actions: actions)
    }
}
