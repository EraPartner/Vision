import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// A category write refills the dashboard aggregate tables from the ledger.
@Suite struct MaterializedViewTests {
    /// Both tables hold what the ledger holds: per category over all time, and per month and
    /// category over the last twelve months. Inactive transactions and transfers count nowhere, and a
    /// payment for which the user chose no category does not take the payee's default (ADR-301).
    @Test func aRefreshFillsBothTables() async throws {
        let corpus = try JSONDecoder().decode(
            ParityTests.Corpus.self,
            from: Data(contentsOf: ParityTests.corpusDirectory.appendingPathComponent("categories.json")))
        let file = try ParityTests.migratedDatabase(seed: corpus.seed)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        let rows = try await database.run { session in
            // Payee 1 defaults to category 3; the seed's own row is years old.
            for (id, amount, category, active, transfer) in [
                (2, "10.25", "NULL", 1, 0), (3, "-4.1", "NULL", 1, 0), (4, "-7", "4", 1, 0), (5, "-100", "4", 0, 0),
                (6, "-200", "4", 1, 1), (7, "-3", "NULL", 1, 0),
            ] {
                _ = try session.rows(
                    """
                    INSERT INTO transactions
                      (id, date, amount, currency, recipient_id, category_id, category_is_none, is_active, is_transfer,
                       created_at, updated_at)
                    VALUES (\(id), today(), vision_numeric('\(amount)', 18, 4), 'EUR', 1, \(category), \(id == 7 ? 1 : 0),
                      \(active), \(transfer), now(), now())
                    """)
            }
            return try session.rows("SELECT date_trunc('month', today()) AS month").map { try $0.text("month") }
        }
        try await MaterializedViewRefresher(database: database).refresh()
        let (months, totals) = try await database.run { session in
            (
                try session.rows(
                    """
                    SELECT month_start, category_name, transaction_count, total_income, total_spending, net_amount
                    FROM mv_monthly_summary ORDER BY category_name
                    """
                ).map { row in
                    [
                        try row.text("month_start"), try row.text("category_name"),
                        String(try row.int64("transaction_count")), try row.text("total_income"),
                        try row.text("total_spending"), try row.text("net_amount"),
                    ]
                },
                try session.rows("SELECT name, count, total FROM mv_category_totals ORDER BY name").map {
                    [try $0.text("name"), String(try $0.int64("count")), try $0.text("total")]
                }
            )
        }
        let month = try #require(rows.first)
        #expect(
            months == [
                [month, "FOOD:GROCERIES", "2", "10.2500", "-4.1000", "6.1500"],
                [month, "FOOD:RESTAURANTS", "1", "0", "-7.0000", "-7.0000"],
                [month, "UNCATEGORISED", "1", "0", "-3.0000", "-3.0000"],
            ])
        #expect(
            totals == [
                ["FOOD:GROCERIES", "2", "6.1500"], ["FOOD:RESTAURANTS", "2", "-19.5000"],
                ["UNCATEGORISED", "1", "-3.0000"],
            ])
    }

    /// ADR-282: a refresh rewrites derived rows only, so it leaves the response caches' write
    /// stamp where the source write put it.
    @Test func aRefreshKeepsTheWriteStamp() async throws {
        let corpus = try JSONDecoder().decode(
            ParityTests.Corpus.self,
            from: Data(contentsOf: ParityTests.corpusDirectory.appendingPathComponent("categories.json")))
        let file = try ParityTests.migratedDatabase(seed: corpus.seed)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        let views = MaterializedViewRefresher(database: database)

        let before = try await database.run { $0.changeStamp() }
        try await views.refresh()
        try await views.refresh()
        let (refreshed, filled) = try await database.run { session in
            (session.changeStamp(), try session.rows("SELECT category_id FROM mv_category_totals").count)
        }
        #expect(filled > 0)
        #expect(refreshed == before)

        let written = try await database.run { session in
            _ = try session.rows("UPDATE categories SET updated_at = updated_at WHERE id = 4")
            return session.changeStamp()
        }
        #expect(written != before)
    }

    @Test func aCategoryWriteRefillsTheTables() async throws {
        let corpus = try JSONDecoder().decode(
            ParityTests.Corpus.self,
            from: Data(contentsOf: ParityTests.corpusDirectory.appendingPathComponent("categories.json")))
        let file = try ParityTests.migratedDatabase(seed: corpus.seed)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let database = BackendDatabase(path: file.path, time: ParityTests.recorderTime)
        let views = MaterializedViewRefresher(
            database: database, timing: .init(debounce: .milliseconds(20), maxWait: .milliseconds(200)))
        let backend = InProcessBackend.live(
            .init(database: database, fetcher: ParityTests.StubFetcher(stubs: [:]), views: views))
        let transport = RoutingAPITransport(backend: backend)
        let url = try #require(URL(string: "http://127.0.0.1:3001/api/categories/tree/4"))
        let response = try await transport.send(
            APIRequest(
                method: .patch, url: url, headers: ["Content-Type": "application/json"],
                body: Data(#"{"name":"dining"}"#.utf8)))
        #expect(response.status == 200)

        var totals: [[String]] = []
        for _ in 0..<200 {
            totals = try await database.run { session in
                try session.rows("SELECT category_id, name, count FROM mv_category_totals ORDER BY category_id").map {
                    [String(try $0.int64("category_id")), try $0.text("name"), String(try $0.int64("count"))]
                }
            }
            if !totals.isEmpty { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(totals == [["4", "FOOD:DINING", "1"]])
    }
}
