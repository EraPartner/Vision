import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

@Suite struct InspectionHistoryTests {
    typealias Fixture = AstraReport4BackendTests

    @Test func linkedPlansIncludePausedRecordsAndRequireExactRelationships() async throws {
        let live = try Fixture.Live([
            Fixture.recipients, Fixture.account(1), Fixture.account(2),
            Fixture.transaction(id: 1, date: "2026-01-05", amount: "-100"),
            Fixture.transaction(id: 2, date: "2026-01-05", amount: "-100"),
            "INSERT INTO planned_transactions (id, planned_date, amount, currency, account_id, is_active) VALUES"
                + " (5, '2026-01-05', vision_numeric('-100', 18, 4), 'EUR', 1, 0),"
                + " (6, '2026-01-05', vision_numeric('-100', 18, 4), 'EUR', 2, 1)",
            "INSERT INTO planned_transaction_executions (planned_transaction_id, executed_transaction_id,"
                + " execution_date) VALUES (5, 1, '2026-01-05')",
        ])
        let service = BackendPlannedService(dependencies: InProcessBackend.AppDependencies(database: live.database))
        let executed = try await service.associatedPayments(.transaction(1))
        let unrelated = try await service.associatedPayments(.transaction(2))
        let first = try await service.associatedPayments(.account(1))
        let second = try await service.associatedPayments(.account(2))
        #expect(executed.map(\.id) == [5])
        #expect(unrelated.isEmpty)
        #expect(first.map(\.id) == [5])
        #expect(second.map(\.id) == [6])
    }

    @Test func splitHistoryKeepsOnlySelectedRepaymentsNewestFirst() async throws {
        let live = try Fixture.Live([
            Fixture.recipients, Fixture.account(1),
            Fixture.transaction(id: 1, date: "2026-01-05", amount: "-100"),
            Fixture.transaction(id: 2, date: "2026-01-05", amount: "-100"),
            "INSERT INTO transaction_splits (id, transaction_id, recipient_id, amount) VALUES"
                + " (1, 1, 2, vision_numeric('40', 18, 4)), (2, 2, 2, vision_numeric('40', 18, 4))",
            "INSERT INTO split_payments (split_id, amount, paid_at, note) VALUES"
                + " (1, vision_numeric('5', 18, 4), '2026-01-06', 'Cash'),"
                + " (2, vision_numeric('8', 18, 4), '2026-01-07', 'Other'),"
                + " (1, vision_numeric('9', 18, 4), '2026-01-08', 'Bank')",
        ])
        let rows = try await BackendSplitsService(database: live.database).repayments(splitId: 1)
        #expect(rows.map(\.paidAt.description) == ["2026-01-08", "2026-01-06"])
        #expect(rows.compactMap(\.note) == ["Bank", "Cash"])
        #expect(rows.map(\.amount) == [9, 5])
    }
}
