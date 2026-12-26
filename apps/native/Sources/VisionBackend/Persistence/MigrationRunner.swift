public import Foundation

/// The migration runner of `apps/node-backend/src/database/migrate.ts` over a real database
/// file (P29, ADR-272): the SQL around the rules of `MigrationRules`.
///
/// A run writes the same `vision_migrations` ledger (version, name, SHA-256 of the file's text,
/// ISO `applied_at`) and `user_version` as TypeScript, so a file either runner migrated is
/// accepted by the other without re-running anything:
///
/// - the verified pre-migration copy (`VACUUM INTO`, `integrity_check`, `foreign_key_check`)
///   for a file that already has a ledger entry, with the newest three copies kept;
/// - foreign keys off, then one `BEGIN IMMEDIATE` transaction that creates the ledger, runs
///   each pending migration and records it, refuses foreign key violations, sets
///   `user_version`, and commits; any failure rolls the whole run back;
/// - `revertLatest`, the `.down.sql` of the latest migration, the same way.
public enum MigrationRunner {
    /// `RunMigrationsResult`.
    public struct Result: Equatable, Sendable {
        /// The latest applied migration after the run.
        public let revision: String?
        /// The migrations this run applied, in order.
        public let applied: [String]
        /// The verified pre-migration copy, when one was written.
        public let backupFile: String?
    }

    /// `PRE_MIGRATION_BACKUP_FAILED`: the start-up refused because the copy failed; nothing
    /// was migrated.
    public static let backupFailedCode = "PRE_MIGRATION_BACKUP_FAILED"

    /// A run refused before any migration because its pre-migration copy failed.
    public struct BackupFailure: Error, Equatable, Sendable, CustomStringConvertible {
        public let code = MigrationRunner.backupFailedCode
        public let message: String
        public var description: String { message }
    }

    /// `MigrateOptions`, plus the clock a run reads for `applied_at` and the copy's name.
    public struct Options: Sendable {
        /// Stop after this version.
        public var targetVersion: Int?
        /// Where pre-migration copies go; default `<db dir>/pre-migration-backups`.
        public var backupDirectory: String?
        /// Skip the pre-migration copy (a fresh file).
        public var skipBackup: Bool
        /// Milliseconds since the epoch: `new Date()`.
        public var now: @Sendable () -> Int64

        public init(
            targetVersion: Int? = nil, backupDirectory: String? = nil, skipBackup: Bool = false,
            now: @escaping @Sendable () -> Int64 = { Int64((Date().timeIntervalSince1970 * 1000).rounded(.down)) }
        ) {
            self.targetVersion = targetVersion
            self.backupDirectory = backupDirectory
            self.skipBackup = skipBackup
            self.now = now
        }
    }

    // MARK: - Files and connections

