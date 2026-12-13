import Foundation
import SQLite3
import Testing
import VisionNativeTools

private typealias D = NativeData

/// `os.tmpdir()`: TMPDIR when set (sandboxed runners point it at a writable directory).
private func temporaryRoot() -> URL {
    let path = ProcessInfo.processInfo.environment["TMPDIR"].flatMap { $0.isEmpty ? nil : $0 } ?? NSTemporaryDirectory()
    return URL(fileURLWithPath: path, isDirectory: true)
}

private func home() throws -> String {
    let url = temporaryRoot().appendingPathComponent("native-data-test-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url.path
}

private func write(_ text: String, to path: String) throws {
    try FileManager.default.createDirectory(
        atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try Data(text.utf8).write(to: URL(fileURLWithPath: path))
}

private func read(_ path: String) throws -> String {
    try String(contentsOfFile: path, encoding: .utf8)
}

private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

/// A writer connection with stand-ins for the app's SQL functions, which the fixture's schema
/// calls from a CHECK, an expression index and a partial index, as Vision's schema does.
private func withDatabase(_ file: String, _ body: (OpaquePointer) throws -> Void) throws {
    var handle: OpaquePointer?
    guard sqlite3_open_v2(file, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK, let handle else {
        throw ToolError("cannot open \(file)")
    }
    defer { sqlite3_close_v2(handle) }
    let identity: @convention(c) (OpaquePointer?, Int32, UnsafeMutablePointer<OpaquePointer?>?) -> Void = {
        context, _, values in
        guard let values else { return }
        sqlite3_result_value(context, values[0])
    }
    for name in ["vision_ok", "vision_key"] {
        guard sqlite3_create_function_v2(
            handle, name, 1, SQLITE_UTF8 | SQLITE_DETERMINISTIC, nil, identity, nil, nil, nil) == SQLITE_OK
        else { throw ToolError("cannot define \(name)") }
    }
    try body(handle)
}

private func exec(_ handle: OpaquePointer, _ sql: String) throws {
    guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else {
        throw ToolError(String(cString: sqlite3_errmsg(handle)))
    }
}

private func sqlString(_ text: String) -> String { "'\(text.replacingOccurrences(of: "'", with: "''"))'" }

/// A migrated-looking Vision database in WAL mode with one account, as each app keeps it.
private func vision(_ file: String, accountName: String = "Checking", ledger: Bool = true) throws {
    try FileManager.default.createDirectory(
        atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try withDatabase(file) { db in
        try exec(db, "PRAGMA journal_mode = WAL")
        if ledger {
            try exec(
                db,
                """
                CREATE TABLE vision_migrations (version INTEGER PRIMARY KEY, name TEXT NOT NULL,
                  sha256 TEXT NOT NULL, applied_at TEXT NOT NULL);
                INSERT INTO vision_migrations VALUES (1, '0001_baseline', 'abc', '2026-12-01T00:00:00.000Z');
                PRAGMA user_version = 1;
                """)
        }
        try exec(
            db,
            """
            CREATE TABLE accounts (id INTEGER PRIMARY KEY, name TEXT NOT NULL CHECK (vision_ok(name) <> ''),
              currency TEXT NOT NULL, type TEXT NOT NULL);
            CREATE INDEX idx_accounts_key ON accounts (vision_key(name));
            CREATE INDEX idx_accounts_partial ON accounts (currency) WHERE vision_ok(type) = 'checking';
            CREATE TABLE ledger_entries (id INTEGER PRIMARY KEY, account_id INTEGER REFERENCES accounts(id));
            INSERT INTO accounts (id, name, currency, type) VALUES (1, \(sqlString(accountName)), 'EUR', 'checking');
            INSERT INTO ledger_entries (id, account_id) VALUES (1, 1);
            """)
    }
}

private func snapshot(_ file: String) throws -> String {
    let copy = ((try home()) as NSString).appendingPathComponent("snapshot.sqlite3")
    _ = try D.snapshot(source: file, destination: copy)
    return copy
}

private func notRunning(_: D.AppData) -> Bool { false }

@Test func copyRealCopiesTheDatabaseAndAttachmentsAndKeepsThePreviousGeneration() throws {
    let root = try home()
    let source = D.dataPaths(D.vision, home: root)
    let destination = D.dataPaths(D.native, home: root)
    try vision(source.databaseFile, accountName: "Real")
    try write("pdf", to: "\(source.attachments)/receipt.pdf")
    try vision(destination.databaseFile, accountName: "Old")
    try write("old", to: "\(destination.attachments)/old.pdf")

    let result = try D.copyAppData(
        D.CopyPlan(from: D.vision, to: D.native, source: source, destination: destination),
        now: Date(timeIntervalSince1970: Double(0x1234) / 1000), isRunning: notRunning)

    #expect(result.schemaVersion == 1)
    #expect(result.previousDatabase == "\(destination.database).previous-00001234")
    #expect(result.previousAttachments == "\(destination.attachments).previous-00001234")
    #expect(result.attachmentsCopied)
    #expect(
        try D.compareDatabases(try snapshot(source.databaseFile), try snapshot(destination.databaseFile))
            .differences.isEmpty)
    #expect(try read("\(destination.attachments)/receipt.pdf") == "pdf")
    #expect(exists("\(destination.attachments).previous-00001234/old.pdf"))
    #expect(exists("\(destination.database).previous-00001234/vision.sqlite3"))
    // The copy is one self-contained rollback-journal file, private to the user.
    #expect(!exists("\(destination.databaseFile)-wal"))
    let attributes = try FileManager.default.attributesOfItem(atPath: destination.database)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o700)
    // The source is untouched.
    #expect(try read("\(source.attachments)/receipt.pdf") == "pdf")
}

/// Astra report 9 #2: an attachment copy that fails leaves the destination's old database live,
/// never the new database beside the old attachments.
@Test func aFailedAttachmentCopyActivatesNothing() throws {
    let root = try home()
    let source = D.dataPaths(D.vision, home: root)
    let destination = D.dataPaths(D.native, home: root)
    try vision(source.databaseFile, accountName: "Real")
    try write("pdf", to: "\(source.attachments)/receipt.pdf")
    try vision(destination.databaseFile, accountName: "Old")
    try write("old", to: "\(destination.attachments)/old.pdf")
    try write("in the way", to: "\(destination.attachments).import-00001234")

    #expect(throws: ToolError.self) {
        try D.copyAppData(
            D.CopyPlan(from: D.vision, to: D.native, source: source, destination: destination),
            now: Date(timeIntervalSince1970: Double(0x1234) / 1000), isRunning: notRunning)
    }
    #expect(!exists("\(destination.database).previous-00001234"))
    #expect(!exists("\(destination.database).import-00001234"))
    #expect(try read("\(destination.attachments)/old.pdf") == "old")
    #expect(try read("\(destination.attachments).import-00001234") == "in the way")
}

@Test func copyRefusesARunningDestinationAndAnUnfinishedSwitch() throws {
    let root = try home()
    let source = D.dataPaths(D.vision, home: root)
    let destination = D.dataPaths(D.native, home: root)
    try vision(source.databaseFile)
    let plan = D.CopyPlan(from: D.vision, to: D.native, source: source, destination: destination)

    #expect(throws: ToolError("Vision Native is running. Quit it first.")) {
        try D.copyAppData(plan, isRunning: { _ in true })
    }
    try write(#"{"pendingDatabaseSwitch":{"version":2}}"#, to: destination.state)
    #expect(throws: ToolError("Vision Native has an unfinished pendingDatabaseSwitch. Open and quit it once, then retry.")) {
        try D.copyAppData(plan, isRunning: notRunning)
    }
    #expect(!exists(destination.database))
    // A falsy value is no pending switch.
    try write(#"{"pendingDatabaseSwitch":null,"pendingAttachmentSwitch":false}"#, to: destination.state)
    #expect(try D.pendingSwitch(destination) == nil)
}

@Test func copyRefusesAMissingSourceAndAnUnverifiableCopyLeavesNothingBehind() throws {
    let root = try home()
    let source = D.dataPaths(D.vision, home: root)
    let destination = D.dataPaths(D.native, home: root)
    let plan = D.CopyPlan(from: D.vision, to: D.native, source: source, destination: destination)
    #expect(throws: ToolError("Vision has no database at \(source.databaseFile).")) {
        try D.copyAppData(plan, isRunning: notRunning)
    }
    try vision(source.databaseFile, ledger: false)
    try vision(destination.databaseFile, accountName: "Kept")
    #expect(throws: ToolError("not a Vision database (no migration ledger)")) {
        try D.copyAppData(plan, now: Date(timeIntervalSince1970: 1), isRunning: notRunning)
    }
    // The destination's database is still in place and no staging directory is left.
    #expect(exists(destination.databaseFile))
    let siblings = try FileManager.default.contentsOfDirectory(atPath: destination.root)
    #expect(siblings.filter { $0.hasPrefix("database.") } == [])
}

