import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Saves that touch several records land whole or not at all (ADR-296).
@Suite struct OneStepSavesTests {
    private static let stamp = AstraReportBackendTests.stamp

    /// Two open accounts and a closed one; the first holds 100.
    private static func services() throws -> InProcessBackend.AppDependencies {
        InProcessBackend.AppDependencies(
            database: try AstraReportBackendTests.database([
                "INSERT INTO accounts (id, name, currency, type, is_active, closed_at, created_at, updated_at, import_identity)"
                    + " VALUES (2, 'Savings', 'EUR', 'savings', 1, NULL, \(stamp), \(stamp),"
                    + " '00000000-0000-4000-8000-000000000002'), (3, 'Old', 'EUR', 'savings', 0, \(stamp), \(stamp), \(stamp),"
                    + " '00000000-0000-4000-8000-000000000003')",
                AstraReportBackendTests.transaction(id: 1, date: "2026-01-05", amount: "100"),
            ]))
    }

    private static func count(_ database: BackendDatabase, _ table: String) async throws -> Int64 {
        try await database.run { try $0.row("SELECT COUNT(*) AS n FROM \(table)")?.int64("n") } ?? 0
    }

    private static func transfer(
        to account: AccountID, named name: String, allowDuplicate: Bool = false
    ) throws -> NewTransfer {
        NewTransfer(
            date: try CalendarDay(validating: "2026-01-07"), from: .init(accountId: 1, accountName: "Main"),
            to: .init(accountId: account, accountName: name), amount: 40, currency: .eur, memo: "Savings",
            allowDuplicate: allowDuplicate)
    }

    // MARK: - A transfer

    @Test func aTransferRecordsBothLegsAndLinksThem() async throws {
        let dependencies = try Self.services()
        let service = BackendTransactionsService(dependencies: dependencies)
        let created = try await service.createTransfer(try Self.transfer(to: 2, named: "Savings"))
        let legs = try await dependencies.database.run { session in
            try session.rows(
                """
                SELECT t.id, t.account_id, t.amount, t.memo, t.is_transfer, t.transfer_peer_id, r.name AS payee
                FROM transactions AS t JOIN recipients AS r ON r.id = t.recipient_id WHERE t.id <> 1 ORDER BY t.id
                """
            ).map { row in
                "\(try row.int64("account_id")) \(try row.text("amount")) \(try row.text("memo"))"
                    + " \(try row.text("payee")) \(try row.int64("is_transfer"))"
                    + " \(try row.int64("transfer_peer_id") - row.int64("id"))"
            }
        }
        #expect(legs == ["1 -40.0000 SAVINGS SAVINGS 1 1", "2 40.0000 SAVINGS MAIN 1 -1"])
        #expect(created.inflow.rawValue == created.outflow.rawValue + 1)
        #expect(
            try await dependencies.database.run {
                try $0.row("SELECT account_id FROM transactions WHERE id = ?", [.integer(Int64(created.outflow.rawValue))])?
                    .int64("account_id")
            } == 1)
    }

    /// The same transfer again is the conflict that offers "Add anyway"; confirmed, it is stored with
    /// both legs.
    @Test func aRepeatedTransferIsStoredOnceItIsConfirmed() async throws {
        let dependencies = try Self.services()
        let service = BackendTransactionsService(dependencies: dependencies)
        _ = try await service.createTransfer(try Self.transfer(to: 2, named: "Savings"))
        await #expect {
            _ = try await service.createTransfer(try Self.transfer(to: 2, named: "Savings"))
        } throws: { error in
            if case .conflict? = error as? DomainError { return true }
            return false
        }
        #expect(try await Self.count(dependencies.database, "transactions") == 3)
        _ = try await service.createTransfer(try Self.transfer(to: 2, named: "Savings", allowDuplicate: true))
        #expect(try await Self.count(dependencies.database, "transactions WHERE is_transfer = 1") == 4)
    }

    /// A closed account refuses the inflow after the outflow and both payees were written; a transfer
    /// to its own account fails at the link.
    @Test(arguments: [AccountID(3), 1]) func aRefusedTransferLeavesNothing(to account: AccountID) async throws {
        let dependencies = try Self.services()
        let service = BackendTransactionsService(dependencies: dependencies)
        let payees = try await Self.count(dependencies.database, "recipients")
        await #expect(throws: (any Error).self) {
            _ = try await service.createTransfer(try Self.transfer(to: account, named: "Old"))
        }
        #expect(try await Self.count(dependencies.database, "transactions") == 1)
        #expect(try await Self.count(dependencies.database, "recipients") == payees)
        #expect(try await Self.count(dependencies.database, "manual_transaction_dedup_claims") == 0)
    }

    // MARK: - A holding with its first purchase

    @Test func aRefusedFirstPurchaseLeavesNoHolding() async throws {
        let dependencies = try Self.services()
        let service = BackendPortfolioService(dependencies: dependencies)
        let holding = PortfolioEditingPayload([
            "name": .string("Fund"), "asset_class": .string("etf"), "currency": .string("EUR"),
        ])
        func trade(_ type: String) -> PortfolioEditingPayload {
            PortfolioEditingPayload([
                "type": .string(type), "date": .string("2026-01-07"), "units": .number(2), "amount": .number(100),
                "price_per_unit": .number(50),
            ])
        }
        // Units that were never bought cannot be sold.
        await #expect(throws: (any Error).self) {
            _ = try await service.portfolioCreateInvestment(holding, firstPurchase: trade("sell"))
        }
        #expect(try await Self.count(dependencies.database, "investments") == 0)

        _ = try await service.portfolioCreateInvestment(holding, firstPurchase: trade("buy"))
        #expect(try await Self.count(dependencies.database, "investments") == 1)
        #expect(try await Self.count(dependencies.database, "portfolio_transactions") == 1)
    }

    // MARK: - A reading with its reconciliation

    @Test func aReadingIsSavedOnlyWithItsReconciliation() async throws {
        let dependencies = try Self.services()
        let service = BackendAccountsService(dependencies: dependencies)
        // The ledger already says 100, so there is nothing to settle.
        await #expect(throws: (any Error).self) {
            try await service.reconcile(
                id: 1, mode: .adjustment, currency: .eur, reading: StatementReading(balance: 100, date: "2026-01-31"))
        }
        #expect(try await Self.count(dependencies.database, "account_statement_balances") == 0)

        try await service.reconcile(
            id: 1, mode: .adjustment, currency: .eur, reading: StatementReading(balance: 120, date: "2026-01-31"))
        #expect(try await Self.count(dependencies.database, "account_statement_balances") == 1)
        #expect(
            try await dependencies.database.run {
                try $0.row("SELECT amount FROM transactions WHERE transfer_source = 'adjustment'")?.text("amount")
            } == "20.0000")
    }
}
