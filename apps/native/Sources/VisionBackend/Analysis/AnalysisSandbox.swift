import Foundation
import SQLite3
import VisionNativeCore

/// One table the sandbox copied from an approved view (`SandboxTable`): the view's
/// name inside `vision_analysis`, its columns with the kind the executor inferred,
/// and the rows as the copy binds them.
struct AnalysisSandboxTable: Sendable {
    struct Column: Sendable {
        var name: String
        var declaredType: String
        var kind: String?
    }

    var view: String
    var columns: [Column]
    var rows: [[SQLValue]]
}

/// A sandbox request (`SandboxRequest`): the statement, its parameters, the screen
/// window, the statement deadline, the request's start and the copied tables.
struct AnalysisSandboxRequest: Sendable {
    var sql: String
    var params: [SQLValue]
    var limit: Int
    var offset: Int
    var statementTimeoutMs: Double
    var startedAt: String
    var tables: [AnalysisSandboxTable]
    /// `cancelAnalysisQuery`'s flag, read on every tick: a cancelled job stops its scan.
    var cancelled: (@Sendable () -> Bool)? = nil
}

/// One message the sandbox answers (`SandboxMessage`): the wire form the child
/// process wrote, with the non-finite numbers JSON cannot carry recorded beside
/// the rows they belong to.
struct AnalysisSandboxMessage: Sendable {
    enum Body: Sendable {
        case ready
        case result(columns: [WireObject], rows: [WireObject], hasMore: Bool, special: [(Int, String, String)])
        case failure(message: String, code: String?)
    }

    var body: Body

    static let ready = AnalysisSandboxMessage(body: .ready)

    static func result(
        columns: [WireObject], rows: [WireObject], hasMore: Bool, special: [(Int, String, String)] = []
    ) -> AnalysisSandboxMessage {
        AnalysisSandboxMessage(body: .result(columns: columns, rows: rows, hasMore: hasMore, special: special))
    }

    static func failure(_ message: String, code: String?) -> AnalysisSandboxMessage {
        AnalysisSandboxMessage(body: .failure(message: message, code: code))
    }

    /// `JSON.stringify` of the message: `Infinity` JSON leaves as null, so the
    /// special numbers travel beside the rows.
    var jsonValue: WireValue {
        switch body {
        case .ready:
            return .object(WireObject([("kind", .string("ready"))]))
        case .failure(let message, let code):
            var object = WireObject([
                ("kind", .string("error")), ("message", .string(message)),
            ])
            if let code { object["code"] = .string(code) }
            return .object(object)
        case .result(let columns, let rows, let hasMore, let special):
            var object = WireObject([
                ("kind", .string("result")),
                ("columns", .array(columns.map(WireValue.object))),
                ("rows", .array(rows.map(WireValue.object))),
                ("hasMore", .bool(hasMore)),
            ])
            if !special.isEmpty {
                object["special"] = .array(special.map { row, key, value in
                    .array([.int(row), .string(key), .string(value)])
                })
            }
            return .object(object)
        }
    }
}

/// The analysis SQL sandbox of `services/analysisSandbox.ts` (ADR-263): a fresh
/// in-memory SQLite database that holds the copied rows of the approved views as
/// `vision_analysis.<view>`, with `query_only` on and every Vision SQL function
/// registered, running exactly one read statement and answering its messages.
///
/// The TypeScript sandbox is a child process that a 5 s statement deadline and a
/// kill guard bound; here the per-row tick and SQLite's progress handler check the
/// same deadline and the cancel, so a statement that reads no copied row, such as a
/// recursion without an end, stops too (`StatementStop`). The column
/// kinds come from the result columns' declared types — SQLite reports a view
/// column's type as the underlying copy's, which is what the copied column's own
/// kind was derived from — and from the values of a column nothing declares.
enum AnalysisSandbox {
    /// The rejection the sandbox itself raises (`SandboxError`).
    private struct SandboxError: Error {
        let message: String
        let code: String
    }

    /// When the statement has to stop: at its deadline or when its job is cancelled. The tick
    /// reads it for each copied row, SQLite every `checkInterval` instructions, and a regular
    /// expression while one match runs.
    private final class StatementStop {
        static let checkInterval: Int32 = 10_000

        private var deadline = Date.distantFuture
        private let cancelled: (@Sendable () -> Bool)?

