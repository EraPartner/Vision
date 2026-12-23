import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The native accounts service of ADR-275: the screens' account reads and mutations served
/// from the in-process areas, beside the envelope path the parity corpus replays.
@Suite struct BackendAccountsServiceTests {
    static let seed: [String] = [
        """
        INSERT INTO accounts (id, name, display_name, institution, currency, type, liquidity_class, spendable,
        in_net_worth, tax_wrapper, owner, multi_currency_cash, has_cash_sleeve, funding_account_id, is_active,
        closed_at, created_at, updated_at, import_identity) VALUES
        (1, 'Main', 'Main account', 'KBC', 'EUR', 'checking', 'liquid', 1, 1, 'none', 'me', 0, 1, NULL, 1, NULL,
        '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z', '00000000-0000-4000-8000-000000000001'),
        (2, 'Travel', NULL, NULL, 'USD', 'savings', 'semi_liquid', 0, 1, 'none', 'joint', 1, 1, NULL, 1, NULL,
        '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z', '00000000-0000-4000-8000-000000000002'),
        (3, 'Old', NULL, NULL, 'EUR', 'checking', 'liquid', 1, 0, 'none', 'partner', 0, 1, NULL, 0,
        '2025-02-01T08:00:00.000000Z',
        '2025-02-01T08:00:00.000000Z', '2025-03-01T09:00:00.000000Z', '00000000-0000-4000-8000-000000000003')
        """
    ]

    static func service() throws -> (BackendAccountsService, URL) {
        let file = try ParityTests.migratedDatabase(seed: seed)
        let dependencies = InProcessBackend.AppDependencies(database: BackendDatabase(path: file.path))
        return (BackendAccountsService(dependencies: dependencies), file)
    }

    @Test func statementReplacementsKeepDistinctReadingsInWriteOrder() async throws {
        let (service, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let id = AccountID(rawValue: 1)
        for (day, value) in [("2025-03-03", 12), ("2025-03-03", 12), ("2025-03-03", 14), ("2025-03-01", 15)] {
            try await service.setStatementBalance(id: id, currency: .eur, balance: Decimal(value), date: day)
        }
        let readings = try await service.statementHistory(id: id, currency: .eur)
        #expect(readings?.map(\.balance) == [14, 12])
        let usd = try CurrencyCode(validating: "USD")
        #expect(try await service.statementHistory(id: id, currency: usd) == [])
        let current = try await service.accounts(active: "all").first { $0.id == id }
        #expect(current?.statementBalances?.first?.balance == 15)
    }

    @Test func listsTheAccounts() async throws {
        let (service, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let all = try await service.accounts(active: "all")
        #expect(all.map(\.name) == ["Main", "Old", "Travel"])
        let active = try await service.accounts(active: "true")
        #expect(active.map(\.id) == [1, 2].map(AccountID.init(rawValue:)))
    }

    @Test func createsUpdatesAndDeletesAnAccount() async throws {
        let (service, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let id = try await service.createAccount(
            OpenAPI.AccountCreate(
                name: "Cash", currency: .eur, type: .checking, liquidityClass: .liquid, owner: .me))
        #expect(id.rawValue > 0)
        var patch = AccountPatch()
        patch.displayName = .some("Pocket")
        try await service.updateAccount(id: id, patch: patch)
        let all = try await service.accounts(active: "all")
        let created = try #require(all.first { $0.id == id })
        #expect(created.displayName == "Pocket")
        try await service.deleteAccount(id: id)
        #expect(try await service.accounts(active: "all").contains { $0.id == id } == false)
    }

    @Test func totalsConvertIntoTheTargetCurrency() async throws {
        let (service, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let totals = try await service.accountTotals(currency: .eur)
        #expect(totals.currency.rawValue == "EUR")
        #expect(totals.netCash.total == 0)
    }

    @Test func statementBalancePersistsOnTheAccount() async throws {
        let (service, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try await service.setStatementBalance(
            id: AccountID(rawValue: 1), currency: .eur, balance: Decimal(string: "12.50")!, date: "2025-03-02")
        let warning = try await service.setOpeningBalance(
            id: AccountID(rawValue: 1), balance: Decimal(string: "10")!, date: "2025-03-02", currency: .eur)
        #expect(warning == nil)
        let all = try await service.accounts(active: "all")
        #expect(all.first { $0.id == AccountID(rawValue: 1) } != nil)
    }

    @Test func deletingAMissingAccountFailsAsNotFound() async throws {
        let (service, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        await #expect(throws: DomainError.self) {
            try await service.deleteAccount(id: AccountID(rawValue: 9_999))
        }
    }
}
