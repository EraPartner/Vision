public import Foundation

/// The report of the database tool for a database it checked or wrote (`DatabaseFileReport`
/// in `packaging/electron/runtime/native.ts`, which `tools/db-file.js` prints).
public struct DatabaseFileReport: Sendable, Equatable {
    public let file: String
    public let bytes: Int
    public let sha256: String
    public let sqliteVersion: String
    /// Latest migration version recorded in the database's ledger.
    public let schemaVersion: Int
    /// Migrations this build would still apply when the backend opens it.
    public let pendingMigrations: Int
    /// Rows per table; every command of the tool reports them.
    public let tableCounts: [String: Int]?

    public init(
        file: String, bytes: Int, sha256: String, sqliteVersion: String, schemaVersion: Int,
        pendingMigrations: Int, tableCounts: [String: Int]? = nil
    ) {
        self.file = file
        self.bytes = bytes
        self.sha256 = sha256
        self.sqliteVersion = sqliteVersion
        self.schemaVersion = schemaVersion
        self.pendingMigrations = pendingMigrations
        self.tableCounts = tableCounts
    }

    /// The same report for another path (`{ ...report, file }`).
    public func at(_ path: String) -> DatabaseFileReport {
        DatabaseFileReport(
            file: path, bytes: bytes, sha256: sha256, sqliteVersion: sqliteVersion, schemaVersion: schemaVersion,
            pendingMigrations: pendingMigrations, tableCounts: tableCounts)
    }
}

/// The database tool's commands, run in-process (P29, ADR-272): `DatabaseFile.Operations` in
/// VisionBackend, which this module cannot import, is injected through it.
public protocol DatabaseFileOperations: Sendable {
    /// Runs `command` against the migrations in `migrationsDirectory`. A failure throws
    /// `DatabaseFileFailure` with the message `tools/db-file.js` prints as `error`.
    func run(_ command: DatabaseTool, migrationsDirectory: String) throws -> DatabaseFileReport

    /// `runMigrations(file)` as the Bun backend ran it at boot: a verified pre-migration copy
    /// in `<database dir>/pre-migration-backups` for a file that holds data, then every pending
    /// migration in one transaction. Returns the names of the migrations it applied. A failure
    /// throws `DatabaseFileFailure` with code `PRE_MIGRATION_BACKUP_FAILED` (nothing changed,
    /// the copy failed) or `MIGRATION_FAILED` (rolled back).
    func migrate(databaseFile: String, migrationsDirectory: String) throws -> [String]
}

/// A database command that failed: `{ ok: false, error }` of the TypeScript tool, or the
/// boot migration's `{ error, code }`.
public struct DatabaseFileFailure: Error, Equatable, Sendable, LocalizedError {
    public let message: String
    public let code: String?
    public init(_ message: String, code: String? = nil) {
        self.message = message
        self.code = code
    }
    public var errorDescription: String? { AuthoredTexts.shown(message) }
}

/// The database tool's commands (`databaseToolCommand`'s arguments).
public enum DatabaseTool: Sendable {
    /// `verify <file>`: `integrity_check`, `foreign_key_check` and the migration ledger.
    case verify(String)
    /// `snapshot <source> <destination>`: a consistent copy (`VACUUM INTO`), verified.
    case snapshot(source: String, destination: String)
    /// `create <file> [seed.sql]`: a new database at the packaged migration head.
    case create(String, seedSQL: String?)

    public var arguments: [String] {
        switch self {
        case .verify(let file): return ["verify", file]
        case .snapshot(let source, let destination): return ["snapshot", source, destination]
        case .create(let file, let seed): return ["create", file] + (seed.map { [$0] } ?? [])
        }
    }

    /// The error code a failure carries (`runDatabaseTool`'s `code`).
    public var failureCode: String {
        switch self {
        case .verify: return "DATABASE_VERIFY_FAILED"
        case .snapshot: return "DATABASE_SNAPSHOT_FAILED"
        case .create: return "DATABASE_CREATE_FAILED"
        }
    }
}
