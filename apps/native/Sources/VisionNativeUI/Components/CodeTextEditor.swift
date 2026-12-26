import AppKit
import SwiftUI
import VisionNativeCore

/// A text view for SQL and JSON. What is typed stays as typed: macOS turns straight quotes, dashes
/// and three dots into typographic ones in a `TextEditor`, and SQL and JSON refuse those. Esc or F5
/// offers `completions` for the word at the insertion point, as in any Mac text view.
struct CodeTextEditor: NSViewRepresentable {
    @Binding var text: String
    let label: String
    var fontSize = CGFloat(DesignTokens.Typography.body.size)
    @Binding var isFocused: Bool
    /// The words that can follow what was typed of the current one.
    var completions: @MainActor (String) -> [String] = { _ in [] }
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.visionTheme) private var theme

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let editor = CodeTextView()
        editor.delegate = context.coordinator
        editor.focusChanged = { [coordinator = context.coordinator] in coordinator.focusChanged($0) }
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticLinkDetectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.smartInsertDeleteEnabled = false
        editor.writingToolsBehavior = .none
        editor.drawsBackground = false
        editor.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        editor.textContainerInset = .zero
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.widthTracksTextView = true
        editor.string = text
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let editor = scroll.documentView as? CodeTextView else { return }
        if editor.string != text { editor.string = text }
        editor.textColor = NSColor(theme.foreground)
        editor.insertionPointColor = NSColor(theme.foreground)
        editor.isEditable = isEnabled
        editor.setAccessibilityLabel(label)
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: CodeTextEditor
        init(_ parent: CodeTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
        }

        func textView(
            _ textView: NSTextView, completions words: [String], forPartialWordRange charRange: NSRange,
            // lint:allow unsafe-pointer the signature of AppKit's delegate method, never read or written
            indexOfSelectedItem index: UnsafeMutablePointer<Int>?
        ) -> [String] {
            parent.completions((textView.string as NSString).substring(with: charRange))
        }

        func focusChanged(_ focused: Bool) {
            guard parent.isFocused != focused else { return }
            let parent = parent
            // The text view tells it in the middle of a window update.
            // lint:allow fire-and-forget-task one write on the next turn of the main actor
            Task { parent.isFocused = focused }
        }
    }
}

@MainActor private final class CodeTextView: NSTextView {
    var focusChanged: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { focusChanged?(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { focusChanged?(false) }
        return accepted
    }
}
