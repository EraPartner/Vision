import CryptoKit
import Foundation
import Synchronization
import VisionNativeCore

#if canImport(os)
import os
#endif

/// `maintenanceRuns` of `routes/admin.ts`: when this backend process last ran VACUUM
/// (the whole file) and ANALYZE (per table). SQLite records neither, so the stats route
/// reports this process's own bookkeeping, null before the first run.
public final class AdminMaintenanceRuns: Sendable {
    /// The instant's `toISOString()` text, as the route stores `new Date().toISOString()`.
    private let vacuumedAt: Mutex<String?> = Mutex(nil)
    private let analyzedAt: Mutex<[String: String]> = Mutex([:])

    /// The vacuum route's record of a finished run.
    public func vacuumFinished(at instant: String, tables: [String]) {
        vacuumedAt.withLock { $0 = instant }
        analyzedAt.withLock { state in
            for table in tables { state[table] = instant }
        }
    }

    public func lastVacuum() -> String? { vacuumedAt.withLock { $0 } }
    public func lastAnalyze(of table: String) -> String? {
        analyzedAt.withLock { $0[table] }
    }
}

/// A `ColumnMeta` of `services/dbEditor.ts`: one column of `pragma_table_xinfo`, as the
/// editor's own bookkeeping keeps it (the UI's PostgreSQL type names included).
struct AdminColumnMeta: Sendable, Equatable {
    let name: String
    let dataType: String
    let udtName: String
    let nullable: Bool
    var hasDefault: Bool
    let generated: Bool
    let writable: Bool

    /// The column as the editor's screen holds it.
    var screenValue: OpenAPI.DbEditorColumn {
        OpenAPI.DbEditorColumn(
            name: name, dataType: dataType, udtName: udtName, nullable: nullable, hasDefault: hasDefault,
            generated: generated, writable: writable)
    }
}

/// How a column's values are stored, from its declared SQLite type (`storageOf`).
struct AdminColumnStorage: Sendable, Equatable {
    enum Kind: String, Sendable {
        case integer, bigint, real, decimal, text, boolean, timestamptz, date
        case jsonb, json, array, uuid, other
    }

    var kind: Kind
    /// `DECIMAL_TEXT(p,s)`'s precision and scale; nil for an unconstrained DECIMAL_TEXT.
    var precision: Int?
    var scale: Int?
    /// The declared type as the catalog spells it.
    var declared: String
}

/// One table's introspected metadata (`TableInfo`): the editor's meta plus the storage
/// kinds the coercion and SQL building read.
struct AdminTableInfo: Sendable {
    let table: String
    let columns: [AdminColumnMeta]
    let primaryKey: [String]
    let storage: [String: AdminColumnStorage]
    /// The `vision_sequences` name behind each column whose default is `nextval('...')`.
    let sequences: [String: String]

    /// The meta as the editor's screen holds it.
    var screenValue: OpenAPI.DbEditorTableSchema {
        OpenAPI.DbEditorTableSchema(table: table, columns: columns.map(\.screenValue), primaryKey: primaryKey)
    }
}

/// A `Change` of `applyMutations`: one staged row edit with its optimistic-concurrency
/// token. The maps stay in JavaScript order, so the built SQL's column order matches.
struct AdminChange: Sendable {
    enum Operation: String, Sendable {
        case insert, update, delete
    }

    var op: WireValue
    var values: WireObject?
    var set: WireObject?
    var pk: WireObject?
    var xmin: WireValue?

    var operation: Operation? { op.stringValue.flatMap(Operation.init(rawValue:)) }
}

extension AdminChange {
    init(_ change: TableChange) {
        switch change {
        case .insert(let values):
            self.init(op: .string(Operation.insert.rawValue), values: Self.object(values))
        case .update(let pk, let xmin, let set):
            self.init(
                op: .string(Operation.update.rawValue), set: Self.object(set), pk: Self.object(pk),
                xmin: xmin.map(WireValue.init))
        case .delete(let pk, let xmin):
            self.init(op: .string(Operation.delete.rawValue), pk: Self.object(pk), xmin: xmin.map(WireValue.init))
        }
    }

    private static func object(_ values: [String: JSONValue]) -> WireObject {
        WireObject(values.sorted { $0.key < $1.key }.map { ($0.key, WireValue($0.value)) })
    }
}

/// A committed change of the data editor, for its log line: no table records these edits
/// (ADR-231).
struct AdminCommittedChange: Sendable, Equatable {
    let table: String
    let operation: AdminChange.Operation
    /// The primary key, for example `id=42`.
    let key: String
    /// Whether the key holds text, which can be the user's own words.
    let keyIsText: Bool

    #if canImport(os)
    private static let logger = Logger(subsystem: "com.vaultvoyager.vision-native", category: "data-editor")
    #endif

    /// The unified log, at a level that macOS keeps on disk.
    static func writeToSystemLog(_ change: AdminCommittedChange) {
        #if canImport(os)
        let (table, operation, key) = (change.table, change.operation.rawValue, change.key)
        if change.keyIsText {
            logger.notice(
                "db-editor mutation committed: \(operation, privacy: .public) \(table, privacy: .public) \(key, privacy: .private)")
        } else {
            logger.notice(
                "db-editor mutation committed: \(operation, privacy: .public) \(table, privacy: .public) \(key, privacy: .public)")
        }
        #endif
    }
}

/// `routes/admin.ts`'s database-maintenance routes and `services/dbEditor.ts`'s editor:
/// the stats and VACUUM of the maintenance page, and the schema, browse and mutate of the
/// JetBrains-style data editor (ADR-101). Identifiers resolve against SQLite's catalog
/// before they reach SQL text, reads accept only the structured parameterized `filters[]`
/// (the raw-WHERE escape hatch answers a 400), and writes run in one transaction with the
/// row's `__xmin` version compared against the token the client loaded.
///
/// The TS caches `listUserTables`/`getTableInfo` for 60 s; they are not ported, because
/// a schema migration restarts the process either way and every call here reads the live
/// catalog, so the injection allowlist is only ever fresher.
enum AdminDatabaseArea {
    /// `INTERNAL_TABLES`: the bigint sequences' state stays out of the editor.
    static let internalTables: Set<String> = ["vision_sequences"]

    /// `DERIVED_TABLES`: the former materialized views, browsable and read-only. The Swift backend
    /// neither fills nor reads them (ADR-297).
    static let derivedTables: Set<String> = ["mv_monthly_summary", "mv_category_totals"]

    /// The TS editor's user_settings domain guard (its table and setting key).
    static let settingsTables: Set<String> = ["user_settings"]
    static let transferSettingKey = "includeTransfers"

    /// The table `mapDbError`'s 55P03 wording names.
    static let accountTables: Set<String> = ["accounts"]

    /// `MATVIEW_BASE_TABLES`: the dashboard totals follow an edit of these. The answer still says
    /// so; the totals are read from the ledger and need no refresh (ADR-297).
    static let matviewBaseTables: Set<String> = ["transactions", "recipients", "categories"]

    /// `FILTER_OPS`.
    static let filterOps: Set<String> = [
        "eq", "ne", "lt", "lte", "gt", "gte", "contains", "startsWith", "isnull", "notnull",
    ]

    /// `String(opts.dir).toLowerCase() === "desc"`.

    /// The null-presence and LIKE operators of `buildFilterFragment`'s branches.
    static let nullFilterOps: Set<String> = ["isnull"]
    static let notNullFilterOps: Set<String> = ["notnull"]
    static let likeFilterOps: Set<String> = ["contains", "startsWith"]
    static let containsFilterOps: Set<String> = ["contains"]

    static let defaultPageSize = 100
    static let maxPageSize = 500