        init(cancelled: (@Sendable () -> Bool)?) { self.cancelled = cancelled }

        var reason: SQLStateError? {
            if Date() > deadline {
                return SQLStateError("canceling statement due to statement timeout", code: "57014")
            }
            if cancelled?() == true {
                return SQLStateError("canceling statement due to user request", code: "57014")
            }
            return nil
        }

        /// Runs the statement in `body`, which starts now and has `timeoutMs`.
        func bounding<T>(
            _ connection: SQLiteConnection, timeoutMs: Double, _ body: () throws -> T
        ) throws -> T {
            deadline = Date().addingTimeInterval(timeoutMs / 1000)
            return try withExtendedLifetime(self) {
                sqlite3_progress_handler(
                    connection.handle, Self.checkInterval,
                    { context in
                        guard let context else { return 0 }
                        let stop = Unmanaged<StatementStop>.fromOpaque(context).takeUnretainedValue()
                        return stop.reason == nil ? 0 : 1
                    }, Unmanaged.passUnretained(self).toOpaque())
                defer { sqlite3_progress_handler(connection.handle, 0, nil, nil) }
                do {
                    return try body()
                } catch let error as DatabaseError where error.sqliteCode == SQLITE_INTERRUPT {
                    guard let reason else { throw error }
                    throw SandboxError(message: reason.message, code: reason.code)
                }
            }
        }
    }

