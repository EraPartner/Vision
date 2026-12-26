import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// What the app shows of the ledger is never older than the ledger (ADR-297).
@Suite struct LedgerAnswerTests {
    private static func database(_ extra: [String] = []) throws -> BackendDatabase {
        try AstraReportBackendTests.database(extra)
    }

    private static func service(_ database: BackendDatabase) -> BackendHomeService {
        BackendHomeService(database: database, caches: BackendResponseCaches())
    }

    /// Home reads its months again right after a write.
    @Test func homesMonthsFollowTheWriteBeforeThem() async throws {
        let database = try Self.database()
        let home = Self.service(database)
        let today = try await database.run { $0.today() }
        func spent() async throws -> Decimal? {
            try await home.homeMonthly(currency: .eur, exclusions: InsightExclusions()).months.last?.total_spending
        }
        #expect(try await spent() == 0)
        try await database.run { session in
            for statement in [
                AstraReportBackendTests.transaction(id: 1, date: today, amount: "-12.5"),
                // What the TypeScript would have answered from.
                "INSERT INTO mv_monthly_summary (month_start, month, year, currency, transaction_count, total_income,"
                    + " total_spending, net_amount, category_id_key, category_name) VALUES"
                    + " (date_trunc('month', today()), 1, 2026, 'EUR', 1, '0', '-99', '-99', -1, 'UNCATEGORISED')",
            ] { _ = try session.write(statement) }
        }
        #expect(try await spent() == -12.5)
        try await database.run { session in
            _ = try session.write("UPDATE transactions SET amount = vision_numeric('-20', 18, 4)")
        }
        #expect(try await spent() == -20)
    }

    /// A stored forecast goes with the first write to anything it was computed from, and stays for
    /// any other write.
    @Test(arguments: [
        ("INSERT INTO categories (id, general, detail, name) VALUES (90, 'Zoo', 'Zoo', 'ZOO')", 0),
        ("UPDATE recipients SET name = name || '!'", 0),
        ("UPDATE accounts SET name = 'Other' WHERE id = 1", 1),
        ("DELETE FROM transactions WHERE id = 99", 1),
    ]) func aStoredForecastGoesWithItsInputs(statement: String, kept: Int) async throws {
        let database = try Self.database([
            "INSERT INTO cashflow_forecast_mc_rolling (today_iso, days_back, days_forward, filter_hash, payload)"
                + " VALUES ('2026-01-05', 30, 30, 'k', '{}')"
        ])
        try await database.run { session in _ = try session.write(statement) }
        let stored = try await database.run { try $0.rows("SELECT 1 FROM cashflow_forecast_mc_rolling").count }
        #expect(stored == kept)
    }

    @Test func theForecastTablesAndTheirInputsExist() async throws {
        let names = try await Self.database().run { session in
            Set(try session.rows("SELECT name FROM sqlite_schema WHERE type = 'table'").map { try $0.text("name") })
        }
        #expect(StoredForecasts.inputs.union(StoredForecasts.tables).isSubset(of: names))
        #expect(StoredForecasts.inputs.isDisjoint(with: StoredForecasts.tables))
    }
}
