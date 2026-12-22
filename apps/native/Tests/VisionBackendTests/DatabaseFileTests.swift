import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The database tool in Swift (`DatabaseFile`, P29) against what the TypeScript tool
/// (`apps/node-backend/scripts/db-file.ts`, the payload's `tools/db-file.js`) recorded in
/// `parity/migrations/ts-migrations.json` `databaseFile`: the same reports for the same files,
/// the same refusals with the same messages, and the same cleanup of a refused `create`.
///
/// `sqliteVersion` is the linked SQLite's and is not compared. A snapshot's and a created
/// file's bytes are SQLite's own `VACUUM`/page output, which the tool does not pin; their
/// reports, ledgers and schema fingerprints are compared instead.
@Suite struct DatabaseFileTests {
    struct Report: Decodable {
        let file: String
        let bytes: Int?
        let sha256: String?
        let schemaVersion: Int
        let pendingMigrations: Int
        let tableCounts: [String: Int]
    }

    struct Created: Decodable {
        let file: String
        let schemaVersion: Int
        let pendingMigrations: Int
        let tableCounts: [String: Int]
        let ledger: [MigrationRunnerTests.LedgerRow]
        let fingerprint: String
    }

    struct CreateRefusal: Decodable {
        let message: String
        let leftFile: Bool
    }

    struct Record: Decodable {
        let seeds: [String: String]
        let tampered: [String: String]
        let verify: [String: Report]
        let verifyRefusals: [String: String]
        let snapshot: Report
        let snapshotRefusals: [String: String]
        let create: [String: Created]
        let createRefusals: [String: CreateRefusal]
    }

    struct Fixture: Decodable {
        let files: [String: MigrationRunnerTests.FileRecord]
        let databaseFile: Record
    }

    static var migrations: String { get throws { try MigrationRunnerTests.migrationsDirectory } }
    static let tool = DatabaseFile.Operations()

    static func fixture() throws -> Fixture {
        try JSONDecoder().decode(
            Fixture.self,
            from: Data(contentsOf: MigrationRunnerTests.fixtures.appendingPathComponent("ts-migrations.json")))
    }

    /// A scratch directory holding the TypeScript-written `ts-v1.sqlite3` and `ts-v<head>.sqlite3`.
    static func scratch(_ fixture: Fixture) throws -> URL {
        let directory = try MigrationRunnerTests.scratchDirectory()
        for (version, record) in fixture.files {
            let compressed = try Data(contentsOf: MigrationRunnerTests.fixtures.appendingPathComponent(record.file))
            try Data(try RawInflate.inflate(Array(compressed)).bytes)
                .write(to: directory.appendingPathComponent("ts-v\(version).sqlite3"))
        }
        let seeds = directory.appendingPathComponent("seeds")
        try FileManager.default.createDirectory(at: seeds, withIntermediateDirectories: true)
        for (name, text) in fixture.databaseFile.seeds {
            try Data(text.utf8).write(to: seeds.appendingPathComponent(name))
        }
        return directory
    }

    /// The recorded head file, `ts-v<head>`.
    static var head: String { get throws { "ts-v\(try MigrationRunnerTests.record().migrations.count)" } }

    /// The tool's message for a command it refuses, with the scratch directory as `<scratch>`.
    static func refusal(_ command: DatabaseTool, scratch: URL) -> String? {
        do {
            _ = try tool.run(command, migrationsDirectory: migrations)
            return nil
        } catch let failure as DatabaseFileFailure {
            return failure.message.replacingOccurrences(of: scratch.path, with: "<scratch>")
        } catch {
            return "unexpected \(error)"
        }
    }

