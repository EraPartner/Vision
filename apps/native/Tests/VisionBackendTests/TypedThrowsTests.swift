import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The statement/connection path is typed `throws(DatabaseError)` (ADR-274): every failure
/// of execute/query/rows/scalar surfaces the closed error domain, the statement returns to
/// the cache ready to run after a failure, and the `vision:<sqlstate>:<constraint>:<message>`
/// wire format a trigger raises decodes back into the same error.
@Suite struct TypedThrowsTests {
    private func connection() throws -> SQLiteConnection {
        try SQLiteConnection(path: ":memory:")
    }

    @Test func executeErrorsAreDatabaseErrors() throws {
        let connection = try self.connection()
        do {
            try connection.execute("SELECT * FROM table_that_does_not_exist")
            Issue.record("a missing table must throw")
        } catch let error as DatabaseError {
            #expect(error.code == "42P01")
            #expect(error.sqliteCode != nil)
            #expect(error.description.contains("42P01"))
        }
    }

    @Test func queryAndScalarErrorsAreDatabaseErrors() throws {
        let connection = try self.connection()
        #expect(throws: DatabaseError.self) {
            _ = try connection.query("SELECT * FROM table_that_does_not_exist")
        }
        #expect(throws: DatabaseError.self) {
            _ = try connection.scalar("SELECT * FROM table_that_does_not_exist")
        }
        #expect(throws: DatabaseError.self) {
            _ = try connection.rows("SELECT * FROM table_that_does_not_exist")
        }
    }

    /// A failed statement resets and clears its bindings, so the same SQL runs afterwards.
    @Test func aFailedStatementReturnsToTheCacheReadyToRun() throws {
        let connection = try self.connection()
        try connection.execute("CREATE TABLE t (id INTEGER PRIMARY KEY)")
        do {
            _ = try connection.query("INSERT INTO t (id) VALUES (1), (1)", [])
            Issue.record("the duplicate insert must throw")
        } catch let error as DatabaseError {
            #expect(error.code == "23505")
        }
        _ = try connection.query("INSERT INTO t (id) VALUES (2)")
        guard case .integer(let rows)? = try connection.scalar("SELECT COUNT(*) FROM t") else {
            Issue.record("the count must be an integer")
            return
        }
        #expect(rows == 1)
    }

    /// The `vision:<sqlstate>:<constraint>:<message>` text a trigger raises is the same wire
    /// format on both sides: encode, RAISE it, and decode the caught error back.
    @Test func triggerRaisedErrorsRoundTrip() throws {
        let connection = try self.connection()
        try connection.execute("CREATE TABLE t (id INTEGER)")
        let raised = DatabaseError.encode(code: "23514", constraint: "t_check", message: "custom check message")
        try connection.execute(
            "CREATE TRIGGER t_guard BEFORE INSERT ON t BEGIN SELECT RAISE(ABORT, '\(raised)'); END")
        do {
            try connection.execute("INSERT INTO t (id) VALUES (1)")
            Issue.record("the guarded insert must throw")
        } catch let error as DatabaseError {
            #expect(error.code == "23514")
            #expect(error.constraint == "t_check")
            #expect(error.message == "custom check message")
            #expect(error.description == "23514: custom check message")
        }
    }
}
