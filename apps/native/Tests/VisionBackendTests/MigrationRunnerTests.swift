import Foundation
import Testing

@testable import VisionBackend

/// The Swift migrator against files the TypeScript runner wrote (P29, ADR-272). The fixtures
/// in `parity/migrations` come from the retired TypeScript migration recorder (frozen, ADR-280): TypeScript's
/// `runMigrations` output for version 1 and the head, and what TypeScript reported about them
/// (ledger, `user_version`, schema fingerprint, the revert, two failing runs).
///
/// Both directions are covered: a TypeScript-migrated file passes through the Swift runner
/// without a re-run, and a Swift-migrated file holds the same ledger rows, `user_version` and
/// fingerprint TypeScript records, which is everything `planMigrations` and `db-file verify`
/// read. The TypeScript runner accepts such a file because its plan compares exactly those rows.
@Suite struct MigrationRunnerTests {
    struct LedgerRow: Decodable, Equatable {
        let version: Int
        let name: String
        let sha256: String
        let appliedAt: String
    }

    struct FileRecord: Decodable {
        let file: String
        let bytes: Int
        let ledger: [LedgerRow]
        let userVersion: Int
        let fingerprint: String
        let tableCount: Int
    }

    struct RevertRecord: Decodable {
        let revision: String?
        let ledger: [LedgerRow]
        let userVersion: Int
        let fingerprint: String
        let tableCount: Int
    }

    struct FailureRecord: Decodable {
        let label: String
        let files: [String: String]
        let message: String
        let ledger: [LedgerRow]
        let userVersion: Int
        let tableCount: Int
    }

    struct MigrationRecord: Decodable, Equatable {
        let version: Int
        let name: String
        let sha256: String
        let hasDown: Bool
    }

    struct Record: Decodable {
        let recordedAt: String
        let migrations: [MigrationRecord]
        let fingerprints: [String: String]
        let files: [String: FileRecord]
        let revert: RevertRecord
        let failures: [FailureRecord]
    }

    static let fixtures = ParityTests.corpusDirectory.appendingPathComponent("migrations")
    // ADR-280 froze the TypeScript oracle. Replay exactly the migrations it recorded.
    // The full shipped chain is tested separately against those same database bytes.
    private static let recordedDirectory = Result<String, any Error> {
        let directory = try scratchDirectory()
        for migration in try record().migrations {
            let suffixes = migration.hasDown ? [".sql", ".down.sql"] : [".sql"]
            for suffix in suffixes {
                let name = migration.name + suffix
                try FileManager.default.copyItem(
                    at: PersistenceTests.migrations.appendingPathComponent(name),
                    to: directory.appendingPathComponent(name))
            }
        }
        return directory.path
    }
    static var migrationsDirectory: String { get throws { try recordedDirectory.get() } }

    @Test func upgradesTheFrozenHeadAndRestoresItsSchemaAfterRollback() throws {
        let record = try Self.record()
        let head = try #require(record.files[String(record.migrations.count)])
        let file = try Self.typeScriptFile(head)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let directory = PersistenceTests.migrations.path
        let result = try MigrationRunner.run(
            databaseFile: file.path, migrationsDirectory: directory, options: Self.options(at: Self.recordedAtMs))
        #expect(result.backupFile != nil)
        #expect(try Self.state(file).userVersion == MigrationLedger.expected.count)
        #expect(try Self.ledgerRows(file).map(\.sha256) == MigrationLedger.expected.map(\.sha256))
        let verified = try MigrationRunner.run(
            databaseFile: file.path, migrationsDirectory: directory, options: Self.options(at: Self.recordedAtMs))
        #expect(verified.backupFile == nil)
        _ = try VisionDatabase.open(path: file.path)
        for _ in record.migrations.count..<MigrationLedger.expected.count {
            _ = try MigrationRunner.revertLatest(databaseFile: file.path, migrationsDirectory: directory)
        }
        #expect(try Self.state(file).fingerprint == head.fingerprint)
        #expect(try Self.ledgerRows(file) == head.ledger)
    }
    /// `RECORDED_AT` of the recorder: 2026-01-01T09:00:00.000Z.
    static let recordedAtMs: Int64 = 1_767_258_000_000

    static func record() throws -> Record {
        try JSONDecoder().decode(
            Record.self, from: Data(contentsOf: fixtures.appendingPathComponent("ts-migrations.json")))
    }

    static func scratchDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vision-migrator-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// The TypeScript-written database file of a fixture, inflated into a scratch directory.
    static func typeScriptFile(_ record: FileRecord) throws -> URL {
        let compressed = try Data(contentsOf: fixtures.appendingPathComponent(record.file))
        let bytes = try RawInflate.inflate(Array(compressed)).bytes
        #expect(bytes.count == record.bytes)
        let file = try scratchDirectory().appendingPathComponent("vision.sqlite3")
        try Data(bytes).write(to: file)
        return file
    }

