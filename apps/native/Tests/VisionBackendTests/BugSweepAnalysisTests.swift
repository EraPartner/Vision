import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The analysis engine (bug sweep, area A11).
@Suite struct BugSweepAnalysisTests {
    typealias Seed = BugSweepSnapshotsTests

    // MARK: - The time limit and Cancel (A11-1)

    /// A month list whose end test never matches, a counter without an end, and a join over a list
    /// that was built first: none of them reads a copied row while it runs. The last one stays
    /// inside one regular expression.
    static let endless = [
        "WITH m AS (SELECT '2025-01-01' AS d UNION ALL SELECT add_months(d, 1) FROM m WHERE d <> '2026-12-31')"
            + " SELECT max(d) FROM m",
        "WITH c AS (SELECT 1 AS n UNION ALL SELECT n + 1 FROM c) SELECT max(n) FROM c",
        "WITH c AS MATERIALIZED (SELECT 1 AS n UNION ALL SELECT n + 1 FROM c WHERE n < 3000)"
            + " SELECT count(*) FROM c a JOIN c b ON a.n <> b.n JOIN c d ON d.n <> b.n",
        "SELECT 'Bancontact Delhaize Gent 2025 reference 000123456789012345678901!' REGEXP '^(\\w+\\s?)+$' AS plain",
    ]

    static func failure(
        _ sql: String, timeoutMs: Double, cancelled: (@Sendable () -> Bool)? = nil
    ) -> String? {
        let request = AnalysisSandboxRequest(
            sql: sql, params: [], limit: 500, offset: 0, statementTimeoutMs: timeoutMs,
            startedAt: "2026-01-10T12:00:00.000Z", tables: [], cancelled: cancelled)
        guard case .failure(let message, let code) = AnalysisSandbox.run(request).last?.body else { return nil }
        return "\(code ?? "") \(message)"
    }

    @Test(.timeLimit(hangGuard(minutes: 1)), arguments: endless)
    func anEndlessQueryStopsAtTheTimeLimit(_ sql: String) {
        let start = ContinuousClock.now
        #expect(Self.failure(sql, timeoutMs: 200) == "57014 canceling statement due to statement timeout")
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test(.timeLimit(hangGuard(minutes: 1)), arguments: endless)
    func anEndlessQueryStopsOnCancel(_ sql: String) {
        let looks = Mutex(0)
        let answer = Self.failure(sql, timeoutMs: 30_000) {
            looks.withLock { count in
                count += 1
                return count > 3
            }
        }
        #expect(answer == "57014 canceling statement due to user request")
    }

    /// Cancel in the app stops the query, and the pages behind it load again.
    @Test(.timeLimit(hangGuard(minutes: 1))) func cancelFreesTheDatabase() async throws {
        let database = try Seed.database([])
        let id = "endless-query-1"
        let body = try AstraReport3BackendTests.json(
            #"{"mode":"sql","sql":"\#(Self.endless[1])","datasetIds":["transactions"],"requestId":"\#(id)"}"#)
        let ended = Mutex(false)
        let cancelled = Mutex(false)
        let running = Task {
            defer { ended.withLock { $0 = true } }
            try await database.run { session in _ = try AnalysisExecutionArea.execute(session, body) }
        }
        // Its own thread: in a busy test process a task can wait longer than the query's time limit.
        Thread.detachNewThread {
            while !ended.withLock({ $0 }) {
                if AnalysisExecutionArea.cancel(id)["cancelled"] == .bool(true) {
                    cancelled.withLock { $0 = true }
                    return
                }
                Thread.sleep(forTimeInterval: 0.005)  // lint:allow test-sleep polls until the query is there or has ended
            }
        }
        await #expect {
            try await running.value
        } throws: { error in
            (error as? BackendHTTPError)?.code == "ANALYSIS_CANCELLED_OR_TIMED_OUT"
        }
        #expect(cancelled.withLock { $0 })
        let accounts = try await database.run { session in try session.rows("SELECT id FROM accounts").count }
        #expect(accounts == 0)
    }

    /// A query that ends is answered in full, also with more steps than one look at the clock.
    @Test func aLongQueryWithinTheLimitIsAnswered() {
        let request = AnalysisSandboxRequest(
            sql: "WITH c AS (SELECT 1 AS n UNION ALL SELECT n + 1 FROM c WHERE n < 50000) SELECT sum(n) AS total FROM c",
            params: [], limit: 500, offset: 0, statementTimeoutMs: 30_000, startedAt: "2026-01-10T12:00:00.000Z",
            tables: [], cancelled: { false })
        guard case .result(_, let rows, _, _) = AnalysisSandbox.run(request).last?.body else {
            Issue.record("the query was stopped")
            return
        }
        #expect(rows.first?["total"]?.numberValue == 1_250_025_000)
    }

    // MARK: - Broker valuation history (A11-2)

    /// Two brokers in one month: without the account there is no month's total to compare, so the
    /// comparison says what to group by; grouped, each broker keeps its own value.
    @Test func aBrokerComparisonNeedsTheAccount() async throws {
        func snapshot(_ account: Int, _ name: String, _ date: String, _ value: String) -> String {
            "INSERT INTO portfolio_broker_snapshots (snapshot_date, currency, account_key, account_id, account_name,"
                + " value, invested, gain_loss) VALUES ('\(date)', 'EUR', 'account:\(account)', \(account), '\(name)',"
                + " '\(value)', '\(value)', '0.00')"
        }
        let database = try Seed.database([
            snapshot(1, "Bolero", "2025-06-30", "10000.00"), snapshot(2, "Degiro", "2025-06-30", "5000.00"),
        ])
        func comparison(groups: String) throws -> WireValue {
            try AstraReport3BackendTests.json(
                #"{"mode":"visual","plan":{"datasetId":"broker-history","fields":["date","account_key","value"]},"#
                    + #""requestId":"broker-comparison-1","workbench":{"time":{"dateColumn":"date","bucket":"month","#
                    + #""groupColumns":[\#(groups)],"valueColumns":["value"],"aggregation":"last"}}}"#)
        }
        let pooled = try comparison(groups: "")
        let perAccount = try comparison(groups: #""account_key""#)
        try await database.run { session throws in
            #expect {
                _ = try AnalysisExecutionArea.execute(session, pooled)
            } throws: { error in
                (error as? BackendHTTPError)?.message == "Time comparisons require grouping by account_key"
            }
            let rows = try AnalysisExecutionArea.execute(session, perAccount)["rows"]?.arrayValue ?? []
            let values = rows.compactMap { row -> String? in
                guard let key = row.objectValue?["account_key"]?.stringValue else { return nil }
                return "\(key) \(row.objectValue?["value"]?.wireString ?? "")"
            }
            #expect(values.sorted() == ["account:1 10000", "account:2 5000"])
        }
    }
}
