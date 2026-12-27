import CryptoKit
import Foundation
import Testing
import VisionNativeTestSupport

@testable import VisionBackend
@testable import VisionNativeCore

/// Moving from Vision 2.1.0, the last Electron release, the way its users do: a backup made by the
/// old app is restored in this one. Everything here is the app's own code over real files; only the
/// settings store and the Keychain are stand-ins.
///
/// `parity/upgrade/vision-2.1.0.visionbak.enc` was written by 2.1.0's own code (tag v2.1.0:
/// `scripts/db-file.ts snapshot`, then `createBundle` and `encryptBundle`). It holds invented data
/// only: 2.1.0's Demo household, three rows or more in every other table, and the values
/// an upgrade could lose (closed accounts, prices at the limits of the old column, deleted last ids,
/// decomposed and emoji names, payee patterns only JavaScript reads, a payment moved off the 31st).
@Suite struct UpgradeFromElectronTests {
    static let passphrase = "Pässword 1"
    static let backup = ParityTests.corpusDirectory
        .appendingPathComponent("upgrade/vision-2.1.0.visionbak.enc").path

    actor Settings: BackupSettingsStore {
        private var values: [String: JSONValue] = [:]
        func currentSettings() async -> [String: JSONValue] { values }
        func updateSettings(_ update: @Sendable (inout [String: JSONValue]) -> Void) async throws { update(&values) }
    }

    /// One installed app: its data folder, its payload and the services over them.
    struct Installation {
        let root: String
        let layout: RuntimeLayout
        let runtime: NativeRuntime
        let database = BackendDatabase()
        let backups: BackupService

        init() async throws {
            root = try BackupFiles.makeTemporaryDirectory(prefix: "vision_upgrade_")
            let payload = root + "/payload"
            try Self.writePayload(payload)
            let layout = try RuntimeLayout(userDataDirectory: root + "/Vision Native")
            let runtime = try NativeRuntime(
                layout: layout, runtimeRoot: payload, inheritedEnvironment: [:], dependencies: .live(),
                databaseHolder: database, databaseFiles: DatabaseFile.Operations())
            self.layout = layout
            self.runtime = runtime
            backups = BackupService(
                context: BackupContext(
                    environment: [:], appVersion: "3.0.0", userDataDirectory: layout.userDataDirectory,
                    homeDirectory: root, appName: "Vision Native", temporaryDirectory: root),
                settings: Settings(), runtimeProvider: { runtime }, passphraseStoreFactory: { _ in nil },
                logger: NullRuntimeLog())
            // The first launch: an empty database at this build's schema.
            _ = try await runtime.start()
        }

        /// The shipped migrations with a manifest, as `install-native.sh` stages them.
        private static func writePayload(_ payload: String) throws {
            let migrations = payload + "/db/migrations"
            try BackupFiles.createDirectory(migrations)
            var entries: [JSONValue] = []
            for name in try FileManager.default.contentsOfDirectory(atPath: PersistenceTests.migrations.path)
            where name.hasSuffix(".sql") {
                let data = try Data(contentsOf: PersistenceTests.migrations.appendingPathComponent(name))
                try data.write(to: URL(fileURLWithPath: "\(migrations)/\(name)"))
                entries.append(
                    .object([
                        "path": .string("db/migrations/\(name)"), "bytes": .int(data.count),
                        "sha256": .string(FixedText.hex(SHA256.hash(data: data))),
                    ]))
            }
            try JSONValue.object(["version": .int(1), "entries": .array(entries)]).serialized()
                .write(to: URL(fileURLWithPath: payload + "/manifest.json"))
        }

        func restore(_ path: String, passphrase: String? = nil) async throws -> RestoredBackup {
            try await backups.restore(path: path, passphrase: passphrase) {}
        }

        /// The live tables, with no connection of the app open.
        func contents() async throws -> [String: Table] {
            try await runtime.stop()
            return try Self.contents(layout.database)
        }

        /// How the backend answers a screen's read from the live database.
        func status(_ path: String) async throws -> Int {
            let transport = RoutingAPITransport(
                backend: .live(.init(database: database, fetcher: ParityTests.StubFetcher(stubs: [:]))))
            let url = try #require(URL(string: "http://127.0.0.1:3001\(path)"))
            return try await transport.send(APIRequest(method: .get, url: url, headers: [:], body: nil)).status
        }

        func remove() async {
            await database.suspend()
            BackupFiles.remove(root)
        }