    static func ledgerRows(_ file: URL) throws -> [LedgerRow] {
        let connection = try MigrationRunner.open(file.path, role: .reader)
        guard try MigrationRunner.ledgerExists(connection) else { return [] }
        return try connection.rows("SELECT version, name, sha256, applied_at FROM vision_migrations ORDER BY version")
            .map {
                LedgerRow(
                    version: Int(try $0.int64("version")), name: try $0.text("name"), sha256: try $0.text("sha256"),
                    appliedAt: try $0.text("applied_at"))
            }
    }

    static func state(_ file: URL) throws -> (userVersion: Int, fingerprint: String, tableCount: Int) {
        let connection = try MigrationRunner.open(file.path, role: .reader)
        let userVersion = try connection.scalar("PRAGMA user_version")
        let tables = try connection.scalar(
            "SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
        guard case .integer(let version)? = userVersion, case .integer(let count)? = tables else {
            throw MigrationError("unreadable state")
        }
        return (Int(version), try MigrationRunner.schemaFingerprint(connection), Int(count))
    }

    static func options(at epochMs: Int64) -> MigrationRunner.Options {
        MigrationRunner.Options(now: { epochMs })
    }

    @Test func readsTheMigrationsTypeScriptReads() throws {
        let record = try Self.record()
        let migrations = try MigrationRunner.loadMigrations(directory: Self.migrationsDirectory)
        #expect(
            migrations.map {
                MigrationRecord(version: $0.version, name: $0.name, sha256: $0.sha256, hasDown: $0.downSQL != nil)
            } == record.migrations)
        #expect(record.recordedAt == MigrationRunner.isoInstant(Self.recordedAtMs))
    }

    /// A file TypeScript migrated to the head: nothing runs, no copy is written, and the ledger
    /// (with TypeScript's own `applied_at`) is untouched.
    @Test func acceptsATypeScriptMigratedFileWithoutRerunning() throws {
        let record = try Self.record()
        let head = try #require(record.files[String(record.migrations.count)])
        let file = try Self.typeScriptFile(head)
        #expect(try Self.ledgerRows(file) == head.ledger)

        let result = try MigrationRunner.run(
            databaseFile: file.path, migrationsDirectory: Self.migrationsDirectory,
            options: Self.options(at: Self.recordedAtMs + 86_400_000))
        #expect(result.applied.isEmpty)
        #expect(result.backupFile == nil)
        #expect(result.revision == head.ledger.last?.name)
        #expect(!FileManager.default.fileExists(atPath: MigrationRules.backupDirectory(databaseFile: file.path)))
        #expect(try Self.ledgerRows(file) == head.ledger)
        let state = try Self.state(file)
        #expect(state.userVersion == head.userVersion)
        #expect(state.fingerprint == head.fingerprint)
        #expect(state.tableCount == head.tableCount)
        // The frozen head must still pass its own ledger, but needs upgrading before native use.
        let reader = try MigrationRunner.open(file.path, role: .reader)
        try MigrationLedger.check(reader, expected: Array(MigrationLedger.expected.prefix(record.migrations.count)))
        #expect(throws: MigrationLedger.Mismatch.self) { _ = try VisionDatabase.open(path: file.path) }
    }

