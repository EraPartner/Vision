import Foundation
import SQLite3

/// A minimal handle on one SQLite file through the system SQLite: text results only, which
/// is all the data tool reads.
final class SQLiteFile {
    private let handle: OpaquePointer

    enum Mode {
        case readOnly
        /// Read-write without creating the file.
        case readWrite
        /// Read-write, creating the file.
        case create
    }

    init(_ path: String, mode: Mode) throws {
        var flags: Int32
        switch mode {
        case .readOnly: flags = SQLITE_OPEN_READONLY
        case .readWrite: flags = SQLITE_OPEN_READWRITE
        case .create: flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE
        }
        flags |= SQLITE_OPEN_NOMUTEX
        var opened: OpaquePointer?
        let status = sqlite3_open_v2(path, &opened, flags, nil)
        guard status == SQLITE_OK, let opened else {
            let message = opened.map { String(cString: sqlite3_errmsg($0)) } ?? String(cString: sqlite3_errstr(status))
            if let opened { sqlite3_close_v2(opened) }
            throw ToolError("cannot open \(path): \(message)")
        }
        handle = opened
        sqlite3_busy_timeout(handle, 10_000)
    }

    deinit { sqlite3_close_v2(handle) }

    private var lastError: String { String(cString: sqlite3_errmsg(handle)) }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
            throw ToolError("\(lastError) (\(sql))")
        }
    }

    /// Every row as the text of each column (`nil` for NULL).
    func rows(_ sql: String, _ arguments: [String] = []) throws -> [[String?]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw ToolError("\(lastError) (\(sql))")
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)  // lint:allow unsafe-bitcast SQLITE_TRANSIENT: SQLite copies the bytes before the call returns
        for (index, argument) in arguments.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), argument, -1, transient) == SQLITE_OK else {
                throw ToolError(lastError)
            }
        }
        var out: [[String?]] = []
        let columns = sqlite3_column_count(statement)
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW else { throw ToolError("\(lastError) (\(sql))") }
            out.append((0..<columns).map { column in
                guard let text = sqlite3_column_text(statement, column) else { return nil }
                let count = Int(sqlite3_column_bytes(statement, column))
                return String(decoding: UnsafeBufferPointer(start: text, count: count), as: UTF8.self)  // lint:allow unsafe-pointer the column text of the current row, copied at once
            })
        }
        return out
    }

    func scalar(_ sql: String) throws -> String? {
        try rows(sql).first?.first ?? nil
    }

    /// Copies the whole database into `destination` (a new file) with the online backup API in
    /// one step: one read transaction on this connection, so the copy is one consistent state,
    /// and the pages are copied as they are, so no Vision SQL function has to exist here.
    func backup(into destination: SQLiteFile) throws {
        guard let backup = sqlite3_backup_init(destination.handle, "main", handle, "main") else {
            throw ToolError("backup failed: \(destination.lastError)")
        }
        let step = sqlite3_backup_step(backup, -1)
        let finish = sqlite3_backup_finish(backup)
        guard step == SQLITE_DONE, finish == SQLITE_OK else {
            throw ToolError("backup failed: \(String(cString: sqlite3_errstr(step == SQLITE_DONE ? finish : step)))")
        }
    }
}