        /// Every table's rows, each value by storage type and exact bytes: Swift's own string
        /// comparison would call a composed and a decomposed é equal.
        static func contents(_ file: String) throws -> [String: Table] {
            let connection = try MigrationRunner.open(file, role: .reader)
            func quoted(_ name: String) -> String { "\"\(name)\"" }
            var tables: [String: Table] = [:]
            let names = try connection.rows(
                """
                SELECT name FROM sqlite_schema
                 WHERE type = 'table' AND (name NOT LIKE 'sqlite_%' OR name = 'sqlite_sequence')
                """
            ).map { try $0.text("name") }
            for name in names {
                let all = try connection.rows("SELECT name FROM pragma_table_info('\(name)')").map {
                    try $0.text("name")
                }
                let exact = all.map(quoted).map {
                    "CASE typeof(\($0)) WHEN 'text' THEN 'x' || hex(\($0)) ELSE quote(\($0)) END AS \($0)"
                }
                let select = "SELECT \(exact.joined(separator: ", ")) FROM \(quoted(name))"
                let rows = try connection.rows(select).map { row in
                    try Dictionary(uniqueKeysWithValues: all.map { ($0, try row.text($0)) })
                }
                tables[name] = Table(columns: all, rows: rows)
            }
            return tables
        }
    }

    struct Table {
        let columns: [String]
        let rows: [[String: String]]

        /// The rows over `columns`, in an order that does not depend on the file.
        func lines(_ columns: [String]) -> [String] {
            rows.map { row in columns.map { "\($0)=\(row[$0] ?? "?")" }.joined(separator: " ") }.sorted()
        }
    }

    static func hex(_ text: String) -> String { "x" + FixedText.hex(Array(text.utf8)).uppercased() }

    /// The fixture as 2.1.0 writes it without a passphrase.
    static func plainBackup(in directory: String) throws -> String {
        let path = directory + "/plain.visionbak"
        try EncryptedFile.decrypt(
            encryptedPath: backup, destinationPath: path, passphrase: passphrase, format: BackupBundle.format)
        return path
    }

