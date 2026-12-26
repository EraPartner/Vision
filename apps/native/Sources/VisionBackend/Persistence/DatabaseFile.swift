import CryptoKit
import Foundation
public import VisionNativeCore

/// The database-file operations of `apps/node-backend/scripts/db-file.ts` (the payload's
/// `tools/db-file.js`), in-process (P29, ADR-272). The commands, checks, messages and report
/// fields are the TypeScript tool's:
///
/// - `verify`: `integrity_check` (which also evaluates every CHECK), `foreign_key_check`, a
///   migration ledger this build can open (not newer, no edited migration), and a schema equal
///   to a fresh install migrated to the same version; the file is opened read-only.
/// - `snapshot`: a `VACUUM INTO` copy while the database may be open (WAL readers never
///   block), then verified; refuses an existing destination and removes a failed copy.
/// - `create`: a new database from the migrations, optionally loaded with a data-only seed in
///   one transaction that must leave the ledger and `foreign_key_check` alone, left in
///   rollback-journal mode as one self-contained file; refuses an existing destination and
///   removes a partial one.
///
/// Every report carries `tableCounts`, the row count of every table.
public enum DatabaseFile {
    /// `verifyDatabaseFile(file)`.
    public static func verify(_ file: String, migrationsDirectory: String) throws -> DatabaseFileReport {
        guard FileManager.default.fileExists(atPath: file) else { throw MigrationError("\(file) does not exist") }
        // Read-only, so verification never changes the file it checks; the Vision functions are
        // registered because CHECKs call them.
        let raw = try MigrationRunner.open(file, role: .inspect)
        let integrity = try raw.query("PRAGMA integrity_check").map { row -> String in
            if case .text(let text)? = row.first { return text }
            return row.first.map { "\($0)" } ?? ""
        }
        if integrity.count != 1 || integrity.first != "ok" {  // lint:allow string-literal-compare integrity_check's own success row
            throw MigrationError("integrity_check failed: \(integrity.prefix(5).joined(separator: "; "))")
        }
        let violations = try raw.query("PRAGMA foreign_key_check").count
        if violations > 0 { throw MigrationError("foreign_key_check found \(violations) violation(s)") }
        let migrations = try MigrationRunner.loadMigrations(directory: migrationsDirectory)
        let pending = try MigrationRunner.plan(raw, migrations: migrations)
        let ledger = try MigrationRunner.ledger(raw)
        guard let latest = ledger.last else { throw MigrationError("not a Vision database (no migration ledger)") }
        let schemaVersion = latest.version
        if try MigrationRunner.schemaFingerprint(raw) != freshFingerprint(schemaVersion, migrations: migrations) {
            throw MigrationError("schema differs from a fresh Vision install at version \(schemaVersion)")
        }
        let sqliteVersion = try raw.scalar("SELECT sqlite_version()").flatMap { value -> String? in
            if case .text(let text) = value { return text }
            return nil
        } ?? SQLiteConnection.libraryVersion
        let attributes = try FileManager.default.attributesOfItem(atPath: file)
        return DatabaseFileReport(
            file: file, bytes: (attributes[.size] as? NSNumber)?.intValue ?? 0, sha256: try fileSHA256(file),
            sqliteVersion: sqliteVersion, schemaVersion: schemaVersion, pendingMigrations: pending.count,
            tableCounts: try tableCounts(raw))
    }

    /// `snapshotDatabase(source, destination)`.
    public static func snapshot(
        source: String, destination: String, migrationsDirectory: String
    ) throws -> DatabaseFileReport {
        if FileManager.default.fileExists(atPath: destination) { throw MigrationError("\(destination) already exists") }
        guard FileManager.default.fileExists(atPath: source) else { throw MigrationError("\(source) does not exist") }
        // VACUUM INTO only reads the source, but query_only would refuse it.
        let db = try MigrationRunner.open(source, role: .writer)
        do {
            _ = try db.query("VACUUM INTO ?", [.text(destination)])
            return try verify(destination, migrationsDirectory: migrationsDirectory)
        } catch {
            removeDatabaseFiles(destination)
            throw error
        }
    }

    /// `createDatabase(destination, seedFile)`; `now` is the clock the ledger's `applied_at` reads.
    public static func create(
        _ destination: String, seedFile: String?, migrationsDirectory: String,
        now: @escaping @Sendable () -> Int64 = MigrationRunner.Options().now
    ) throws -> DatabaseFileReport {
        if FileManager.default.fileExists(atPath: destination) {
            throw MigrationError("\(destination) already exists")
        }
        let seed = try seedFile.map { String(decoding: try Data(contentsOf: URL(fileURLWithPath: $0)), as: UTF8.self) }
        do {
            _ = try MigrationRunner.run(
                databaseFile: destination, migrationsDirectory: migrationsDirectory,
                options: MigrationRunner.Options(skipBackup: true, now: now))
            try seedAndClose(destination, seed: seed)
            return try verify(destination, migrationsDirectory: migrationsDirectory)
        } catch {
            removeDatabaseFiles(destination)
            throw error
        }
    }

