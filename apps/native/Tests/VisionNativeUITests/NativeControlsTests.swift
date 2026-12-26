import AppKit
import SwiftUI
import Testing
import VisionNativeCore

@testable import VisionNativeUI

/// The system alert behind `visionAlert`.
@Suite("System alerts") struct VisionAlertTests {
    private func content(isBusy: Bool = false, _ pressed: @escaping (String) -> Void = { _ in }) -> VisionAlertContent {
        VisionAlertContent(
            title: "Delete payee?", message: "This cannot be undone.",
            actions: [
                VisionDialogAction("Cancel", role: .cancel) { pressed("cancel") },
                VisionDialogAction("Delete", role: .destructive) { pressed("delete") }.disabled(isBusy),
            ])
    }

    @Test func theActionLeadsAndReturnDoesNotDelete() {
        let alert = content().makeAlert()
        #expect(alert.messageText == "Delete payee?" && alert.informativeText == "This cannot be undone.")
        #expect(alert.buttons.map(\.title) == ["Delete", "Cancel"])
        #expect(alert.buttons.map(\.hasDestructiveAction) == [true, false])
        #expect(alert.buttons.map(\.keyEquivalent) == ["", "\u{1b}"])
        #expect(alert.alertStyle == .warning)
    }

    @Test func aPlainActionAnswersReturn() {
        let alert = VisionAlertContent(
            title: "New chart?", message: nil,
            actions: [VisionDialogAction("Cancel", role: .cancel), VisionDialogAction("New chart")]
        ).makeAlert()
        #expect(alert.buttons.map(\.keyEquivalent) == ["\r", "\u{1b}"])
        #expect(alert.alertStyle == .informational)
    }

    @Test func textsAndButtonsFollowWhileItIsUp() {
        let alert = content().makeAlert()
        content(isBusy: true).apply(to: alert)
        #expect(alert.buttons.map(\.isEnabled) == [false, true])
    }

    /// The pressed action runs while the binding still holds its item, and only then the item goes.
    @Test func theActionRunsBeforeTheBindingClears() {
        var order: [String] = []
        let view = VisionAlertView(content: content { order.append($0) }) { order.append("closed") }
        view.answer(.alertFirstButtonReturn)
        #expect(order == ["delete", "closed"])
        order = []
        view.answer(.alertSecondButtonReturn)
        #expect(order == ["cancel", "closed"])
        order = []
        // Taken down from code: nobody pressed anything.
        view.answer(.abort)
        #expect(order.isEmpty)
    }

    @Test func actionsAreBuiltWithConditions() {
        func actions(_ both: Bool) -> [String] {
            @VisionDialogActionBuilder func build() -> [VisionDialogAction] {
                VisionDialogAction("Cancel", role: .cancel)
                if both { VisionDialogAction("Delete", role: .destructive) }
            }
            return build().map(\.title)
        }
        #expect(actions(true) == ["Cancel", "Delete"] && actions(false) == ["Cancel"])
    }
}

/// The pop-up button under a `VisionSelect`.
@Suite("Pop-up buttons") struct VisionPopUpControlTests {
    private let lines: [VisionPopUpItem] = [
        .header("Accounts"), .option(title: "Checking", isDisabled: false, swatch: nil),
        .option(title: "Savings", isDisabled: false, swatch: .red), .separator,
        .option(title: "Closed", isDisabled: true, swatch: nil),
    ]

    private func source(_ selected: Int?, choose: @escaping (Int) -> Void = { _ in }) -> VisionPopUpSource {
        let lines = lines
        return VisionPopUpSource(
            count: lines.count, selected: selected, placeholder: "Pick an account", item: { lines[$0] }, choose: choose)
    }

