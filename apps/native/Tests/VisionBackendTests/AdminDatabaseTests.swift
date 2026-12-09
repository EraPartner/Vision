import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The admin database-maintenance logic a corpus cannot pin. `GET /api/admin/database/stats`
/// reports the host's own database file and its dbstat page accounting, whose bytes differ
/// between the recording host and the replay host, so the route is exempt from the corpora
/// (as `getAiModelFit` is for `os.totalmem()`) and pinned here instead: `prettySize`'s
/// vectors, the catalog's table list, the per-table counts, the maintenance bookkeeping the
/// vacuum route keeps, and the sort order of the stats answer.
@Suite struct AdminDatabaseTests {
    /// The admin corpus's seed, which the stats reads count.
    private static func adminSeed() throws -> [String] {
        let corpus = try JSONDecoder().decode(
            ParityTests.Corpus.self,
            from: Data(
                contentsOf: ParityTests.corpusDirectory.appendingPathComponent("adminDatabase.json")))
        return corpus.seed
    }

    /// `prettySize`, against values the TypeScript route printed for the same bytes.
    @Test func prettySizeMatchesTheTypeScriptRoute() {
        let cases: [(Int64, String)] = [
            (0, "0 bytes"),
            (1, "1 bytes"),
            (512, "512 bytes"),
            (10240, "10 kB"),
            (10241, "10 kB"),
            (20479, "20 kB"),
            (20480, "20 kB"),
            (1048576, "1024 kB"),
            (10485760, "10 MB"),
            (10485761, "10 MB"),
            (2147483648, "2048 MB"),
            (1099511627776, "1024 GB"),
            (1125899906842624, "1024 TB"),
            (-512, "-512 bytes"),
        ]
        for (bytes, text) in cases {
            #expect(AdminDatabaseArea.prettySize(bytes) == text, "\(bytes)")
        }
    }

    /// The stats answer's shape over the migrated, seeded database: the catalog's user
    /// tables with their counts, the null bookkeeping before the first vacuum, and the
    /// largest-first sort.
    @Test func statsCountsTablesAndSortsThem() async throws {
        let seed = try Self.adminSeed()
        let file = try ParityTests.migratedDatabase(seed: seed)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        let state = AdminDatabaseArea.State()
        let answer = try await database.run { session in
            try AdminDatabaseArea.stats(session, path: file.path, state: state)
        }
        guard let data = answer.data.objectValue,
            case .array(let tables)? = data["tables"],
            case .string(let dbSize)? = data["db_size"]
        else {
            Issue.record("the stats answer has no tables or db_size")
            return
        }
        #expect(!dbSize.isEmpty)
        #expect(tables.count > 20)
        let names = tables.compactMap { $0.objectValue?["table_name"]?.stringValue }
        #expect(names.contains("tags"))
        #expect(names.contains("mv_monthly_summary"))
        #expect(!names.contains("vision_sequences"))
        #expect(names.allSatisfy { !$0.hasPrefix("sqlite_") })
        // Largest first, by the recorded `size_bytes` order.
        let bytes = tables.compactMap { Int($0.objectValue?["size_bytes"]?.stringValue ?? "0") }
        #expect(bytes == bytes.sorted(by: >))
        // The seeded rows are counted, and the bookkeeping is null before the first vacuum.
        let tags = tables.first { $0.objectValue?["table_name"]?.stringValue == "tags" }?.objectValue
        #expect(tags?["live_rows"]?.stringValue == "2")
        #expect(tags?["last_vacuum"]?.stringValue == nil)
        #expect(tags?["last_analyze"]?.stringValue == nil)
    }

    /// The vacuum route's bookkeeping: a run stamps the whole file and the requested
    /// table, and an unknown table answers the route's 400 before anything runs.
    @Test func vacuumStampsTheMaintenanceBookkeeping() async throws {
        let seed = try Self.adminSeed()
        let file = try ParityTests.migratedDatabase(seed: seed)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        let state = AdminDatabaseArea.State()
        let all = try await database.run { session in
            try AdminDatabaseArea.vacuum(session, table: nil, state: state)
        }
        guard let data = all.data.objectValue, data["vacuumed"]?.stringValue == "all"
        else {
            Issue.record("the vacuum answer is not {vacuumed: all}")
            return
        }
        let stamped = try await database.run { session in
            try AdminDatabaseArea.stats(session, path: file.path, state: state)
        }
        guard let tables = stamped.data.objectValue?["tables"]?.arrayValue else {
            Issue.record("the second stats answer has no tables")
            return
        }
        for table in tables {
            #expect(table.objectValue?["last_vacuum"]?.stringValue != nil)
            #expect(table.objectValue?["last_analyze"]?.stringValue != nil)
        }
        let tags = try await database.run { session in
            try AdminDatabaseArea.vacuum(session, table: "tags", state: state)
        }
        #expect(tags.data.objectValue?["vacuumed"]?.stringValue == "tags")
        do {
            _ = try await database.run { session in
                try AdminDatabaseArea.vacuum(session, table: "nope", state: state)
            }
            Issue.record("an unknown table must not vacuum")
        } catch let error as BackendHTTPError {
            #expect(error.status == 400)
            #expect(error.message == "Unknown table: nope")
        }
    }