    /// The seed in one transaction, then the rollback journal mode, on a connection closed on return.
    private static func seedAndClose(_ destination: String, seed: String?) throws {
        let db = try MigrationRunner.open(destination, role: .writer)
        if let seed {
            let before = try ledgerState(db)
            try db.execute("BEGIN IMMEDIATE")
            do {
                try db.execute(seed)
                if try ledgerState(db) != before { throw MigrationError("the seed changed the migration ledger") }
                let violations = try db.query("PRAGMA foreign_key_check").count
                if violations > 0 { throw MigrationError("the seed left \(violations) foreign key violation(s)") }
                try db.execute("COMMIT")
            } catch {
                if !db.isAutocommit { try? db.execute("ROLLBACK") }  // lint:allow discarded-error the seed error is thrown, and closing the file rolls back too
                throw error
            }
        }
        let mode = try db.scalar("PRAGMA journal_mode = DELETE")
        guard case .text(let journalMode)? = mode, journalMode == "delete" else {  // lint:allow string-literal-compare SQLite's own journal_mode answer
            throw MigrationError("could not leave WAL mode (\(mode.map { "\($0)" } ?? "unknown"))")
        }
    }

    /// The `DatabaseFileOperations` the native runtime runs its database commands through.
    public struct Operations: DatabaseFileOperations {
        public init() {}

        public func run(_ command: DatabaseTool, migrationsDirectory: String) throws -> DatabaseFileReport {
            do {
                switch command {
                case .verify(let file):
                    return try DatabaseFile.verify(file, migrationsDirectory: migrationsDirectory)
                case .snapshot(let source, let destination):
                    return try DatabaseFile.snapshot(
                        source: source, destination: destination, migrationsDirectory: migrationsDirectory)
                case .create(let file, let seed):
                    return try DatabaseFile.create(file, seedFile: seed, migrationsDirectory: migrationsDirectory)
                }
            } catch {
                throw DatabaseFileFailure(MigrationRunner.message(of: error))
            }
        }

        public func migrate(databaseFile: String, migrationsDirectory: String) throws -> [String] {
            do {
                let connection = try MigrationRunner.open(databaseFile)
                let applied = try MigrationRunner.migrate(
                    connection, databaseFile: databaseFile,
                    migrations: MigrationRunner.loadMigrations(directory: migrationsDirectory)
                ).applied
                // A failure only delays it to the next start.
                DiagnosticLog.shared.attempt("payee names") { try RecipientText.renormalizeOnce(connection) }
                return applied
            } catch let failure as MigrationRunner.BackupFailure {
                throw DatabaseFileFailure(failure.message, code: failure.code)
            } catch {
                throw DatabaseFileFailure(MigrationRunner.message(of: error), code: "MIGRATION_FAILED")
            }
        }
    }

    // MARK: - Helpers

    /// `tableCounts(db)`: every table but SQLite's own, by name.
    static func tableCounts(_ db: SQLiteConnection) throws -> [String: Int] {
        let names = try db.rows(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        ).map { try $0.text("name") }
        var counts: [String: Int] = [:]
        for name in names {
            let quoted = "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            guard case .integer(let rows)? = try db.scalar("SELECT count(*) FROM \(quoted)") else { continue }
            counts[name] = Int(rows)
        }
        return counts
    }

    /// `removeDatabaseFiles`: the file and its WAL, shared-memory and journal sidecars.
    static func removeDatabaseFiles(_ file: String) {
        for suffix in ["", "-wal", "-shm", "-journal"] {
            try? FileManager.default.removeItem(atPath: file + suffix)
        }
    }

    /// `fileSha256`: streamed, so a large database is never held in memory.
    static func fileSHA256(_ file: String) throws -> String {
        guard let handle = FileHandle(forReadingAtPath: file) else { throw MigrationError("\(file) cannot be read") }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// `freshFingerprint(version)`: the schema of an in-memory database migrated to `version`.
    static func freshFingerprint(_ version: Int, migrations: [MigrationRules.Migration]) throws -> String {
        let db = try MigrationRunner.open(":memory:", role: .writer)
        _ = try MigrationRunner.migrate(
            db, databaseFile: ":memory:", migrations: migrations,
            options: MigrationRunner.Options(targetVersion: version, skipBackup: true))
        return try MigrationRunner.schemaFingerprint(db)
    }

    /// `ledgerState(db)`: `user_version` and every ledger row, to prove a seed left them alone.
    static func ledgerState(_ db: SQLiteConnection) throws -> [String] {
        let version = try db.scalar("PRAGMA user_version").map { "\($0)" } ?? ""
        guard try MigrationRunner.ledgerExists(db) else { return [version] }
        let rows = try db.query("SELECT version, name, sha256, applied_at FROM vision_migrations ORDER BY version")
        return [version] + rows.map { row in row.map { "\($0)" }.joined(separator: "\u{1f}") }
    }
}