    @Test func theMenuIsFilledWhenItOpens() throws {
        let control = VisionPopUpControl(source: source(2))
        let menu = try #require(control.menu)
        #expect(control.itemTitles == ["Savings"] && control.titleOfSelectedItem == "Savings")
        let shown = control.selectedItem
        control.menuNeedsUpdate(menu)
        #expect(control.itemTitles.filter { !$0.isEmpty } == ["Accounts", "Checking", "Savings", "Closed"])
        // The current value keeps its item: AppKit opens the menu with that one over the button.
        #expect(control.selectedItem === shown && menu.items[2] === shown)
        #expect(menu.items[2].image != nil && menu.items[3].isSeparatorItem)
        #expect(menu.items[1].isEnabled && !menu.items[4].isEnabled)
    }

    @Test func choosingALineReportsIt() throws {
        var chosen: [Int] = []
        let control = VisionPopUpControl(source: source(1) { chosen.append($0) })
        let menu = try #require(control.menu)
        control.menuNeedsUpdate(menu)
        let savings = menu.items[2]
        #expect(NSApplication.shared.sendAction(try #require(savings.action), to: savings.target, from: savings))
        #expect(chosen == [2])
        control.apply(source(2))
        #expect(control.itemTitles == ["Savings"])
    }

    @Test func aFieldWithoutAValueShowsItsPlaceholder() throws {
        let control = VisionPopUpControl(source: source(nil))
        #expect(control.titleOfSelectedItem == "Pick an account")
        let menu = try #require(control.menu)
        control.menuNeedsUpdate(menu)
        #expect(menu.items.filter { !$0.isHidden && !$0.isSeparatorItem }.map(\.title) == ["Accounts", "Checking", "Savings", "Closed"])
    }
}

/// The window's undo history.
@Suite("Window undo history") struct WindowUndoHistoryTests {
    private final class Ledger { var category = "Food" }

    private func step(_ ledger: Ledger, redoes: Bool = true, works: Bool = true) -> NativeUndoStep {
        let redo: @MainActor @Sendable () async -> Bool = {
            ledger.category = "Fuel"
            return true
        }
        return NativeUndoStep(
            name: .undoChangeCategory,
            undo: {
                guard works else { return false }
                ledger.category = "Food"
                return true
            },
            redo: redoes ? redo : nil)
    }

    private func history() -> WindowUndoHistory { WindowUndoHistory(strings: CatalogStrings(language: .nl)) }

    @Test func aChangeIsUndoneAndRedoneByTheMenu() async {
        let history = history()
        let ledger = Ledger()
        #expect(!history.manager.canUndo)
        ledger.category = "Fuel"
        history.record(step(ledger))
        #expect(history.manager.canUndo)
        // The title is in the app's language, not the system's.
        let name = CatalogStrings(language: .nl).t(.undoChangeCategory)
        #expect(history.manager.undoMenuItemTitle == CatalogStrings(language: .nl).t(.menuUndoNamed, ["name": name]))
        history.manager.undo()
        await history.settled()
        #expect(ledger.category == "Food" && history.manager.canRedo && !history.manager.canUndo)
        history.manager.redo()
        await history.settled()
        #expect(ledger.category == "Fuel" && history.manager.canUndo && !history.manager.canRedo)
    }

    @Test func aStepWithoutRedoIsDoneOnce() async {
        let history = history()
        let ledger = Ledger()
        history.record(step(ledger, redoes: false))
        history.manager.undo()
        await history.settled()
        #expect(ledger.category == "Food" && !history.manager.canUndo && !history.manager.canRedo)
    }

    @Test func aWriteThatFailsLeavesNoRedo() async {
        let history = history()
        history.record(step(Ledger(), works: false))
        history.manager.undo()
        await history.settled()
        #expect(!history.manager.canUndo && !history.manager.canRedo)
    }

    @Test func anExpiredStepLeaves() {
        let history = history()
        let change = step(Ledger())
        history.record(change)
        // The event that made the change is over: until then its group is open and counts as a step.
        history.manager.endUndoGrouping()
        #expect(history.manager.canUndo)
        history.discard(change.id)
        #expect(!history.manager.canUndo)
    }
}