    /// What the upgrade itself changes in old rows; everything else has to stay byte for byte.
    static func expectSameData(_ new: [String: Table], as old: [String: Table]) throws {
        #expect(old.values.allSatisfy { !$0.rows.isEmpty })
        for (name, table) in old where name != "vision_migrations" {
            let upgraded = try #require(new[name], "\(name) is gone")
            var columns = table.columns
            var kept = upgraded
            switch name {
            case "accounts":
                // 0007: a closed account counts again in the past, so its row changes.
                columns.removeAll { $0 == "in_net_worth" || $0 == "updated_at" }
                let before = Dictionary(uniqueKeysWithValues: table.rows.map { ($0["id"], $0) })
                for row in upgraded.rows {
                    let was = try #require(before[row["id"]])
                    let reopened = was["closed_at"] != "NULL" && was["in_net_worth"] == "0"
                    #expect(row["in_net_worth"] == (reopened ? "1" : was["in_net_worth"]))
                    if !reopened { #expect(row["updated_at"] == was["updated_at"]) }
                }
            case "user_settings":
                // The once-only marker of `RecipientText.renormalizeOnce`.
                kept = Table(
                    columns: upgraded.columns,
                    rows: upgraded.rows.filter { $0["key"] != hex("recipient_names_paired") })
                #expect(kept.rows.count == upgraded.rows.count - 1)
            case "sqlite_sequence":
                // The new tables count their ids too.
                let names = Set(table.rows.map { $0["name"] })
                kept = Table(columns: upgraded.columns, rows: upgraded.rows.filter { names.contains($0["name"]) })
            default: break
            }
            let (want, got) = (table.lines(columns), kept.lines(columns))
            #expect(want.count == got.count, "\(name) has \(got.count) rows, had \(want.count)")
            for (want, got) in zip(want, got) where want != got {
                Issue.record("\(name) changed\n  2.1.0: \(want)\n  now:   \(got)")
                break
            }
        }
    }

    static func files(_ directory: String) throws -> [String: Data] {
        var found: [String: Data] = [:]
        for case let name as String in try #require(FileManager.default.enumerator(atPath: directory))
        where !BackupFiles.isDirectory("\(directory)/\(name)") {
            found[name.precomposedStringWithCanonicalMapping] = try Data(
                contentsOf: URL(fileURLWithPath: "\(directory)/\(name)"))
        }
        return found
    }

    // MARK: - Tests

    @Test(arguments: [true, false]) func anElectronBackupKeepsEveryRow(_ encrypted: Bool) async throws {
        let app = try await Installation()
        let path = encrypted ? Self.backup : try Self.plainBackup(in: app.root)
        let opened = try BackupBundle.open(path, passphrase: Self.passphrase, temporaryParent: app.root)
        #expect(opened.metadata["appVersion"] == .string("2.1.0"))
        #expect(opened.metadata["schemaVersion"] == .int(1))
        let old = try Installation.contents(opened.databasePath)

        let restored = try await app.restore(path, passphrase: encrypted ? Self.passphrase : nil)
        try Self.expectSameData(try await app.contents(), as: old)
        let attachments = try Self.files(app.layout.attachments)
        #expect(attachments.count == 3)
        #expect(try attachments == Self.files(try #require(opened.attachmentsDirectory)))
        #expect(restored.localState == opened.frontendState)

        // The next launch finds a current database and opens it.
        let next = try await app.runtime.start()
        #expect(next.appliedMigrations.isEmpty)
        for path in [
            "/api/accounts", "/api/transactions?limit=50", "/api/recipients", "/api/categories/tree",
            "/api/investments",
            "/api/info/portfolio-summary", "/api/planned-transactions", "/api/watchlist", "/api/settings",
            "/api/belgian-tax/overview", "/api/analysis/saved", "/api/research-dossiers", "/api/ai/conversations",
        ] {
            #expect(try await app.status(path) == 200, "\(path)")
        }
        opened.cleanup()
        await app.remove()
    }

    @Test func theUpgradedDataSurvivesThisAppsOwnBackup() async throws {
        let app = try await Installation()
        _ = try await app.restore(Self.backup, passphrase: Self.passphrase)
        let before = try await app.contents()
        _ = try await app.runtime.start()
        let receipt = try await app.backups.runBackup(destination: app.root + "/backups", localState: nil)

        let second = try await Installation()
        _ = try await second.restore(receipt.file)
        let after = try await second.contents()
        #expect(Set(after.keys) == Set(before.keys))
        for (name, table) in before {
            #expect(after[name]?.lines(table.columns) == table.lines(table.columns), "\(name)")
        }
        #expect(try Self.files(second.layout.attachments) == Self.files(app.layout.attachments))
        await app.remove()
        await second.remove()
    }

    /// 2.1.0's settings arrive in the shell under this app's names.
    @Test func theElectronWindowSettingsArrive() async throws {
        let app = try await Installation()
        let state = try #require(try await app.restore(Self.backup, passphrase: Self.passphrase).localState)
        let storage = NativeShellStorage(
            store: try NativeShellStateStore(persistenceURL: URL(fileURLWithPath: app.layout.rawState)))
        #expect(await storage.restore(state))
        #expect(await storage.text(.themeMode) == "dark")
        #expect(await storage.text(.themeVariant) == "forest")
        #expect(await storage.text(.language) == "nl")
        #expect(await storage.backupReminderDismissed())
        #expect(await storage.document(.accountInactivity, writing: nil) == .object(["1": .string("2026-12-01")]))
        #expect(await storage.document(.analysisHistory, writing: nil) == .array([.string("SELECT 1")]))
        await app.remove()
    }

    /// Whatever is wrong with the file, the data that was there stays, and the app goes on with it.
    @Test func aRefusedElectronBackupChangesNothing() async throws {
        let app = try await Installation()
        _ = try await app.restore(Self.backup, passphrase: Self.passphrase)
        let before = try await app.contents()
        _ = try await app.runtime.start()

        let plain = try Self.plainBackup(in: app.root)
        let whole = try Data(contentsOf: URL(fileURLWithPath: plain))
        let cut = app.root + "/cut.visionbak"
        try whole.prefix(whole.count / 2).write(to: URL(fileURLWithPath: cut))
        var bytes = [UInt8](try Data(contentsOf: URL(fileURLWithPath: Self.backup)))
        bytes[bytes.count / 2] ^= 1
        let flipped = app.root + "/flipped.visionbak.enc"
        try Data(bytes).write(to: URL(fileURLWithPath: flipped))
        let refused: [(String, String?)] = [(cut, nil), (flipped, Self.passphrase), (Self.backup, "wrong")]
        for (path, passphrase) in refused {
            await #expect(throws: BackupFailure.self, "\(path)") { try await app.restore(path, passphrase: passphrase) }
        }
        #expect(try await app.status("/api/transactions?limit=5") == 200)
        let after = try await app.contents()
        // The app reviews its payee patterns at a start, which is no part of a restore.
        for (name, table) in before where name != "recipient_pattern_reviews" {
            #expect(after[name]?.lines(table.columns) == table.lines(table.columns), "\(name)")
        }
        await app.remove()
    }

    /// The old app's database file itself, still open there: its newest changes are in the file beside it.
    @Test func anOpenElectronDatabaseIsRefusedInsteadOfLosingChanges() async throws {
        let app = try await Installation()
        let opened = try BackupBundle.open(Self.backup, passphrase: Self.passphrase, temporaryParent: app.root)
        let file = app.root + "/vision.sqlite3"
        try FileManager.default.copyItem(atPath: opened.databasePath, toPath: file)
        opened.cleanup()
        let old = try Installation.contents(file)

        var writer: SQLiteConnection? = try MigrationRunner.open(file, role: .writer)
        try writer?.execute("UPDATE accounts SET name = 'Renamed' WHERE id = 1")
        #expect((BackupFiles.size(file + "-wal") ?? 0) > 0)
        await #expect { try await app.restore(file) } throws: {
            ($0 as? BackupFailure)?.message.contains("create a backup there") == true
        }
        #expect(try await app.status("/api/accounts") == 200)

        writer = nil
        _ = try await app.restore(file)
        let new = try await app.contents()
        #expect(new["accounts"]?.lines(["name"]) != old["accounts"]?.lines(["name"]))
        #expect(new["transactions"]?.rows.count == old["transactions"]?.rows.count)
        await app.remove()
    }
}