    /// `loadMigrations(dir)`: every `.sql` file of the directory, read as UTF-8 text (the hash
    /// is over that text, as `readFileSync(file, "utf8")` hands it to `createHash`).
    public static func loadMigrations(directory: String) throws -> [MigrationRules.Migration] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory) else {
            return try MigrationRules.load(directory: directory, files: nil)
        }
        var files: [String: String] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: directory) where name.hasSuffix(".sql") {
            let data = try Data(contentsOf: URL(fileURLWithPath: directory).appendingPathComponent(name))
            files[name] = String(decoding: data, as: UTF8.self)
        }
        return try MigrationRules.load(directory: directory, files: files)
    }

    /// `openDatabase(file, role)` for the runner: the role's pragmas and the SQL functions the
    /// schema's CHECKs and defaults call. No ledger check: the runner is what moves the ledger.
    public static func open(_ path: String, role: SQLiteConnection.Role = .writer) throws -> SQLiteConnection {
        let connection = try SQLiteConnection(path: path, role: role)
        try connection.registerVisionFunctions()
        try connection.registerSchemaFunctions()
        return connection
    }

    // MARK: - The ledger

    static func ledgerExists(_ connection: SQLiteConnection) throws -> Bool {
        try connection.scalar(
            "SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = ?", [.text(MigrationRules.ledgerTable)]) != nil
    }

    /// `readLedger`: the ledger rows, oldest first; empty without a ledger.
    public static func ledger(_ connection: SQLiteConnection) throws -> [MigrationRules.Applied] {
        guard try ledgerExists(connection) else { return [] }
        return try connection.rows("SELECT version, name, sha256, applied_at FROM vision_migrations ORDER BY version")
            .map { row in
                MigrationRules.Applied(
                    version: Int(try row.int64("version")), name: try row.text("name"), sha256: try row.text("sha256"))
            }
    }

    /// `hasApplicationObjects`: anything besides SQLite's own objects and the ledger.
    public static func hasApplicationObjects(_ connection: SQLiteConnection) throws -> Bool {
        try connection.scalar(
            "SELECT 1 FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%' AND name <> ? LIMIT 1",
            [.text(MigrationRules.ledgerTable)]) != nil
    }

    /// `planMigrations(db, migrations)` on an open file.
    public static func plan(
        _ connection: SQLiteConnection, migrations: [MigrationRules.Migration]
    ) throws -> [MigrationRules.Migration] {
        try MigrationRules.pending(
            ledger: try ledger(connection), hasApplicationObjects: try hasApplicationObjects(connection),
            migrations: migrations)
    }

    /// `foreignKeyViolations(db)`: the first twenty rows of `PRAGMA foreign_key_check`.
    public static func foreignKeyViolations(_ connection: SQLiteConnection) throws -> [String] {
        let rows = try connection.rows("PRAGMA foreign_key_check").map { row in
            (table: try row.text("table"), rowid: try row.optionalInt64("rowid"), parent: try row.text("parent"))
        }
        return MigrationRules.violations(rows)
    }

    /// `schemaFingerprint(db)`.
    public static func schemaFingerprint(_ connection: SQLiteConnection) throws -> String {
        let objects = try connection.rows(
            """
            SELECT type, name, tbl_name, sql FROM sqlite_schema
             WHERE name NOT LIKE 'sqlite_%' AND tbl_name <> ?
             ORDER BY type, name
            """, [.text(MigrationRules.ledgerTable)]
        ).map { row in
            MigrationRules.SchemaObject(
                type: try row.text("type"), name: try row.text("name"), table: try row.text("tbl_name"),
                sql: try row.optionalText("sql"))
        }
        return MigrationRules.schemaFingerprint(objects)
    }

    // MARK: - Runs

    /// `runMigrations(file, options)`: every pending migration on a dedicated writer connection.
    public static func run(
        databaseFile: String, migrationsDirectory: String, options: Options = Options()
    ) throws -> Result {
        let connection = try open(databaseFile)
        let migrations = try loadMigrations(directory: migrationsDirectory)
        return try migrate(connection, databaseFile: databaseFile, migrations: migrations, options: options)
    }

    /// `migrateConnection(db, dbFile, options)`. The connection must not be inside a transaction.
    public static func migrate(
        _ connection: SQLiteConnection, databaseFile: String, migrations: [MigrationRules.Migration],
        options: Options = Options()
    ) throws -> Result {
        let decided = try MigrationRules.run(
            ledger: try ledger(connection), hasApplicationObjects: try hasApplicationObjects(connection),
            migrations: migrations, targetVersion: options.targetVersion, skipBackup: options.skipBackup,
            databaseFile: databaseFile)
        guard let last = decided.pending.last else {
            return Result(revision: decided.revision, applied: [], backupFile: nil)
        }

        var backupFile: String?
        if let backup = decided.backup {
            do {
                backupFile = try writePreMigrationBackup(
                    connection, databaseFile: databaseFile, from: backup.from, to: backup.to,
                    directory: options.backupDirectory, epochMs: options.now())
            } catch {
                // Nothing was migrated. The app shows this code's own message.
                throw BackupFailure(
                    message: "Vision could not back up the database before migrating it: \(message(of: error))")
            }
        }

        try connection.execute("PRAGMA foreign_keys = OFF")
        defer { try? connection.execute("PRAGMA foreign_keys = ON") }  // lint:allow discarded-error the connection ends with this function
        try connection.execute("BEGIN IMMEDIATE")
        var running: MigrationRules.Migration?
        do {
            try ensureLedger(connection)
            for migration in decided.pending {
                running = migration
                try connection.execute(migration.upSQL)
                _ = try connection.query(
                    "INSERT INTO vision_migrations (version, name, sha256, applied_at) VALUES (?, ?, ?, ?)",
                    [
                        .integer(Int64(migration.version)), .text(migration.name), .text(migration.sha256),
                        .text(isoInstant(options.now())),
                    ])
            }
            running = nil
            let violations = try foreignKeyViolations(connection)
            if !violations.isEmpty {
                throw MigrationError("Migrations left foreign key violations: \(violations.joined(separator: "; "))")
            }
            try connection.execute("PRAGMA user_version = \(last.version)")
            try connection.execute("COMMIT")
        } catch {
            if !connection.isAutocommit { try? connection.execute("ROLLBACK") }  // lint:allow discarded-error the migration error is thrown, and closing the file rolls back too
            if let refusal = error as? MigrationError { throw refusal }
            let place = running.map { "\($0.name) failed" } ?? "Migration run failed"
            throw MigrationError("\(place): \(message(of: error)). Nothing was changed.")
        }
        return Result(revision: last.name, applied: decided.pending.map(\.name), backupFile: backupFile)
    }

    /// `revertLatestMigration(file)`: the latest migration's down SQL, its ledger row removed and
    /// `user_version` lowered, in one transaction. Returns the revision the file is at afterwards.
    public static func revertLatest(databaseFile: String, migrationsDirectory: String) throws -> String? {
        let connection = try open(databaseFile)
        let migrations = try loadMigrations(directory: migrationsDirectory)
        let ledger = try ledger(connection)
        let (migration, revision) = try MigrationRules.revert(
            ledger: ledger, hasApplicationObjects: try hasApplicationObjects(connection), migrations: migrations)
        guard let current = ledger.last, let downSQL = migration.downSQL else {
            throw MigrationError("\(ledger.last?.name ?? "No migration") has no down migration; restore a backup instead")
        }
        try connection.execute("PRAGMA foreign_keys = OFF")
        defer { try? connection.execute("PRAGMA foreign_keys = ON") }  // lint:allow discarded-error the connection ends with this function
        try connection.execute("BEGIN IMMEDIATE")
        do {
            try connection.execute(downSQL)
            _ = try connection.query(
                "DELETE FROM vision_migrations WHERE version = ?", [.integer(Int64(current.version))])
            let violations = try foreignKeyViolations(connection)
            if !violations.isEmpty {
                throw MigrationError(
                    "Down migration left foreign key violations: \(violations.joined(separator: "; "))")
            }
            try connection.execute("PRAGMA user_version = \(current.version - 1)")
            try connection.execute("COMMIT")
        } catch {
            if !connection.isAutocommit { try? connection.execute("ROLLBACK") }  // lint:allow discarded-error the migration error is thrown, and closing the file rolls back too
            throw error
        }
        return revision
    }

    /// `ensureLedger`.
    static func ensureLedger(_ connection: SQLiteConnection) throws {
        try connection.execute(
            """
            CREATE TABLE IF NOT EXISTS vision_migrations (
                version INTEGER PRIMARY KEY,
                name TEXT NOT NULL,
                sha256 TEXT NOT NULL,
                applied_at TEXT NOT NULL
              )
            """)
    }

    // MARK: - Pre-migration copies

    /// `writePreMigrationBackup`: a consistent `VACUUM INTO` copy, verified before anything
    /// relies on it (a copy that fails is removed and the error thrown), then the copies past
    /// the newest three pruned.
    public static func writePreMigrationBackup(
        _ connection: SQLiteConnection, databaseFile: String, from: Int, to: Int, directory: String?,
        epochMs: Int64
    ) throws -> String {
        let folder = directory ?? MigrationRules.backupDirectory(databaseFile: databaseFile)
        try FileManager.default.createDirectory(
            atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let target = (folder as NSString).appendingPathComponent(
            MigrationRules.backupName(databaseFile: databaseFile, from: from, to: to, epochMs: epochMs))
        do {
            _ = try connection.query("VACUUM INTO ?", [.text(target)])
            try verifyCopy(target)
        } catch {
            try? FileManager.default.removeItem(atPath: target)
            throw error
        }
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder).map { name in
            let attributes = try? FileManager.default.attributesOfItem(
                atPath: (folder as NSString).appendingPathComponent(name))
            let modified = (attributes?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return (name: name, modifiedMs: modified * 1000)
        }
        for name in MigrationRules.copiesToRemove(copies) {
            try? FileManager.default.removeItem(atPath: (folder as NSString).appendingPathComponent(name))
        }
        return target
    }

    /// `verifyCopy`: `integrity_check` (pages, indexes, NOT NULL and every CHECK) and
    /// `foreign_key_check`, on a read-only handle.
    public static func verifyCopy(_ path: String) throws {
        let copy = try open(path, role: .inspect)
        let integrity = try copy.query("PRAGMA integrity_check").map { row -> String in
            if case .text(let text)? = row.first { return text }
            return row.first.map { "\($0)" } ?? ""
        }
        if integrity.count != 1 || integrity.first != "ok" {  // lint:allow string-literal-compare integrity_check's own success row
            throw MigrationError(
                "the copy failed integrity_check: \(integrity.prefix(5).joined(separator: "; "))")
        }
        let violations = try foreignKeyViolations(copy)
        if !violations.isEmpty {
            throw MigrationError("the copy has foreign key violations: \(violations.joined(separator: "; "))")
        }
    }

    // MARK: - Helpers

    /// `err.message` of a thrown error.
    static func message(of error: any Error) -> String {
        if let error = error as? DatabaseError { return error.message }
        if let error = error as? MigrationError { return error.message }
        if let error = error as? BackupFailure { return error.message }
        return "\(error)"
    }

    /// `new Date(epochMs).toISOString()` for the years 0000–9999.
    static func isoInstant(_ epochMs: Int64) -> String {
        let dayMs: Int64 = 86_400_000
        let days = epochMs >= 0 ? epochMs / dayMs : -((-epochMs + dayMs - 1) / dayMs)
        let inDay = epochMs - days * dayMs
        let civil = XLSXWorkbook.civil(fromDays: Int(days))
        func pad(_ value: Int64, _ width: Int) -> String {
            let text = String(value)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        let seconds = inDay / 1000
        return "\(pad(Int64(civil.year), 4))-\(pad(Int64(civil.month), 2))-\(pad(Int64(civil.day), 2))T"
            + "\(pad(seconds / 3600, 2)):\(pad(seconds / 60 % 60, 2)):\(pad(seconds % 60, 2)).\(pad(inDay % 1000, 3))Z"
    }
}