@Test func aDemoCopyRemovesTheDestinationsResetRequest() throws {
    let root = try home()
    let source = D.dataPaths(D.visionDemo, home: root)
    let destination = D.dataPaths(D.nativeDemo, home: root)
    try vision(source.databaseFile)
    try D.requestDemoReset(D.nativeDemo, destination)
    #expect(exists(destination.resetRequest))

    _ = try D.copyAppData(
        D.CopyPlan(from: D.visionDemo, to: D.nativeDemo, source: source, destination: destination),
        isRunning: notRunning)

    #expect(!exists(destination.resetRequest))
    #expect(try D.compareDatabases(try snapshot(source.databaseFile), try snapshot(destination.databaseFile)).differences.isEmpty)
}

/// Astra report 9 #3: a copy into the Swift Demo records itself as the Demo's seed, so the Demo
/// keeps it on first launch instead of generating its own, and other state keys stay.
@Test func aSwiftDemoCopyRecordsItsSeed() throws {
    let root = try home()
    let source = D.dataPaths(D.visionDemo, home: root)
    let destination = D.dataPaths(D.nativeDemo, home: root)
    try vision(source.databaseFile)
    try write(#"{"activeRuntime":"native","demoSeedInProgress":{"generatorVersion":1}}"#, to: destination.state)
    let date = try #require(ISO8601DateFormatter().date(from: "2026-12-06T10:00:00Z"))

    _ = try D.copyAppData(
        D.CopyPlan(from: D.visionDemo, to: D.nativeDemo, source: source, destination: destination),
        now: date, isRunning: notRunning)

    let state = try #require(
        try JSONSerialization.jsonObject(with: Data(read(destination.state).utf8)) as? [String: Any])
    let seed = try #require(state["demoSeed"] as? [String: Any])
    #expect(seed["generatorVersion"] as? Int == D.demoSeedGeneratorVersion)
    #expect(seed["schemaVersion"] as? Int == 1)
    #expect(seed["referenceDate"] as? String == "2026-12-06")
    #expect(state["activeRuntime"] as? String == "native")
    #expect(state["demoSeedInProgress"] == nil)
    let attributes = try FileManager.default.attributesOfItem(atPath: destination.state)
    #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
}

