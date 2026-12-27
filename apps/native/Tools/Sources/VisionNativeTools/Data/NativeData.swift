public import Foundation

/// Data parity between the Electron apps (Vision, Vision Demo) and the Swift apps (Vision
/// Native, Vision Native Demo). Every command is a dry run unless it gets --execute; `compare`
/// only reads.
///
///     copy-real [--execute]
///         Copy Vision's database (a verified snapshot, safe while Vision runs) and attachments
///         into Vision Native. Vision is only read. Vision Native must be quit; its current
///         database and attachments are kept as `.previous-<hex>` generations.
///     demo-sync --from seed|electron|native [--execute]
///         Give Vision Demo and Vision Native Demo the same data: both reset to their synthetic
///         dataset on next launch (seed), or one Demo's data is copied into the other.
///     demo-reset [--execute]
///         Vision Native Demo resets to its synthetic dataset on its next launch.
///     compare --real|--demo [--ignore <table>[,<table>…]]
///         Snapshot both databases into a private temporary directory and compare them table by
///         table and row by row. Prints table, column and row-key names only, never values.
///
/// Runs on the Mac that has the apps installed. VISION_DATA_HOME overrides the home directory
/// (tests).
public enum NativeData: Sendable {
    public struct AppData: Equatable, Sendable {
        /// The app's name in /Applications and its Application Support folder.
        public let name: String
        /// The runtime id under `native/`, where attachments live.
        public let runtimeId: String  // lint:allow raw-id the name of a runtime directory
        /// A Demo: it keeps a reset request file and resets to synthetic data.
        public let demo: Bool
    }

    public static let vision = AppData(name: "Vision", runtimeId: "vision", demo: false)
    public static let visionDemo = AppData(name: "Vision Demo", runtimeId: "vision_demo", demo: true)
    public static let native = AppData(name: "Vision Native", runtimeId: "vision_native", demo: false)
    public static let nativeDemo = AppData(name: "Vision Native Demo", runtimeId: "vision_native_demo", demo: true)

    public struct DataPaths: Equatable, Sendable {
        public let root: String
        public let database: String
        public let databaseFile: String
        public let attachments: String
        public let state: String
        public let resetRequest: String
    }

    public static func dataPaths(_ app: AppData, home: String) -> DataPaths {
        let root = join(home, "Library", "Application Support", app.name)
        let database = join(root, "database")
        return DataPaths(
            root: root,
            database: database,
            databaseFile: join(database, "vision.sqlite3"),
            attachments: join(root, "native", app.runtimeId, "attachments"),
            state: join(root, "native", app.runtimeId, "runtime-state.json"),
            resetRequest: join(root, "demo-reset-request.json"))
    }

    static func join(_ parts: String...) -> String {
        parts.dropFirst().reduce(parts.first ?? "") { ($0 as NSString).appendingPathComponent($1) }
    }

    private static var fileManager: FileManager { FileManager.default }

    /// The generation suffix both runtimes use: the time in milliseconds as hex, 8 digits.
    public static func generationSuffix(_ milliseconds: UInt64) -> String {
        let hex = String(milliseconds % 0x1_0000_0000, radix: 16)
        return String(repeating: "0", count: max(0, 8 - hex.count)) + hex
    }

    static func milliseconds(_ date: Date) -> UInt64 {
        UInt64(max(0, (date.timeIntervalSince1970 * 1000).rounded()))
    }