    private static var hintPattern: Regex<(Substring, Substring)> { /::(bool|json|timestamptz|date|bigint|text)$/ }
    private static let hintKinds: [String: String] = [
        "bool": "boolean", "json": "json", "timestamptz": "datetime", "date": "date", "bigint": "bigint",
        "text": "string",
    ]
    private static var canonicalTimestamp: Regex<(Substring, Substring)> {
        /^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3})\d{3}Z$/
    }
    private static var decimalText: Regex<(Substring, Substring?)> { /^-?\d+(\.\d+)?$/ }

    /// The stored timestamp form by its bytes, so a column of them needs no pattern.
    static func isStoredTimestamp(_ text: String) -> Bool {
        let shape = "0000-00-00T00:00:00.000000Z".utf8
        return text.utf8.count == shape.count
            && zip(text.utf8, shape).allSatisfy { byte, expected in
                expected == UInt8(ascii: "0") ? byte >= expected && byte <= UInt8(ascii: "9") : byte == expected
            }
    }

    /// `decimalText` for ASCII digits, by the bytes.
    static func isASCIIDecimal(_ text: String) -> Bool {
        var digits = 0
        var hasPoint = false
        for (index, byte) in text.utf8.enumerated() {
            if byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") {
                digits += 1
            } else if byte == UInt8(ascii: "."), digits > 0, !hasPoint {
                hasPoint = true
                digits = 0
            } else if byte != UInt8(ascii: "-") || index > 0 {
                return false
            }
        }
        return digits > 0
    }

    /// `main(request, post)`: every message the request's statement answers.
    /// `timeZone` is the process zone the sandbox child would inherit; replays of a corpus
    /// recorded in another zone pass the recording zone.
    static func run(
        _ request: AnalysisSandboxRequest, timeZone: TimeZone = .current
    ) -> [AnalysisSandboxMessage] {
        let connection: SQLiteConnection
        do {
            connection = try SQLiteConnection(path: ":memory:")
        } catch {
            return [
                .failure("The analysis sandbox could not be prepared: \(describe(error))", code: "XX000")
            ]
        }
        let stop = StatementStop(cancelled: request.cancelled)
        do {
            try setUp(connection, request, stop)
        } catch {
            return [
                .failure("The analysis sandbox could not be prepared: \(describe(error))", code: "XX000")
            ]
        }
        var messages: [AnalysisSandboxMessage] = [.ready]
        do {
            messages.append(
                try stop.bounding(connection, timeoutMs: request.statementTimeoutMs) {
                    try statement(request, connection: connection, timeZone: timeZone)
                })
        } catch {
            messages.append(failure(error))
        }
        return messages
    }

    /// `registerFunctions`, the tick, `createCopies` and the read-only switch.
    private static func setUp(
        _ connection: SQLiteConnection, _ request: AnalysisSandboxRequest, _ stop: StatementStop
    ) throws {
        let clock = SQLConnectionClock()
        clock.transactionStart = startInstant(request.startedAt)
        try connection.registerVisionFunctions(clock: clock, stopReason: { stop.reason })
        try connection.defineFunction("vision_sandbox_tick", argumentCount: 1, deterministic: false) { args in
            // A SQL function's error reaches the statement as its encoded text, so the tick
            // throws the SQLSTATE form the step's translation reads back.
            if let reason = stop.reason { throw reason }
            return args[0].isNull ? .integer(0) : .integer(1)
        }
        try connection.execute("ATTACH DATABASE ':memory:' AS vision_analysis")
        for table in request.tables {
            let target = "vision_analysis.\(quoteIdent(rowsTable(table.view)))"
            let declarations = table.columns
                .map { "\(quoteIdent($0.name)) \($0.declaredType)" }
                .joined(separator: ", ")
            try connection.execute("CREATE TABLE \(target) (\(declarations))")
            let placeholders = table.columns.indices.map { "?\($0 + 1)" }.joined(separator: ", ")
            try bindInsert(connection, "INSERT INTO \(target) VALUES (\(placeholders))", table.rows)
            let columns = table.columns.map { quoteIdent($0.name) }.joined(separator: ", ")
            // rowid makes the tick a per-row term, so a scan of the copy checks the deadline.
            try connection.execute(
                "CREATE VIEW vision_analysis.\(quoteIdent(table.view)) AS SELECT \(columns)"
                    + " FROM \(quoteIdent(rowsTable(table.view))) WHERE vision_sandbox_tick(rowid)")
        }
        try connection.execute("PRAGMA query_only = ON")
    }

    /// `runStatement`: the result message of the request's one statement.
    private static func statement(
        _ request: AnalysisSandboxRequest, connection: SQLiteConnection, timeZone: TimeZone
    ) throws -> AnalysisSandboxMessage {
        let scanned = SQLStatementScan(request.sql)
        guard SQLStatementScan.sandboxStarts.contains(scanned.firstKeyword) else {
            throw SandboxError(message: "Only SELECT queries are allowed", code: "42501")
        }
        if scanned.multipleStatements {
            throw SandboxError(message: "Exactly one SQL statement is allowed", code: "42601")
        }
        var statement: OpaquePointer?
        // `tail` points into the text SQLite was given, so it is read while that text lives.
        let (prepared, rest) = scanned.text.withCString { text in
            var tail: UnsafePointer<CChar>?  // lint:allow unsafe-pointer SQLite FFI tail pointer
            let code = sqlite3_prepare_v2(connection.handle, text, -1, &statement, &tail)
            return (code, tail.map { String(cString: $0) } ?? "")
        }
        guard prepared == SQLITE_OK, let statement else {
            throw DatabaseError.translate(
                sqliteCode: sqlite3_extended_errcode(connection.handle),
                message: String(cString: sqlite3_errmsg(connection.handle)))
        }
        defer { sqlite3_finalize(statement) }
        // `prepare()` compiles the first statement and ignores the rest of the text:
        // whatever follows the first one must be blank.
        if !isBlank(rest) {
            throw SandboxError(message: "Exactly one SQL statement is allowed", code: "42601")
        }
        // SQLite reads a parameter without a value as NULL, so the query would answer no rows. Swift only.
        let expected = Int(sqlite3_bind_parameter_count(statement))
        guard expected == request.params.count else {
            throw SandboxError(
                message: "The query uses \(expected) parameters ($1, $2, …), but \(request.params.count) values were given",
                code: "42P02")
        }
        for (index, value) in request.params.enumerated() {
            try bind(boundParameter(value), to: statement, at: Int32(index + 1))
        }
        let planned = plannedColumns(statement, request.tables)
        var raw: [[SQLValue]] = []
        var seen = 0
        while true {
            let step = sqlite3_step(statement)
            if step != SQLITE_ROW {
                if step != SQLITE_DONE {
                    throw DatabaseError.translate(
                        sqliteCode: sqlite3_extended_errcode(connection.handle),
                        message: String(cString: sqlite3_errmsg(connection.handle)))
                }
                break
            }
            seen += 1
            if seen <= request.offset { continue }
            raw.append(readRow(statement, planned.count))
            if raw.count > request.limit { break }
        }
        let hasMore = raw.count > request.limit
        let page = Array(raw.prefix(request.limit))
        let kinds = planned.enumerated().map { index, column in
            column.kind ?? inferKind(page.map { $0[index] })
        }
        var rows: [WireObject] = []
        var special: [(Int, String, String)] = []
        for (rowIndex, values) in page.enumerated() {
            var row = WireObject()
            // A repeated column name keeps its last value, as node-postgres did.
            for (index, column) in planned.enumerated() {
                if let output = outputValue(values[index], kinds[index], timeZone: timeZone) {
                    row[column.id] = output.value
                    if let text = output.special { special.append((rowIndex, column.id, text)) }
                }
            }
            rows.append(row)
        }
        return .result(
            columns: planned.enumerated().map { index, column in
                WireObject([
                    ("id", .string(column.id)),
                    ("type", .string(kinds[index] == "bigint" ? "integer" : kinds[index])),  // lint:allow string-literal-compare the TypeScript sandbox's own column-kind spellings
                ])
            },
            rows: rows, hasMore: hasMore, special: special)
    }

    // MARK: - The copies

    /// `rowsTable`: the table that holds a view's copied rows.
    private static func rowsTable(_ view: String) -> String { "vision_rows_\(view)" }

    private static func quoteIdent(_ name: String) -> String {
        "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    private static func bindInsert(
        _ connection: SQLiteConnection, _ sql: String, _ rows: [[SQLValue]]
    ) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection.handle, sql, -1, &statement, nil) == SQLITE_OK,
            let statement else {
            throw DatabaseError.translate(
                sqliteCode: sqlite3_extended_errcode(connection.handle),
                message: String(cString: sqlite3_errmsg(connection.handle)))
        }
        defer { sqlite3_finalize(statement) }
        try connection.execute("BEGIN")
        for row in rows {
            for (index, value) in row.enumerated() { try bind(value, to: statement, at: Int32(index + 1)) }
            if sqlite3_step(statement) != SQLITE_DONE {
                throw DatabaseError.translate(
                    sqliteCode: sqlite3_extended_errcode(connection.handle),
                    message: String(cString: sqlite3_errmsg(connection.handle)))
            }
            sqlite3_reset(statement)
            sqlite3_clear_bindings(statement)
        }
        try connection.execute("COMMIT")
    }

    private static func bind(_ value: SQLValue, to statement: OpaquePointer, at index: Int32) throws {
        let status: Int32
        switch value {
        case .null: status = SQLITE_OK
        case .integer(let number): status = sqlite3_bind_int64(statement, index, number)
        case .real(let number): status = sqlite3_bind_double(statement, index, number)
        case .text(let text): status = sqlite3_bind_text(statement, index, text, -1, SQLiteTransient.destructor)
        case .blob(let bytes):
            status = bytes.withUnsafeBufferPointer { buffer in
                sqlite3_bind_blob(statement, index, buffer.baseAddress, Int32(bytes.count), SQLiteTransient.destructor)
            }
        }
        if status != SQLITE_OK {
            throw DatabaseError.translate(
                sqliteCode: status,
                message: String(cString: sqlite3_errmsg(sqlite3_db_handle(statement))))
        }
    }

    /// `bindValue`: a whole JavaScript number binds as an INTEGER, as PostgreSQL
    /// typed it; the request's numbers arrive decoded that way already.
    private static func boundParameter(_ value: SQLValue) -> SQLValue {
        if case .real(let number) = value, number == number.rounded(.towardZero),
            abs(number) <= 9_007_199_254_740_991 {
            return .integer(Int64(number))
        }
        return value
    }

    // MARK: - The statement's columns

    private struct PlannedColumn {
        var id: String
        var kind: String?
    }

    /// `columnKinds`: the hint a result column's name carries, else the kind of
    /// the copied column its declared type reports, else nothing (the values
    /// decide). SQLite reports a view column's declared type as the underlying
    /// copy's, so the declared type identifies the copied column; a TEXT_ARRAY
    /// copy whose ids were PostgreSQL integer[] is told apart by its name.
    private static func plannedColumns(
        _ statement: OpaquePointer, _ tables: [AnalysisSandboxTable]
    ) -> [PlannedColumn] {
        let count = sqlite3_column_count(statement)
        var columns: [PlannedColumn] = []
        for index in 0..<count {
            let name = String(cString: sqlite3_column_name(statement, index))
            if let hint = name.firstMatch(of: hintPattern) {
                columns.append(
                    PlannedColumn(
                        id: String(name.dropLast(hint.0.count)),
                        kind: hintKinds[String(hint.1)] ?? "string"))
                continue
            }
            let declared = sqlite3_column_decltype(statement, index).map { String(cString: $0) }
            var kind: String?
            if let declared {
                let candidates = tables.flatMap { table in
                    table.columns.filter { $0.declaredType == declared }
                }
                let kinds = Set(candidates.compactMap(\.kind))
                if kinds.count == 1 { kind = kinds.first }
                else if let match = candidates.first(where: { $0.name == name }) { kind = match.kind }
            }
            columns.append(PlannedColumn(id: name, kind: kind))
        }
        return columns
    }

    /// `isBlank`: only whitespace and comments.
    private static func isBlank(_ rest: String) -> Bool {
        rest.replacingOccurrences(
            of: "--[^\\n]*|/\\*[\\s\\S]*?(?:\\*/|$)", with: "", options: .regularExpression
        ).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// One row's raw values.
    private static func readRow(_ statement: OpaquePointer, _ count: Int) -> [SQLValue] {
        (0..<count).map { index in
            let column = Int32(index)
            switch sqlite3_column_type(statement, column) {
            case SQLITE_INTEGER: return .integer(sqlite3_column_int64(statement, column))
            case SQLITE_FLOAT: return .real(sqlite3_column_double(statement, column))
            case SQLITE_TEXT: return .text(String(cString: sqlite3_column_text(statement, column)))
            case SQLITE_BLOB:
                let size = Int(sqlite3_column_bytes(statement, column))
                let bytes = sqlite3_column_blob(statement, column).map {
// lint:allow assuming-memory-bound SQLite FFI aux value lifetime, bound for the call only
                    Array(UnsafeBufferPointer(start: $0.assumingMemoryBound(to: UInt8.self), count: size))  // lint:allow unsafe-pointer SQLite FFI error message pointer
                } ?? []
                return .blob(bytes)
            default: return .null
            }
        }
    }

    /// `inferKind`: the kind of an expression column, from the values on this page.
    private static func inferKind(_ values: [SQLValue]) -> String {
        let present = values.filter { !$0.isNull }
        if present.isEmpty { return "string" }
        if present.allSatisfy({ if case .integer = $0 { return true } else { return false } }) {
            return "integer"
        }
        if present.allSatisfy({ value in
            switch value {
            case .integer, .real: return true
            case .null, .text, .blob: return false
            }
        }) { return "decimal" }
        let strings = present.compactMap(\.textValue)
        if strings.count != present.count { return "string" }
        if strings.allSatisfy(SQLTimestamps.isDateText) { return "date" }
        if strings.allSatisfy({ isStoredTimestamp($0) || $0.wholeMatch(of: canonicalTimestamp) != nil }) {
            return "datetime"
        }
        if strings.allSatisfy({ isASCIIDecimal($0) || $0.wholeMatch(of: decimalText) != nil }) {
            return strings.contains { $0.contains(".") } ? "decimal" : "integer"
        }
        return "string"
    }

    // MARK: - The output values

    /// One output value: the JSON it becomes, with the special-number text a
    /// non-finite value records beside it.
    private struct Output {
        var value: WireValue
        var special: String?
    }

    /// `outputValue`: one value as the API returns it for a column of `kind`.
    /// Blobs are not returned, as before.
    private static func outputValue(_ value: SQLValue, _ kind: String?, timeZone: TimeZone) -> Output? {
        if value.isNull { return Output(value: .null, special: nil) }
        switch kind {
        case "boolean":  // lint:allow string-literal-compare the TypeScript sandbox's own column-kind spellings
            if value == .integer(1) || value == .real(1) { return Output(value: .bool(true), special: nil) }
            if value == .integer(0) || value == .real(0) { return Output(value: .bool(false), special: nil) }
        case "bigint":  // lint:allow string-literal-compare the TypeScript sandbox's own column-kind spellings
            if let text = numberText(value) { return Output(value: .string(text), special: nil) }
        case "datetime":  // lint:allow string-literal-compare the TypeScript sandbox's own column-kind spellings
            if let text = value.textValue {
                if isStoredTimestamp(text) {
                    return Output(value: .string("\(text.prefix(23))Z"), special: nil)
                }
                if let match = text.firstMatch(of: canonicalTimestamp) {
                    return Output(value: .string("\(match.1)Z"), special: nil)
                }
                if let parsed = Instant(text) {
                    return Output(value: .string(Instant(date: parsed.date).text), special: nil)
                }
                if let local = localDateTime(text, timeZone: timeZone) {
                    return Output(value: .string(Instant(date: local).text), special: nil)
                }
            }
        case "json", "string[]", "integer[]":  // lint:allow string-literal-compare the TypeScript sandbox's own column-kind spellings
            if let text = value.textValue {
                return Output(value: WireValue.parse(text) ?? .string(text), special: nil)
            }
        default: break
        }
        switch value {
        case .integer(let number):
            let asNumber = Double(number)
            return asNumber == asNumber.rounded(.towardZero) && abs(asNumber) <= 9_007_199_254_740_991
                ? Output(value: .number(asNumber), special: nil)
                : Output(value: .string(String(number)), special: nil)
        case .real(let number):
            if number.isFinite { return Output(value: .number(number), special: nil) }
            return Output(
                value: .null,
                special: number.isNaN ? "NaN" : (number > 0 ? "Infinity" : "-Infinity"))
        case .text(let text): return Output(value: .string(text), special: nil)
        case .blob: return nil
        case .null: return Output(value: .null, special: nil)
        }
    }

    /// `String(value)` of an integer or float, for the `bigint` kind's text.
    private static func numberText(_ value: SQLValue) -> String? {
        switch value {
        case .integer(let number): return String(number)
        case .real(let number): return SQLArguments.wireText(number)
        case .null, .text, .blob: return nil
        }
    }

    /// `Date.parse` of a date-time without a zone (`YYYY-MM-DD HH:mm[:ss[.fff]]`, or with
    /// `T`): the time zone's local time, as the sandbox child (spawned with the parent's
    /// `TZ`) reads it.
    private static func localDateTime(_ text: String, timeZone: TimeZone) -> Date? {
        let pattern = /(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,3})\d*)?)?/
        guard let match = text.wholeMatch(of: pattern) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = DateComponents()
        components.year = Int(match.1)
        components.month = Int(match.2)
        components.day = Int(match.3)
        components.hour = Int(match.4)
        components.minute = Int(match.5)
        components.second = match.6.flatMap { Int($0) } ?? 0
        guard let month = components.month, (1...12).contains(month),
            let day = components.day, (1...31).contains(day),
            let hour = components.hour, hour <= 24, let minute = components.minute, minute <= 59,
            let second = components.second, second <= 59,
            let date = calendar.date(from: components)
        else { return nil }
        let fraction = match.7.map { String($0).padding(toLength: 3, withPad: "0", startingAt: 0) }
        let milliseconds = fraction.flatMap { Double($0) } ?? 0
        return date.addingTimeInterval(milliseconds / 1000)
    }

    /// The request's `startedAt`, as `now()` reads it.
    private static func startInstant(_ startedAt: String) -> SQLTimestamps.Instant {
        guard let parsed = Instant(startedAt) else { return SQLTimestamps.Instant(ms: 0) }
        return SQLTimestamps.Instant(
            ms: Int64((parsed.date.timeIntervalSince1970 * 1000).rounded(.down)))
    }

    /// `failure`: the message for a failed statement, a SQLSTATE where one applies.
    private static func failure(_ caught: any Error) -> AnalysisSandboxMessage {
        if let sandbox = caught as? SandboxError {
            return .failure(sandbox.message, code: sandbox.code)
        }
        guard let error = caught as? DatabaseError else {
            return .failure(String(describing: caught), code: nil)
        }
        if error.code.wholeMatch(of: /^[0-9A-Z]{5}$/) != nil {
            return .failure(error.message, code: error.code)
        }
        if error.message.range(of: "incomplete input", options: .caseInsensitive) != nil {
            return .failure(error.message, code: "42601")
        }
        return .failure(error.message, code: nil)
    }

    private static func describe(_ error: any Error) -> String {
        (error as? DatabaseError)?.message ?? String(describing: error)
    }
}

extension SQLValue {
    fileprivate var textValue: String? {
        if case .text(let text) = self { return text }
        return nil
    }
}
