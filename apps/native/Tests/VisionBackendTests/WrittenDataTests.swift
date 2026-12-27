import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The database names the data each body wrote (ADR-296).
@Suite struct WrittenDataTests {
    private static let stamp = AstraReportBackendTests.stamp

    private static func database() throws -> BackendDatabase {
        try AstraReportBackendTests.database([
            AstraReportBackendTests.transaction(id: 1, date: "2026-01-05", amount: "-12.5"),
            AstraReportBackendTests.transaction(id: 2, date: "2026-01-06", amount: "-3"),
            "INSERT INTO transaction_splits (id, transaction_id, recipient_id, amount, created_at, updated_at)"
                + " VALUES (1, 1, 1, vision_numeric('5', 18, 4), \(stamp), \(stamp))",
        ])
    }

    /// The changed data of one body, and whether it was marked as behind the screen.
    private static func changed(
        _ database: BackendDatabase, by body: @Sendable (BackendSession) throws -> Void
    ) async throws -> DataChanges.Pending {
        _ = database.changes.take()
        try await database.run(body)
        return database.changes.take()
    }

    /// A table that a migration adds has to be given an area or named as unobserved.
    @Test func everyTableIsAccountedFor() async throws {
        let tables = try await Self.database().run { session in
            Set(
                try session.rows(
                    """
                    SELECT m.name FROM sqlite_schema AS m
                    WHERE m.type = 'table' AND m.name NOT LIKE 'sqlite_%'
                      AND NOT EXISTS (
                        SELECT 1 FROM pragma_table_list AS shadow WHERE shadow.name = m.name AND shadow.type = 'shadow')
                    """
                ).map { try $0.text("name") })
        }
        let known = Set(DataArea.tables.keys).union(DataArea.unobservedTables)
        #expect(tables.subtracting(known).sorted() == [])
        #expect(known.subtracting(tables).sorted() == [])
        #expect(DataArea.unobservedTables.isDisjoint(with: DataArea.tables.keys))
    }

    @Test func aWriteNamesItsDataAndAReadNamesNone() async throws {
        let database = try Self.database()
        let update = try await Self.changed(database) { session in
            _ = try session.write("UPDATE transactions SET memo = 'x' WHERE id = 1")
        }
        #expect(update.areas == [.ledger])
        #expect(update.behindTheScreen.isEmpty)
        let nothing = try await Self.changed(database) { session in
            _ = try session.write("UPDATE transactions SET memo = 'x' WHERE id = 99")
            _ = try session.rows("SELECT id FROM accounts")
        }
        #expect(nothing.isEmpty)
    }

    /// The splits of a deleted transaction go by the foreign key: no statement names them.
    @Test func aForeignKeyActionIsAWriteToo() async throws {
        let deleted = try await Self.changed(try Self.database()) { session in
            _ = try session.write("DELETE FROM transactions WHERE id = 1")
        }
        #expect(deleted.areas.isSuperset(of: [.ledger, .splits]))
    }

    /// SQLite's update hook stays silent when a whole table is emptied.
    @Test func aWholeTableIsAWriteToo() async throws {
        let emptied = try await Self.changed(try Self.database()) { session in
            _ = try session.write("DELETE FROM transaction_splits")
        }
        #expect(emptied.areas == [.splits])
    }

    @Test func aBodyThatFailsAfterAWriteStillNamesIt() async throws {
        struct Stop: Error {}
        let database = try Self.database()
        await #expect(throws: Stop.self) {
            _ = try await Self.changed(database) { session in
                _ = try session.write("UPDATE accounts SET name = 'Other' WHERE id = 1")
                throw Stop()
            }
        }
        #expect(database.changes.take().areas == [.accounts])
    }

    @Test func backgroundWorkIsMarked() async throws {
        let database = try Self.database()
        let marked = try await DataChanges.$behindTheScreen.withValue(true) {
            try await Self.changed(database) { session in
                _ = try session.write("UPDATE accounts SET name = 'Other' WHERE id = 1")
            }
        }
        #expect(marked.behindTheScreen == [.accounts])
    }
}