    /// The vacuum route's per-process bookkeeping and the dbstat probe's cached answer.
    public final class State: Sendable {
        let runs = AdminMaintenanceRuns()
        /// Whether this SQLite build has the dbstat virtual table (nil: not probed yet).
        let hasDbstat: Mutex<Bool?> = Mutex(nil)
    }

    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, state: State
    ) {
        backend.serve(OpenAPIOperations.AdminDatabaseStats.self) { _ in
            let path = await database.filePath
            return try await database.run { session in
                try stats(session, path: path, state: state)
            }
        }
        backend.serve(OpenAPIOperations.AdminDatabaseVacuum.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .object(WireObject())
            try AdminVacuumBody.validate(body)
            let table = AdminVacuumBody.table(body)
            return try await database.run { session in
                try vacuum(session, table: table, state: state)
            }
        }
        backend.serve(OpenAPIOperations.AdminGetTableSchema.self) { request in
            let table = try requireTable(request)
            return try await database.run { session in
                Answer(try tableInfo(session, table).screenValue)
            }
        }
        backend.serve(OpenAPIOperations.AdminGetTableRows.self) { request in
            let table = try requireTable(request)
            return try await database.run { session in
                try readRows(session, table: table, rowsQuery(request))
            }
        }
        backend.serve(OpenAPIOperations.AdminMutateTableRows.self) { request in
            let table = try requireTable(request)
            let body = try RequestBody.parseWire(request.body) ?? .object(WireObject())
            let (changes, dryRun) = try AdminMutateBody.parse(body)
            return try await database.run { session in
                try applyMutations(
                    session, table: table, changes: changes, dryRun: dryRun)
            }
        }
    }

    /// `tableParamsSchema`: a table path segment is always a non-empty string, so the
    /// schema's own `min(1)` never fails; an empty segment does not match the route and
    /// stays with the fallback, as Express answers its own 404.
    static func requireTable(_ request: InProcessRequest) throws -> String {
        guard let table = request.pathParameters["table"], !table.isEmpty else {
            throw BackendHTTPError.validation(
                "table: Too small: expected string to have >=1 characters")
        }
        return table
    }

    // MARK: - Identifier safety

    /// `quoteIdent`.
    static func quoteIdent(_ name: String) -> String {
        "\"\(name.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    /// `resolveIdent`: the catalog's own copy of a caller-supplied name, or nil when the
    /// catalog holds no exact case-sensitive match. Every identifier that reaches SQL text
    /// goes through here first.
    static func resolveIdent(_ name: String, _ allowed: some Sequence<String>) -> String? {
        guard !name.isEmpty else { return nil }
        for candidate in allowed where candidate == name { return candidate }
        return nil
    }

    /// `clampInt`: `Number.parseInt` with NaN falling back, clamped to the bounds.
    static func clampInt(_ value: String?, fallback: Int, min: Int, max: Int) -> Int {
        guard let value else { return fallback }
        guard let n = IntegralDouble.parse(value), n.isFinite, n.rounded(.towardZero) == n else {
            return fallback
        }
        // Clamp in Double first: `Int(1e20)` traps and would end the app (Astra report 10 #5).
        if n <= Double(min) { return min }
        if n >= Double(max) { return max }
        return Int(n)
    }

    /// `listUserTables`: the main schema's ordinary tables, without SQLite's own and the
    /// sequence table.
    static func listUserTables(_ session: BackendSession) throws -> [String] {
        let rows = try session.rows(
            """
            SELECT name FROM pragma_table_list
             WHERE schema = 'main' AND type = 'table' AND name NOT LIKE 'sqlite_%'
             ORDER BY name
            """)
        return try rows.compactMap { try $0.text("name") }.filter { !internalTables.contains($0) }
    }

    /// `resolveEditableTable`: the catalog's copy, or the route's 404.
    static func resolveEditableTable(_ session: BackendSession, _ table: String) throws -> String {
        guard let resolved = resolveIdent(table, try listUserTables(session)) else {
            throw BackendHTTPError.notFound("Unknown table: \(table)")
        }
        return resolved
    }

    // MARK: - Introspection

    /// `DECIMAL_TYPE`.
    static func decimalTypeParts(_ declared: String) -> (precision: Int?, scale: Int?)? {
        let trimmed = declared.trimmingCharacters(in: .whitespaces).uppercased()
        guard trimmed.hasPrefix("DECIMAL_TEXT") else { return nil }
        var rest = trimmed.dropFirst("DECIMAL_TEXT".count).trimmingCharacters(in: .whitespaces)
        guard rest.hasPrefix("("), rest.hasSuffix(")") else { return (nil, nil) }
        rest = String(rest.dropFirst().dropLast())
        let parts = rest.split(separator: ",", maxSplits: 1).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let precisionText = parts.first, let precision = Int(precisionText) else { return nil }
        let scale = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
        return (precision, scale)
    }

    /// The declared types whose single primary key aliases the rowid.
    static let rowidAliasTypes: Set<String> = ["INTEGER"]

    /// `storageOf`'s `simple` table: the declared types with a plain storage kind.
    static let simpleKinds: [String: AdminColumnStorage.Kind] = [
        "INTEGER": .integer, "INT": .integer, "SMALLINT": .integer,
        "BIGINT": .bigint,
        "REAL": .real, "DOUBLE PRECISION": .real,
        "TEXT": .text, "": .text,
        "BOOLEAN": .boolean,
        "TIMESTAMPTZ_TEXT": .timestamptz,
        "DATE_TEXT": .date,
        "JSONB_TEXT": .jsonb,
        "JSON_TEXT": .json,
        "TEXT_ARRAY": .array,
        "UUID_TEXT": .uuid,
    ]

    /// `storageOf`: the storage kind of a declared column type.
    static func storageOf(_ declared: String) -> AdminColumnStorage {
        if let decimal = decimalTypeParts(declared) {
            return AdminColumnStorage(
                kind: .decimal, precision: decimal.precision, scale: decimal.scale, declared: declared)
        }
        let t = declared.trimmingCharacters(in: .whitespaces).uppercased()
        return AdminColumnStorage(
            kind: Self.simpleKinds[t] ?? .other, precision: nil, scale: nil, declared: declared)
    }

    /// `PG_TYPE_NAMES`: PostgreSQL's information_schema pair for a storage kind.
    static func pgTypeNames(_ kind: AdminColumnStorage.Kind) -> (String, String)? {
        switch kind {
        case .integer: return ("integer", "int4")
        case .bigint: return ("bigint", "int8")
        case .real: return ("double precision", "float8")
        case .decimal: return ("numeric", "numeric")
        case .text: return ("text", "text")
        case .boolean: return ("boolean", "bool")
        case .timestamptz: return ("timestamp with time zone", "timestamptz")
        case .date: return ("date", "date")
        case .jsonb: return ("jsonb", "jsonb")
        case .json: return ("json", "json")
        case .array: return ("ARRAY", "_text")
        case .uuid: return ("uuid", "uuid")
        case .other: return nil
        }
    }

    /// `getTableInfo`: the table's columns from `pragma_table_xinfo`, without the hidden
    /// virtual-table bookkeeping columns, with the primary key in the catalog's order.
    static func tableInfo(_ session: BackendSession, _ table: String) throws -> AdminTableInfo {
        let safeTable = try resolveEditableTable(session, table)
        let rows = try session.rows(
            """
            SELECT cid, name, type, "notnull", dflt_value, pk, hidden
              FROM pragma_table_xinfo(?)
             WHERE hidden <> 1
             ORDER BY cid
            """,
            [.text(safeTable)])
        var pkRows: [(pk: Int64, name: String, type: String)] = []
        var storage: [String: AdminColumnStorage] = [:]
        var sequences: [String: String] = [:]
        var columns: [AdminColumnMeta] = []
        var rowidAlias: String?
        for row in rows {
            let pk = try row.int64("pk")
            let name = try row.text("name")
            let type = try row.text("type")
            if pk > 0 { pkRows.append((pk, name, type)) }
            let store = storageOf(type)
            storage[name] = store
            sequences[name] = try row.optionalText("dflt_value").flatMap(sequenceName)
            let hidden = try row.int64("hidden")
            let generated = hidden == 2 || hidden == 3
            let names: (String, String)
            if let pg = pgTypeNames(store.kind) {
                names = pg
            } else {
                let lowered = type.trimmingCharacters(in: .whitespaces).lowercased()
                names = (lowered.isEmpty ? "text" : lowered, lowered.isEmpty ? "text" : lowered)
            }
            columns.append(
                AdminColumnMeta(
                    name: name, dataType: names.0, udtName: names.1,
                    nullable: (try row.int64("notnull")) == 0 && pk == 0,
                    hasDefault: (try row.value("dflt_value")) != .null,
                    generated: generated, writable: !generated))
        }
        pkRows.sort { $0.pk < $1.pk }
        // An INTEGER PRIMARY KEY aliases the rowid: SQLite assigns it on insert, as a
        // serial default did.
        if pkRows.count == 1,
            rowidAliasTypes.contains(pkRows[0].type.trimmingCharacters(in: .whitespaces).uppercased())
        {
            rowidAlias = pkRows[0].name
        }
        if let alias = rowidAlias {
            for index in columns.indices where columns[index].name == alias {
                columns[index].hasDefault = true
            }
        }
        return AdminTableInfo(
            table: safeTable, columns: columns, primaryKey: pkRows.map(\.name), storage: storage,
            sequences: sequences)
    }

    /// The sequence a `nextval('name')` column default draws from.
    static func sequenceName(_ defaultSQL: String) -> String? {
        let (prefix, suffix) = ("nextval('", "')")
        guard defaultSQL.hasPrefix(prefix), defaultSQL.hasSuffix(suffix) else { return nil }
        return String(defaultSQL.dropFirst(prefix.count).dropLast(suffix.count))
    }

    // MARK: - Value coercion

    /// `PG_INPUT_TYPE`: PostgreSQL's name of a storage kind's type, for input errors.
    static func pgInputType(_ kind: AdminColumnStorage.Kind) -> String {
        switch kind {
        case .integer: return "integer"
        case .bigint: return "bigint"
        case .real: return "double precision"
        case .decimal: return "numeric"
        case .text: return "text"
        case .boolean: return "boolean"
        case .timestamptz: return "timestamp with time zone"
        case .date: return "date"
        case .jsonb, .json: return "json"
        case .array: return "text[]"
        case .uuid: return "uuid"
        case .other: return "text"
        }
    }

    /// `inputText`: the text node-postgres sent to PostgreSQL's input functions.
    static func inputText(_ value: WireValue) -> String {
        switch value {
        case .string(let text): return text
        case .number, .bool: return value.wireString
        case .array, .object: return value.jsonText
        case .null: return "null"
        }
    }

    /// `invalidInput`: the 22P02 PostgreSQL raised for text its input function could not
    /// read.
    static func invalidInput(
        _ kind: AdminColumnStorage.Kind, _ value: WireValue
    ) -> BackendHTTPError {
        let prefix = kind == .array
            ? "malformed array literal" : "invalid input syntax for type \(pgInputType(kind))"
        return BackendHTTPError.validation(
            "Invalid value for column type: \(prefix): \"\(inputText(value))\"")
    }

    /// `outOfRange`.
    static func outOfRange(
        _ kind: AdminColumnStorage.Kind, _ value: WireValue
    ) -> BackendHTTPError {
        BackendHTTPError.validation(
            "Invalid value for column type: value \"\(inputText(value))\" is out of range for type "
                + pgInputType(kind))
    }

    /// `INTEGER_TEXT`.
    static func isIntegerText(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return false }
        let digits = signMarks.contains(first) ? trimmed.dropFirst() : trimmed[...]
        return !digits.isEmpty && digits.allSatisfy(\.isNumber)
    }

    /// The signs `INTEGER_TEXT` accepts before the digits.
    static let signMarks: Set<Character> = ["+", "-"]

    /// `TRUE_WORDS` and `FALSE_WORDS`.
    static let trueWords: Set<String> = ["t", "tr", "tru", "true", "y", "ye", "yes", "on", "1"]
    static let falseWords: Set<String> = ["f", "fa", "fal", "fals", "false", "n", "no", "of", "off", "0"]

    /// `DATE_PREFIX`: PostgreSQL's date input reads the calendar day and ignores a time.
    static func datePrefix(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = Array(trimmed.utf8)
        func digit(_ index: Int) -> Bool {
            index < bytes.count && bytes[index] >= 48 && bytes[index] <= 57
        }
        guard bytes.count >= 10,
            digit(0), digit(1), digit(2), digit(3), bytes[4] == 45,
            digit(5), digit(6), bytes[7] == 45, digit(8), digit(9),
            bytes.count == 10 || bytes[10] == UInt8(ascii: "T") || bytes[10] == UInt8(ascii: " ")
        else { return nil }
        return String(trimmed.prefix(10))
    }

    /// `coerceInteger`: the kind's range check, then the driver's number form.
    static func coerceInteger(_ value: WireValue, _ kind: AdminColumnStorage.Kind) throws -> WireValue {
        .number(Double(try integerValue(value, kind)))
    }

    /// `coerceInteger`'s exact value: a bigint past 2^53 stays the integer the caller wrote, as
    /// the TypeScript keeps a `bigint` (Astra report 10 #2). Binding the `Double` form rounded
    /// 9007199254740993 to ...992, so a delete or update could hit the neighbouring row.
    static func integerValue(_ value: WireValue, _ kind: AdminColumnStorage.Kind) throws -> Int64 {
        var n = Int64(0)
        switch value {
        case .number(let number):
            guard number.isFinite, number.rounded(.towardZero) == number else {
                throw invalidInput(kind, value)
            }
            guard let exact = Int64(exactly: number) else { throw outOfRange(kind, value) }
            n = exact
        case .string(let text):
            guard isIntegerText(text),
                let parsed = Int64(text.trimmingCharacters(in: .whitespacesAndNewlines))
            else {
                throw invalidInput(kind, value)
            }
            n = parsed
        case .null, .bool, .array, .object:
            throw invalidInput(kind, value)
        }
        let bounds: (Int64, Int64) =
            kind == .integer
            ? (Int64(Int32.min), Int64(Int32.max)) : (Int64.min, Int64.max)
        if n < bounds.0 || n > bounds.1 { throw outOfRange(kind, value) }
        return n
    }

    /// `coerceValue` then `toSqlParam`: an integer column binds the exact `Int64`.
    static func boundValue(_ value: WireValue, _ storage: AdminColumnStorage?) throws -> SQLValue {
        if value == .null { return .null }
        switch storage?.kind {
        case .integer?, .bigint?:
            return .integer(try integerValue(value, storage?.kind ?? .bigint))
        default:  // lint:allow switch-default every other kind goes through coerceValue
            return try bound(try coerceValue(value, storage))
        }
    }

    /// `coerceBoolean`.
    static func coerceBoolean(_ value: WireValue) throws -> WireValue {
        switch value {
        case .bool(let flag): return .number(flag ? 1 : 0)
        case .number(let number):
            if number == 1 || number == 0 { return .number(number) }
            throw invalidInput(.boolean, value)
        case .string(let text):
            let word = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trueWords.contains(word) { return .number(1) }
            if falseWords.contains(word) { return .number(0) }
            throw invalidInput(.boolean, value)
        case .null, .array, .object:
            throw invalidInput(.boolean, value)
        }
    }

    /// `coerceUuid`.
    static func coerceUuid(_ value: WireValue) throws -> WireValue {
        let text: String
        if case .string(let raw) = value {
            text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            text = ""
        }
        var hex = text
        if hex.hasPrefix("{"), hex.hasSuffix("}") { hex = String(hex.dropFirst().dropLast()) }
        hex = hex.replacingOccurrences(of: "-", with: "")
        let isHex = hex.count == 32 && hex.utf8.allSatisfy { byte in
            (byte >= 48 && byte <= 57) || (byte >= 97 && byte <= 102) || (byte >= 65 && byte <= 70)
        }
        guard isHex else { throw invalidInput(.uuid, value) }
        let lowered = hex.lowercased()
        let formatted =
            "\(lowered.prefix(8))-\(lowered.dropFirst(8).prefix(4))-\(lowered.dropFirst(12).prefix(4))"
            + "-\(lowered.dropFirst(16).prefix(4))-\(lowered.dropFirst(20))"
        return .string(formatted)
    }

    /// `coerceArray`.
    static func coerceArray(_ value: WireValue) throws -> WireValue {
        var parsed = value
        if case .string(let text) = value {
            guard let array = WireValue.parse(text) else { throw invalidInput(.array, value) }
            parsed = array
        }
        guard case .array = parsed else { throw invalidInput(.array, value) }
        return parsed
    }

    /// `coerceValue`: the value as the column's storage holds it, as PostgreSQL's input
    /// function for the column type read node-postgres's text. Types written through a
    /// SQL storage function only get their text here; the function validates and
    /// canonicalizes.
    static func coerceValue(_ value: WireValue, _ storage: AdminColumnStorage?) throws -> WireValue {
        if value == .null { return .null }
        let kind = storage?.kind ?? .other
        switch kind {
        case .integer, .bigint:
            return try coerceInteger(value, kind)
        case .real:
            let n: Double
            switch value {
            case .number(let number): n = number
            case .string(let text):
                guard !text.trimmingCharacters(in: .whitespaces).isEmpty else {
                    throw invalidInput(kind, value)
                }
                n = NumberText.fromString(text)
            case .null, .bool, .array, .object:
                throw invalidInput(kind, value)
            }
            guard n.isFinite else { throw invalidInput(kind, value) }
            return .number(n)
        case .boolean:
            return try coerceBoolean(value)
        case .uuid:
            return try coerceUuid(value)
        case .array:
            return try coerceArray(value)
        case .date:
            return .string(datePrefix(inputText(value)) ?? inputText(value))
        case .timestamptz:
            return .string(inputText(value))
        case .decimal, .jsonb, .json, .text, .other:
            return .string(inputText(value))
        }
    }

    /// `storagePlaceholder`: the storage function that validates and canonicalizes the
    /// value, so the column's CHECK passes.
    static func storagePlaceholder(
        _ placeholder: String, _ storage: AdminColumnStorage?
    ) -> String {
        switch storage?.kind {
        case .decimal:
            if storage?.precision == nil { return "vision_numeric(\(placeholder))" }
            return "vision_numeric(\(placeholder), \(storage?.precision ?? 0), \(storage?.scale ?? 0))"
        case .jsonb:
            return "vision_jsonb(\(placeholder))"
        case .timestamptz:
            return "vision_ts(\(placeholder))"
        case .date:
            return "ts_date(\(placeholder))"
        case nil, .integer?, .bigint?, .real?, .text?, .boolean?, .json?, .array?, .uuid?, .other?:
            return placeholder
        }
    }

    /// A coerced value bound as `toSqlParam` binds it.
    static func bound(_ value: WireValue) throws -> SQLValue {
        switch value {
        case .null: return .null
        case .bool(let flag): return .integer(flag ? 1 : 0)
        case .number(let number): return try SQLArguments.loose(.number(number))
        case .string(let text): return .text(text)
        case .array, .object: return .text(value.jsonText)
        }
    }
}

