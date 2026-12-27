import Foundation
import Testing

@testable import VisionBackend

/// Every file in `db/migrations`, from an empty database and from each earlier version: the
/// checks `migrations.test.ts` and `sqlDialect.test.ts` made before the JavaScript app was
/// archived (ADR-287). A new migration is covered without touching this file.
@Suite struct MigrationFilesTests {
    static let directory = PersistenceTests.migrations.path

    static func migrated(to version: Int? = nil) throws -> URL {
        let file = try MigrationRunnerTests.scratchDirectory().appendingPathComponent("vision.sqlite3")
        var options = MigrationRunnerTests.options(at: MigrationRunnerTests.recordedAtMs)
        options.targetVersion = version
        _ = try MigrationRunner.run(databaseFile: file.path, migrationsDirectory: directory, options: options)
        return file
    }

    static func remove(_ file: URL) { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

    static func fingerprint(_ version: Int? = nil) throws -> String {
        let file = try migrated(to: version)
        defer { remove(file) }
        return try MigrationRunnerTests.state(file).fingerprint
    }

    @Test func everyEarlierVersionReachesTheSameSchema() throws {
        let migrations = try MigrationRunner.loadMigrations(directory: Self.directory)
        let head = try Self.fingerprint()
        for from in 1..<migrations.count {
            let file = try Self.migrated(to: from)
            defer { Self.remove(file) }
            let result = try MigrationRunner.run(
                databaseFile: file.path, migrationsDirectory: Self.directory,
                options: MigrationRunnerTests.options(at: MigrationRunnerTests.recordedAtMs))
            #expect(result.applied == migrations.dropFirst(from).map(\.name))
            #expect(result.backupFile != nil)
            #expect(try MigrationRunnerTests.state(file).fingerprint == head, "from version \(from)")
        }
    }

    @Test func everyDownFileRestoresTheSchemaBeforeIt() throws {
        let migrations = try MigrationRunner.loadMigrations(directory: Self.directory)
        for migration in migrations where migration.downSQL != nil {
            let file = try Self.migrated(to: migration.version)
            defer { Self.remove(file) }
            let after = try MigrationRunnerTests.state(file).fingerprint
            _ = try MigrationRunner.revertLatest(databaseFile: file.path, migrationsDirectory: Self.directory)
            #expect(
                try MigrationRunnerTests.state(file).fingerprint == Self.fingerprint(migration.version - 1),
                "\(migration.name) down")
            var options = MigrationRunnerTests.options(at: MigrationRunnerTests.recordedAtMs)
            options.targetVersion = migration.version
            _ = try MigrationRunner.run(databaseFile: file.path, migrationsDirectory: Self.directory, options: options)
            #expect(try MigrationRunnerTests.state(file).fingerprint == after, "\(migration.name) up again")
        }
    }

    /// Without an index on the child columns, deleting a parent row scans the child table.
    @Test func everyForeignKeyHasAnIndex() throws {
        let file = try Self.migrated()
        defer { Self.remove(file) }
        let connection = try MigrationRunner.open(file.path, role: .reader)
        func columns(_ sql: String, _ name: String) throws -> [String] {
            try connection.rows(sql).map { try $0.text(name) }
        }
        func quoted(_ name: String) -> String { "'\(name.replacingOccurrences(of: "'", with: "''"))'" }
        var missing: [String] = []
        for table in try columns(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%'", "name")
        {
            var leads = try columns("SELECT name FROM pragma_index_list(\(quoted(table)))", "name").map {
                // An expression has no column name.
                try columns(
                    "SELECT coalesce(name, '') AS name FROM pragma_index_info(\(quoted($0))) ORDER BY seqno", "name")
            }
            leads.append(
                try columns("SELECT name FROM pragma_table_info(\(quoted(table))) WHERE pk > 0 ORDER BY pk", "name"))
            let keys = Set(
                try connection.rows("SELECT id FROM pragma_foreign_key_list(\(quoted(table)))").map { try $0.int64("id") })
            for key in keys {
                let child = try columns(
                    "SELECT \"from\" AS name FROM pragma_foreign_key_list(\(quoted(table))) WHERE id = \(key) ORDER BY seq",
                    "name")
                if !leads.contains(where: { $0.starts(with: child) }) {
                    missing.append("\(table)(\(child.joined(separator: ",")))")
                }
            }
        }
        #expect(missing == [])
    }

    /// The runner owns the transaction and the connection, and a statement that destroys data or
    /// an object says why at most three lines above it (`-- destructive-ok: <reason>`). A
    /// DELETE with a WHERE needs no reason.
    static func violations(in sql: String) -> [String] {
        var found: [String] = []
        let lines = sql.components(separatedBy: "\n")
        var inTrigger = false
        for (index, raw) in lines.enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces).uppercased()
            func starts(_ pattern: String) -> Bool {
                line.range(of: "^(\(pattern))\\b", options: .regularExpression) != nil
            }
            if starts("CREATE( TEMP| TEMPORARY)? TRIGGER") { inTrigger = true }
            if inTrigger {
                if starts("END") { inTrigger = false }
                continue
            }
            if starts("BEGIN|COMMIT|ROLLBACK|SAVEPOINT|RELEASE|PRAGMA|VACUUM|ATTACH|DETACH") {
                found.append("\(index + 1): the migration runner owns this statement")
            }
            let deletesAll =
                starts("DELETE FROM")
                && !lines[index...].joined(separator: "\n").prefix { $0 != ";" }.uppercased().contains("WHERE")
            if deletesAll || starts("DROP (TABLE|VIEW|INDEX|TRIGGER)|ALTER TABLE \\S+ DROP") {
                let above = lines[max(0, index - 3)..<index]
                if !above.contains(where: { $0.range(of: "^\\s*-- destructive-ok: \\S", options: .regularExpression) != nil }) {
                    found.append("\(index + 1): destructive without a reason")
                }
            }
        }
        return found
    }

    @Test func migrationsFollowTheStatementRules() throws {
        #expect(
            Self.violations(in: "BEGIN;\nPRAGMA foreign_keys = OFF;\nDROP TABLE t;\n-- destructive-ok: empty\nDELETE FROM t;")
                .count == 3)
        #expect(Self.violations(in: "DELETE FROM t;\nDROP INDEX i;\nDELETE FROM t\nWHERE id = 1;").count == 2)
        for migration in try MigrationRunner.loadMigrations(directory: Self.directory).dropFirst() {
            let sql = try String(
                contentsOf: PersistenceTests.migrations.appendingPathComponent(migration.name + ".sql"), encoding: .utf8)
            #expect(Self.violations(in: sql) == [], "\(migration.name)")
        }
    }
}