@Test func theResetRequestIsTheFormatBothRuntimesRead() throws {
    let root = try home()
    let date = try #require(ISO8601DateFormatter().date(from: "2026-12-06T00:00:00Z"))
    for app in [D.nativeDemo, D.visionDemo] {
        let paths = D.dataPaths(app, home: root)
        try D.requestDemoReset(app, paths, now: date)
        #expect(try read(paths.resetRequest) == "{\"version\":1,\"requestedAt\":\"2026-12-06T00:00:00.000Z\"}\n")
        let attributes = try FileManager.default.attributesOfItem(atPath: paths.resetRequest)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        #expect(try FileManager.default.contentsOfDirectory(atPath: paths.root).filter { $0.contains(".tmp-") } == [])
    }
    #expect(throws: ToolError.self) { try D.requestDemoReset(D.native, D.dataPaths(D.native, home: root)) }
    #expect(!exists(D.dataPaths(D.native, home: root).resetRequest))
}

@Test func compareReportsTablesRowKeysAndColumnsNeverValues() throws {
    let root = try home()
    let left = "\(root)/left.sqlite3"
    let right = "\(root)/right.sqlite3"
    try vision(left, accountName: "Secret Bank A")
    try vision(right, accountName: "Secret Bank B")
    try withDatabase(right) { db in
        try exec(db, "INSERT INTO accounts (id, name, currency, type) VALUES (2, 'Other', 'EUR', 'checking')")
        try exec(db, "CREATE TABLE only_right (id INTEGER PRIMARY KEY)")
    }
    let a = try snapshot(left)
    let b = try snapshot(right)

    let comparison = try D.compareDatabases(a, b)
    let accounts = try #require(comparison.differences.first { $0.table == "accounts" })
    #expect(accounts.changed.map(\.key) == ["1"])
    #expect(accounts.changed.first?.columns == ["name"])
    #expect(accounts.missingLeft == ["2"])
    #expect(comparison.differences.first { $0.table == "only_right" }?.onlyIn == .right)
    #expect(comparison.tables == 4)
    #expect(comparison.identical == 2)

    let text = D.formatComparison(comparison, leftName: "Vision", rightName: "Vision Native")
    #expect(text.contains("- accounts: 1 rows in Vision, 2 in Vision Native"))
    #expect(text.contains("    in columns: name"))
    #expect(text.contains("- only_right: only in Vision Native"))
    #expect(!text.contains("Secret Bank"))

    #expect(try D.compareDatabases(a, a).differences.isEmpty)
    #expect(try D.compareDatabases(a, b, ignore: ["accounts", "only_right"]).differences.isEmpty)
}

