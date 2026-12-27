import Foundation
import SQLite3
import Synchronization
import VisionNativeCore

/// A SQLite value as a statement returns it or a function receives it.
public enum SQLValue: Sendable, Equatable, CustomStringConvertible {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob([UInt8])

    public var description: String {
        switch self {
        case .null: return "NULL"
        case .integer(let value): return String(value)
        case .real(let value): return String(value)
        case .text(let value): return value
        case .blob(let bytes): return "<blob \(bytes.count) bytes>"
        }
    }

    public var isNull: Bool { self == .null }
}

/// `SQLITE_TRANSIENT`, the one bitcast in the FFI (ADR-274): sqlite3's destructor sentinel
/// (-1) tells SQLite to copy the bound bytes before the call returns, so no reference into
/// Swift-owned memory outlives the binding or result call. The single documented constant both
/// the connection and the analysis sandbox bind with; SQLITE_STATIC is never used.
enum SQLiteTransient {
    static let destructor: sqlite3_destructor_type = unsafeBitCast(-1, to: sqlite3_destructor_type.self)  // lint:allow unsafe-bitcast SQLITE_TRANSIENT sentinel, SQLite copies the bytes before returning
}

/// One SQLite connection to a Vision database file, opened like `openDatabase` in
/// `apps/node-backend/src/database/connection.ts`: the same pragmas and, once
/// `registerVisionFunctions` has run, the same SQL functions (ADR-263, ADR-270).
///
/// Not thread-safe: one owner (an actor or a serial queue) uses it at a time.
public final class SQLiteConnection {  // lint:allow public-sendable one owner uses it at a time, see above
    /// The roles of `connection.ts`. `inspect` opens the file read-only.
    public enum Role: Sendable {
        case writer
        case reader
        case snapshot
        case inspect
    }

    /// SQLite 3.39.0, the minimum ADR-263 requires (RIGHT and FULL OUTER JOIN, `unixepoch`).
    public static let minimumVersionNumber: Int32 = 3_039_000

    let handle: OpaquePointer
    public let role: Role
    /// This connection's open number, never reused within the process: the response caches'
    /// identity of a connection. An object address could be reused by the connection a
    /// restore opens, so a cached answer of the old file could survive (Astra report 9 #12).
    let serial: UInt64 = SQLiteConnection.nextSerial.add(1, ordering: .relaxed).newValue

    private static let nextSerial = Atomic<UInt64>(0)

    /// `resolveUniqueIndex`'s map of `table(col,…)` to the unique index or constraint
    /// name, read once on the first unique violation the connection reports.
    private var uniqueIndexNames: [String: String]?

    public static var libraryVersion: String { String(cString: sqlite3_libversion()) }

    /// False while a transaction is open (`db.isTransaction` of node:sqlite, negated).
    public var isAutocommit: Bool { sqlite3_get_autocommit(handle) != 0 }

    /// `sqlite3_total_changes`: every row this connection's statements have changed since it opened.
    public var totalChanges: Int64 { Int64(sqlite3_total_changes(handle)) }

