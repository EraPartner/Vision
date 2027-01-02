import AppKit
import SwiftUI
import Testing
import VisionNativeCore
import VisionNativeTestSupport

@testable import VisionNativeUI

@MainActor
struct LiveRowsTests {
    @Test func onlyTheRowThePointerCameToLastIsLive() {
        let rows = LiveRows<Int>()
        let first = LiveRow()
        let second = LiveRow()
        rows.pointer(isInside: true, on: first, id: 1, isScrolling: false)
        #expect(first.isLive && first.inside)
        // A menu opened from the row takes the pointer away, and still needs the row.
        rows.pointer(isInside: false, on: first, id: 1, isScrolling: false)
        #expect(first.isLive && !first.inside)
        #expect(rows.hoveredId == nil)
        rows.pointer(isInside: true, on: second, id: 2, isScrolling: false)
        #expect(!first.isLive && second.isLive)
        #expect(rows.hoveredId == 2)
    }

    /// A list of equally high rows tells only which row the pointer is on.
    @Test func theListHandsThePointerFromRowToRow() {
        let rows = LiveRows<Int>()
        rows.pointer(on: 1, isScrolling: false)
        rows.pointer(on: 2, isScrolling: false)
        #expect(!rows.part(1).isLive && !rows.part(1).inside)
        #expect(rows.part(2).isLive && rows.part(2).inside)
        rows.pointer(on: nil, isScrolling: false)
        #expect(rows.part(2).isLive && !rows.part(2).inside)
        #expect(rows.hoveredId == nil)
    }

    /// Building the controls of every row that passes under the pointer is what a scroll must not do.
    @Test func rowsThatPassUnderThePointerStayAsTheyAre() async {
        let rows = LiveRows<Int>()
        let passing = LiveRow()
        let resting = LiveRow()
        rows.pointer(isInside: true, on: passing, id: 1, isScrolling: true)
        #expect(rows.hoveredId == 1, "a click still finds its row")
        rows.pointer(isInside: false, on: passing, id: 1, isScrolling: true)
        rows.pointer(isInside: true, on: resting, id: 2, isScrolling: true)
        #expect(!passing.isLive && !resting.isLive)
        #expect(await becomesTrue { resting.isLive })
        #expect(!passing.isLive)
    }

    @Test func theKeyboardFindsTheRowsBesideItsOwn() {
        let rows = StaticTransactionsService.sample.map(TransactionRow.init)
        #expect(TransactionsTableCard.keyboardRows(around: nil, in: rows) == [3, 2])
        #expect(TransactionsTableCard.keyboardRows(around: 2, in: rows) == [3, 2, 1])
        #expect(TransactionsTableCard.keyboardRows(around: 1, in: rows) == [2, 1])
        #expect(TransactionsTableCard.keyboardRows(around: 99, in: rows) == [3, 2], "a row that has gone")
    }

    private struct LedgerRow: View {
        let shell: NativeShellModel
        let row: TransactionRow
        let columns: [TransactionColumn]
        let isReachable: Bool
        let isAssisted: Bool
        @FocusState private var focused: TransactionID?

        var body: some View {
            TransactionRowView(
                model: shell.transactions, shell: shell, row: row,
                columns: columns, compact: false, widths: [:],
                labels: shell.transactions.labels, accountNames: [:], isSelected: false, isEditing: false,
                checked: false, isReachable: isReachable, isAssisted: isAssisted, isEven: !isAssisted, liveRows: LiveRows(), pointer: LiveRow(),
                focusedRow: $focused, moveFocus: { _ in })
        }
    }

    private func picture(_ view: some View, width: CGFloat, height: CGFloat) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.frame(width: width, height: height).background(.black))
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(
            contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        return picture
    }

    /// The largest difference of a colour channel between two pictures, and how many levels of light
    /// the first one uses: a blank picture would equal another one.
    private func difference(_ one: NSBitmapImageRep, _ other: NSBitmapImageRep) throws -> (largest: Int, range: Int) {
        #expect(one.bytesPerRow == other.bytesPerRow && one.pixelsHigh == other.pixelsHigh)
        let first = try #require(one.bitmapData)
        let second = try #require(other.bitmapData)
        var largest = 0
        var darkest = 255
        var lightest = 0
        for index in 0..<(one.bytesPerRow * one.pixelsHigh) {
            largest = max(largest, abs(Int(first[index]) - Int(second[index])))
            darkest = min(darkest, Int(first[index]))
            lightest = max(lightest, Int(first[index]))
        }
        return (largest, lightest - darkest)
    }

    /// The rows of the sample, and one with texts too long for their columns.
    private static let rows = (StaticTransactionsService.sample + [
        OpenAPI.Transaction(
            id: 4, transactionDate: fixtureDay("2026-10-10"), accountId: 7, bankAccount: String(repeating: "BE00 1234 ", count: 6),
            recipientId: 4, recipientName: String(repeating: "Nederlandse Spoorwegen ", count: 4),
            memo: "Two lines\nof " + String(repeating: "travel ", count: 20), amount: Decimal(string: "-34.56")!,
            currency: fixtureCurrency("USD"), runningBalance: Decimal(string: "640.07")!, categoryId: 7, categoryName: String(repeating: "Transport ", count: 12),
            isActive: true, tags: [], links: [])
    ]).map(TransactionRow.init)

    /// A row must not change its look when the pointer brings its controls, beyond its hover, nor differ
    /// from the row that is read aloud. Without a status button and tags it is one picture until then.
    @Test(arguments: [[TransactionColumn.isActive], [.currency, .runningBalance]])
    func aRowLooksTheSameWithAndWithoutItsControls(_ optional: [TransactionColumn]) throws {
        let shell = NativeScreenStructureTests().makeShell(language: .en, appearance: .dark)
        let theme = VisionTheme(selection: shell.theme)
        for row in Self.rows {
            let pictures = try [(false, false), (true, false), (false, true)].map { isReachable, isAssisted in
                try picture(
                    LedgerRow(
                        shell: shell, row: row, columns: [.date, .recipient, .category, .bank, .amount] + optional,
                        isReachable: isReachable, isAssisted: isAssisted
                    )
                    .foregroundStyle(theme.foreground)
                    .environment(\.visionTheme, theme),
                    width: 1400, height: 58)
            }
            let live = try difference(pictures[0], pictures[1])
            #expect(live.range > 100, "the picture shows row \(row.id)")
            #expect(live.largest <= 4, "row \(row.id)")
            #expect(try difference(pictures[0], pictures[2]).largest <= 4, "row \(row.id) for assistive technologies")
        }
    }
}
