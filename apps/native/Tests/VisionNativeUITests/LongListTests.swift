import AppKit
import SwiftUI
import Testing
import VisionNativeCore

@testable import VisionNativeUI

/// List-74 #32, #40 and #57: the rules of the lists that draw only their visible rows.
@Suite("Long lists")
struct LongListTests {
    @Test func onlyLongListsAreLazy() {
        #expect(!LongList.isLong(LongList.threshold))
        #expect(LongList.isLong(LongList.threshold + 1))
    }

    @Test func theWidestTextIsAlwaysKept() {
        // The most characters are not the widest text.
        let texts = (0..<500).map { "Row \($0)" } + ["WWWWWWWWWWWW", "iiiiiiiiiiiiiiiiiiii"]
        let kept = LongList.widest(texts)
        #expect(kept.first == "WWWWWWWWWWWW")
        #expect(kept.count == 6)
        #expect(LongList.widest(texts.reversed()).first == "WWWWWWWWWWWW")
        #expect(LongList.widest(["a", "a"]) == ["a"])
        #expect(LongList.widest([]) == [])
    }

    @Test func theSampleRowsHoldTheWidestCellOfEveryColumn() {
        let rows = (0..<300).map { (name: "n\($0)", value: $0 == 250 ? "WWWWWW" : "\($0)") }
        let kept = LongList.widest(rows, columns: [{ $0.name }, { $0.value }])
        #expect(kept.contains { $0.value == "WWWWWW" } && kept.count <= 12)
        #expect(LongList.widest([(name: String, value: String)](), columns: [{ $0.name }]).isEmpty)
    }

    /// List-74 #68: a long table has the size, and so the column and row places, of the plain one,
    /// and builds only the rows near the visible part of its page.
    @MainActor @Test func aLongTableLooksLikeAPlainOneAndBuildsFewRows() throws {
        struct Row: Identifiable {
            let id: Int
            var texts: [String] { ["Row \(id)", String(repeating: "x", count: id % 17), "\(id * 7919)"] }
        }
        final class Counter { var built: Set<Int> = [] }
        let rows = (0..<400).map { Row(id: $0) }
        let samples = LongList.widest(rows, columns: (0..<3).map { column in { $0.texts[column] } })
        let columns: [HorizontalAlignment] = [.leading, .leading, .trailing]
        func header() -> some View { ForEach(["A", "B", "C"], id: \.self) { Text($0).padding(.vertical, 8) } }
        func cells(_ row: Row) -> some View { ForEach(row.texts.indices, id: \.self) { Text(row.texts[$0]) } }
        func height(_ view: some View) throws -> CGFloat {
            try NativeAppKitTestApplication.prepare()
            let host = NSHostingView(rootView: ScrollView { view }.frame(width: 600, height: 400))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: .borderless, backing: .buffered,
                defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFront(nil)
            defer { window.close() }
            for _ in 0..<20 {
                NativeAppKitTestApplication.pumpEvents(until: Date(timeIntervalSinceNow: 0.01))
                host.layoutSubtreeIfNeeded()
            }
            func scroll(_ view: NSView) -> NSScrollView? {
                (view as? NSScrollView) ?? view.subviews.lazy.compactMap(scroll).first
            }
            return try #require(scroll(host)?.documentView).frame.height
        }
        let read = Counter()
        _ = try height(
            AnalysisLongTable(
                headers: ["A", "B"], rowCount: 400, widest: [["Row 399"], ["399"]],
                cell: { row, column in
                    read.built.insert(row)
                    return column == 0 ? "Row \(row)" : "\(row)"
                }))
        #expect(read.built.count < 150, "\(read.built.count) of 400 chart table rows were built")
        let counter = Counter()
        let long = try height(
            VisionLongTable(
                columns: columns, fixedColumns: [0], rows: rows, samples: samples, header: { header() },
                cells: { row in
                    let _ = counter.built.insert(row.id)
                    cells(row)
                }))
        let plain = try height(
            VisionTable(columns: columns, fixedColumns: [0]) {
                header()
                ForEach(rows) { row in
                    VisionTableDivider()
                    cells(row)
                }
            })
        #expect(abs(long - plain) < plain * 0.01, "\(long) against \(plain)")
        #expect(counter.built.count < 150, "\(counter.built.count) of 400 rows were built")
    }

    @Test func theLastMessagesOfALongChatAreAlwaysDrawn() {
        var window = AIChatHistoryWindow()
        #expect(window.olderCount(first: nil, count: 0) == 0)
        #expect(window.olderCount(first: "a", count: 200) == 160)
        // A new message joins the end; none moves between the stacks.
        #expect(window.olderCount(first: "a", count: 201) == 160)
        #expect(window.olderCount(first: "a", count: 100) == 100)
        // Another conversation is split afresh, a short one not at all.
        #expect(window.olderCount(first: "b", count: 60) == 0)
        #expect(window.olderCount(first: "b", count: 90) == 0)
        #expect(window.olderCount(first: "a", count: 61) == 21)
    }
}