// MARK: - Reads

extension AdminDatabaseArea {
    /// `rowVersionSql`: every stored value in its exact SQL literal form, so the text
    /// changes whenever any value does. A double is written as SQLite 3.53's `quote()` writes
    /// it, not as the system SQLite does.
    static func rowVersionSql(_ columns: [AdminColumnMeta]) -> String {
        columns.map {
            let col = quoteIdent($0.name)
            return "CASE typeof(\(col)) WHEN 'real' THEN vision_real_literal(\(col)) ELSE quote(\(col)) END"
        }.joined(separator: " || ',' || ")
    }

    /// `rowVersionToken`: a sha256 digest of the row-version text, as `__xmin` goes out.
    static func rowVersionToken(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return String(FixedText.hex(digest).prefix(32))
    }

    /// `filterText`: a filter value for LIKE patterns.
    static func filterText(_ value: WireValue) -> String {
        switch value {
        case .string(let text): return text
        case .array, .object: return value.jsonText
        case .null, .bool, .number: return value.wireString
        }
    }

    /// `columnText`: the column as text, the way PostgreSQL's `col::text` matched it.
    static func columnText(_ col: String, _ storage: AdminColumnStorage?) -> String {
        if storage?.kind == .boolean {
            return "(CASE \(col) WHEN 1 THEN 'true' WHEN 0 THEN 'false' END)"
        }
        // A REAL column's text as SQLite 3.53 renders it, not as the system SQLite does.
        if storage?.kind == .real { return "vision_real_text(\(col))" }
        return "CAST(\(col) AS TEXT)"
    }

    /// One decoded filter clause of the browse UI.
    struct AdminFilter: Sendable {
        var column: String
        var op: String?
        var value: WireValue?
    }