    /// A file TypeScript left at version 1: Swift writes the verified pre-migration copy,
    /// applies the rest, and ends with TypeScript's head schema; TypeScript's ledger row stays.
    @Test func continuesATypeScriptMigratedFile() throws {
        let record = try Self.record()
        let first = try #require(record.files["1"])
        let head = try #require(record.files[String(record.migrations.count)])
        let file = try Self.typeScriptFile(first)
        let now = Self.recordedAtMs + 3_600_000

        let result = try MigrationRunner.run(
            databaseFile: file.path, migrationsDirectory: Self.migrationsDirectory, options: Self.options(at: now))
        #expect(result.applied == record.migrations.dropFirst().map(\.name))
        let expectedCopy = (MigrationRules.backupDirectory(databaseFile: file.path) as NSString)
            .appendingPathComponent(
                MigrationRules.backupName(
                    databaseFile: file.path, from: 1, to: record.migrations.count, epochMs: now))
        #expect(result.backupFile == expectedCopy)
        try MigrationRunner.verifyCopy(expectedCopy)
        #expect(try Self.ledgerRows(URL(fileURLWithPath: expectedCopy)) == first.ledger)
        #expect(try Self.state(URL(fileURLWithPath: expectedCopy)).fingerprint == first.fingerprint)

        let ledger = try Self.ledgerRows(file)
        #expect(ledger.first == first.ledger.first)
        #expect(
            ledger.map { [String($0.version), $0.name, $0.sha256] }
                == head.ledger.map { [String($0.version), $0.name, $0.sha256] })
        #expect(ledger.dropFirst().allSatisfy { $0.appliedAt == MigrationRunner.isoInstant(now) })
        let state = try Self.state(file)
        #expect(state.userVersion == head.userVersion)
        #expect(state.fingerprint == head.fingerprint)
        #expect(state.tableCount == head.tableCount)
    }

    /// The reverse direction: a fresh file the Swift runner migrates under TypeScript's clock
    /// holds exactly TypeScript's ledger rows, `user_version` and fingerprint, at every target.
    @Test func swiftMigratedFileEqualsTheTypeScriptLedger() throws {
        let record = try Self.record()
        let head = try #require(record.files[String(record.migrations.count)])
        for migration in record.migrations {
            let file = try Self.scratchDirectory().appendingPathComponent("vision.sqlite3")
            var options = Self.options(at: Self.recordedAtMs)
            options.targetVersion = migration.version
            let result = try MigrationRunner.run(
                databaseFile: file.path, migrationsDirectory: Self.migrationsDirectory, options: options)
            #expect(result.backupFile == nil)
            #expect(result.revision == migration.name)
            let state = try Self.state(file)
            #expect(state.userVersion == migration.version)
            #expect(state.fingerprint == record.fingerprints[String(migration.version)])
            #expect(try Self.ledgerRows(file) == Array(head.ledger.prefix(migration.version)))
        }
    }

    @Test func revertsAsTypeScriptDoes() throws {
        let record = try Self.record()
        let head = try #require(record.files[String(record.migrations.count)])
        let file = try Self.typeScriptFile(head)
        let revision = try MigrationRunner.revertLatest(
            databaseFile: file.path, migrationsDirectory: Self.migrationsDirectory)
        #expect(revision == record.revert.revision)
        #expect(try Self.ledgerRows(file) == record.revert.ledger)
        var state = try Self.state(file)
        #expect(state.userVersion == record.revert.userVersion)
        #expect(state.fingerprint == record.revert.fingerprint)
        #expect(state.tableCount == record.revert.tableCount)

        // Forward again: the head schema TypeScript wrote.
        _ = try MigrationRunner.run(
            databaseFile: file.path, migrationsDirectory: Self.migrationsDirectory,
            options: Self.options(at: Self.recordedAtMs))
        state = try Self.state(file)
        #expect(state.fingerprint == head.fingerprint)
        #expect(state.userVersion == head.userVersion)
    }

    /// A failing migration and a run that leaves foreign key violations: TypeScript's message,
    /// and nothing changed.
    @Test func failsAsTypeScriptDoes() throws {
        let record = try Self.record()
        #expect(record.failures.count == 2)
        for failure in record.failures {
            let directory = try Self.scratchDirectory()
            let migrations = directory.appendingPathComponent("migrations")
            try FileManager.default.createDirectory(at: migrations, withIntermediateDirectories: true)
            for (name, text) in failure.files {
                try Data(text.utf8).write(to: migrations.appendingPathComponent(name))
            }
            let file = directory.appendingPathComponent("\(failure.label).sqlite3")
            #expect(throws: MigrationError(failure.message)) {
                try MigrationRunner.run(
                    databaseFile: file.path, migrationsDirectory: migrations.path,
                    options: Self.options(at: Self.recordedAtMs))
            }
            #expect(try Self.ledgerRows(file) == failure.ledger)
            let state = try Self.state(file)
            #expect(state.userVersion == failure.userVersion)
            #expect(state.tableCount == failure.tableCount)
        }
    }

    /// The pre-migration copies keep the newest three, as `writePreMigrationBackup` prunes them.
    @Test func keepsTheNewestThreeCopies() throws {
        let record = try Self.record()
        let first = try #require(record.files["1"])
        var last: String?
        for step in 0..<5 {
            let file = try Self.typeScriptFile(first)
            let folder = try Self.scratchDirectory()
            // Older copies, written before this run, in the shared folder.
            for old in 0..<step {
                let name = "vision-v1-to-v3-2025010\(old)T000000Z.sqlite3"
                try Data().write(to: folder.appendingPathComponent(name))
                try FileManager.default.setAttributes(
                    [.modificationDate: Date(timeIntervalSince1970: Double(old) * 60)],
                    ofItemAtPath: folder.appendingPathComponent(name).path)
            }
            var options = Self.options(at: Self.recordedAtMs)
            options.backupDirectory = folder.path
            let result = try MigrationRunner.run(
                databaseFile: file.path, migrationsDirectory: Self.migrationsDirectory, options: options)
            let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter {
                $0.hasSuffix(".sqlite3")
            }
            #expect(kept.count == min(step + 1, MigrationRules.backupsKept))
            last = result.backupFile
            #expect(kept.contains((try #require(last) as NSString).lastPathComponent))
        }
    }
}
