import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The search over the ledger, the stored sort key of a number, and work that flushes the disk once.
@Suite struct SearchAndFlushTests {
    private typealias R4 = AstraReport4BackendTests

    private static func database(_ seed: [String]) throws -> BackendDatabase {
        BackendDatabase(path: try ParityTests.migratedDatabase(seed: seed).path, time: ParityTests.recorderTime)
    }

    // MARK: Search

    /// `ilike` finds `%text%` in the bytes SQLite holds; with the escape written out it takes the
    /// general path. Both give one answer.
    @Test func aSearchForTextFollowsTheGeneralRules() throws {
        let db = try GoldenFixtures.connection()
        var random = SystemRandomNumberGenerator()
        let characters = Array("aAbBkKzZ@[`{ 0\u{E9}\u{C9}\u{20AC}\u{212A}")
        func text(_ characters: [Character], upTo length: Int) -> String {
            String((0..<Int.random(in: 0...length, using: &random)).map { _ in characters[Int.random(in: 0..<characters.count)] })
        }
        func answers(_ value: SQLValue, _ pattern: SQLValue) throws -> [SQLValue] {
            let row = try db.query("SELECT ilike(?1, ?2), ilike(?1, ?2, '\\')", [value, pattern]).first
            return try #require(row)
        }
        for _ in 0..<3_000 {
            let value = text(characters, upTo: 10)
            let wanted = "%" + text(characters + (Bool.random(using: &random) ? [] : ["%", "_"]), upTo: 3) + "%"
            let found = try answers(.text(value), .text(wanted))
            #expect(found[0] == found[1], "\(value.debugDescription) \(wanted.debugDescription)")
        }
        for (value, pattern, found) in [
            (SQLValue.text("Caf\u{E9} BAR"), SQLValue.text("%\u{E9} b%"), SQLValue.integer(1)),
            (.text("Caf\u{E9}"), .text("%\u{C9}%"), .integer(1)), (.text("\u{212A}elvin"), .text("%kel%"), .integer(1)), (.text("ab"), .text("%abc%"), .integer(0)),
            (.text("aab"), .text("%ab%"), .integer(1)), (.text("ab"), .text("ab"), .integer(1)),
            (.text("ab"), .text("%"), .integer(1)), (.text(""), .text("%%"), .integer(1)),
            (.text("50%"), .text("%\\%%"), .integer(1)), (.text("50"), .text("%\\%%"), .integer(0)),
            (.integer(1250), .text("%25%"), .integer(1)), (.null, .text("%a%"), .null), (.text("a"), .null, .null),
        ] {
            #expect(try answers(value, pattern) == [found, found], "\(value) \(pattern)")
        }
    }

    @Test func aSearchLooksInEveryColumnOfTheRow() async throws {
        func row(_ id: Int, _ date: String, _ amount: String, memo: String, comment: String, currency: String) -> String {
            "INSERT INTO transactions (id, date, amount, memo, comment, currency, recipient_id, account_id, is_active,"
                + " created_at, updated_at) VALUES (\(id), '\(date)', vision_numeric('\(amount)', 18, 4), '\(memo)',"
                + " \(comment), '\(currency)', 1, 1, 1, \(R4.stamp), \(R4.stamp))"
        }
        let database = try Self.database([
            R4.recipients, R4.account(1),
            row(1, "2026-01-01", "-12.5", memo: "Groceries", comment: "NULL", currency: "EUR"),
            row(2, "2026-02-12", "7", memo: "", comment: "'for the GROCER'", currency: "EUR"),
            row(3, "2026-03-05", "100", memo: "fuel", comment: "NULL", currency: "USD"),
        ])
        try await database.run { (session: BackendSession) throws in
            func found(_ text: String) throws -> Set<Int> {
                var query = TransactionsArea.ListQuery()
                query.filters.search = text
                return Set(try TransactionsArea.page(session, query).map(\.id.rawValue))
            }
            #expect(try found("grocer") == [1, 2])
            #expect(try found("usd") == [3])
            #expect(try found("12") == [1, 2], "an amount and a day")
            #expect(try found("12.5") == [1])
            #expect(try found("2026-03") == [3])
            #expect(try found("seeded") == [1, 2, 3], "the payee")
            #expect(try found("account 1") == [1, 2, 3])
            #expect(try found("nothing").isEmpty)
        }
    }

    // MARK: Sort keys

    /// An index stores these texts, so they may never change.
    @Test func theSortKeyOfANumberIsFixed() throws {
        for (number, key) in [
            ("12.50", "20500001125"), ("-12.50", "09499998874~"), ("0.000", "1"), ("0.0070", "204999977"),
            ("1000000000000000000", "205000181"), ("-0.00000000000000000012", "0950001887~"),
            ("12345678901234567890.5", "20500019123456789012345678905"),
            ("1000000000000000000000000000100", "2050003010000000000000000000000000001"),
            ("99999999999999999999999999999999999999999", "2050004099999999999999999999999999999999999999999"),
        ] {
            #expect(try ExactDecimal.parse(number).sortKey == key, "\(number)")
        }
    }

    // MARK: Flushing once

    /// `PRAGMA synchronous`: 1 flushes when the log is copied into the file, 2 at every commit.
    @Test func workThatFlushesOnceLeavesEveryLaterCommitFlushed() async throws {
        struct Stop: Error {}
        let database = try Self.database([R4.recipients])
        try await database.run { (session: BackendSession) throws in
            func level() throws -> SQLValue? { try session.connection.scalar("PRAGMA synchronous") }
            func rename(_ name: String) throws { try session.write("UPDATE recipients SET name = ? WHERE id = 1", [.text(name)]) }
            func name() throws -> String? { try session.row("SELECT name FROM recipients WHERE id = 1")?.text("name") }
            let version = try session.connection.scalar("PRAGMA user_version")
            #expect(try level() == .integer(2))

            let answer = try session.flushingOnce {
                try rename("One")
                #expect(try level() == .integer(1))
                try session.flushingOnce { try rename("Two") }
                #expect(try level() == .integer(1), "the outer work goes on")
                return 7
            }
            #expect(answer == 7)
            #expect(try level() == .integer(2))
            #expect(try name() == "Two")

            #expect(throws: Stop.self) {
                try session.flushingOnce {
                    try rename("Three")
                    throw Stop()
                }
            }
            #expect(try level() == .integer(2))
            #expect(try name() == "Three", "a commit before the error stays")

            try session.transaction {
                try session.flushingOnce {
                    #expect(try level() == .integer(2), "one commit, flushed as always")
                    try rename("Four")
                }
            }
            #expect(try name() == "Four")
            #expect(try session.connection.scalar("PRAGMA user_version") == version)
        }
    }
}