    /// `dbFiltersSchema` through `parseInput(…, { prefix: "Invalid filters parameter" })`:
    /// the JSON array of structured clauses, or the route's 400 with the engine's
    /// parse error's message (`JSON.parse` of the raw parameter).
    static func parseFilters(_ raw: String) throws -> [AdminFilter] {
        switch WireJSON.parse(raw) {
        case .failure(let failure):
            throw BackendHTTPError.validation("Invalid filters parameter: \(failure.message)")
        case .success(let parsed):
            guard case .array(let items)? = parsed else {
                throw BackendHTTPError.validation(
                    "Invalid filters parameter: filters must be an array")
            }
            var filters: [AdminFilter] = []
            for (index, item) in items.enumerated() {
                guard case .object(let object) = item else {
                    throw BackendHTTPError.validation(
                        "Invalid filters parameter: filters must be an array")
                }
                guard let column = object["column"]?.stringValue else {
                    throw BackendHTTPError.validation(
                        "Invalid filters parameter: \(index).column: Invalid input: expected string, received "
                            + (object["column"]?.validationTypeName ?? "undefined"))
                }
                filters.append(
                    AdminFilter(
                        column: column, op: object["op"]?.stringValue,
                        value: object.has("value") ? object["value"] : nil))
            }
            return filters
        }
    }

    /// `buildFilterFragment`.
    static func buildFilterFragment(
        _ filter: AdminFilter, into arguments: inout [SQLValue], columnNames: Set<String>,
        storage: [String: AdminColumnStorage]
    ) throws -> String {
        guard let column = resolveIdent(filter.column, columnNames) else {
            throw BackendHTTPError.validation("Unknown filter column: \(filter.column)")
        }
        let op = filter.op ?? "eq"
        guard filterOps.contains(op) else {
            throw BackendHTTPError.validation("Unknown filter operator: \(op)")
        }
        let col = quoteIdent(column)
        let store = storage[column]
        if nullFilterOps.contains(op) { return "\(col) IS NULL" }
        if notNullFilterOps.contains(op) { return "\(col) IS NOT NULL" }
        if likeFilterOps.contains(op) {
            let text = SQLText.likeLiteral(filterText(filter.value ?? .null))
            arguments.append(.text(containsFilterOps.contains(op) ? "%\(text)%" : "\(text)%"))
            return "ilike(\(columnText(col, store)), ?)"
        }
        arguments.append(try boundValue(filter.value ?? .null, store))
        let decimalComparisons: [String: String] = [
            "eq": "dec_eq", "ne": "dec_ne", "lt": "dec_lt", "lte": "dec_le", "gt": "dec_gt",
            "gte": "dec_ge",
        ]
        let sqlComparisons: [String: String] = [
            "eq": "=", "ne": "<>", "lt": "<", "lte": "<=", "gt": ">", "gte": ">=",
        ]
        if store?.kind == .decimal {
            return "\(decimalComparisons[op] ?? "dec_eq")(\(col), ?)"
        }
        return "\(col) \(sqlComparisons[op] ?? "=") \(storagePlaceholder("?", store))"
    }

    /// One column the rows are ordered and the cursor advances on (`CursorColumn`).
    struct CursorColumn: Sendable {
        /// The SQL the rows are ordered by.
        var expression: String
        /// The SQL the cursor's value is projected from.
        var value: String
        /// Wraps a bound cursor value so it compares like `expression` (`dec_key`).
        var decimal: Bool
        var contextKey: String
        var rowid: Bool
        var valueKey: String
    }

    static func cursorColumnFor(_ column: String, _ storage: AdminColumnStorage?) -> CursorColumn {
        let col = quoteIdent(column)
        let decimal = storage?.kind == .decimal
        return CursorColumn(
            expression: decimal ? "dec_key(\(col))" : col, value: col, decimal: decimal,
            contextKey: column, rowid: false, valueKey: "")
    }

    /// The `filters` digest of the cursor context: sha256 of `JSON.stringify(filters)`.
    static func filtersDigest(_ filters: [AdminFilter]) -> String {
        let items: [WireValue] = filters.map { filter in
            var object = WireObject()
            object["column"] = .string(filter.column)
            if let op = filter.op { object["op"] = .string(op) }
            if let value = filter.value { object["value"] = value }
            return .object(object)
        }
        let digest = SHA256.hash(data: Data(WireValue.array(items).jsonText.utf8))
        return FixedText.hex(digest)
    }

    /// The cursor's JSON text, in the object literal's key order (`{...cursorContext,
    /// values}` of the route's `Buffer.from(JSON.stringify(…))`).
    static func cursorText(
        table: String, orderColumns: [String], dir: String, filtersDigest: String,
        values: [String?]
    ) -> String {
        let order = orderColumns.map { WireValue.string($0).jsonText }.joined(separator: ",")
        let valueTexts = values.map { value in
            value.map { WireValue.string($0).jsonText } ?? "null"
        }
        return
            "{\"v\":2,\"table\":\(WireValue.string(table).jsonText),\"orderColumns\":[\(order)],\"dir\":\(WireValue.string(dir).jsonText),"
            + "\"filters\":\"\(filtersDigest)\",\"values\":[\(valueTexts.joined(separator: ","))]}"
    }

    /// `Buffer.toString("base64url")` and back.
    static func base64URLEncode(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    static func base64URLDecode(_ text: String) -> Data? {
        var base64 =
            text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64 += "=" }
        return Data(base64Encoded: base64)
    }

    /// One page of a table's rows as the caller asks for it.
    struct RowsQuery: Sendable {
        var limit = defaultPageSize
        var cursor: String?
        /// The column to sort by; the primary key breaks the ties.
        var orderBy: String?
        var descending = false
        var filters: [AdminFilter] = []
        /// The rows route got its former `where` parameter, which is refused after the filters.
        var hasRawWhere = false
    }

