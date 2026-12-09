import Foundation
import Testing
@testable import VisionNativeCore

/// The in-process Demo generator. Its output for 2026-06-18 was compared byte for byte with
/// `packaging/electron/demo-db/generate.mts` when it was ported; the hash below pins it. A
/// change to the generated content must bump `DemoSeedGenerator.version` and this hash.
@Suite struct DemoSeedGeneratorTests {
    private static let anchor = "2026-06-18"
    private static let anchorSQLSha256 = "7eed22d0b74f18ff725be9c645f3729be7989baeda94c5eb62086ae1d126476c"

    @Test func theAnchorDateGivesThePinnedDataset() throws {
        let seed = try DemoSeedGenerator.generate(referenceDate: Self.anchor)
        #expect(seed.referenceDate == Self.anchor)
        #expect(
            seed.summary
                == DemoSeedSummary(
                    accounts: 6, transactions: 1_051, recipients: 53, investments: 10, portfolioTransactions: 93,
                    assetPriceHistory: 6_300, plannedTransactions: 8, transactionSplits: 6))
        #expect(sha256Hex(Data(seed.sql.utf8)) == Self.anchorSQLSha256)
        let lines = seed.sql.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.first == "-- Vision demo data (synthetic). Generated deterministically.")
        #expect(lines.last == "")
        #expect(
            lines.contains(
                "INSERT INTO transactions (id,date,amount,currency,account_id,recipient_id,category_id,is_active,memo,comment,balance,is_transfer,transfer_source) VALUES (1,'2024-01-25','3404.0000','EUR',1,1,1,1,'Loon januari 2024',NULL,'7157.9500',0,NULL);"
            ))
        #expect(
            lines.contains(
                "INSERT INTO account_statement_balances (account_id,currency,balance,balance_date) VALUES (1,'EUR','28003.3200','2026-06-18'),(2,'EUR','40097.6500','2026-06-18');"
            ))
        #expect(
            lines.contains(
                "INSERT INTO planned_transaction_loan_schedule (id,planned_transaction_id,installment_number,due_date,payment_amount,principal_amount,interest_amount,remaining_principal) VALUES (1,8,1,'2018-06-01','932.4800','565.8100','366.6700','219434.1900');"
            ))
        #expect(
            lines.contains(
                "INSERT INTO exchange_rates (id,currency_code,rate_to_eur,rate_date,is_latest) VALUES (900,'USD','0.8439177662','2026-06-18',1);"
            ))
    }

    @Test func generationIsDeterministic() throws {
        let first = try DemoSeedGenerator.generate(referenceDate: "2026-12-09")
        let second = try DemoSeedGenerator.generate(referenceDate: "2026-12-09")
        #expect(first == second)
    }

    /// The history shifts with the reference date: it ends on that day, and nothing in it
    /// happens later.
    @Test func theHistoryEndsOnTheReferenceDate() throws {
        let seed = try DemoSeedGenerator.generate(referenceDate: "2026-12-09")
        #expect(seed.summary == (try DemoSeedGenerator.generate(referenceDate: Self.anchor)).summary)
        #expect(seed.sql.contains("(1,'EUR','") && seed.sql.contains("','2026-12-09'),(2,'EUR','"))
        #expect(seed.sql.contains("'USD','0.8439177662','2026-12-09',1);"))
        #expect(seed.sql.contains("INSERT INTO tags (id,slug,color,is_active) VALUES (3,'holiday-2025','#f59e0b',1);"))
        var latest = ""
        for line in seed.sql.split(separator: "\n") where line.hasPrefix("INSERT INTO transactions ") {
            let date = line.split(separator: "'")[1]
            latest = max(latest, String(date))
        }
        #expect(latest == "2026-12-09")
    }

    /// Every table the summary names gets exactly one INSERT per row, which the fake database
    /// tool in these tests relies on.
    @Test func theSummaryCountsTheInsertedRows() throws {
        let seed = try DemoSeedGenerator.generate(referenceDate: "2028-02-29")
        let counts = seedTableCounts(seed.sql)
        for (table, rows) in seed.summary.tableCounts {
            #expect(counts[table] == rows, "\(table)")
        }
    }

    @Test(arguments: ["2026-02-30", "2026-13-01", "2026-00-10", "26-01-01", "2026-1-01", "2026-01-01T00:00:00Z", ""])
    func invalidReferenceDatesAreRefused(_ referenceDate: String) {
        let error = #expect(throws: NativeRuntimeError.self) {
            try DemoSeedGenerator.generate(referenceDate: referenceDate)
        }
        #expect(error?.code == "DEMO_REFERENCE_DATE_INVALID")
    }

    @Test func theReferenceDateIsTheUTCDay() {
        #expect(DemoSeedGenerator.referenceDate(for: Date(timeIntervalSince1970: 1_790_000_000)) == "2026-09-21")
        #expect(DemoSeedGenerator.referenceDate(for: Date(timeIntervalSince1970: -1)) == "1969-12-31")
        #expect(DemoSeedGenerator.referenceDate(for: Date(timeIntervalSince1970: 951_782_400)) == "2000-02-29")
    }

    /// `decimalText` rounds like JavaScript's `toFixed` (the exact binary value, an exact
    /// half away from zero) and never writes a negative zero.
    @Test(arguments: [
        (0.125, 2, 4, "0.1300"), (1.005, 2, 4, "1.0000"), (99.995, 2, 4, "100.0000"), (-0.004, 2, 4, "0.0000"),
        (-1.5, 0, 0, "-2"), (2.5, 0, 0, "3"), (-0.5, 0, 0, "-1"), (1e-7, 4, 4, "0.0000"),
        (1_234.5678, 2, 4, "1234.5700"), (-932.4815, 2, 4, "-932.4800"), (0, 4, 8, "0.00000000"),
    ] as [(Double, Int, Int, String)])
    func decimalTextMatchesToFixed(_ value: Double, _ places: Int, _ scale: Int, _ expected: String) throws {
        #expect(try DemoSeedGenerator.decimalText(value, places: places, scale: scale) == expected)
    }

    @Test func decimalsThatDoNotFitTheirColumnAreRefused() {
        #expect(throws: NativeRuntimeError.self) { try DemoSeedGenerator.decimalText(1, places: 4, scale: 2) }
        #expect(throws: NativeRuntimeError.self) { try DemoSeedGenerator.decimalText(.nan, places: 2, scale: 4) }
    }

    @Test func mathRoundTakesHalvesTowardPositiveInfinity() {
        #expect(DemoSeedGenerator.jsRound(2.5) == 3)
        #expect(DemoSeedGenerator.jsRound(-2.5) == -2)
        #expect(DemoSeedGenerator.jsRound(-2.6) == -3)
        #expect(DemoSeedGenerator.jsRound(0.49999999999999994) == 0)
    }
}
