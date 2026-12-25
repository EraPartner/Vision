import Foundation
import Testing

@testable import VisionNativeCore

@Suite struct RowSelectionTests {
    private let rows = Array(1...30)

    @Test func clicksSelectAsInAMacList() {
        var selection = RowSelection<Int>()
        selection.click(3, in: rows)
        #expect(selection.ids == [3])
        selection.click(5, toggles: true, in: rows)
        #expect(selection.ids == [3, 5])
        selection.click(7, extends: true, in: rows)
        #expect(selection.ids == [5, 6, 7])
        // The range turns around its fixed end.
        selection.click(4, extends: true, in: rows)
        #expect(selection.ids == [4, 5])
        selection.click(5, toggles: true, in: rows)
        #expect(selection.ids == [4])
        selection.click(4, toggles: true, in: rows)
        #expect(selection.isEmpty && selection.lead == nil)
        // ⇧ without a start takes the row alone.
        selection.click(9, extends: true, in: rows)
        #expect(selection.ids == [9])
    }

    @Test func theArrowKeysMoveAndExtend() {
        var selection = RowSelection<Int>()
        #expect(selection.move(.down, in: rows) == 1)
        #expect(selection.move(.up, in: rows) == 1)
        #expect(selection.move(.pageDown, in: rows) == 11)
        #expect(selection.move(.down, extends: true, in: rows) == 12)
        #expect(selection.move(.down, extends: true, in: rows) == 13)
        #expect(selection.ordered(in: rows) == [11, 12, 13])
        #expect(selection.move(.up, extends: true, in: rows) == 12)
        #expect(selection.ids == [11, 12])
        #expect(selection.move(.last, in: rows) == 30)
        #expect(selection.move(.pageDown, in: rows) == 30)
        #expect(selection.ids == [30])
        selection.clear()
        #expect(selection.move(.up, in: rows) == 30)
        #expect(selection.move(.first, in: []) == nil)
    }

    @Test func rowsThatLeftTheListAreNotChosen() {
        var selection = RowSelection<Int>()
        selection.selectAll(in: rows)
        #expect(selection.ordered(in: [4, 2]) == [4, 2])
        #expect(selection.ordered(in: []).isEmpty)
        // The keyboard starts over once its row is gone.
        #expect(selection.move(.down, in: [2, 4]) == 2)
    }

    @Test func copiedRowsPasteAsATable() {
        let text = TransactionTable.text(
            titles: ["Payee", "Amount"], rows: [[.text("Rent\n2\t3"), .number(-12.5)], [.none, .number(3)]])
        #expect(text == "Payee\tAmount\nRent 2 3\t-12.5\n\t3")
    }
}
