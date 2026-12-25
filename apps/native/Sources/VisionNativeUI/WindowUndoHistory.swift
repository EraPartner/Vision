public import Foundation
public import VisionNativeCore

/// Edit › Undo and Redo of the main window. Changes to the data go in the same `UndoManager`
/// as the typing in the window's text fields, so ⌘Z always takes back what was done last.
///
/// An `UndoManager` runs its steps at once, but a change here is a database write. The opposite
/// step is therefore registered when the menu item is chosen, and the writes run one after the
/// other behind it; a write that fails takes its step out of the history again.
public final class WindowUndoHistory: NativeUndoRecorder, Sendable {
    /// The manager the window hands to its responders.
    public let manager: UndoManager
    /// Names steps in the app's language, which can differ from the system's.
    public var strings: any Localizing {
        didSet { (manager as? NamedUndoManager)?.strings = strings }
    }
    /// Every step still in the manager, oldest first: `UndoManager` keeps no targets alive.
    private var steps: [Step] = []
    private var pending: Task<Void, Never>?
    /// The steps kept, as many as a user walks back through.
    static let limit = 100

    /// The `UndoManager` target of one change, so it can leave the history on its own.
    private final class Step {
        let change: NativeUndoStep
        init(_ change: NativeUndoStep) { self.change = change }
    }

    public init(strings: any Localizing) {
        self.strings = strings
        manager = NamedUndoManager(strings: strings)
    }

    public func record(_ change: NativeUndoStep) {
        discard(change.id)
        let step = Step(change)
        steps.append(step)
        register(step, undoes: true)
        while steps.count > Self.limit { remove(steps[0]) }
    }

    public func discard(_ id: UUID) {
        for step in steps where step.change.id == id { remove(step) }
    }

    /// The models behind the steps are gone (a reload, a restore).
    public func removeAll() {
        manager.removeAllActions()
        steps = []
    }

    /// Waits for the writes started so far.
    public func settled() async {
        await pending?.value
    }

    private func register(_ step: Step, undoes: Bool) {
        manager.registerUndo(withTarget: step) { [weak self] step in self?.run(step, undoing: undoes) }
        if let name = step.change.name { manager.setActionName(strings.t(name)) }
    }

    private func run(_ step: Step, undoing: Bool) {
        // Inside undo() this goes on the redo stack, inside redo() back on the undo stack.
        if step.change.redo == nil {
            steps.removeAll { $0 === step }
        } else {
            register(step, undoes: !undoing)
        }
        let earlier = pending
        // lint:allow fire-and-forget-task an undo that started must finish; `pending` holds it
        pending = Task { [weak self] in
            await earlier?.value
            let done = undoing ? await step.change.undo() : await step.change.redo?() ?? false
            if !done { self?.remove(step) }
        }
    }

    private func remove(_ step: Step) {
        manager.removeAllActions(withTarget: step)
        steps.removeAll { $0 === step }
    }
}

/// An `UndoManager` whose menu titles follow the app's language.
private final class NamedUndoManager: UndoManager {
    var strings: any Localizing

    init(strings: any Localizing) {
        self.strings = strings
        super.init()
    }

    override func undoMenuTitle(forUndoActionName actionName: String) -> String {
        actionName.isEmpty ? strings.t(.menuUndo) : strings.t(.menuUndoNamed, ["name": actionName])
    }

    override func redoMenuTitle(forUndoActionName actionName: String) -> String {
        actionName.isEmpty ? strings.t(.menuRedo) : strings.t(.menuRedoNamed, ["name": actionName])
    }
}
