import Foundation
import Testing

@testable import VisionNativeCore

/// Regression tests for Astra report 12 (2026-12-15, audited commit 034f0d4d3), each finding named
/// by its number. All data is synthetic.
@MainActor
@Suite struct AstraReport12CoreTests {
    private func investment() throws -> PortfolioInvestment {
        try JSONDecoder().decode(
            PortfolioInvestment.self,
            from: Data(
                #"""
                {"id":71,"name":"Synthetic holding","asset_class":"stock","currency":"USD","current_price":100,
                "is_active":true,"price_provider":"manual","created_at":"2025-01-01","updated_at":"2025-01-01"}
                """#.utf8))
    }

    private func trade(fx: String = "0.9", fees: String = "2") throws -> PortfolioTransaction {
        try JSONDecoder().decode(
            PortfolioTransaction.self,
            from: Data(
                """
                {"id":9,"investment_id":71,"type":"buy","date":"2026-01-05","amount":100,"units":2,"price_per_unit":50,
                "currency":"USD","fx_rate_to_eur":\(fx),"fees":\(fees),"account_id":1,"is_recurring":false,
                "created_at":"2026-01-05","updated_at":"2026-01-05","income_recognition_role":"standard",
                "dividend_amount_convention":"unknown"}
                """.utf8))
    }

    // MARK: - Imports (1)

    /// Finding 1: the import card names a KBC statement KBC, although its rows look like Belfius.
    @Test func aKbcStatementIsDetectedAsKbc() {
        let row = "BE68539007547034;" + Array(repeating: "x", count: 17).joined(separator: ";")
        let file = "Rekeningnummer;Rubrieknaam;Naam;Munt\r\n\(row)\r\n"
        #expect(BankImportDetector.formats(file) == [.kbc])
        #expect(BankImportDetector.detect(Data(file.utf8), savedParsers: []) == .detected(.adapter("kbc")))
        #expect(BankImportDetector.formats("Laatste saldo;1,00 EUR\n\(row)") == [.belfius])
    }

    // MARK: - Trade form (7, 8)

    /// Finding 7: a new date drops the rate the form loaded for the old one, so the backend looks
    /// the new day's up; a typed rate stays, and the old date brings the old rate back.
    @Test func aNewTradeDateDropsTheLoadedRate() throws {
        let settings = NativeAppSettings(numberFormat: .us)
        func opened() throws -> PortfolioTradeDraft {
            PortfolioTradeDraft(investment: try investment(), transaction: try trade(), settings: settings)
        }
        func rate(_ draft: PortfolioTradeDraft) throws -> PortfolioWriteValue? {
            try draft.payload(format: .us, defaultBroker: nil).fields["fx_rate_to_eur"]
        }
        var draft = try opened()
        #expect(try rate(draft) == .number(Decimal(string: "0.9")!))
        draft.date = "2026-02-05"
        #expect(draft.fxRateToEur.isEmpty)
        #expect(try rate(draft) == nil)
        draft.date = "2026-01-05"
        #expect(draft.fxRateToEur == "0.9")
        #expect(draft == (try opened()))
        draft.date = "2026-02-05"
        draft.fxRateToEur = "0.85"
        draft.date = "2026-02-06"
        #expect(try rate(draft) == .number(Decimal(string: "0.85")!))
        // Clearing the rate of an unmoved trade still clears it.
        var cleared = try opened()
        cleared.fxRateToEur = ""
        #expect(try rate(cleared) == .null)
    }

    /// Finding 8: fees, taxes, units and recurrence typed for a Buy are not sent once the type
    /// hides them.
    @Test func hiddenFieldsAreNotSubmitted() throws {
        var draft = PortfolioTradeDraft(investment: try investment(), bookingCurrency: "EUR", today: "2026-01-05")
        draft.amount = "10"
        draft.units = "2"
        draft.pricePerUnit = "5"
        draft.fees = "2"
        draft.taxes = "1"
        draft.isRecurring = true
        draft.recurrenceEndDate = "2026-12-31"
        let buy = try draft.payload(format: .us, defaultBroker: nil).fields
        #expect(buy["fees"] == .number(2))
        #expect(buy["is_recurring"] == .bool(true))
        draft.type = .fee
        let fee = try draft.payload(format: .us, defaultBroker: nil).fields
        #expect(fee["amount"] == .number(10))
        #expect(fee["is_recurring"] == .bool(false))
        for key in ["fees", "taxes", "units", "price_per_unit", "recurrence_interval", "recurrence_end_date"] {
            #expect(fee[key] == nil, "\(key)")
        }
        // A hidden field that does not read as a number cannot block the form either.
        draft.fees = "x"
        #expect(throws: Never.self) { try draft.payload(format: .us, defaultBroker: nil) }
    }

    // MARK: - Transactions (12, 13)

    /// Finding 12: rows edited out of the filter do not push the next page past an unseen row.
    @Test func categorisingInPlaceDoesNotHideTheNextPage() async throws {
        let rows = (1...51).map { TxFixture.wire(id: TransactionID(rawValue: $0), categoryId: nil, category: nil) }
        let service = FakeTransactionsService(rows: rows)
        let (model, shell) = try await TxFixture.opened(service, route: "/transactions?uncategorised=true")
        defer { withExtendedLifetime(shell) {} }
        #expect(model.rows?.count == 50)
        for id in [1, 2] as [TransactionID] {
            await model.selectCategory(try #require(model.row(id)), categoryId: 5)
        }
        await model.loadMore()
        #expect(model.rows?.map(\.id) == rows.map(\.id))
        #expect(!model.hasMore)
    }

    /// Finding 12: with a whole page edited, one request still reaches the first unseen row.
    @Test func editingAWholePageStillReachesTheNextRow() async throws {
        let rows = (1...7).map { TxFixture.wire(id: TransactionID(rawValue: $0), recipientId: 1, recipient: "Bakery") }
        let service = FakeTransactionsService(rows: rows)
        let (model, shell) = try await TxFixture.opened(
            service, route: "/transactions?recipient_id=1", settings: NativeAppSettings(defaultPageSize: 3))
        defer { withExtendedLifetime(shell) {} }
        // Memo edits keep the rows in the filter, so the overlap is all rows already shown.
        for id in [1, 2, 3] as [TransactionID] {
            var patch = TransactionPatch()
            patch.memo = .some("Edited")
            _ = await model.update(id, patch: patch)
        }
        await model.loadMore()
        #expect(model.rows?.map(\.id) == [1, 2, 3, 4, 5, 6])
        // Payee edits take the rows out of it.
        for id in [4, 5, 6] as [TransactionID] {
            await model.selectRecipient(try #require(model.row(id)), recipientId: 2)
        }
        await model.loadMore()
        #expect(model.rows?.map(\.id) == [1, 2, 3, 4, 5, 6, 7])
        #expect(!model.hasMore)
    }

    /// Finding 13: opening another account's, payee's or category's transactions drops the search
    /// typed before; a filter changed on the screen keeps it.
    @Test func aDrilldownDropsTheEarlierSearch() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(6))
        let (model, shell) = try await TxFixture.opened(service)
        for route in ["/transactions?account_id=7", "/transactions?recipient_id=1", "/transactions?category_id=5"] {
            model.searchText = "coffee"
            await model.commitSearch()
            model.setNeedsCategory(true)
            await model.sync()
            #expect(model.query?.search == "coffee")
            shell.show(try #require(DestinationURL.Link(raw: route)))
            await model.sync()
            #expect(model.query?.search == "", "\(route)")
            #expect(model.searchText.isEmpty)
        }
    }
}
