import Foundation

/// The migrations this build was written against (ADR-270 decision 3). `MigrationRunner` applies
/// the payload's `db/migrations` before the backend opens the file (ADR-272); the opener then
/// refuses a file whose ledger is not exactly this list. A test checks the list against
/// db/migrations, so adding a migration without updating the Swift backend fails CI.
public enum MigrationLedger: Sendable {
    public struct Entry: Sendable, Equatable {
        public let version: Int64
        /// `NNNN_name`
        public let name: String
        /// SHA-256 of the migration's SQL, as migrate.ts records it.
        public let sha256: String
    }

    public static let expected: [Entry] = [
        Entry(
            version: 1, name: "0001_baseline",
            sha256: "765a5efeba4f6079d7393ea842b1e08fe7863e445408efdbc6b896f74f53b389"),
        Entry(
            version: 2, name: "0002_index_foreign_keys",
            sha256: "a3958ed7cee70cfcfd075ec2e5fba51816ed513065e7640c545e32360e0cf90a"),
        Entry(
            version: 3, name: "0003_exposure_classification_origin",
            sha256: "fcfa1f7bcb209e6ae973c5739552cc1210bfb8de4b0c6dbbfd59f88d609d287f"),
        Entry(
            version: 4, name: "0004_recipient_pattern_reviews",
            sha256: "e98ddd7051e14e225faf939428719ab8ae51cbad0acc6b69a20b03cf330dac9f"),
        Entry(
            version: 5, name: "0005_account_statement_history",
            sha256: "447efff37ea3344e58a45e95e8249155dc2f79cb1352835ad2041f2dea272516"),
        Entry(
            version: 6, name: "0006_planned_recurrence_day",
            sha256: "d9f17f216378cdbd1a898a32db17b7d438d3a4d9c62db6e3f549c48442ff26cd"),
        Entry(
            version: 7, name: "0007_account_import_labels",
            sha256: "3bcb4f327f011e10fba7542d7f798342b4583b131133b7d293328eed587b8787"),
        Entry(
            version: 8, name: "0008_exact_prices_and_choices",
            sha256: "164605b490256d141038a1960270fe26422c76c35670bef3a256d11347095df2"),
    ]

    public enum Mismatch: Error, Equatable, Sendable, CustomStringConvertible {
        /// The file has no `vision_migrations` table: it has not been migrated yet.
        case noLedger
        /// The ledger stops before this build's head: migrations are left to apply.
        case behind(applied: String?, expected: String)
        /// The ledger lists a migration this build does not know: a newer Vision wrote it.
        case ahead(unknown: String)
        /// An applied migration differs from this build's (another name or file hash).
        case changed(version: Int64)

        public var description: String {
            switch self {
            case .noLedger: return "the database has no migration ledger"
            case .behind(let applied, let expected):
                return "the database is at \(applied ?? "no migration"), this build expects \(expected)"
            case .ahead(let unknown): return "the database has migration \(unknown), which this build does not know"
            case .changed(let version): return "migration \(version) differs from the one this build expects"
            }
        }
    }

    /// Throws a `Mismatch` unless the file's ledger is exactly `expected`.
    public static func check(_ connection: SQLiteConnection, expected: [Entry] = expected) throws {
        let ledger = try connection.scalar(
            "SELECT 1 FROM sqlite_schema WHERE type = 'table' AND name = 'vision_migrations'")
        guard ledger != nil else { throw Mismatch.noLedger }
        let applied = try connection.rows("SELECT version, name, sha256 FROM vision_migrations ORDER BY version")
            .map { Entry(version: try $0.int64("version"), name: try $0.text("name"), sha256: try $0.text("sha256")) }
        for (index, entry) in applied.enumerated() {
            guard index < expected.count else { throw Mismatch.ahead(unknown: entry.name) }
            if entry != expected[index] { throw Mismatch.changed(version: entry.version) }
        }
        if applied.count < expected.count, let head = expected.last {
            throw Mismatch.behind(applied: applied.last?.name, expected: head.name)
        }
    }
}

/// Opens a Vision database file for the Swift backend: the connection.ts pragmas for the role,
/// every SQL function the schema calls, and the ledger check.
public enum VisionDatabase: Sendable {
    public static func open(
        path: String, role: SQLiteConnection.Role = .writer, time: SQLTimestamps = SQLTimestamps(),
        clock: SQLConnectionClock = SQLConnectionClock()
    ) throws -> SQLiteConnection {
        let connection = try SQLiteConnection(path: path, role: role)
        try connection.registerVisionFunctions(time: time, clock: clock)
        try connection.registerSchemaFunctions()
        try MigrationLedger.check(connection)
        return connection
    }
}