@Test func commandLineDryRunsChangeNothingAndCompareExitsTwoOnDifferences() throws {
    let root = try home()
    var lines: [String] = []
    let collect: (String) -> Void = { lines.append($0) }

    #expect(try D.run(["copy-real"], home: root, isRunning: notRunning, print: collect) == 0)
    #expect(lines.last?.hasPrefix("Dry run.") == true)
    #expect(try D.run(["demo-sync", "--from", "seed"], home: root, print: collect) == 0)
    #expect(try D.run(["demo-reset"], home: root, print: collect) == 0)
    #expect(try FileManager.default.contentsOfDirectory(atPath: root) == [])

    #expect(try D.run(["demo-sync", "--from", "seed", "--execute"], home: root, print: collect) == 0)
    #expect(exists(D.dataPaths(D.visionDemo, home: root).resetRequest))
    #expect(exists(D.dataPaths(D.nativeDemo, home: root).resetRequest))

    try vision(D.dataPaths(D.visionDemo, home: root).databaseFile, accountName: "A")
    try vision(D.dataPaths(D.nativeDemo, home: root).databaseFile, accountName: "B")
    lines = []
    #expect(try D.run(["compare", "--demo"], home: root, print: collect) == 2)
    #expect(lines.first?.hasPrefix("3 tables: 2 identical, 1 different.") == true)
    #expect(try D.run(["compare", "--demo", "--ignore", "accounts"], home: root, print: collect) == 0)

    for bad in [[], ["bogus"], ["compare"], ["compare", "--real", "--demo"], ["demo-sync", "--from", "nowhere"]] {
        #expect(throws: ToolError.self) { try D.run(bad, home: root, print: collect) }
    }
}

@Test func theGenerationSuffixIsEightHexDigitsOfTheMilliseconds() {
    #expect(D.generationSuffix(0x1234) == "00001234")
    #expect(D.generationSuffix(0x1_2345_6789) == "23456789")
}