    public init(path: String, role: Role = .writer) throws {
        guard sqlite3_libversion_number() >= Self.minimumVersionNumber else {
            throw DatabaseError(
                code: "58000", message: "SQLite \(Self.libraryVersion) is older than the 3.39.0 Vision requires")
        }
        if role == .writer, path != ":memory:" {
            let directory = (path as NSString).deletingLastPathComponent
            if !directory.isEmpty {
                try FileManager.default.createDirectory(
                    atPath: directory, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            }
        }
        var opened: OpaquePointer?
        let flags =
            (role == .inspect ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE))
            | SQLITE_OPEN_NOMUTEX | (role == .inspect ? SQLITE_OPEN_URI : 0)
        let name = role == .inspect ? Self.inspectionName(path) : path
        let status = sqlite3_open_v2(name, &opened, flags, nil)
        guard status == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "out of memory"
            defer { if let opened { sqlite3_close_v2(opened) } }
            throw DatabaseError(sqliteCode: status, message: message)
        }
        handle = opened
        self.role = role
        sqlite3_extended_result_codes(handle, 1)
        sqlite3_busy_timeout(handle, 10_000)
        if role == .writer { observeWrites() }
        // A throwing init of a fully initialized object runs `deinit`, which closes the
        // handle exactly once (ADR-274): no manual close here, no double close.
        try applyPragmas()
    }

    /// What to open to read `path` without changing it. A file in WAL mode needs a shared-memory
    /// file beside it, which a read-only connection cannot make: macOS answers "unable to open
    /// database file". With no log beside it the file is complete and nobody has it open, so it
    /// is opened as immutable, which needs no other file. The database file of the Electron app
    /// is such a file.
    private static func inspectionName(_ path: String) -> String {
        let files = LocalFileSystem()
        guard !files.exists(path + "-wal"),
            let head = try? files.readHead(path, length: DatabaseStatistics.headerBytes),
            let header = try? DatabaseStatistics.parseHeader(head), header.journalMode == .wal
        else { return path }
        return URL(fileURLWithPath: path).absoluteString + "?immutable=1"
    }

    deinit {
        clearStatementCache()
        sqlite3_close_v2(handle)
    }

    /// `applyPragmas` of connection.ts.
    private func applyPragmas() throws(DatabaseError) {
        if role == .writer { try execute("PRAGMA journal_mode = WAL") }
        try execute(
            """
            PRAGMA foreign_keys = ON;
            PRAGMA synchronous = FULL;
            PRAGMA fullfsync = ON;
            PRAGMA checkpoint_fullfsync = ON;
            PRAGMA busy_timeout = 10000;
            PRAGMA recursive_triggers = OFF;
            PRAGMA trusted_schema = ON;
            PRAGMA cache_size = -16384;
            PRAGMA temp_store = MEMORY;
            """)
        if role != .writer { try execute("PRAGMA query_only = ON") }
    }

    // MARK: Flushing the disk

    private var flushesOnce = false

    /// Runs `body`, which commits several times, and flushes the disk once at its end instead of
    /// at every commit.
    ///
    /// `synchronous = NORMAL` leaves the commits of `body` in the write-ahead log unflushed. After
    /// a power cut in the middle the file is still sound and holds the first commits of `body`,
    /// none of them in part: the state it would have had if the power had gone a little sooner.
    /// Nothing is lost when only the app ends. When this returns or throws, all that `body`
    /// committed is on the disk.
    func flushingOnce<T>(_ body: () throws -> T) throws -> T {
        guard isAutocommit, !flushesOnce else { return try body() }
        let before = totalChanges
        let pagesPerCheckpoint = try pragma("wal_autocheckpoint")
        // Copying the log into the file flushes three times, so that waits longer as well: until
        // the log holds about 40 MB.
        try execute("PRAGMA synchronous = NORMAL; PRAGMA wal_autocheckpoint = \(pagesPerCheckpoint * 10)")
        flushesOnce = true
        let result = Result { try body() }
        flushesOnce = false
        let flushed = Result {
            try execute("PRAGMA synchronous = FULL; PRAGMA wal_autocheckpoint = \(pagesPerCheckpoint)")
            if totalChanges != before { try flush() }
        }
        let value = try result.get()
        try flushed.get()
        return value
    }

    /// Commits a page of the file unchanged. A commit under `synchronous = FULL` flushes the
    /// whole write-ahead log, so also the commits before it.
    private func flush() throws(DatabaseError) {
        try execute("PRAGMA user_version = \(pragma("user_version"))")
    }

    /// The value of a setting that is a number.
    private func pragma(_ name: String) throws(DatabaseError) -> Int64 {
        guard case .integer(let value)? = try scalar("PRAGMA \(name)") else { return 0 }
        return value
    }

    // MARK: Which tables were written

    /// The tables named by the write operations SQLite compiled last, filled by the authorizer.
    private final class CompiledWrites {
        var tables: Set<String> = []
    }

    private let compiledWrites = CompiledWrites()
    /// How many statements of this connection changed rows, by the tables they may write.
    private var writesByTable: [String: Int] = [:]
    /// The tables that statements of this connection changed since `takeWrittenTables`.
    private(set) var writtenTables: Set<String> = []

    /// SQLite names every table a statement may write while it compiles the statement, those of
    /// its triggers and foreign-key actions included. That costs nothing per row, and unlike the
    /// update hook it also sees a DELETE of a whole table. The handle closes before
    /// `compiledWrites` goes.
    private func observeWrites() {
        sqlite3_set_authorizer(
            handle,
            { context, action, table, _, _, _ in
                if action == SQLITE_INSERT || action == SQLITE_UPDATE || action == SQLITE_DELETE, let context, let table {
                    Unmanaged<CompiledWrites>.fromOpaque(context).takeUnretainedValue()
                        .tables.insert(String(cString: table))
                }
                return SQLITE_OK
            }, Unmanaged.passUnretained(compiledWrites).toOpaque())
    }

    /// The statements of this connection that may have changed `table`. A value computed from
    /// that one table may be kept for as long as this count stays the same.
    func writes(to table: String) -> Int { writesByTable[table, default: 0] }

    /// How many statements may have changed something that an answer is computed from: the write
    /// stamp of the response caches (ADR-302).
    private(set) var answerChanges: Int64 = 0

    func takeWrittenTables() -> Set<String> {
        defer { writtenTables = [] }
        return writtenTables
    }

    /// Runs statements that move the rows of every table but change none, as VACUUM does.
    func rewritingTheFile(_ body: () throws -> Void) rethrows {
        let before = (writtenTables, writesByTable)
        defer { (writtenTables, writesByTable) = before }
        try body()
    }

    /// Counts a statement that may write `tables`, when it changed any row.
    private func countWrites(_ tables: Set<String>, since changes: Int64) {
        guard totalChanges != changes else { return }
        if tables.isEmpty || !tables.isSubset(of: KeptAnswers.tables) { answerChanges += 1 }
        writtenTables.formUnion(tables)
        for table in tables { writesByTable[table, default: 0] += 1 }
    }

    // MARK: Stopping a read

    /// Whether the running body may still be stopped: set by `stoppingWhenCancelled`, and
    /// cleared by the first statement that is not a plain read.
    private var stopsWhenCancelled = false
    /// How many SQLite instructions run between two looks at the task's cancellation.
    private static let cancellationCheckInterval: Int32 = 10_000

    /// Runs `body` so that cancelling the calling task stops it with a `CancellationError`: before
    /// a statement, or inside a long one. Only reads stop. Once `body` writes or opens a
    /// transaction it runs to its end, whatever happens to the task.
    ///
    /// SQLite calls the handler on the thread that steps the statement, so it sees the task that
    /// runs `body` and no other request's.
    func stoppingWhenCancelled<T>(_ body: () throws -> T) throws -> T {
        stopsWhenCancelled = true
        sqlite3_progress_handler(handle, Self.cancellationCheckInterval, { _ in Task.isCancelled ? 1 : 0 }, nil)
        defer { keepRunning() }
        do {
            let value = try body()
            // A body can swallow a stopped read's error; its value is then not an answer.
            if stopsWhenCancelled, Task.isCancelled { throw CancellationError() }
            return value
        } catch {
            if stopsWhenCancelled, Task.isCancelled { throw CancellationError() }
            throw error
        }
    }

    /// From here on the running body is not stopped.
    private func keepRunning() {
        guard stopsWhenCancelled else { return }
        stopsWhenCancelled = false
        sqlite3_progress_handler(handle, 0, nil, nil)
    }

    /// Before each statement: refuses it when the body is stopped, else lets a write through and
    /// ends the stopping.
    private func checkStopped(isRead: Bool) throws(DatabaseError) {
        guard stopsWhenCancelled else { return }
        if Task.isCancelled {
            throw DatabaseError.translate(sqliteCode: SQLITE_INTERRUPT, message: "interrupted")
        }
        if !isRead { keepRunning() }
    }

    // MARK: Statements

    /// `STATEMENT_CACHE_LIMIT` of connection.ts: each connection keeps at most 400 compiled
    /// statements, least recently used first.
    private static let statementCacheLimit = 400

    /// A cached compiled statement with its column names, the `PreparedStatement` of
    /// connection.ts (the statement plus its column plan).
    private struct CachedStatement {
        let statement: OpaquePointer
        let columns: SQLColumns
        /// The tables it may write; empty for a read.
        let writes: Set<String>
    }

    /// One entry of the LRU list of `prepared`: its SQL and its neighbours. A class so a
    /// move updates the links in place; `statements` holds the nodes by SQL. The backward
    /// link is weak, so the list holds no reference cycle and the nodes free with the
    /// connection (Astra report 9 #13).
    private final class StatementNode {
        let sql: String
        var cached: CachedStatement
        weak var previous: StatementNode?
        var next: StatementNode?

        init(sql: String, cached: CachedStatement) {
            self.sql = sql
            self.cached = cached
        }
    }

    private var statements: [String: StatementNode] = [:]
    /// The LRU list: `statementHead` is the most recently used, `statementTail` the least.
    private var statementHead: StatementNode?
    private var statementTail: StatementNode?

    private func insertAtHead(_ node: StatementNode) {
        node.previous = nil
        node.next = statementHead
        statementHead?.previous = node
        statementHead = node
        if statementTail == nil { statementTail = node }
    }

    private func unlink(_ node: StatementNode) {
        node.previous?.next = node.next
        node.next?.previous = node.previous
        if statementHead === node { statementHead = node.next }
        if statementTail === node { statementTail = node.previous }
    }

    /// `prepare` of connection.ts: the LRU of compiled statements. A hit refreshes its
    /// position; an insert past the limit finalizes the least recently used statement.
    private func prepared(_ sql: String) throws(DatabaseError) -> CachedStatement {
        if let node = statements[sql] {
            unlink(node)
            insertAtHead(node)
            return node.cached
        }
        var statement: OpaquePointer?
        compiledWrites.tables = []
        let prepared = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else {
            throw DatabaseError.translate(
                sqliteCode: sqlite3_extended_errcode(handle),
                message: String(cString: sqlite3_errmsg(handle)))
        }
        let count = sqlite3_column_count(statement)
        let cached = CachedStatement(
            statement: statement,
            columns: SQLColumns((0..<count).map { String(cString: sqlite3_column_name(statement, $0)) }),
            writes: compiledWrites.tables)
        let node = StatementNode(sql: sql, cached: cached)
        statements[sql] = node
        insertAtHead(node)
        if statements.count > Self.statementCacheLimit, let oldest = statementTail {
            unlink(oldest)
            statements.removeValue(forKey: oldest.sql)
            sqlite3_finalize(oldest.cached.statement)
        }
        return cached
    }

    /// `resetSchemaCaches`'s statement half: the compiled statements drop with the
    /// connection, at close, as TypeScript's clear-at-shutdown does.
    private func clearStatementCache() {
        for node in statements.values { sqlite3_finalize(node.cached.statement) }
        statements = [:]
        statementHead = nil
        statementTail = nil
    }

    /// Runs one or more statements that take no arguments.
    public func execute(_ sql: String) throws(DatabaseError) {
        try checkStopped(isRead: false)
        compiledWrites.tables = []
        let changesBefore = totalChanges
        defer {
            countWrites(compiledWrites.tables, since: changesBefore)
            // What was read before it may be undone, and undoing changes no row count.
            if sql.hasPrefix("ROLLBACK") { answerChanges += 1 }
        }
        var errorMessage: UnsafeMutablePointer<CChar>?  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
        let status = sqlite3_exec(handle, sql, nil, nil, &errorMessage)
        if status != SQLITE_OK {
            let message = errorMessage.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(handle))
            sqlite3_free(errorMessage)
            throw DatabaseError.translate(
                sqliteCode: sqlite3_extended_errcode(handle), message: message,
                resolveUnique: self.uniqueIndexName)
        }
    }

    /// `resolveUniqueIndex` (connection.ts): the name a unique violation on `table(columns)`
    /// reports, as PostgreSQL named the index or constraint.
    func uniqueIndexName(_ table: String, _ columns: [String]) -> String? {
        if uniqueIndexNames == nil { uniqueIndexNames = (try? readUniqueIndexNames()) ?? [:] }
        return uniqueIndexNames?["\(table)(\(columns.joined(separator: ",")))"]
    }

    private func readUniqueIndexNames() throws -> [String: String] {
        func quoted(_ name: String) -> String { "\"\(name.replacingOccurrences(of: "\"", with: "\"\""))\"" }
        let pkPattern = try NSRegularExpression(
            pattern: #"CONSTRAINT\s+"?(\w+)"?\s+PRIMARY\s+KEY"#, options: [.caseInsensitive])
        var names: [String: String] = [:]
        let tables = try rows("SELECT name, sql FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
        for table in tables {
            guard case .text(let name) = try table.value("name") else { continue }
            let tableSql: String
            if case .text(let sql) = try table.value("sql") { tableSql = sql } else { tableSql = "" }
            let pkName =
                pkPattern.firstMatch(in: tableSql, range: NSRange(tableSql.startIndex..., in: tableSql))
                .flatMap { Range($0.range(at: 1), in: tableSql) }
                .map { String(tableSql[$0]) } ?? "\(name)_pkey"
            for index in try rows("PRAGMA index_list(\(quoted(name)))") {
                guard case .text(let indexName) = try index.value("name"),
                    case .integer(let unique) = try index.value("unique"), unique != 0
                else { continue }
                let origin: String
                if case .text(let text) = try index.value("origin") { origin = text } else { origin = "" }
                let columns = try rows("PRAGMA index_info(\(quoted(indexName)))").map { column -> String in
                    if case .text(let text) = try column.value("name") { return text }
                    return "<expr>"
                }
                let key = "\(name)(\(columns.joined(separator: ",")))"
                // sqlite_autoindex_* names stand for a table-level UNIQUE/PRIMARY KEY.
                let auto = indexName.hasPrefix("sqlite_autoindex_")
                if names[key] == nil || !auto {
                    names[key] =
                        !auto ? indexName
                        : origin == "pk" ? pkName : "\(name)_\(columns.joined(separator: "_"))_key"  // lint:allow string-literal-compare PRAGMA index_list's origin code
                }
            }
        }
        return names
    }

    /// Runs one statement and returns every row.
    @discardableResult
    public func query(_ sql: String, _ arguments: [SQLValue] = []) throws(DatabaseError) -> [[SQLValue]] {
        var rows: [[SQLValue]] = []
        try run(sql, arguments) { _, row in
            rows.append(row)
            return true
        }
        return rows
    }

    /// Runs one statement and returns every row with its column names.
    public func rows(_ sql: String, _ arguments: [SQLValue] = []) throws(DatabaseError) -> [SQLRow] {
        var rows: [SQLRow] = []
        try run(sql, arguments) { columns, values in
            rows.append(SQLRow(columns: columns, values: values))
            return true
        }
        return rows
    }

    /// Runs one statement and hands each row's values to `body` until it answers false, for a
    /// read that does not need every row, or need them at once.
    func scan(_ sql: String, _ arguments: [SQLValue], _ body: ([SQLValue]) throws -> Bool) throws {
        var failure: (any Error)?
        try run(sql, arguments) { _, values in
            do {
                return try body(values)
            } catch {
                failure = error
                return false
            }
        }
        if let failure { throw failure }
    }

    /// Steps one cached statement and hands each row to `body` until it answers false, resetting
    /// it for the next use whatever happens (a statement returns to the cache ready to run).
    private func run(
        _ sql: String, _ arguments: [SQLValue], _ body: (_ columns: SQLColumns, _ values: [SQLValue]) -> Bool
    ) throws(DatabaseError) {
        let cached = try prepared(sql)
        let statement = cached.statement
        try checkStopped(isRead: sqlite3_stmt_readonly(statement) != 0)
        // A statement returns to the cache reset and cleared on every path (ADR-274).
        defer {
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        for (offset, argument) in arguments.enumerated() {
            let status = Self.bind(argument, to: statement, at: Int32(offset + 1))
            guard status == SQLITE_OK else {
                throw DatabaseError.translate(
                    sqliteCode: status, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
        let changesBefore = cached.writes.isEmpty ? 0 : totalChanges
        defer { if !cached.writes.isEmpty { countWrites(cached.writes, since: changesBefore) } }
        let count = sqlite3_column_count(statement)
        // One buffer for every row, unless `body` keeps the row.
        var row: [SQLValue] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else {
                throw DatabaseError.translate(
                    sqliteCode: sqlite3_extended_errcode(handle),
                    message: String(cString: sqlite3_errmsg(handle)),
                    resolveUnique: self.uniqueIndexName)
            }
            if row.capacity == 0 { row.reserveCapacity(Int(count)) }
            row.removeAll(keepingCapacity: true)
            for column in 0..<count { row.append(Self.columnValue(statement, column)) }
            guard body(cached.columns, row) else { break }
        }
    }

    /// The rows the last INSERT, UPDATE or DELETE changed directly (`sqlite3_changes`).
    public func changes() -> Int { Int(sqlite3_changes(handle)) }

    /// The first column of the first row, or `nil` without a row.
    public func scalar(_ sql: String, _ arguments: [SQLValue] = []) throws(DatabaseError) -> SQLValue? {
        try query(sql, arguments).first?.first
    }

    private static func bind(_ value: SQLValue, to statement: OpaquePointer, at index: Int32) -> Int32 {
        switch value {
        case .null:
            return sqlite3_bind_null(statement, index)
        case .integer(let number):
            return sqlite3_bind_int64(statement, index, number)
        case .real(let number):
            return sqlite3_bind_double(statement, index, number)
        case .text(let text):
            var text = text
            return text.withUTF8 { bytes in
                guard let base = bytes.baseAddress, !bytes.isEmpty else {
                    return sqlite3_bind_text(statement, index, "", 0, SQLiteTransient.destructor)
                }
                return base.withMemoryRebound(to: CChar.self, capacity: bytes.count) { pointer in
                    sqlite3_bind_text(statement, index, pointer, Int32(bytes.count), SQLiteTransient.destructor)
                }
            }
        case .blob(let bytes):
            return bytes.withUnsafeBytes { raw in  // lint:allow with-unsafe-bytes SQLite FFI bytes handed to sqlite3_bind within the call
                sqlite3_bind_blob(statement, index, raw.baseAddress, Int32(raw.count), SQLiteTransient.destructor)
            }
        }
    }

    private static func columnValue(_ statement: OpaquePointer, _ column: Int32) -> SQLValue {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_INTEGER:
            return .integer(sqlite3_column_int64(statement, column))
        case SQLITE_FLOAT:
            return .real(sqlite3_column_double(statement, column))
        case SQLITE_TEXT:
            let count = Int(sqlite3_column_bytes(statement, column))
            guard let pointer = sqlite3_column_text(statement, column) else { return .text("") }
            return .text(String(decoding: UnsafeBufferPointer(start: pointer, count: count), as: UTF8.self))  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
        case SQLITE_BLOB:
            let count = Int(sqlite3_column_bytes(statement, column))
            guard count > 0, let pointer = sqlite3_column_blob(statement, column) else { return .blob([]) }
            return .blob(Array(UnsafeRawBufferPointer(start: pointer, count: count)))  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
        default:
            return .null
        }
    }

    // MARK: Functions

    /// A scalar SQL function. `argumentCount` -1 takes any number of arguments.
    public func defineFunction(
        _ name: String, argumentCount: Int32, deterministic: Bool = true,
        _ body: @escaping ([SQLValue]) throws -> SQLValue
    ) throws {
        let box = Unmanaged.passRetained(ScalarFunctionBox(body)).toOpaque()
        let flags = SQLITE_UTF8 | (deterministic ? SQLITE_DETERMINISTIC : 0)
        let status = sqlite3_create_function_v2(
            handle, name, argumentCount, flags, box,
            { context, count, values in
                guard let context else { return }
                let box = Unmanaged<ScalarFunctionBox>.fromOpaque(sqlite3_user_data(context)).takeUnretainedValue()
                let arguments = SQLiteConnection.arguments(count, values)
                do {
                    SQLiteConnection.setResult(try box.body(arguments), on: context)
                } catch {
                    SQLiteConnection.setError(error, on: context)
                }
            },
            nil, nil,
            { pointer in
                guard let pointer else { return }
                Unmanaged<ScalarFunctionBox>.fromOpaque(pointer).release()
            })
        guard status == SQLITE_OK else {
            throw DatabaseError.translate(sqliteCode: status, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    /// A test of a text against a text pattern that is asked of every row; NULL when either is NULL.
    /// `quick` answers from the bytes where SQLite keeps them. When it has no answer, or an argument
    /// is not text, `body` decides.
    func defineTextTest(
        _ name: String, quick: @escaping (_ value: Span<UInt8>, _ pattern: Span<UInt8>) -> Bool?,
        _ body: @escaping ([SQLValue]) throws -> SQLValue
    ) throws {
        let box = Unmanaged.passRetained(TextTestBox(quick, body)).toOpaque()
        let status = sqlite3_create_function_v2(
            handle, name, 2, SQLITE_UTF8 | SQLITE_DETERMINISTIC, box,
            { context, count, values in
                guard let context else { return }
                let box = Unmanaged<TextTestBox>.fromOpaque(sqlite3_user_data(context)).takeUnretainedValue()
                if let answer = SQLiteConnection.quickAnswer(box, values) {
                    SQLiteConnection.setResult(answer, on: context)
                    return
                }
                do {
                    SQLiteConnection.setResult(try box.body(SQLiteConnection.arguments(count, values)), on: context)
                } catch {
                    SQLiteConnection.setError(error, on: context)
                }
            },
            nil, nil,
            { pointer in
                guard let pointer else { return }
                Unmanaged<TextTestBox>.fromOpaque(pointer).release()
            })
        guard status == SQLITE_OK else {
            throw DatabaseError.translate(sqliteCode: status, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    /// The answer of a `defineTextTest` that needs no `SQLValue` of its arguments.
    private static func quickAnswer(_ box: TextTestBox, _ values: UnsafeMutablePointer<OpaquePointer?>?) -> SQLValue? {  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
        guard let values, let value = values[0], let pattern = values[1] else { return nil }
        let types = (value: sqlite3_value_type(value), pattern: sqlite3_value_type(pattern))
        if types.value == SQLITE_NULL || types.pattern == SQLITE_NULL { return .null }
        // The length is asked after the text, which a conversion could still change.
        guard types.value == SQLITE_TEXT, types.pattern == SQLITE_TEXT, let text = sqlite3_value_text(value),
            let form = sqlite3_value_text(pattern)
        else { return nil }
        let bytes = UnsafeBufferPointer(start: text, count: Int(sqlite3_value_bytes(value)))  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
        let wanted = UnsafeBufferPointer(start: form, count: Int(sqlite3_value_bytes(pattern)))  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
        return box.quick(bytes.span, wanted.span).map { .integer($0 ? 1 : 0) }
    }

    /// An aggregate. With `inverse`, it is also a window function whose `inverse` removes a
    /// value from the frame; without, SQLite recomputes each window frame (PostgreSQL's
    /// max/min have no inverse transition either).
    public func defineAggregate(
        _ name: String, argumentCount: Int32, inverse: Bool = true,
        makeAccumulator: @escaping () -> any SQLAggregateAccumulator
    ) throws {
        let box = Unmanaged.passRetained(AggregateFunctionBox(makeAccumulator)).toOpaque()
        guard inverse else {
            let status = sqlite3_create_function_v2(
                handle, name, argumentCount, SQLITE_UTF8 | SQLITE_DETERMINISTIC, box, nil,
                { context, count, values in
                    guard let context else { return }
                    SQLiteConnection.aggregateStep(context, count, values, inverse: false)
                },
                { context in
                    guard let context else { return }
                    SQLiteConnection.aggregateResult(context, final: true)
                },
                { pointer in
                    guard let pointer else { return }
                    Unmanaged<AggregateFunctionBox>.fromOpaque(pointer).release()
                })
            guard status == SQLITE_OK else {
                throw DatabaseError.translate(sqliteCode: status, message: String(cString: sqlite3_errmsg(handle)))
            }
            return
        }
        let status = sqlite3_create_window_function(
            handle, name, argumentCount, SQLITE_UTF8 | SQLITE_DETERMINISTIC, box,
            { context, count, values in
                guard let context else { return }
                SQLiteConnection.aggregateStep(context, count, values, inverse: false)
            },
            { context in
                guard let context else { return }
                SQLiteConnection.aggregateResult(context, final: true)
            },
            { context in
                guard let context else { return }
                SQLiteConnection.aggregateResult(context, final: false)
            },
            { context, count, values in
                guard let context else { return }
                SQLiteConnection.aggregateStep(context, count, values, inverse: true)
            },
            { pointer in
                guard let pointer else { return }
                Unmanaged<AggregateFunctionBox>.fromOpaque(pointer).release()
            })
        guard status == SQLITE_OK else {
            throw DatabaseError.translate(sqliteCode: status, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    /// The accumulator stored in the aggregate context, created on first use.
    private static func accumulator(_ context: OpaquePointer, create: Bool) -> (any SQLAggregateAccumulator)? {
        let size = Int32(MemoryLayout<UnsafeMutableRawPointer?>.size)  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
        guard let raw = sqlite3_aggregate_context(context, create ? size : 0) else { return nil }
// lint:allow assuming-memory-bound SQLite FFI aux value lifetime, bound for the call only
        let slot = raw.assumingMemoryBound(to: UnsafeMutableRawPointer?.self)  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
        if let existing = slot.pointee {
            return Unmanaged<AccumulatorBox>.fromOpaque(existing).takeUnretainedValue().accumulator
        }
        guard create else { return nil }
        let box = Unmanaged<AggregateFunctionBox>.fromOpaque(sqlite3_user_data(context)).takeUnretainedValue()
        let holder = AccumulatorBox(box.make())
        slot.pointee = Unmanaged.passRetained(holder).toOpaque()
        return holder.accumulator
    }

    private static func aggregateStep(
        _ context: OpaquePointer, _ count: Int32, _ values: UnsafeMutablePointer<OpaquePointer?>?, inverse: Bool  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
    ) {
        guard let accumulator = accumulator(context, create: true) else {
            sqlite3_result_error_nomem(context)
            return
        }
        do {
            let arguments = arguments(count, values)
            if inverse { try accumulator.inverse(arguments) } else { try accumulator.step(arguments) }
        } catch {
            setError(error, on: context)
        }
    }

    private static func aggregateResult(_ context: OpaquePointer, final: Bool) {
        let accumulator: any SQLAggregateAccumulator
        if let existing = Self.accumulator(context, create: false) {
            accumulator = existing
        } else {
            let box = Unmanaged<AggregateFunctionBox>.fromOpaque(sqlite3_user_data(context)).takeUnretainedValue()
            accumulator = box.make()
        }
        do {
            setResult(try accumulator.result(), on: context)
        } catch {
            setError(error, on: context)
        }
        if final, let raw = sqlite3_aggregate_context(context, 0) {
// lint:allow assuming-memory-bound SQLite FFI aux value lifetime, bound for the call only
            let slot = raw.assumingMemoryBound(to: UnsafeMutableRawPointer?.self)  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
            if let existing = slot.pointee {
                Unmanaged<AccumulatorBox>.fromOpaque(existing).release()
                slot.pointee = nil
            }
        }
    }

    static func arguments(_ count: Int32, _ values: UnsafeMutablePointer<OpaquePointer?>?) -> [SQLValue] {  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
        guard let values, count > 0 else { return [] }
        return (0..<Int(count)).map { index in
            guard let value = values[index] else { return .null }
            switch sqlite3_value_type(value) {
            case SQLITE_INTEGER:
                return .integer(sqlite3_value_int64(value))
            case SQLITE_FLOAT:
                return .real(sqlite3_value_double(value))
            case SQLITE_TEXT:
                let length = Int(sqlite3_value_bytes(value))
                guard let pointer = sqlite3_value_text(value) else { return .text("") }
                return .text(String(decoding: UnsafeBufferPointer(start: pointer, count: length), as: UTF8.self))  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
            case SQLITE_BLOB:
                let length = Int(sqlite3_value_bytes(value))
                guard length > 0, let pointer = sqlite3_value_blob(value) else { return .blob([]) }
                return .blob(Array(UnsafeRawBufferPointer(start: pointer, count: length)))  // lint:allow unsafe-pointer SQLite FFI handle/aux pointer, the raw FFI surface
            default:
                return .null
            }
        }
    }

    static func setResult(_ value: SQLValue, on context: OpaquePointer) {
        switch value {
        case .null:
            sqlite3_result_null(context)
        case .integer(let number):
            sqlite3_result_int64(context, number)
        case .real(let number):
            sqlite3_result_double(context, number)
        case .text(let text):
            var text = text
            text.withUTF8 { bytes in
                guard let base = bytes.baseAddress, !bytes.isEmpty else {
                    sqlite3_result_text(context, "", 0, SQLiteTransient.destructor)
                    return
                }
                base.withMemoryRebound(to: CChar.self, capacity: bytes.count) { pointer in
                    sqlite3_result_text(context, pointer, Int32(bytes.count), SQLiteTransient.destructor)
                }
            }
        case .blob(let bytes):
            bytes.withUnsafeBytes { raw in  // lint:allow with-unsafe-bytes SQLite FFI bytes handed to sqlite3_bind within the call
                sqlite3_result_blob(context, raw.baseAddress, Int32(raw.count), SQLiteTransient.destructor)
            }
        }
    }

    /// A function error crosses SQLite as text; `DatabaseError.translate` reads the SQLSTATE back.
    static func setError(_ error: any Error, on context: OpaquePointer) {
        let message: String
        if let stateError = error as? SQLStateError {
            message = DatabaseError.encode(code: stateError.code, constraint: nil, message: stateError.message)
        } else if let databaseError = error as? DatabaseError, !databaseError.code.isEmpty {
            message = DatabaseError.encode(
                code: databaseError.code, constraint: databaseError.constraint, message: databaseError.message)
        } else {
            message = String(describing: error)
        }
        sqlite3_result_error(context, message, -1)
    }
}

/// The state of one aggregate group or window frame.
public protocol SQLAggregateAccumulator: AnyObject {
    func step(_ arguments: [SQLValue]) throws
    /// Removes a value that left the window frame.
    func inverse(_ arguments: [SQLValue]) throws
    func result() throws -> SQLValue
}

private final class ScalarFunctionBox {
    let body: ([SQLValue]) throws -> SQLValue
    init(_ body: @escaping ([SQLValue]) throws -> SQLValue) { self.body = body }
}

private final class TextTestBox {
    let quick: (Span<UInt8>, Span<UInt8>) -> Bool?
    let body: ([SQLValue]) throws -> SQLValue

    init(
        _ quick: @escaping (Span<UInt8>, Span<UInt8>) -> Bool?, _ body: @escaping ([SQLValue]) throws -> SQLValue
    ) {
        self.quick = quick
        self.body = body
    }
}

private final class AggregateFunctionBox {
    let make: () -> any SQLAggregateAccumulator
    init(_ make: @escaping () -> any SQLAggregateAccumulator) { self.make = make }
}

private final class AccumulatorBox {
    let accumulator: any SQLAggregateAccumulator
    init(_ accumulator: any SQLAggregateAccumulator) { self.accumulator = accumulator }
}
