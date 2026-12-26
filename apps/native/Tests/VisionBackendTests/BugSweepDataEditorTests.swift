import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the backend of the data editor and the maintenance page (A14 findings),
/// each against a freshly migrated database.
@Suite struct BugSweepDataEditorTests {
    /// One batch of the editor, from the JSON body the screen sends.
    static func mutate(
        _ database: BackendDatabase, _ table: String, _ changes: String, dryRun: Bool = false,
        log: @escaping @Sendable (AdminCommittedChange) -> Void = { _ in }
    ) async throws {
        let body = try #require(WireValue.parse(#"{"changes":\#(changes)}"#))
        let parsed = try AdminMutateBody.parse(body).0
        try await database.run { session in
            _ = try AdminDatabaseArea.applyMutations(
                session, table: table, changes: parsed, dryRun: dryRun, log: log)
        }
    }

    /// The refusal of a batch, or nil when it was applied.
    static func refusal(_ database: BackendDatabase, _ table: String, _ changes: String) async throws -> BackendHTTPError? {
        do {
            try await mutate(database, table, changes)
            return nil
        } catch let error as BackendHTTPError {
            return error
        }
    }

    static func texts(_ database: BackendDatabase, _ sql: String) async throws -> [String?] {
        try await database.run { session in try session.rows(sql).map { try $0.optionalText("v") } }
    }

    // MARK: - A14-3

