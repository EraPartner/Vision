import Foundation
import Testing

@testable import VisionNativeCore

@Suite struct LocalTableMemoTests {
    @Test func theRowsAreBuiltOnceUntilTheSourceTheContextOrTheQueryChange() {
        let memo = LocalTableMemo<[Int], Int, Int>()
        let query = LocalTableQuery()
        let source = [3, 1, 2]
        var made = 0
        func rows(_ source: [Int], _ context: Int, _ query: LocalTableQuery) -> [Int] {
            memo.rows(source: source, context: context, query: query) {
                made += 1
                return source.sorted()
            }
        }
        #expect(rows(source, 0, query) == [1, 2, 3])
        #expect(rows(source, 0, query) == [1, 2, 3])
        #expect(rows([3, 1, 2], 0, query) == [1, 2, 3])
        #expect(made == 1)
        #expect(rows([5, 4], 0, query) == [4, 5])
        #expect(made == 2)
        #expect(rows([5, 4], 1, query) == [4, 5])
        #expect(made == 3)
        var searched = query
        searched.search = "x"
        #expect(rows([5, 4], 1, searched) == [4, 5])
        #expect(memo.builds == 4)
        memo.reset()
        #expect(rows([5, 4], 1, searched) == [4, 5])
        #expect(memo.builds == 5)
    }

    /// Without a search, a filter or a sort the rows come back as they are: no value is read.
    @Test func anEmptyQueryReadsNoValue() {
        var query = LocalTableQuery()
        query.search = "  "
        let rows = query.apply([3, 1, 2], keys: ["k"]) { row, _ in
            Issue.record("read a value of \(row)")
            return .none
        }
        #expect(rows == [3, 1, 2])
    }

    /// List-74 #35: sorting reads each row's value once, and equal keys keep their order.
    @Test func sortingReadsEachValueOnce() {
        var query = LocalTableQuery()
        query.toggleSort("k")
        var reads = 0
        let rows = (0..<100).map { (id: $0, key: $0 % 7) }
        let sorted = query.apply(rows, keys: ["k"]) { row, _ in
            reads += 1
            return .number(Decimal(row.key))
        }
        #expect(reads == 100)
        #expect(sorted.map(\.id) == rows.sorted { ($0.key, $0.id) < ($1.key, $1.id) }.map(\.id))
        query.toggleSort("k")
        let reversed = query.apply(rows, keys: ["k"]) { row, _ in .number(Decimal(row.key)) }
        #expect(reversed.map(\.id) == rows.sorted { (-$0.key, $0.id) < (-$1.key, $1.id) }.map(\.id))
    }
}