    /// `pgrep -f "/<name>.app/Contents/MacOS/"` finds a process.
    public static func isAppRunning(_ app: AppData) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-f", "/\(app.name).app/Contents/MacOS/"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return false
        }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// A pending database or attachment switch: the app must start once to finish or roll it back.
    public static func pendingSwitch(_ paths: DataPaths) throws -> String? {
        for file in [paths.state, join(paths.root, "native", "runtime-state.json")] {
            guard let data = fileManager.contents(atPath: file) else { continue }
            let state: Any  // lint:allow explicit-any the JSON object Foundation returns
            do {
                state = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            } catch {
                throw ToolError("\(file) is not valid JSON")
            }
            guard let object = state as? [String: Any] else { continue }  // lint:allow string-any-dict the JSON object Foundation returns
            for key in ["pendingDatabaseSwitch", "pendingAttachmentSwitch"] {
                if let value = object[key], isTruthy(value) { return key }
            }
        }
        return nil
    }

    /// JavaScript truthiness of a parsed JSON value.
    private static func isTruthy(_ value: Any) -> Bool {  // lint:allow explicit-any the JSON object Foundation returns
        switch value {
        case is NSNull: return false
        case let number as NSNumber: return number.doubleValue != 0 && !number.doubleValue.isNaN
        case let text as String: return !text.isEmpty
        default: return true
        }
    }

    // MARK: Snapshot

    public struct Snapshot: Equatable, Sendable {
        public let file: String
        /// `PRAGMA user_version`.
        public let schemaVersion: Int
        /// The latest version in the `vision_migrations` ledger.
        public let ledgerVersion: Int
    }

    static func removeDatabaseFiles(_ file: String) {
        for suffix in ["", "-wal", "-shm", "-journal"] { try? fileManager.removeItem(atPath: file + suffix) }
    }

    /// The checks of `verifyDatabaseFile` that need no Vision SQL function, on a read-only handle:
    /// `quick_check` (b-trees, pages, NOT NULL; CHECK constraints and expression indexes call
    /// the app's functions and are left to the app, which verifies a copy before it migrates),
    /// `foreign_key_check`, and a migration ledger.
    public static func verify(_ file: String) throws -> Snapshot {
        guard fileManager.fileExists(atPath: file) else { throw ToolError("\(file) does not exist") }
        let db = try SQLiteFile(file, mode: .readOnly)
        try db.execute("PRAGMA ignore_check_constraints = ON")
        let check = try db.rows("PRAGMA quick_check").map { $0.first.flatMap { $0 } ?? "" }
        if check != ["ok"] {
            throw ToolError("quick_check failed: \(check.prefix(5).joined(separator: "; "))")
        }
        let violations = try db.rows("PRAGMA foreign_key_check").count
        if violations > 0 { throw ToolError("foreign_key_check found \(violations) violation(s)") }
        let ledger: String?
        do {
            ledger = try db.scalar("SELECT max(version) FROM vision_migrations")
        } catch {
            ledger = nil
        }
        guard let ledgerVersion = ledger.flatMap({ Int($0) }) else {
            throw ToolError("not a Vision database (no migration ledger)")
        }
        let schemaVersion = try db.scalar("PRAGMA user_version").flatMap { Int($0) } ?? 0
        return Snapshot(file: file, schemaVersion: schemaVersion, ledgerVersion: ledgerVersion)
    }

    /// `snapshotDatabase(source, destination)`: a consistent copy of a database that may be in use
    /// (WAL readers never block), left in rollback-journal mode as one self-contained file, then
    /// verified. Refuses an existing destination and removes a failed copy.
    public static func snapshot(source: String, destination: String) throws -> Snapshot {
        if fileManager.fileExists(atPath: destination) { throw ToolError("\(destination) already exists") }
        guard fileManager.fileExists(atPath: source) else { throw ToolError("\(source) does not exist") }
        do {
            try copyDatabase(source: source, destination: destination)
            return try verify(destination)
        } catch {
            removeDatabaseFiles(destination)
            throw error
        }
    }

    private static func copyDatabase(source: String, destination: String) throws {
        // Read-write like the app's own snapshot, so a WAL file whose -shm is gone still opens;
        // the backup only reads it.
        let from = try SQLiteFile(source, mode: .readWrite)
        let to = try SQLiteFile(destination, mode: .create)
        try from.backup(into: to)
        let mode = try to.scalar("PRAGMA journal_mode = DELETE")
        // lint:allow string-literal-compare SQLite's own word
        guard mode == "delete" else { throw ToolError("could not leave WAL mode (\(mode ?? "unknown"))") }
    }

    // MARK: Copy

    public struct CopyPlan: Sendable {
        public let from: AppData
        public let to: AppData
        public let source: DataPaths
        public let destination: DataPaths
        public init(from: AppData, to: AppData, source: DataPaths, destination: DataPaths) {
            self.from = from
            self.to = to
            self.source = source
            self.destination = destination
        }
    }

    public struct CopyResult: Equatable, Sendable {
        public let schemaVersion: Int
        public let previousDatabase: String?
        public let previousAttachments: String?
        public let attachmentsCopied: Bool
    }

    private static func makeDirectory(_ path: String, intermediate: Bool) throws {
        try fileManager.createDirectory(
            atPath: path, withIntermediateDirectories: intermediate, attributes: [.posixPermissions: 0o700])
    }

    private static func move(_ from: String, _ to: String) throws {
        guard rename(from, to) == 0 else {
            throw ToolError("cannot rename \(from) to \(to): \(String(cString: strerror(errno)))")
        }
    }

    /// Copy one app's database and attachments into another's data folder. The destination must
    /// not be running and must have no pending switch. The source is only read.
    public static func copyAppData(
        _ plan: CopyPlan, now: Date = Date(), isRunning: (AppData) -> Bool = isAppRunning
    ) throws -> CopyResult {
        let source = plan.source
        let destination = plan.destination
        if isRunning(plan.to) { throw ToolError("\(plan.to.name) is running. Quit it first.") }
        guard fileManager.fileExists(atPath: source.databaseFile) else {
            throw ToolError("\(plan.from.name) has no database at \(source.databaseFile).")
        }
        if let pending = try pendingSwitch(destination) {
            throw ToolError("\(plan.to.name) has an unfinished \(pending). Open and quit it once, then retry.")
        }
        let suffix = generationSuffix(milliseconds(now))
        try makeDirectory(destination.root, intermediate: true)

        // The database: snapshot into a staging sibling, then swap it in with two renames.
        let staging = "\(destination.database).import-\(suffix)"
        try makeDirectory(staging, intermediate: false)
        let version: Int
        do {
            version = try snapshot(source: source.databaseFile, destination: join(staging, "vision.sqlite3"))
                .schemaVersion
        } catch {
            try? fileManager.removeItem(atPath: staging)
            throw error
        }
        // The attachments are staged before anything is activated: a failed copy leaves the
        // destination's database and attachments as they were, never a new database beside old
        // attachments (Astra report 9 #2).
        var stagingAttachments: String?
        if fileManager.fileExists(atPath: source.attachments) {
            let path = "\(destination.attachments).import-\(suffix)"
            do {
                try makeDirectory((destination.attachments as NSString).deletingLastPathComponent, intermediate: true)
                if fileManager.fileExists(atPath: path) { throw ToolError("\(path) already exists") }
                try fileManager.copyItem(atPath: source.attachments, toPath: path)
            } catch {
                try? fileManager.removeItem(atPath: staging)
                if !(error is ToolError) { try? fileManager.removeItem(atPath: path) }
                throw error
            }
            stagingAttachments = path
        }

        var previousDatabase: String?
        if fileManager.fileExists(atPath: destination.database) {
            let previous = "\(destination.database).previous-\(suffix)"
            try move(destination.database, previous)
            previousDatabase = previous
        }
        try move(staging, destination.database)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: destination.database)

        var previousAttachments: String?
        var attachmentsCopied = false
        if let stagingAttachments {
            do {
                if fileManager.fileExists(atPath: destination.attachments) {
                    let previous = "\(destination.attachments).previous-\(suffix)"
                    try move(destination.attachments, previous)
                    previousAttachments = previous
                }
                try move(stagingAttachments, destination.attachments)
            } catch {
                // Put the previous pair back, so the destination keeps a matching pair.
                do {
                    if let previousAttachments, !fileManager.fileExists(atPath: destination.attachments) {
                        try move(previousAttachments, destination.attachments)
                    }
                    if let previousDatabase {
                        try move(destination.database, "\(destination.database).failed-\(suffix)")
                        try move(previousDatabase, destination.database)
                    }
                } catch let restoreError {
                    throw ToolError("\(error). The previous data could not be put back: \(restoreError)")
                }
                throw error
            }
            attachmentsCopied = true
        }

        // A Demo would reset over the copy on the next launch.
        if plan.to.demo { try? fileManager.removeItem(atPath: destination.resetRequest) }
        // The Swift Demo also seeds a database it has no seed record for (Astra report 9 #3).
        if plan.to == nativeDemo {
            try recordCopiedDemo(destination, runtimeId: plan.to.runtimeId, schemaVersion: version, now: now)
        }
        return CopyResult(
            schemaVersion: version, previousDatabase: previousDatabase,
            previousAttachments: previousAttachments, attachmentsCopied: attachmentsCopied)
    }

    // MARK: Demo reset

    /// `DemoSeedGenerator.version` of the Swift app. The Demo keeps a database whose seed record
    /// names this version and its migration head; any other record makes it generate its own.
    public static let demoSeedGeneratorVersion = 1

    /// Records the copied database as the Swift Demo's current data in its runtime state
    /// (`demoSeed`, as `NativeDemo.prepare` writes it), keeping every other key. Written
    /// through a rename, mode 0600.
    static func recordCopiedDemo(_ paths: DataPaths, runtimeId: String, schemaVersion: Int, now: Date) throws {  // lint:allow raw-id the name of a runtime directory
        var state: [String: Any] = [:]  // lint:allow string-any-dict the JSON object Foundation returns
        if let data = fileManager.contents(atPath: paths.state) {
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {  // lint:allow string-any-dict the JSON object Foundation returns
                throw ToolError("\(paths.state) is not a JSON object")
            }
            state = object
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        let timestamp = formatter.string(from: now)
        state["version"] = state["version"] ?? 1
        state["runtimeId"] = state["runtimeId"] ?? runtimeId
        state["demoSeed"] = [
            "generatorVersion": demoSeedGeneratorVersion, "schemaVersion": schemaVersion,
            "referenceDate": String(timestamp.prefix(10)), "appliedAt": timestamp,
        ] as [String: Any]  // lint:allow string-any-dict the JSON object Foundation returns
        state.removeValue(forKey: "demoSeedInProgress")
        state["updatedAt"] = timestamp
        let data = try JSONSerialization.data(withJSONObject: state, options: [.sortedKeys])
        try makeDirectory((paths.state as NSString).deletingLastPathComponent, intermediate: true)
        let temporary = "\(paths.state).tmp-\(ProcessInfo.processInfo.processIdentifier)-\(milliseconds(now))"
        guard fileManager.createFile(atPath: temporary, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw ToolError("cannot create \(temporary)")
        }
        do {
            try move(temporary, paths.state)
        } catch {
            try? fileManager.removeItem(atPath: temporary)
            throw error
        }
    }

    /// The request file both Demos read on launch (`requestNativeDemoReset` in
    /// packaging/electron/runtime/native-demo.ts, `NativeDemo.hasResetRequest` in the Swift app):
    /// `{"version":1,"requestedAt":"<ISO time>"}`, mode 0600, written through a rename.
    public static func resetRequestContents(_ now: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return "{\"version\":1,\"requestedAt\":\"\(formatter.string(from: now))\"}\n"
    }

    /// Asks a Demo to reset to its synthetic dataset on its next launch. Refuses any other app.
    public static func requestDemoReset(_ app: AppData, _ paths: DataPaths, now: Date = Date()) throws {
        guard app.demo, (paths.root as NSString).lastPathComponent == app.name else {
            throw ToolError("A reset request is only for a Demo's own data directory (\(paths.root)).")
        }
        try makeDirectory(paths.root, intermediate: true)
        let temporary = "\(paths.resetRequest).tmp-\(ProcessInfo.processInfo.processIdentifier)-\(milliseconds(now))"
        let descriptor = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            throw ToolError("cannot create \(temporary): \(String(cString: strerror(errno)))")
        }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: Data(resetRequestContents(now).utf8))
            try handle.close()
            try move(temporary, paths.resetRequest)
        } catch {
            try? fileManager.removeItem(atPath: temporary)
            throw error
        }
    }

    // MARK: Compare

    public enum Side: String, Sendable {
        case left
        case right
    }

    public struct Change: Equatable, Sendable {
        public let key: String
        public let columns: [String]
    }

    public struct TableDifference: Equatable, Sendable {
        public let table: String
        /// Only in one database.
        public var onlyIn: Side?
        public var columnsOnlyLeft: [String] = []
        public var columnsOnlyRight: [String] = []
        public var rowsLeft = 0
        public var rowsRight = 0
        /// Row keys (primary key or rowid) only in one side, or present in both with other values.
        public var missingRight: [String] = []
        public var missingLeft: [String] = []
        public var changed: [Change] = []
    }

    public struct Comparison: Equatable, Sendable {
        public let tables: Int
        public let identical: Int
        public let differences: [TableDifference]
    }

    private static func tables(_ db: SQLiteFile) throws -> [String] {
        try db.rows(
            "SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        ).compactMap { $0.first ?? nil }
    }

    static func quote(_ identifier: String) -> String {
        "\"\(identifier.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    private static func shape(_ db: SQLiteFile, _ table: String) throws -> (columns: [String], key: [String]) {
        // cid, name, type, notnull, dflt_value, pk
        let info = try db.rows("PRAGMA table_info(\(quote(table)))")
        let columns = info.map { $0[1] ?? "" }
        let key = info.compactMap { row -> (Int, String)? in
            guard let pk = row[5].flatMap({ Int($0) }), pk > 0 else { return nil }
            return (pk, row[1] ?? "")
        }.sorted { $0.0 < $1.0 }.map(\.1)
        return (columns, key)
    }

    /// Each row's key and a typed rendering of every shared column (`typeof` plus exact text),
    /// in the order SQLite returns them.
    private static func rowsByKey(
        _ db: SQLiteFile, _ table: String, key: [String], columns: [String]
    ) throws -> (keys: [String], cells: [String: [String]]) {
        let keyExpression = key.isEmpty ? "rowid" : key.map { "quote(\(quote($0)))" }.joined(separator: " || ',' || ")
        let cells = columns.enumerated().map { index, column in
            "typeof(\(quote(column))) || ':' || quote(\(quote(column))) AS c\(index)"
        }.joined(separator: ", ")
        let sql = "SELECT \(keyExpression) AS __key\(cells.isEmpty ? "" : ", \(cells)") FROM \(quote(table))"
        var keys: [String] = []
        var byKey: [String: [String]] = [:]
        for row in try db.rows(sql) {
            let rowKey = row[0] ?? "null"
            if byKey[rowKey] == nil { keys.append(rowKey) }
            byKey[rowKey] = row.dropFirst().map { $0 ?? "null" }
        }
        return (keys, byKey)
    }

    private static let listed = 20

    /// Compare two database files, read-only.
    public static func compareDatabases(_ left: String, _ right: String, ignore: Set<String> = []) throws -> Comparison {
        let a = try SQLiteFile(left, mode: .readOnly)
        let b = try SQLiteFile(right, mode: .readOnly)
        let leftTables = try tables(a).filter { !ignore.contains($0) }
        let rightTables = Set(try tables(b).filter { !ignore.contains($0) })
        let leftSet = Set(leftTables)
        let all = leftSet.union(rightTables).sorted()
        var differences: [TableDifference] = []
        for table in all {
            let inLeft = leftSet.contains(table)
            let inRight = rightTables.contains(table)
            if !inLeft || !inRight {
                differences.append(TableDifference(table: table, onlyIn: inLeft ? .left : .right))
                continue
            }
            let sa = try shape(a, table)
            let sb = try shape(b, table)
            let shared = sa.columns.filter { sb.columns.contains($0) }
            let key = sa.key == sb.key ? sa.key : []
            let ra = try rowsByKey(a, table, key: key, columns: shared)
            let rb = try rowsByKey(b, table, key: key, columns: shared)
            var difference = TableDifference(
                table: table,
                columnsOnlyLeft: sa.columns.filter { !sb.columns.contains($0) },
                columnsOnlyRight: sb.columns.filter { !sa.columns.contains($0) },
                rowsLeft: ra.keys.count, rowsRight: rb.keys.count)
            for rowKey in ra.keys {
                guard let other = rb.cells[rowKey] else {
                    difference.missingRight.append(rowKey)
                    continue
                }
                let cells = ra.cells[rowKey] ?? []
                let columns = shared.enumerated().filter { index, _ in cells[index] != other[index] }.map(\.element)
                if !columns.isEmpty { difference.changed.append(Change(key: rowKey, columns: columns)) }
            }
            for rowKey in rb.keys where ra.cells[rowKey] == nil { difference.missingLeft.append(rowKey) }
            let same = difference.columnsOnlyLeft.isEmpty && difference.columnsOnlyRight.isEmpty
                && difference.missingLeft.isEmpty && difference.missingRight.isEmpty && difference.changed.isEmpty
            if !same { differences.append(difference) }
        }
        return Comparison(tables: all.count, identical: all.count - differences.count, differences: differences)
    }

    /// The report: names, counts and row keys only.
    public static func formatComparison(_ comparison: Comparison, leftName: String, rightName: String) -> String {
        var lines = [
            "\(comparison.tables) tables: \(comparison.identical) identical, \(comparison.differences.count) different."
        ]
        func list(_ keys: [String]) -> String {
            keys.prefix(listed).joined(separator: " ") + (keys.count > listed ? " … (+\(keys.count - listed))" : "")
        }
        for d in comparison.differences {
            if let side = d.onlyIn {
                lines.append("- \(d.table): only in \(side == .left ? leftName : rightName)")
                continue
            }
            lines.append("- \(d.table): \(d.rowsLeft) rows in \(leftName), \(d.rowsRight) in \(rightName)")
            if !d.columnsOnlyLeft.isEmpty {
                lines.append("    columns only in \(leftName): \(d.columnsOnlyLeft.joined(separator: ", "))")
            }
            if !d.columnsOnlyRight.isEmpty {
                lines.append("    columns only in \(rightName): \(d.columnsOnlyRight.joined(separator: ", "))")
            }
            if !d.missingRight.isEmpty {
                lines.append("    rows only in \(leftName) (\(d.missingRight.count)): \(list(d.missingRight))")
            }
            if !d.missingLeft.isEmpty {
                lines.append("    rows only in \(rightName) (\(d.missingLeft.count)): \(list(d.missingLeft))")
            }
            if !d.changed.isEmpty {
                let columns = Set(d.changed.flatMap(\.columns)).sorted()
                lines.append("    rows that differ (\(d.changed.count)): \(list(d.changed.map(\.key)))")
                lines.append("    in columns: \(columns.joined(separator: ", "))")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Snapshot both live databases into a private temporary directory, compare, remove it.
    public static func compareApps(_ left: DataPaths, _ right: DataPaths, ignore: Set<String>) throws -> Comparison {
        // `os.tmpdir()`: TMPDIR when set.
        let temporaryRoot = ProcessInfo.processInfo.environment["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 }
            ?? NSTemporaryDirectory()
        var template = Array(join(temporaryRoot, "vision-compare-XXXXXX").utf8CString)
        guard let created = mkdtemp(&template) else {
            throw ToolError("cannot create a temporary directory: \(String(cString: strerror(errno)))")
        }
        let directory = String(cString: created)
        defer { try? fileManager.removeItem(atPath: directory) }
        guard chmod(directory, 0o700) == 0 else { throw ToolError("cannot restrict \(directory)") }
        let a = join(directory, "left.sqlite3")
        let b = join(directory, "right.sqlite3")
        _ = try snapshot(source: left.databaseFile, destination: a)
        _ = try snapshot(source: right.databaseFile, destination: b)
        return try compareDatabases(a, b, ignore: ignore)
    }
}