    /// The page the rows route's parameters ask for.
    static func rowsQuery(_ request: InProcessRequest) throws -> RowsQuery {
        let rawWhere = request.query("where") ?? ""
        return RowsQuery(
            limit: clampInt(request.query("limit"), fallback: defaultPageSize, min: 1, max: maxPageSize),
            cursor: request.query("cursor"),
            orderBy: request.query("orderBy").flatMap { $0.isEmpty ? nil : $0 },
            descending: (request.query("dir") ?? "").lowercased() == "desc",  // lint:allow string-literal-compare the sort parameter's own word
            filters: try request.query("filters").map { try parseFilters($0) } ?? [],
            hasRawWhere: !rawWhere.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// `readRows`: one page of rows on the session's serialized connection, with the
    /// structured filters, the sort, and the opaque cursor the screen before produced. TS
    /// reads on a `PRAGMA query_only` snapshot connection; the actor's serialized session is
    /// that snapshot — no other statement interleaves.
    static func readRows(
        _ session: BackendSession, table: String, _ query: RowsQuery
    ) throws -> Answer<OpenAPI.DbEditorRows> {
        let info = try tableInfo(session, table)
        let safeTable = info.table
        let columns = info.columns
        let primaryKey = info.primaryKey
        let columnNames = Set(columns.map(\.name))

        let limit = min(max(query.limit, 1), maxPageSize)
        var arguments: [SQLValue] = []
        var whereParts: [String] = []

        for filter in query.filters {
            whereParts.append(
                try buildFilterFragment(
                    filter, into: &arguments, columnNames: columnNames, storage: info.storage))
        }
        // The 400 that closed the escape hatch of ADR-101.
        guard !query.hasRawWhere else {
            throw BackendHTTPError.validation(
                "The raw WHERE parameter has been removed. Use the structured filters[] parameter instead.")
        }

        let dir = query.descending ? "DESC" : "ASC"
        var orderColumns: [String] = []
        if let orderBy = query.orderBy {
            guard let orderCol = resolveIdent(orderBy, columnNames) else {
                throw BackendHTTPError.validation("Unknown sort column: \(orderBy)")
            }
            orderColumns.append(orderCol)
        }
        for pk in primaryKey where !orderColumns.contains(pk) { orderColumns.append(pk) }
        var cursorColumns = orderColumns.map { cursorColumnFor($0, info.storage[$0]) }
        if primaryKey.isEmpty {
            // A table without a primary key still has its rowid, a unique tiebreak.
            cursorColumns.append(
                CursorColumn(
                    expression: "rowid", value: "rowid", decimal: false,
                    contextKey: "__system_rowid", rowid: true, valueKey: ""))
        }
        var reservedAliases = columnNames
        for index in cursorColumns.indices {
            let base = "__vision_cursor_value_\(index + 1)"
            var alias = base
            var suffix = 2
            while reservedAliases.contains(alias) {
                alias = "\(base)_\(suffix)"
                suffix += 1
            }
            cursorColumns[index].valueKey = alias
            reservedAliases.insert(alias)
        }
        let orderSql =
            "ORDER BY "
            + cursorColumns.map { "\($0.expression) \(dir) NULLS LAST" }.joined(separator: ", ")

        let digest = filtersDigest(query.filters)
        if let cursor = query.cursor {
            let decoded: WireValue
            guard let data = base64URLDecode(cursor), let parsed = WireValue.parse(data) else {
                throw BackendHTTPError.validation("Invalid pagination cursor")
            }
            decoded = parsed
            // A non-object payload (e.g. `null`) is mismatched like any other bad cursor.
            guard case .object(let payload) = decoded else {
                throw BackendHTTPError.validation(
                    "Pagination cursor does not match the current table, sort, or filters")
            }
            let cursorContextOrder = cursorColumns.map(\.contextKey)
            var rawValues: [WireValue] = []
            if case .array(let values)? = payload["values"] { rawValues = values }
            guard (payload["v"]?.numberValue) == 2,
                payload["table"]?.stringValue == safeTable,
                payload["dir"]?.stringValue == dir,
                payload["filters"]?.stringValue == digest,
                payload["orderColumns"]?.arrayValue == cursorContextOrder.map(WireValue.string),
                rawValues.count == cursorColumns.count,
                rawValues.allSatisfy({ $0 == .null || $0.stringValue != nil })
            else {
                throw BackendHTTPError.validation(
                    "Pagination cursor does not match the current table, sort, or filters")
            }
            let ascending = dir != "DESC"
            var branches: [String] = []
            for (index, column) in cursorColumns.enumerated() {
                var prefix: [String] = []
                for (prior, priorColumn) in cursorColumns[0..<index].enumerated() {
                    // A NULL boundary binds NULL: as empty text it matched no row, so the page
                    // after a NULL sort value came back empty (Astra report 10 #9).
                    arguments.append(rawValues[prior].stringValue.map { SQLValue.text($0) } ?? .null)
                    let boundSql = priorColumn.decimal ? "dec_key(?)" : "?"
                    prefix.append(
                        priorColumn.rowid
                            ? "\(priorColumn.expression) = \(boundSql)"
                            : "\(priorColumn.expression) IS NOT DISTINCT FROM \(boundSql)")
                }
                guard let text = rawValues[index].stringValue else { continue }
                arguments.append(.text(text))
                let boundSql = column.decimal ? "dec_key(?)" : "?"
                let comparison = column.rowid
                    ? "\(column.expression) \(ascending ? ">" : "<") \(boundSql)"
                    : "(\(column.expression) \(dir == "ASC" ? ">" : "<") \(boundSql) OR \(column.value) IS NULL)"
                branches.append("(\((prefix + [comparison]).joined(separator: " AND ")))")
            }
            if branches.isEmpty { whereParts.append("FALSE") } else {
                whereParts.append("(\(branches.joined(separator: " OR ")))")
            }
        }

        let cursorWhereSql =
            whereParts.isEmpty ? "" : "WHERE \(whereParts.joined(separator: " AND "))"
        let tbl = quoteIdent(safeTable)
        // The row version rides along as the hidden optimistic-concurrency token. Cursor
        // boundaries are the stored text, not the decoded values, which keeps timestamp
        // microseconds and exact decimals and bigints.
        let cursorSelect = cursorColumns
            .map { ", \($0.value) AS \(quoteIdent("\($0.valueKey)::text"))" }.joined()
        let dataSql =
            "SELECT *, \(rowVersionSql(columns)) AS __xmin\(cursorSelect) FROM \(tbl) \(cursorWhereSql) \(orderSql) LIMIT \(limit + 1)"

        let rows: [SQLRow]
        do {
            rows = try session.rows(dataSql, arguments)
        } catch {
            throw mapDbError(error)
        }
        let hasMore = rows.count > limit
        let page = rows.prefix(limit)
        let last = page.last
        let nextCursor: String? =
            hasMore && last != nil
            ? base64URLEncode(
                    cursorText(
                        table: safeTable, orderColumns: cursorColumns.map(\.contextKey),
                        dir: dir, filtersDigest: digest,
                        values: cursorColumns.map { column in
                            last.flatMap { row in
                                // The alias keeps its `::text` hint: SQLRow names columns as
                                // SQLite reports them.
                                (try? row.value("\(column.valueKey)::text")).flatMap { value in
                                    value == .null ? nil : storedText(value)
                                }
                            }
                        }))
            : nil
        let items: [[String: JSONValue]] = try page.map { row in
            var object: [String: JSONValue] = [:]
            for column in columns {
                object[column.name] = try wireValue(row, column.name, info.storage)
            }
            for column in cursorColumns { object[column.valueKey] = nil }
            let version = try row.text("__xmin")
            object["__xmin"] = .string(rowVersionToken(version))
            return object
        }
        // `total` is undefined (the key absent) once a cursor page or a `hasMore` page
        // answers, exactly as the route's `undefined` drops out of the envelope.
        let answer = OpenAPI.DbEditorRows(
            table: safeTable, columns: columns.map(\.screenValue), primaryKey: primaryKey, rows: items,
            total: query.cursor == nil && !hasMore ? items.count : nil, limit: limit,
            hasMore: hasMore, nextCursor: nextCursor)
        return Answer(value: answer, data: try rowsJSON(answer))
    }

    /// The page's JSON form, without `total` where it is unknown. A table may have a column of
    /// that name, so only the page's own field is left out.
    private static func rowsJSON(_ rows: OpenAPI.DbEditorRows) throws -> JSONValue {
        guard var fields = try JSONValue.wire(rows).objectValue else { return .null }
        if rows.total == nil { fields["total"] = nil }
        fields["rows"] = .array(rows.rows.map(JSONValue.object))
        return .object(fields)
    }

    /// The stored text of a raw value, as the `::text` cursor alias reads it
    /// (`sqlText` of `values.ts`).
    static func storedText(_ value: SQLValue) -> String? {
        switch value {
        case .null: return nil
        case .integer(let number): return String(number)
        case .real(let number): return SQLArguments.wireText(number)
        case .text(let text): return text
        case .blob(let bytes): return bytes.map(String.init).joined(separator: ",")
        }
    }

    /// One stored value as the admin rows answers hold it: the sqlite driver's read
    /// (`values.ts`) — the column's declared storage decides what the raw value means —
    /// with `withWireDates` returning a DATE column to its calendar-day text.
    static func wireValue(
        _ row: SQLRow, _ column: String, _ storage: [String: AdminColumnStorage]
    ) throws -> JSONValue {
        let value = try row.value(column)
        if value == .null { return .null }
        switch storage[column]?.kind ?? .other {
        case .boolean:
            return .bool(try row.bool(column))
        case .timestamptz:
            return .string(try row.instant(column).text)
        case .jsonb, .json, .array:
            let text = try row.text(column)
            guard let parsed = WireValue.parse(text) else {
                throw SQLRowDecodingError(column: column, problem: "unreadable JSON: \(text)")
            }
            return parsed.envelopeValue
        case .bigint:
            return .string(String(try row.int64(column)))
        case .date:
            return .string(try row.text(column))
        case .integer, .real, .decimal, .text, .uuid, .other:
            switch value {
            case .integer(let number): return .int(Int(number))
            case .real(let number): return .double(number)
            case .text(let text): return .string(text)
            case .blob(let bytes):
                // `JSON.stringify` of the driver's Uint8Array: an object of index keys.
                return .object(
                    Dictionary(uniqueKeysWithValues: bytes.enumerated().map {
                        (String($0.offset), .int(Int($0.element)))
                    }))
            case .null: return .null
            }
        }
    }
}

// MARK: - Mutation building

extension AdminDatabaseArea {
    /// `literalForDisplay`: a parameter as the preview shows it.
    static func literalForDisplay(_ value: WireValue) -> String {
        switch value {
        case .null: return "NULL"
        case .number(let number): return SQLArguments.wireText(number)
        case .bool(let flag): return flag ? "TRUE" : "FALSE"
        case .object, .array:
            return "'\(value.jsonText.replacingOccurrences(of: "'", with: "''"))'"
        case .string(let text):
            return "'\(text.replacingOccurrences(of: "'", with: "''"))'"
        }
    }

    /// `normalizeWrite`.
    static func normalizeWrite(_ value: WireValue?) -> WireValue { value ?? .null }

    /// `requireColumn`.
    static func requireColumn(_ info: AdminTableInfo, _ name: String) throws -> AdminColumnMeta {
        guard let meta = info.columns.first(where: { $0.name == name }) else {
            throw BackendHTTPError.validation("Unknown column \"\(name)\"")
        }
        return meta
    }

    /// A built statement: its SQL, the coerced bound arguments, and each argument's
    /// display form for the preview (`MutationSql`).
    struct BoundStatement: Sendable {
        /// A parameter as `buildMutationSql` pushes it: a column value waits, uncoerced,
        /// for its storage's `coerceValue` until the statement runs, so a dry run only
        /// renders the preview.
        enum Part: Sendable {
            case value(SQLValue)
            case column(WireValue, AdminColumnStorage?)
        }

        var sql: String
        var parts: [Part]
        var literals: [String]

        init(sql: String, arguments: [SQLValue], literals: [String]) {
            self.sql = sql
            self.parts = arguments.map(Part.value)
            self.literals = literals
        }

        /// `statement.params.map((value, i) => coerceValue(value, statement.storages[i]))`.
        var arguments: [SQLValue] {
            get throws {
                try parts.map { part in
                    switch part {
                    case .value(let value): return value
                    case .column(let value, let storage):
                        return try AdminDatabaseArea.boundValue(value, storage)
                    }
                }
            }
        }
    }

    /// `primaryKeyWhere`'s `out`: the bound values in the order the placeholders number
    /// them.
    static func primaryKeyWhere(
        _ pk: WireObject, _ info: AdminTableInfo, into statement: inout BoundStatement
    ) throws -> String {
        var parts: [String] = []
        for key in info.primaryKey {
            let value = normalizeWrite(pk[key])
            statement.parts.append(.column(value, info.storage[key]))
            statement.literals.append(literalForDisplay(value))
            parts.append("\(quoteIdent(key)) = \(storagePlaceholder("?", info.storage[key]))")
        }
        return parts.joined(separator: " AND ")
    }

    /// `buildMutationSql`: the primary statement (INSERT/UPDATE/DELETE) for a change,
    /// used both for dry-run previews and for execution, so the SQL shown to the user is
    /// exactly what runs.
    static func buildMutationSql(
        _ table: String, _ change: AdminChange, _ info: AdminTableInfo, index: Int
    ) throws -> BoundStatement {
        let tbl = quoteIdent(table)

        // Domain guard: `getIncludeTransfers` reads user_settings with a strict `=== true`,
        // so a jsonb number 1/0 (or any non-boolean) written for the includeTransfers key
        // would silently be interpreted as false. The API PUT layer already rejects this;
        // close the same gap on the admin editor path.
        if settingsTables.contains(table) {
            let key = change.operation == .insert ? change.values?["key"] : change.pk?["key"]
            let value = change.operation == .insert ? change.values?["value"] : change.set?["value"]
            if key?.stringValue == transferSettingKey, value != nil {
                // The editor's text field sends the JSON as typed text.
                let json = value?.stringValue.map { WireValue.parse($0) } ?? value
                guard case .bool? = json else {
                    throw BackendHTTPError.validation(
                        "user_settings.includeTransfers must be a JSON boolean")
                }
            }
        }

        let pk = change.pk ?? WireObject()
        var statement = BoundStatement(sql: "", arguments: [], literals: [])

        switch change.operation {
        case .insert:
            let values = change.values ?? WireObject()
            // Only columns present in the catalog survive this filter, so every column
            // lookup below hits.
            let names = values.keys.filter { info.storage[$0] != nil }
            if names.isEmpty {
                throw BackendHTTPError.validation("Insert #\(index) has no values")
            }
            for name in names {
                guard try requireColumn(info, name).writable else {
                    throw BackendHTTPError.validation(
                        "Column \"\(name)\" is generated and cannot be written")
                }
            }
            let columnList = try names.map { quoteIdent(try requireColumn(info, $0).name) }
                .joined(separator: ", ")
            let placeholders = names.map { name -> String in
                let value = normalizeWrite(values[name])
                statement.parts.append(.column(value, info.storage[name]))
                statement.literals.append(literalForDisplay(value))
                return storagePlaceholder("?", info.storage[name])
            }.joined(separator: ", ")
            statement.sql = "INSERT INTO \(tbl) (\(columnList)) VALUES (\(placeholders)) RETURNING *"
            return statement
        case .update:
            let set = change.set ?? WireObject()
            let names = set.keys.filter { info.storage[$0] != nil }
            if names.isEmpty {
                throw BackendHTTPError.validation("Update #\(index) has no changed columns")
            }
            for name in names {
                if info.primaryKey.contains(name) {
                    throw BackendHTTPError.validation(
                        "Primary-key column \"\(name)\" cannot be edited")
                }
                guard try requireColumn(info, name).writable else {
                    throw BackendHTTPError.validation(
                        "Column \"\(name)\" is generated and cannot be written")
                }
            }
            let assignments = names.map { name -> String in
                let value = normalizeWrite(set[name])
                statement.parts.append(.column(value, info.storage[name]))
                statement.literals.append(literalForDisplay(value))
                return "\(quoteIdent(name)) = \(storagePlaceholder("?", info.storage[name]))"
            }.joined(separator: ", ")
            let keyWhere = try primaryKeyWhere(pk, info, into: &statement)
            statement.sql = "UPDATE \(tbl) SET \(assignments) WHERE \(keyWhere) RETURNING *"
            return statement
        case .delete:
            let keyWhere = try primaryKeyWhere(pk, info, into: &statement)
            statement.sql = "DELETE FROM \(tbl) WHERE \(keyWhere)"
            return statement
        case nil:
            throw BackendHTTPError.validation("Unknown op: \(change.op.wireString)")
        }
    }

    /// The statement placeholder `renderPreview` walks over.
    static let placeholderMark: Character = "?"

    /// `renderPreview`: the statement with each placeholder replaced by its literal.
    static func renderPreview(_ statement: BoundStatement) -> String {
        var out: [String] = []
        var argumentIndex = 0
        for character in statement.sql {
            if character == placeholderMark, argumentIndex < statement.literals.count {
                out.append(statement.literals[argumentIndex])
                argumentIndex += 1
            } else {
                out.append(String(character))
            }
        }
        return out.joined()
    }

    /// `validateChange`: the route schema has already checked `op`; the primary-key
    /// columns must be in `pk` for update and delete.
    static func validateChange(_ change: AdminChange, _ info: AdminTableInfo, index: Int) throws {
        if change.operation == .update || change.operation == .delete {
            let pk = change.pk ?? WireObject()
            for key in info.primaryKey where !pk.has(key) {
                throw BackendHTTPError.validation(
                    "Change #\(index) is missing primary-key column \"\(key)\"")
            }
        }
    }
}

// MARK: - Mutation execution

extension AdminDatabaseArea {
    /// `xminText`: the token arrives as the text the rows read returned; anything else
    /// is stringified defensively.
    static func xminText(_ value: WireValue?) -> String {
        switch value {
        case .string(let text)?: return text
        case .number(let number)?: return SQLArguments.wireText(number)
        case nil, .null?, .bool?, .array?, .object?: return value?.jsonText ?? "undefined"
        }
    }

    /// `readBack`'s WHERE: the primary-key values of a stored row, bound as the
    /// statement's own placeholders.
    static func rowKeyWhere(
        _ row: SQLRow, _ info: AdminTableInfo, into statement: inout BoundStatement
    ) throws -> String {
        var parts: [String] = []
        for key in info.primaryKey {
            statement.parts.append(.value(try row.value(key)))
            parts.append("\(quoteIdent(key)) = \(storagePlaceholder("?", info.storage[key]))")
        }
        return parts.joined(separator: " AND ")
    }

    /// `readBack`: the row as stored after the statement — AFTER triggers (`updated_at`,
    /// synced columns) change it after RETURNING has already been produced.
    static func readBack(
        _ session: BackendSession, _ table: String, _ row: SQLRow?, _ info: AdminTableInfo
    ) throws -> [String: JSONValue]? {
        guard let row else { return nil }
        var statement = BoundStatement(sql: "", arguments: [], literals: [])
        let keyWhere = try rowKeyWhere(row, info, into: &statement)
        return try session.row(
            "SELECT * FROM \(quoteIdent(table)) WHERE \(keyWhere)", statement.arguments
        ).map { try storedFields($0, info) }
    }

    /// A stored row as the mutate answers hold it (`readBack` + `withWireDates`).
    static func storedFields(_ row: SQLRow, _ info: AdminTableInfo) throws -> [String: JSONValue] {
        var object: [String: JSONValue] = [:]
        for column in row.columns.names {
            object[column] = try wireValue(row, column, info.storage)
        }
        return object
    }

    /// The `ConflictError` of a failed version check, with the route's details.
    static func conflict(
        _ message: String, _ table: String, _ change: AdminChange, _ index: Int
    ) -> BackendHTTPError {
        BackendHTTPError(
            status: 409, code: "CONFLICT", message: message,
            details: .object([
                "table": .string(table),
                "pk": (change.pk ?? WireObject()).envelopeValue,
                "index": .int(index),
            ]))
    }

    /// Moves the sequences of an inserted row up to its ids. PostgreSQL's sequences step over a
    /// typed id after one failed insert; here the step is part of the failing transaction, so
    /// without this every later insert would ask for the same taken id again.
    static func advanceSequences(
        _ session: BackendSession, past row: SQLRow, _ info: AdminTableInfo
    ) throws {
        for (column, sequence) in info.sequences {
            try session.write(
                "UPDATE vision_sequences SET last_value = max(last_value, ?) WHERE name = ?",
                [try row.value(column), .text(sequence)])
        }
    }

    /// `applyOne`: one change inside the batch's transaction. UPDATE and DELETE verify the
    /// row's version first: the transaction holds the write lock, so nothing changes the
    /// row in between. Answers the change's result and the key its log line names.
    static func applyOne(
        _ session: BackendSession, _ table: String, _ change: AdminChange,
        _ info: AdminTableInfo, index: Int
    ) throws -> (result: OpenAPI.DbEditorMutationResult.ResultsItem, key: String) {
        if change.operation == .insert {
            let statement = try buildMutationSql(table, change, info, index: index)
            let row = try session.row(statement.sql, statement.arguments)
            if let row { try advanceSequences(session, past: row, info) }
            let key = try keyText(info) { column in storedText(try row?.value(column) ?? .null) }
            return (.init(op: "insert", after: try readBack(session, table, row, info)), key)
        }

        let tbl = quoteIdent(table)
        var lock = BoundStatement(sql: "", arguments: [], literals: [])
        let pkWhere = try primaryKeyWhere(change.pk ?? WireObject(), info, into: &lock)
        guard
            let current = try session.row(
                "SELECT \(rowVersionSql(info.columns)) AS __xmin FROM \(tbl) WHERE \(pkWhere)",
                lock.arguments)
        else {
            throw conflict(
                "Row no longer exists — it was deleted since you loaded it", table, change, index)
        }
        if let xmin = change.xmin, xminText(xmin) != rowVersionToken(try current.text("__xmin")) {
            throw conflict(
                "Row changed since it was loaded — refresh and retry", table, change, index)
        }

        let statement = try buildMutationSql(table, change, info, index: index)
        let row = try session.row(statement.sql, statement.arguments)
        let key = keyText(info) { change.pk?[$0].map(inputText) }
        if change.operation == .delete { return (.init(op: "delete"), key) }
        return (.init(op: "update", after: try readBack(session, table, row, info)), key)
    }

    /// A row's primary key for the log: `id=42`, or `general=FOOD, detail=Bread`.
    static func keyText(_ info: AdminTableInfo, _ value: (String) throws -> String?) rethrows -> String {
        try info.primaryKey.map { column in
            let text = try value(column) ?? "NULL"
            return "\(column)=\(text)"
        }.joined(separator: ", ")
    }

    /// The batch's JSON form: the plan of a dry run, or what each change left behind. An updated
    /// row that is gone is `null`; the other changes leave `after` out.
    private static func mutationJSON(_ result: OpenAPI.DbEditorMutationResult) throws -> JSONValue {
        guard var fields = try JSONValue.wire(result, omitting: ["count", "statements", "applied", "refreshScheduled"])
            .objectValue
        else { return .null }
        fields["results"] = result.results.map { results in
            .array(
                results.map { item in
                    var entry: [String: JSONValue] = ["op": .string(item.op)]
                    if let after = item.after {
                        entry["after"] = .object(after)
                    } else if item.op == "update" {  // lint:allow string-literal-compare the generated answer's op is text
                        entry["after"] = .null
                    }
                    return .object(entry)
                })
        }
        return .object(fields)
    }

    /// `applyMutations`: the whole batch. With `dryRun`, the statements that would run
    /// without touching the DB; otherwise one all-or-nothing transaction, and one log line per
    /// change.
    static func applyMutations(
        _ session: BackendSession, table: String, changes: [AdminChange], dryRun: Bool,
        log: (AdminCommittedChange) -> Void = AdminCommittedChange.writeToSystemLog
    ) throws -> Answer<OpenAPI.DbEditorMutationResult> {
        let info = try tableInfo(session, table)
        let safeTable = info.table
        if info.primaryKey.isEmpty {
            throw BackendHTTPError.validation(
                "Table \"\(table)\" has no primary key and cannot be edited")
        }
        if changes.isEmpty {
            throw BackendHTTPError.validation("No changes provided")
        }

        var previews: [OpenAPI.DbEditorStatement] = []
        for (index, change) in changes.enumerated() {
            try validateChange(change, info, index: index)
            let statement = try buildMutationSql(safeTable, change, info, index: index)
            previews.append(
                .init(op: change.operation?.rawValue ?? change.op.wireString, preview: renderPreview(statement)))
        }

        if dryRun {
            let plan = OpenAPI.DbEditorMutationResult(dryRun: true, count: previews.count, statements: previews)
            return Answer(value: plan, data: try mutationJSON(plan))
        }

        // PostgreSQL refused writes to a materialized view, and their tables stay read-only
        // here. Both carry no primary key today, so the check above is what a caller sees
        // first; the branch stays for the TS parity.
        if derivedTables.contains(safeTable) {
            throw BackendHTTPError.validation(
                "Table \"\(safeTable)\" is derived from the ledger and cannot be edited")
        }

        let applied: [(result: OpenAPI.DbEditorMutationResult.ResultsItem, key: String)]
        do {
            applied = try session.transaction {
                try changes.enumerated().map { index, change in
                    do {
                        return try applyOne(session, safeTable, change, info, index: index)
                    } catch {
                        throw mapDbError(error, table: safeTable, operation: change.operation)
                    }
                }
            }
        } catch {
            throw mapDbError(error, table: safeTable)
        }
        let keyIsText = info.primaryKey.contains { info.storage[$0]?.kind == .text }
        for (change, outcome) in zip(changes, applied) {
            guard let operation = change.operation else { continue }
            log(
                AdminCommittedChange(
                    table: safeTable, operation: operation, key: outcome.key, keyIsText: keyIsText))
        }
        let outcome = OpenAPI.DbEditorMutationResult(
            dryRun: false, applied: applied.count, results: applied.map(\.result),
            refreshScheduled: matviewBaseTables.contains(safeTable))
        return Answer(value: outcome, data: try mutationJSON(outcome))
    }
}

// MARK: - Maintenance

extension AdminDatabaseArea {
    /// `prettySize`: PostgreSQL's pg_size_pretty(), bytes below 10 kB, then kB, MB, GB,
    /// TB and PB, each unit rounded half up once the value reaches 20 * 1024 - 1 of the
    /// smaller one. The same text the screen showed before ADR-263.
    static func prettySize(_ bytes: Int64) -> String {
        struct Unit {
            let name: String
            let limit: Int64
            let round: Bool
            let bits: Int
        }
        let units: [Unit] = [
            Unit(name: "bytes", limit: 10 * 1024, round: false, bits: 0),
            Unit(name: "kB", limit: 20 * 1024 - 1, round: true, bits: 10),
            Unit(name: "MB", limit: 20 * 1024 - 1, round: true, bits: 20),
            Unit(name: "GB", limit: 20 * 1024 - 1, round: true, bits: 30),
            Unit(name: "TB", limit: 20 * 1024 - 1, round: true, bits: 40),
            Unit(name: "PB", limit: 20 * 1024 - 1, round: true, bits: 50),
        ]
        var size = bytes
        for (index, unit) in units.enumerated() {
            guard index + 1 < units.count, magnitude(size) >= unit.limit else {
                if unit.round { size = truncatingHalfUp(size) }
                return "\(SQLArguments.wireText(Double(size))) \(unit.name)"
            }
            let next = units[index + 1]
            let shift = (next.bits - unit.bits) - (next.round ? 1 : 0) + (unit.round ? 1 : 0)
            // `Math.trunc(size / 2 ** shift)`: truncating division, as JavaScript's.
            size = size / (Int64(1) << Int64(shift))
        }
        return "\(size) bytes"
    }

    /// `Math.trunc((size + (size < 0 ? -1 : 1)) / 2)`, as the units' single half-up round.
    static func truncatingHalfUp(_ size: Int64) -> Int64 {
        (size + (size < 0 ? -1 : 1)) / 2
    }

    /// `Math.abs` for the size comparisons.
    static func magnitude(_ size: Int64) -> Int64 {
        size < 0 ? -size : size
    }

    /// `readTableSizes`: bytes of each table's b-tree plus its indexes' b-trees, from
    /// dbstat; nil when this SQLite build lacks the virtual table.
    static func readTableSizes(
        _ session: BackendSession, state: State
    ) throws -> [String: Int64]? {
        if state.hasDbstat.withLock({ $0 == false }) { return nil }
        do {
            let rows = try session.rows(
                """
                SELECT s.tbl_name AS table_name, sum(d.pgsize) AS "size_bytes::bigint"
                  FROM dbstat AS d
                  JOIN sqlite_schema AS s ON s.name = d.name
                 WHERE d.aggregate = 1 AND s.type IN ('table', 'index')
                 GROUP BY s.tbl_name
                """)
            state.hasDbstat.withLock { $0 = true }
            var sizes: [String: Int64] = [:]
            for row in rows { sizes[try row.text("table_name")] = try row.int64("size_bytes::bigint") }
            return sizes
        } catch let error as DatabaseError
        where error.message.contains("no such table: dbstat") {
            // Builds without SQLITE_ENABLE_DBSTAT_VTAB have no per-table page accounting;
            // the screen then shows sizes as unknown.
            state.hasDbstat.withLock { $0 = false }
            return nil
        }
    }

    /// `readDatabaseBytes`: the on-disk size of the database, its file and write-ahead
    /// log, with the page counters as the fallback.
    static func readDatabaseBytes(_ session: BackendSession, path: String?) throws -> Int64 {
        if let path, path != ":memory:" {
            let main = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?
                .int64Value
            let wal = (try? FileManager.default.attributesOfItem(atPath: path + "-wal")[.size] as? NSNumber)?
                .int64Value
            if let main { return main + (wal ?? 0) }
        }
        let row = try session.row(
            """
            SELECT c.page_count * s.page_size AS "size_bytes::bigint"
              FROM pragma_page_count AS c, pragma_page_size AS s
            """)
        return try row?.int64("size_bytes::bigint") ?? 0
    }

    /// `GET /database/stats`: the table stats and the database's size. `last_vacuum` and
    /// `last_analyze` are this process's own bookkeeping, null before the first run. The
    /// table sizes come from dbstat, or read as unknown when the SQLite build lacks it.
    static func stats(
        _ session: BackendSession, path: String?, state: State
    ) throws -> Answer<OpenAPI.DbStats> {
        let names = try listUserTables(session).sorted()
        var liveRows: [String: Int64] = [:]
        if !names.isEmpty {
            let counts = try session.rows(
                names.map {
                    "SELECT ? AS table_name, count(*) AS \"live_rows::bigint\" FROM \(quoteIdent($0))"
                }
                    .joined(separator: " UNION ALL "),
                names.map { SQLValue.text($0) })
            for row in counts { liveRows[try row.text("table_name")] = try row.int64("live_rows::bigint") }
        }
        let sizes = try readTableSizes(session, state: state)
        // Largest first, as `ORDER BY size_bytes DESC`; without dbstat, by rows.
        let order = names.sorted { a, b in
            let (sizeA, sizeB) = (sizes?[a] ?? 0, sizes?[b] ?? 0)
            if sizeA != sizeB { return sizeA > sizeB }
            let (rowsA, rowsB) = (liveRows[a] ?? 0, liveRows[b] ?? 0)
            return rowsA != rowsB ? rowsA > rowsB : a < b
        }
        let tables = order.map { name in
            let sizeBytes = sizes?[name]
            return OpenAPI.DbTableStat(
                tableName: name, liveRows: String(liveRows[name] ?? 0), lastVacuum: state.runs.lastVacuum(),
                lastAnalyze: state.runs.lastAnalyze(of: name), size: sizeBytes.map(prettySize) ?? "—",
                sizeBytes: String(sizeBytes ?? 0))
        }
        let bytes = try readDatabaseBytes(session, path: path)
        return Answer(OpenAPI.DbStats(tables: tables, dbSize: prettySize(bytes)))
    }

    /// `POST /database/vacuum`: SQLite's VACUUM rebuilds the whole file; it must run
    /// outside any transaction, and the actor's serialized session is exactly that — no
    /// other statement runs until it ends (`withExclusiveWriter`). ANALYZE then refreshes
    /// the planner statistics of the requested table (or of every table), and PRAGMA
    /// optimize lets SQLite finish whatever else its planner asks for.
    static func vacuum(
        _ session: BackendSession, table: String?, state: State
    ) throws -> Answer<OpenAPI.DbVacuumResult> {
        // The request value is only a lookup key; the catalog's copy is what gets quoted.
        let tables = try listUserTables(session)
        let target = table.flatMap { name in tables.first { $0 == name } }
        if table != nil, target == nil {
            throw BackendHTTPError.validation("Unknown table: \(table ?? "")")
        }
        try session.connection.rewritingTheFile { try session.connection.execute("VACUUM") }
        let analyzed = target ?? ""
        try session.connection.execute(
            target == nil ? "ANALYZE" : "ANALYZE \(quoteIdent(analyzed))")
        try session.connection.execute("PRAGMA optimize")
        // VACUUM rewrote the whole file through the write-ahead log, which keeps its size until
        // the connection closes: empty it, or the database uses more disk space than before.
        try session.connection.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        // `new Date().toISOString()`: the wire's millisecond instant text.
        let finishedAt = Instant(
            date: Date(timeIntervalSince1970: Double(session.currentInstant().ms) / 1000)
        ).text
        state.runs.vacuumFinished(
            at: finishedAt, tables: target == nil ? tables : [analyzed])
        return Answer(OpenAPI.DbVacuumResult(vacuumed: table ?? "all"))
    }

    /// The SQLSTATE of a RESTRICT foreign key that other rows still point through.
    static let restrictCode = "23001"

    /// `mapDbError`: the SQLSTATEs the driver reports, as the friendly typed API errors
    /// the UI shows. Raw driver text is never echoed back: with identifiers allowlisted
    /// the unreachable branches answer a plain "Invalid query".
    static func mapDbError(
        _ error: any Error, table: String? = nil, operation: AdminChange.Operation? = nil
    ) -> any Error {
        if let error = error as? BackendHTTPError { return error }
        guard let error = error as? DatabaseError else { return error }
        let detail = error.detail
        switch error.code {
        case "23502":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            return BackendHTTPError(
                status: 400, code: "VALIDATION_ERROR",
                message: "Column \"\(error.column ?? "")\" cannot be empty",
                details: detail.map { .object(["dbDetail": .string($0)]) })
        case "23001", "23503":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            // SQLite reports both directions of a foreign key alike: a RESTRICT (23001) and a
            // failed delete mean that other rows point here, anything else a missing parent.
            let stillUsed = operation == .delete || error.code == restrictCode
            return BackendHTTPError(
                status: 400, code: "VALIDATION_ERROR",
                message: stillUsed
                    ? "Other rows still use this row (foreign key)"
                    : "References a row that does not exist (foreign key)",
                details: merged(constraint: error.constraint, detail: detail))
        case "P0001":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            // A trigger that protects the row; the migration wrote its text for the reader.
            return BackendHTTPError(
                status: 409, code: "CONFLICT", message: error.message,
                details: merged(constraint: error.constraint, detail: detail))
        case "23505":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            return BackendHTTPError(
                status: 409, code: "CONFLICT",
                message: "Duplicate value violates a uniqueness constraint",
                details: merged(constraint: error.constraint, detail: detail))
        case "23514":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            return BackendHTTPError(
                status: 400, code: "VALIDATION_ERROR",
                message: "Value violates a check constraint",
                details: merged(constraint: error.constraint, detail: detail))
        case "22P02", "22003", "22007", "22008":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            return BackendHTTPError(
                status: 400, code: "VALIDATION_ERROR",
                message: "Invalid value for column type: \(error.message)")
        case "42601", "42703", "42883", "42P01":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            return BackendHTTPError(status: 400, code: "VALIDATION_ERROR", message: "Invalid query")
        case "42501":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            return BackendHTTPError(
                status: 403, code: "FORBIDDEN",
                message: "Insufficient database privileges for this operation")
        case "25006":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            return BackendHTTPError(
                status: 403, code: "FORBIDDEN", message: "Write attempted inside a read-only query")
        case "55P03":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            // BEGIN IMMEDIATE is where every writer queues; a wait that times out answers
            // the retryable 503 a cancelled funding-graph lock wait answered.
            return BackendHTTPError(
                status: 503, code: "SERVICE_UNAVAILABLE",
                message: table.map(accountTables.contains) == true
                    ? "Account funding graph is busy; retry the request"
                    : "Database is busy; retry the request")
        case "57014":  // lint:allow string-literal-compare SQLSTATEs the driver reports, not a Swift enum
            return BackendHTTPError(status: 504, code: "QUERY_TIMEOUT", message: "Query timed out")
        default:
            return error
        }
    }

    /// The `{ constraint, ...detail }` details of the constraint errors: always an object,
    /// empty when the driver named neither (the undefined keys drop out of the JSON).
    static func merged(constraint: String?, detail: String?) -> JSONValue? {
        var object: [String: JSONValue] = [:]
        if let constraint { object["constraint"] = .string(constraint) }
        if let detail { object["dbDetail"] = .string(detail) }
        return .object(object)
    }
}

/// `vacuumBodySchema` through `parseInput`: `z.object({ table: z.string().min(1).nullish() })`.
enum AdminVacuumBody {
    /// The schema's own issues, joined with `"; "`: a non-string `table`, and a length
    /// check that runs whenever the value has one.
    static func validate(_ body: WireValue) throws {
        guard case .object(let object) = body else {
            throw BackendHTTPError.validation(SplitsArea.expectedObject(body))
        }
        guard let table = object["table"] else { return }
        switch table {
        case .null, .string:
            if case .string(let name) = table, name.isEmpty {
                throw BackendHTTPError.validation(
                    "table: Too small: expected string to have >=1 characters")
            }
        case .array(let items):
            // zod's length check runs whenever the value has a length, even after the
            // type issue: `min(1)` counts the array's items.
            var issues = ["table: Invalid input: expected string, received array"]
            if items.isEmpty {
                issues.append("table: Too small: expected array to have >=1 items")
            }
            throw BackendHTTPError.validation(issues.joined(separator: "; "))
        case .bool, .number, .object:
            throw BackendHTTPError.validation(
                "table: Invalid input: expected string, received \(table.validationTypeName)")
        }
    }

    /// The body's `table`, null and absent both reading as "the whole file".
    static func table(_ body: WireValue) -> String? {
        guard case .object(let object) = body, case .string(let name)? = object["table"] else {
            return nil
        }
        return name
    }
}

/// `mutateBodySchema` through `parseInput`: the change list and the strict `dryRun` flag —
/// anything but a real boolean is rejected, so a truthy string never commits a batch the
/// caller meant to preview.
enum AdminMutateBody {
    static let schema: ValidationSchema = ValidationSchema.looseObject([
        (
            "changes",
            ValidationSchema.arrayOf(
                ValidationSchema.looseObject([
                    ("op", ValidationSchema.enumeration(["insert", "update", "delete"])),
                    ("values", ValidationSchema.record(key: .string, value: .unknown, partial: false).optional),
                    ("set", ValidationSchema.record(key: .string, value: .unknown, partial: false).optional),
                    ("pk", ValidationSchema.record(key: .string, value: .unknown, partial: false).optional),
                    ("xmin", xminSchema.optional),
                ]))
        ),
        ("dryRun", ValidationSchema.boolean.optional),
    ])

    /// `z.union([z.string(), z.number()])`: the token the rows read returned, as text or
    /// as a number. zod's own union message is not corpus-pinned (no mutation ever sent
    /// another type); the union's shape keeps the route's acceptance.
    static let xminSchema = ValidationSchema.checked(.unknown, [
        ValidationCheck(when: nil) { value in
            switch value {
            case nil, .string?, .number?: return []
            case .null?, .bool?, .array?, .object?:
                return [
                    ValidationIssue(
                        message: "Invalid input: expected string, received "
                            + (value?.validationTypeName ?? "undefined"),
                        continues: true)
                ]
            }
        }
    ])

    /// The parsed body: the changes with their raw maps, and `dryRun === true`.
    static func parse(_ body: WireValue) throws -> ([AdminChange], Bool) {
        switch schema.parse(body) {
        case .failure(let failure):
            throw BackendHTTPError.validation(failure.message)
        case .success(let parsed):
            guard case .object(let object)? = parsed else { return ([], false) }
            var changes: [AdminChange] = []
            if case .array(let items)? = object["changes"] {
                for item in items {
                    guard case .object(let change) = item else { continue }
                    changes.append(
                        AdminChange(
                            op: change["op"] ?? .null,
                            values: change["values"].flatMap(Self.objectValue),
                            set: change["set"].flatMap(Self.objectValue),
                            pk: change["pk"].flatMap(Self.objectValue),
                            xmin: change.has("xmin") ? change["xmin"] : nil))
                }
            }
            let dryRun: Bool
            if case .bool(let flag)? = object["dryRun"] { dryRun = flag } else { dryRun = false }
            return (changes, dryRun)
        }
    }

    private static func objectValue(_ value: WireValue) -> WireObject? {
        if case .object(let map) = value { return map }
        return nil
    }
}