    /// A row added with a typed id moves the id sequence, so later inserts do not ask for the
    /// taken id again and again.
    @Test func aTypedIdDoesNotBlockLaterInserts() async throws {
        let database = try BugSweepAccountsTests.database(
            [BugSweepAccountsTests.account(1), BugSweepAccountsTests.transaction(1, "2026-06-01", "-5")],
            today: "2026-06-15")
        let insert = "INSERT INTO import_batches (adapter_name) VALUES ('ing') RETURNING CAST(id AS TEXT) AS v"
        #expect(try await Self.texts(database, insert) == ["1"])
        try await Self.mutate(database, "import_batches", #"[{"op":"insert","values":{"id":"2","adapter_name":"typed"}}]"#)
        #expect(try await Self.texts(database, insert) == ["3"])
        // A lower typed id leaves the sequence alone, and so does a row without one.
        try await Self.mutate(database, "import_batches", #"[{"op":"insert","values":{"id":"-4","adapter_name":"typed"}}]"#)
        try await Self.mutate(database, "import_batches", #"[{"op":"insert","values":{"adapter_name":"blank"}}]"#)
        #expect(try await Self.texts(database, insert) == ["5"])
        // A refused batch leaves nothing behind.
        let batch = #"[{"op":"insert","values":{"id":"90","adapter_name":"a"}},{"op":"insert","values":{"id":"90","adapter_name":"b"}}]"#
        #expect(try await Self.refusal(database, "import_batches", batch)?.status == 409)
        #expect(try await Self.texts(database, insert) == ["6"])
    }

    // MARK: - A14-9 and A14-10

    /// Deleting a row that others use says so; a missing parent keeps its own text.
    @Test func aRowInUseIsNamedAsSuch() async throws {
        let database = try BugSweepAccountsTests.database(
            [BugSweepAccountsTests.account(1), BugSweepAccountsTests.transaction(1, "2026-06-01", "-5")],
            today: "2026-06-15")
        for (table, change) in [("accounts", #"[{"op":"delete","pk":{"id":1}}]"#), ("recipients", #"[{"op":"delete","pk":{"id":1}}]"#)] {
            let refusal = try #require(try await Self.refusal(database, table, change))
            #expect(refusal.status == 400)
            #expect(refusal.message == "Other rows still use this row (foreign key)", "\(table)")
        }
        let orphan = #"[{"op":"update","pk":{"id":1},"set":{"account_id":99}}]"#
        #expect(
            try await Self.refusal(database, "transactions", orphan)?.message
                == "References a row that does not exist (foreign key)")
    }

    /// A row that a trigger protects answers the trigger's own text, not "internal error".
    @Test func aProtectedRowSaysWhy() async throws {
        let dossier = "11111111-0000-4000-8000-000000000001"
        let database = try BugSweepAccountsTests.database(
            [
                "INSERT INTO research_dossiers (id, workspace, title, content_json) VALUES ('\(dossier)', 'research', 't', '{}')",
                "INSERT INTO research_dossier_versions (dossier_id, version, snapshot_json) VALUES ('\(dossier)', 1, '{}')",
            ], today: "2026-06-15")
        let change = #"[{"op":"update","pk":{"dossier_id":"\#(dossier)","version":1},"set":{"snapshot_json":"{\"a\":1}"}}]"#
        let refusal = try #require(try await Self.refusal(database, "research_dossier_versions", change))
        #expect(refusal.status == 409)
        #expect(refusal.code == "CONFLICT")
        #expect(refusal.message == "research dossier versions are immutable")
    }

    // MARK: - A14-7

    /// The editor sends JSON as typed text: `true` is a JSON boolean, `1` and `"true"` are not.
    @Test func includeTransfersIsEditableAsTypedText() async throws {
        let database = try BugSweepAccountsTests.database(
            ["INSERT INTO user_settings (key, value) VALUES ('includeTransfers', 'false')"], today: "2026-06-15")
        let stored = "SELECT value AS v FROM user_settings WHERE key = 'includeTransfers'"
        func update(_ value: String) -> String {
            #"[{"op":"update","pk":{"key":"includeTransfers"},"set":{"value":\#(value)}}]"#
        }
        #expect(try await Self.refusal(database, "user_settings", update(#""true""#)) == nil)
        #expect(try await Self.texts(database, stored) == ["true"])
        for refused in [#""1""#, #""\"false\"""#, "1", #""yes""#, "null"] {
            #expect(
                try await Self.refusal(database, "user_settings", update(refused))?.message
                    == "user_settings.includeTransfers must be a JSON boolean", "\(refused)")
        }
        #expect(try await Self.texts(database, stored) == ["true"])
    }

    // MARK: - A14-8

    /// "Contains" and "starts with" search the typed text, also with `_`, `%` and `\` in it.
    @Test func filtersMatchTheTypedText() async throws {
        let names = ["a_b", "axb", "100% off", "1000 off", #"a\b"#]
        let values = names.enumerated().map { "(\($0.offset + 1), '\($0.element)', 'n\($0.offset)', 1)" }
        let file = try ParityTests.migratedDatabase(
            seed: ["INSERT INTO recipients (id, name, normalized_name, is_active) VALUES " + values.joined(separator: ", ")])
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        func found(_ op: String, _ text: String) async throws -> [String] {
            let filters = WireValue.array([
                .object(WireObject([("column", .string("name")), ("op", .string(op)), ("value", .string(text))]))
            ]).jsonText
            return try await database.run { session in
                var arguments: [SQLValue] = []
                let info = try AdminDatabaseArea.tableInfo(session, "recipients")
                let parts = try AdminDatabaseArea.parseFilters(filters).map {
                    try AdminDatabaseArea.buildFilterFragment(
                        $0, into: &arguments, columnNames: Set(info.columns.map(\.name)), storage: info.storage)
                }
                return try session.rows(
                    "SELECT name FROM recipients WHERE \(parts.joined(separator: " AND ")) ORDER BY id", arguments
                ).map { try $0.text("name") }
            }
        }
        #expect(try await found("contains", "a_b") == ["a_b"])
        #expect(try await found("contains", "100%") == ["100% off"])
        #expect(try await found("contains", #"a\b"#) == [#"a\b"#])
        #expect(try await found("contains", "00") == ["100% off", "1000 off"])
        #expect(try await found("startsWith", "A_") == ["a_b"])
    }

    // MARK: - A14-5

    /// After Vacuum the database takes less disk space, its write-ahead log included.
    @Test func vacuumGivesTheSpaceBack() async throws {
        let file = try ParityTests.migratedDatabase(seed: [])
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        let sizes = try await database.run { session in
            try session.rows(
                """
                WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 3000)
                INSERT INTO import_batches (adapter_name) SELECT hex(zeroblob(500)) || i FROM n
                """)
            try session.rows("DELETE FROM import_batches")
            let before = try AdminDatabaseArea.readDatabaseBytes(session, path: file.path)
            _ = try AdminDatabaseArea.vacuum(session, table: nil, state: AdminDatabaseArea.State())
            return (before: before, after: try AdminDatabaseArea.readDatabaseBytes(session, path: file.path))
        }
        #expect(sizes.after < sizes.before / 2, "\(sizes)")
        let log = try FileManager.default.attributesOfItem(atPath: file.path + "-wal")[.size] as? NSNumber
        #expect(log?.intValue == 0)
    }

    /// Vacuum moves every row and changes none: no screen reads again, and stored forecasts stay.
    @Test func vacuumReportsNoChange() async throws {
        let database = try BugSweepAccountsTests.database(
            [BugSweepAccountsTests.account(1), BugSweepAccountsTests.transaction(1, "2026-06-01", "-5")],
            today: "2026-06-15")
        _ = database.changes.take()
        try await database.run { session in
            _ = try AdminDatabaseArea.vacuum(session, table: nil, state: AdminDatabaseArea.State())
        }
        #expect(database.changes.take().isEmpty)
    }

    // MARK: - A14-11

    /// The Mac moves from Brussels to New York while the app is open: the open database counts the
    /// new zone's day at once, and an answer cached for the old day is built again.
    @Test func aNewTimeZoneMovesTheBackendsDay() async throws {
        let file = try ParityTests.migratedDatabase(seed: [])
        // 01:30 on 16 June in Brussels, 19:30 on 15 June in New York.
        let instant = try #require(Instant("2026-06-15T23:30:00.000Z"))
        let now = SQLTimestamps.Instant(ms: Int64(instant.date.timeIntervalSince1970 * 1000))
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime, wall: { now })
        func day() async throws -> [String] {
            try await database.run { [$0.today(), try $0.row("SELECT today() AS v")?.text("v") ?? ""] }
        }
        #expect(try await day() == ["2026-06-16", "2026-06-16"])
        let before = try await database.run { $0.changeStamp() }
        await database.changeTimeZone("Europe/Brussels")
        #expect(try await database.run { $0.changeStamp() } == before)
        await database.changeTimeZone("America/New_York")
        #expect(try await day() == ["2026-06-15", "2026-06-15"])
        #expect(try await database.run { $0.changeStamp() } != before)

        // A backup or restore holds the file: a zone change must not open it again.
        await database.suspend()
        await database.changeTimeZone("Asia/Tokyo")
        await #expect(throws: DomainError.notReady) { try await database.run { _ in } }
        await database.resume(databasePath: file.path, attachmentsDirectory: nil, timeZone: "Asia/Tokyo")
        #expect(try await day() == ["2026-06-16", "2026-06-16"])
    }

    // MARK: - A14-12

    /// One log entry per committed change, and none for a dry run or a refused batch.
    @Test func everyCommittedChangeIsLogged() async throws {
        let database = try BugSweepAccountsTests.database(
            [
                BugSweepAccountsTests.account(1), BugSweepAccountsTests.transaction(1, "2026-06-01", "-5"),
                BugSweepAccountsTests.transaction(2, "2026-06-02", "-6"),
            ], today: "2026-06-15")
        let entries = Mutex<[AdminCommittedChange]>([])
        let changes = #"[{"op":"update","pk":{"id":1},"set":{"comment":"x"}},{"op":"delete","pk":{"id":2}}]"#
        func mutate(_ table: String, _ changes: String, dryRun: Bool = false) async throws {
            try await Self.mutate(database, table, changes, dryRun: dryRun) { change in
                entries.withLock { $0.append(change) }
            }
        }
        try await mutate("transactions", changes, dryRun: true)
        _ = try? await mutate("transactions", #"[{"op":"delete","pk":{"id":2}},{"op":"delete","pk":{"id":9}}]"#)
        #expect(entries.withLock { $0 } == [])
        try await mutate("transactions", changes)
        try await mutate("import_batches", #"[{"op":"insert","values":{"adapter_name":"ing"}}]"#)
        try await mutate("user_settings", #"[{"op":"insert","values":{"key":"theme","value":"\"dark\""}}]"#)
        #expect(
            entries.withLock { $0 } == [
                AdminCommittedChange(table: "transactions", operation: .update, key: "id=1", keyIsText: false),
                AdminCommittedChange(table: "transactions", operation: .delete, key: "id=2", keyIsText: false),
                AdminCommittedChange(table: "import_batches", operation: .insert, key: "id=1", keyIsText: false),
                AdminCommittedChange(table: "user_settings", operation: .insert, key: "key=theme", keyIsText: true),
            ])
    }
}