    /// `storageOf`'s declared-type kinds, including the DECIMAL_TEXT precision and scale.
    @Test func storageOfKinds() {
        func kind(_ declared: String) -> AdminColumnStorage.Kind {
            AdminDatabaseArea.storageOf(declared).kind
        }
        #expect(kind("INTEGER") == .integer)
        #expect(kind("int") == .integer)
        #expect(kind("SMALLINT") == .integer)
        #expect(kind("BIGINT") == .bigint)
        #expect(kind("REAL") == .real)
        #expect(kind("DOUBLE PRECISION") == .real)
        #expect(kind("TEXT") == .text)
        #expect(kind("") == .text)
        #expect(kind("BOOLEAN") == .boolean)
        #expect(kind("TIMESTAMPTZ_TEXT") == .timestamptz)
        #expect(kind("DATE_TEXT") == .date)
        #expect(kind("JSONB_TEXT") == .jsonb)
        #expect(kind("JSON_TEXT") == .json)
        #expect(kind("TEXT_ARRAY") == .array)
        #expect(kind("UUID_TEXT") == .uuid)
        #expect(kind("decimal_text (10, 8)") == .decimal)
        #expect(kind("DECIMAL_TEXT") == .decimal)
        let scaled = AdminDatabaseArea.storageOf("DECIMAL_TEXT(10, 8)")
        #expect(scaled.precision == 10)
        #expect(scaled.scale == 8)
        let plain = AdminDatabaseArea.storageOf("DECIMAL_TEXT")
        #expect(plain.precision == nil)
        #expect(plain.scale == nil)
    }

    /// `coerceValue`'s canonicalization and error wording, the way the corpus records it.
    @Test func coerceValueCanonicalizesAndReports() {
        func message(_ body: () throws -> WireValue) -> String {
            do { _ = try body(); return "" } catch let error as BackendHTTPError {
                return error.message
            } catch {
                return String(describing: error)
            }
        }
        #expect(
            (try? AdminDatabaseArea.coerceUuid(.string("{11111111-0000-4000-8000-000000000001}")))?
                .stringValue
                == "11111111-0000-4000-8000-000000000001")
        #expect(
            message { try AdminDatabaseArea.coerceUuid(.string("not-a-uuid")) }
                == "Invalid value for column type: invalid input syntax for type uuid: \"not-a-uuid\"")
        #expect(
            message { try AdminDatabaseArea.coerceInteger(.string("1e3"), .integer) }
                == "Invalid value for column type: invalid input syntax for type integer: \"1e3\"")
        #expect(
            message { try AdminDatabaseArea.coerceInteger(.number(1e30), .bigint) }
                == "Invalid value for column type: value \"1e+30\" is out of range for type bigint")
        #expect(
            (try? AdminDatabaseArea.coerceInteger(.string(" 42 "), .integer))?.numberValue == 42)
        #expect((try? AdminDatabaseArea.coerceBoolean(.string("off")))?.numberValue == 0)
        #expect((try? AdminDatabaseArea.coerceBoolean(.bool(true)))?.numberValue == 1)
        #expect(
            (try? AdminDatabaseArea.coerceValue(
                .string("2026-03-04T23:00:00Z"), AdminDatabaseArea.storageOf("DATE_TEXT")))?
                .stringValue == "2026-03-04")
        #expect(
            (try? AdminDatabaseArea.coerceValue(
                .object(WireObject([("a", .array([.int(1), .int(2)]))])),
                AdminDatabaseArea.storageOf("JSONB_TEXT")))?
                .stringValue == "{\"a\":[1,2]}")
    }

    /// The cursor text and the `__xmin` token, byte-for-byte against the corpus's recorded
    /// values: the screen 1 cursor of the tags corpus and seeded row 1's version token.
    @Test func cursorTextAndRowVersionMatchTheCorpus() async throws {
        let corpus = try JSONDecoder().decode(
            ParityTests.Corpus.self,
            from: Data(
                contentsOf: ParityTests.corpusDirectory.appendingPathComponent("adminDatabase.json")))
        let recorded = corpus.steps.first {
            $0.path.hasSuffix("/rows?limit=1") && $0.path.contains("tables/tags")
        }
        let wanted = try #require(recorded?.response.objectValue?["data"]?.objectValue?["nextCursor"]?.stringValue)
        let digest = AdminDatabaseArea.filtersDigest([])
        #expect(digest == "4f53cda18c2baa0c0354bb5f9a3ecbe5ed12ab4d8e11ba873c2f11161202b945")
        let built = AdminDatabaseArea.cursorText(
            table: "tags", orderColumns: ["id"], dir: "ASC", filtersDigest: digest, values: ["1"])
        #expect(AdminDatabaseArea.base64URLEncode(built) == wanted)
        #expect(AdminDatabaseArea.base64URLDecode(wanted).map { String(decoding: $0, as: UTF8.self) } == built)

        // The seeded row's version token, as the corpus's mutate step carried it.
        let file = try ParityTests.migratedDatabase(seed: corpus.seed)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        let token = try await database.run { session -> String in
            let info = try AdminDatabaseArea.tableInfo(session, "tags")
            let row = try session.row(
                "SELECT \(AdminDatabaseArea.rowVersionSql(info.columns)) AS __xmin FROM tags WHERE id = 1")
            return AdminDatabaseArea.rowVersionToken(try row?.text("__xmin") ?? "")
        }
        #expect(token == "36d1701e8334204fb0a2f9db58d6fab7")
    }
}
