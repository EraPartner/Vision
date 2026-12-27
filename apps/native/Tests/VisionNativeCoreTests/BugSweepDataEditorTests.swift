import Foundation
import Testing
@testable import VisionNativeCore

/// Regression tests for the cells of the data editor (A14-4 and A14-6).
@MainActor
@Suite struct BugSweepDataEditorCellTests {
    static func loaded(meta: JSONValue = .null) async -> TableDataEditorModel {
        var rows = DatabaseFixture.rows
        rows[0]["meta"] = meta
        let service = FakeDatabaseService(pages: [.success(DatabaseFixture.page(rows: rows))])
        let model = TableDataEditorModel(table: "categories", service: service)
        await model.appear()
        return model
    }

    /// A14-4: looking at a NULL cell and leaving it changes nothing, on a loaded and a new row.
    @Test func leavingACellUntouchedStagesNothing() async {
        let model = await Self.loaded()
        let empty = DatabaseFixture.cell(2, "name")
        model.beginEditing(empty)
        model.commitEditing()
        #expect(model.editingCell == nil)
        #expect(!model.hasPending)
        #expect(!model.isDirty(empty))
        // Opening the next cell is leaving this one.
        model.beginEditing(empty)
        model.beginEditing(DatabaseFixture.cell(1, "name"))
        #expect(!model.hasPending)
        model.cancelEditing()

        model.addRow()
        let fresh = TableDataEditorModel.Cell(row: "new-0", column: "name", isNew: true)
        model.beginEditing(fresh)
        model.commitEditing()
        #expect(model.changes == [TableChange.insert(values: [:])])
        // Clearing a value still stages the empty text.
        let name = DatabaseFixture.cell(1, "name")
        model.beginEditing(name)
        model.editingText = ""
        model.commitEditing()
        #expect(model.value(name) == .string(""))
        #expect(model.isDirty(name))
    }

    /// A23-4: a text still open in its cell is a pending change: the page stays and leaving asks.
    @Test func anOpenChangedCellHoldsThePageAndAsksOnLeaving() async {
        let model = await Self.loaded()
        let name = DatabaseFixture.cell(1, "name")
        model.beginEditing(name)
        #expect(!model.hasPending)
        model.editingText = "Changed"
        #expect(model.hasPending && model.pendingCount == 1)
        #expect(model.leaveGuard.hasUnsavedChanges())
        let page = model.pageIndex
        await model.nextPage()
        await model.toggleSort("name")
        #expect(model.pageIndex == page && model.sort == nil)
        model.commitEditing()
        #expect(model.value(name) == .string("Changed") && model.pendingCount == 1)
        model.beginEditing(name)
        model.editingText = "Again"
        #expect(model.pendingCount == 1)
        model.discardAll()
        #expect(!model.hasPending && model.editingCell == nil)
    }

    /// Enter on an empty text cell stages the empty text, and nothing on a cell of another type.
    @Test func enterStagesAnEmptyTextOnlyOnText() async {
        let model = await Self.loaded()
        let empty = DatabaseFixture.cell(2, "name")
        model.beginEditing(empty)
        model.submitEditing()
        #expect(model.editingCell == nil)
        #expect(
            model.changes == [TableChange.update(pk: ["id": .int(2)], xmin: .string("101"), set: ["name": .string("")])])
        model.revertCell(empty)
        model.beginEditing(DatabaseFixture.cell(2, "meta"))
        model.submitEditing()
        #expect(model.editingCell == nil)
        #expect(!model.hasPending)
        model.beginEditing(DatabaseFixture.cell(1, "name"))
        model.editingText = "Travel"
        model.submitEditing()
        #expect(model.value(DatabaseFixture.cell(1, "name")) == .string("Travel"))
    }

    /// A14-6: a JSON text shows and edits with its quotes, as it is stored.
    @Test func jsonTextsKeepTheirQuotes() async {
        let model = await Self.loaded(meta: .string("EUR"))
        let meta = DatabaseFixture.cell(1, "meta")
        #expect(TableCellValue.display(model.value(meta)).text == #""EUR""#)
        model.beginEditing(meta)
        #expect(model.editingText == #""EUR""#)
        model.editingText = #""USD""#
        model.commitEditing()
        #expect(TableCellValue.display(model.value(meta)).text == #""USD""#)
        #expect(
            model.changes == [
                TableChange.update(pk: ["id": .int(1)], xmin: .string("100"), set: ["meta": .string(#""USD""#)])
            ])
        model.setValue(.string(#""EUR""#), for: meta)
        #expect(!model.hasPending)
        // A plain text column has no quotes, and a JSON number stays a number.
        #expect(model.value(DatabaseFixture.cell(1, "name")) == .string("Food"))
        let number = await Self.loaded(meta: .int(30))
        #expect(TableCellValue.display(number.value(meta)).text == "30")
    }
}
