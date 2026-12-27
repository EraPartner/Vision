public import Foundation

/// A change Edit › Undo takes back and Edit › Redo applies again. Both answer `false` when the
/// data did not change, and the step then leaves the history.
@MainActor public struct NativeUndoStep: Sendable {
    public let id: UUID
    /// What the menu calls the change: "Undo Change Category".
    public let name: NativeTextKey?
    public let undo: @MainActor () async -> Bool
    /// `nil` for a change that cannot be applied twice.
    public let redo: (@MainActor () async -> Bool)?

    public init(
        id: UUID = UUID(), name: NativeTextKey?, undo: @escaping @MainActor () async -> Bool,
        redo: (@MainActor () async -> Bool)? = nil
    ) {
        self.id = id
        self.name = name
        self.undo = undo
        self.redo = redo
    }
}

/// What an addition made. A Redo makes it anew, and the next Undo takes that one back.
@MainActor final class NativeCreation<Made: Sendable> {
    var made: Made
    init(_ made: Made) { self.made = made }
}

/// The window's undo history. The app keeps it in an `UndoManager`, so these steps and the
/// typing in a text field share one ⌘Z.
@MainActor public protocol NativeUndoRecorder: AnyObject {
    func record(_ step: NativeUndoStep)
    /// The step can no longer be undone: its time ran out or it ran from a notice's button.
    func discard(_ id: UUID)
}