    static func expectSameReport(_ swift: DatabaseFileReport, _ typeScript: Report, scratch: URL) {
        #expect(swift.file.replacingOccurrences(of: scratch.path, with: "<scratch>") == typeScript.file)
        if let bytes = typeScript.bytes { #expect(swift.bytes == bytes) }
        if let sha256 = typeScript.sha256 { #expect(swift.sha256 == sha256) }
        #expect(swift.schemaVersion == typeScript.schemaVersion)
        #expect(swift.pendingMigrations == typeScript.pendingMigrations)
        #expect(swift.tableCounts == typeScript.tableCounts)
        #expect(swift.sqliteVersion == SQLiteConnection.libraryVersion)
    }

    @Test func verifiesTypeScriptFilesAsTypeScriptDoes() throws {
        let fixture = try Self.fixture()
        let scratch = try Self.scratch(fixture)
        #expect(fixture.databaseFile.verify.count == 2)
        for (name, recorded) in fixture.databaseFile.verify {
            let file = scratch.appendingPathComponent("\(name).sqlite3").path
            let before = try Data(contentsOf: URL(fileURLWithPath: file))
            let report = try Self.tool.run(.verify(file), migrationsDirectory: Self.migrations)
            Self.expectSameReport(report, recorded, scratch: scratch)
            // Verification never writes to the file it checks.
            #expect(try Data(contentsOf: URL(fileURLWithPath: file)) == before)
        }
    }

    @Test func refusesWhatTypeScriptRefusesToVerify() throws {
        let fixture = try Self.fixture()
        let scratch = try Self.scratch(fixture)
        let record = fixture.databaseFile
        var refusals: [String: String] = [:]
        refusals["missing"] = Self.refusal(.verify(scratch.appendingPathComponent("missing.sqlite3").path), scratch: scratch)

        let plain = scratch.appendingPathComponent("no-ledger.sqlite3").path
        try SQLiteConnection(path: plain, role: .writer).execute(
            "CREATE TABLE notes (x); PRAGMA journal_mode = DELETE;")
        refusals["no-ledger"] = Self.refusal(.verify(plain), scratch: scratch)

        for (label, sql) in record.tampered {
            let file = scratch.appendingPathComponent("tampered-\(label).sqlite3").path
            try FileManager.default.copyItem(
                atPath: scratch.appendingPathComponent("\(Self.head).sqlite3").path, toPath: file)
            try SQLiteConnection(path: file, role: .writer).execute("\(sql)\nPRAGMA journal_mode = DELETE;")
            refusals[label] = Self.refusal(.verify(file), scratch: scratch)
        }
        #expect(refusals == record.verifyRefusals)
    }

    @Test func snapshotsAsTypeScriptDoes() throws {
        let fixture = try Self.fixture()
        let scratch = try Self.scratch(fixture)
        let record = fixture.databaseFile
        let source = try scratch.appendingPathComponent("\(Self.head).sqlite3").path
        let destination = scratch.appendingPathComponent("snapshot.sqlite3").path
        let report = try Self.tool.run(.snapshot(source: source, destination: destination), migrationsDirectory: Self.migrations)
        Self.expectSameReport(report, record.snapshot, scratch: scratch)
        // The report describes the copy on disk.
        let copy = try Data(contentsOf: URL(fileURLWithPath: destination))
        #expect(report.bytes == copy.count)
        #expect(try report.sha256 == DatabaseFile.fileSHA256(destination))
        #expect(try MigrationRunnerTests.ledgerRows(URL(fileURLWithPath: destination))
            == MigrationRunnerTests.ledgerRows(URL(fileURLWithPath: source)))

        let refusals = [
            "existing": Self.refusal(.snapshot(source: source, destination: destination), scratch: scratch),
            "missing": Self.refusal(
                .snapshot(
                    source: scratch.appendingPathComponent("missing.sqlite3").path,
                    destination: scratch.appendingPathComponent("snapshot-2.sqlite3").path),
                scratch: scratch),
        ]
        #expect(refusals == record.snapshotRefusals)
        #expect(!FileManager.default.fileExists(atPath: scratch.appendingPathComponent("snapshot-2.sqlite3").path))
    }

    @Test func createsAsTypeScriptDoes() throws {
        let fixture = try Self.fixture()
        let scratch = try Self.scratch(fixture)
        let record = fixture.databaseFile
        let runs: [(label: String, file: String, seed: String?)] = [
            ("plain", "created.sqlite3", nil), ("seeded", "seeded.sqlite3", "data.sql"),
        ]
        #expect(Set(record.create.keys) == Set(runs.map(\.label)))
        for run in runs {
            let recorded = try #require(record.create[run.label])
            let file = scratch.appendingPathComponent(run.file)
            let report = try DatabaseFile.create(
                file.path, seedFile: run.seed.map { scratch.appendingPathComponent("seeds/\($0)").path },
                migrationsDirectory: Self.migrations, now: { MigrationRunnerTests.recordedAtMs })
            #expect(report.file.replacingOccurrences(of: scratch.path, with: "<scratch>") == recorded.file)
            #expect(report.schemaVersion == recorded.schemaVersion)
            #expect(report.pendingMigrations == recorded.pendingMigrations)
            #expect(report.tableCounts == recorded.tableCounts)
            #expect(try MigrationRunnerTests.ledgerRows(file) == recorded.ledger)
            #expect(try MigrationRunnerTests.state(file).fingerprint == recorded.fingerprint)
            // One self-contained rollback-journal file.
            #expect(!FileManager.default.fileExists(atPath: file.path + "-wal"))
            let header = try Data(contentsOf: file).prefix(20)
            #expect(header[18] == 1 && header[19] == 1)
        }
    }

    @Test func refusesWhatTypeScriptRefusesToCreate() throws {
        let fixture = try Self.fixture()
        let scratch = try Self.scratch(fixture)
        let record = fixture.databaseFile
        let existing = scratch.appendingPathComponent("created.sqlite3").path
        _ = try Self.tool.run(.create(existing, seedSQL: nil), migrationsDirectory: Self.migrations)

        var refusals: [String: DatabaseFileTests.CreateRefusalResult] = [:]
        refusals["existing"] = .init(
            message: Self.refusal(.create(existing, seedSQL: nil), scratch: scratch),
            leftFile: FileManager.default.fileExists(atPath: existing))
        for seed in ["ledger.sql", "foreign-keys.sql", "broken.sql"] {
            let file = scratch.appendingPathComponent("refused-\(seed).sqlite3").path
            let message = Self.refusal(
                .create(file, seedSQL: scratch.appendingPathComponent("seeds/\(seed)").path), scratch: scratch)
            refusals[seed] = .init(message: message, leftFile: FileManager.default.fileExists(atPath: file))
        }
        #expect(Set(refusals.keys) == Set(record.createRefusals.keys))
        for (label, recorded) in record.createRefusals {
            #expect(refusals[label]?.message == recorded.message, "\(label)")
            #expect(refusals[label]?.leftFile == recorded.leftFile, "\(label)")
        }
        // A refused create leaves none of its sidecars either.
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: scratch.path).filter {
            $0.hasPrefix("refused-")
        }
        #expect(leftovers.isEmpty)
    }

    struct CreateRefusalResult {
        let message: String?
        let leftFile: Bool
    }
}
