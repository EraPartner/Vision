import Foundation
import Testing

@testable import VisionNativeCore

/// What Vision takes from the text of a receipt.
@Suite struct ReceiptReadingTests {
    private static let today = PlannedDay(year: 2026, month: 12, day: 24)

    /// One row per text; a tab puts the rest of it at the right edge as a piece of its own.
    private static func lines(_ rows: [String]) -> [ReceiptLine] {
        rows.enumerated().flatMap { index, row in
            row.split(separator: "\t").enumerated().map { column, text in
                // The right column of a photo sits a little lower.
                ReceiptLine(
                    String(text), middle: 0.02 * Double(index + 1) + (column == 0 ? 0 : 0.004), height: 0.015,
                    left: column == 0 ? 0.1 : 0.7)
            }
        }
    }

    private static func read(_ rows: [String], monthFirst: Bool = false) -> ReceiptReading {
        ReceiptReading(lines: lines(rows), today: today, monthFirst: monthFirst)
    }

    private func amount(_ text: String) -> Decimal? { Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) }

    @Test func aDutchSupermarketReceipt() {
        let receipt = Self.read([
            "DELHAIZE", "Meir 78", "2000 Antwerpen", "Kassa 4  Bon 1123  23/12/2026 17:42", "Melk\t1,29",
            "Brood 2 x 2,45\t4,90", "SUBTOTAAL\t26,19", "KORTING\t-1,99", "TOTAAL\t€ 24,20", "BANCONTACT\t24,20",
            "BTW 6,00%\t22,83\t1,37", "Plus-punten\t120,00",
        ])
        #expect(receipt.amount == amount("24.20"))
        #expect(receipt.currency?.rawValue == "EUR")
        #expect(receipt.day == PlannedDay(year: 2026, month: 12, day: 23))
        #expect(receipt.merchant == "DELHAIZE")
    }

    @Test func cashAndChangeAreNotTheTotal() {
        let receipt = Self.read(["Café Zuid", "Koffie\t3,20", "Taart\t4,80", "CONTANT\t50,00", "TERUG\t42,00", "Bedankt!"])
        #expect(receipt.amount == amount("4.80"))
        let totalled = Self.read(["Café Zuid", "Koffie\t3,20", "Totaal\t8,00", "Contant\t50,00", "Wisselgeld\t42,00"])
        #expect(totalled.amount == amount("8"))
    }

    @Test func theAmountToPayGoesBeforeATotal() {
        let invoice = Self.read([
            "Factuur 2026-118", "Loodgieter Peeters BV", "Factuurdatum: 2 december 2026", "Vervaldatum: 01/01/2027",
            "Totaal excl. btw\t1.000,00", "Btw 21%\t210,00", "Totaal incl. btw\t1.210,00", "Voorschot\t-210,00",
            "Te betalen\t1.000,00 EUR",
        ])
        #expect(invoice.amount == amount("1000"))
        #expect(invoice.day == PlannedDay(year: 2026, month: 12, day: 2))
        #expect(invoice.merchant == "Loodgieter Peeters BV")
    }

    @Test func aFrenchReceiptWithTheTaxOnTheRow() {
        let receipt = Self.read(["BOULANGERIE PAUL", "Le 05.12.26 à 08:12", "TOTAL TTC 12,40 dont TVA 0,65", "CB\t12,40"])
        #expect(receipt.amount == amount("12.40"))
        #expect(receipt.day == PlannedDay(year: 2026, month: 12, day: 5))
        #expect(receipt.currency == nil)
    }

    @Test func aLargeTotalBelowItsWord() {
        let receipt = Self.read(["Blue Bottle", "Dec 3, 2026", "Total", "$1,234.50", "Visa ending 1234"])
        #expect(receipt.amount == amount("1234.50"))
        #expect(receipt.currency?.rawValue == "USD")
        #expect(receipt.day == PlannedDay(year: 2026, month: 12, day: 3))
    }

    @Test(arguments: [
        ("24,20", "24.20"), ("1.234,56", "1234.56"), ("1,234.56", "1234.56"), ("1 234,56", "1234.56"),
        ("1'234.50", "1234.50"), ("€24.20", "24.20"), ("EUR 7,00", "7"), ("12 345 678,90", "12345678.90"),
    ])
    func amountsInAnySeparators(_ text: String, _ value: String) {
        #expect(ReceiptAmounts.all(in: text) == [amount(value)].compactMap(\.self))
    }

    @Test(arguments: ["24.12.2026", "24.12.26", "21,00 %", "10:12", "0,452 kg", "09 123.45.67", "2026-12-24", "1234"])
    func numbersThatAreNotAmounts(_ text: String) {
        #expect(ReceiptAmounts.all(in: text).isEmpty)
    }

    @Test(arguments: [
        ("24/12/2026", 24, 12), ("2026-12-03", 3, 12), ("3-12-26", 3, 12), ("12/31/2025", 31, 12), ("7 déc. 2026", 7, 12),
        ("1 maart 2026", 1, 3), ("5. joulukuuta 2026", 5, 12), ("24-DEC-26", 24, 12),
    ])
    func dates(_ text: String, _ day: Int, _ month: Int) {
        let found = Self.read(["Shop", text]).day
        #expect(found?.day == day && found?.month == month)
    }

    @Test func theAppsDateOrderDecidesAnUnclearDate() {
        #expect(Self.read(["03/04/2026"]).day == PlannedDay(year: 2026, month: 4, day: 3))
        #expect(Self.read(["03/04/2026"], monthFirst: true).day == PlannedDay(year: 2026, month: 3, day: 4))
        // Only one of the two is not in the future.
        #expect(Self.read(["31/12/2026", "20/12/2026"]).day == PlannedDay(year: 2026, month: 12, day: 20))
        #expect(Self.read(["2 Mars 24,00", "30/02/2026"]).day == nil)
    }

    @Test func nothingToRead() {
        let empty = Self.read([])
        #expect(empty.amount == nil && empty.day == nil && empty.merchant == nil && empty.currency == nil)
        #expect(Self.read(["Thank you", "www.shop.example"]).amount == nil)
    }

    @Test func aTiltedPhotoKeepsItsRows() {
        // Each piece to the right sits lower than the one before it.
        let rows = ReceiptReading.rows([
            ReceiptLine("24,20", middle: 0.512, height: 0.02, left: 0.8),
            ReceiptLine("TOTAAL", middle: 0.5, height: 0.02, left: 0.1),
            ReceiptLine("EUR", middle: 0.506, height: 0.02, left: 0.5),
            ReceiptLine("Bancontact", middle: 0.53, height: 0.02, left: 0.1),
        ])
        #expect(rows == ["TOTAAL EUR 24,20", "Bancontact"])
    }

    @Test func aKnownPayeeIsFoundByItsWholeName() {
        let reading = Self.read(["AH to go", "Albert Heijn 1204", "Centraal Station", "Totaal\t4,00"])
        let known = [
            TxFixture.recipient(1, "Albert"), TxFixture.recipient(2, "Albert Heijn"), TxFixture.recipient(3, "Station Zuid"),
        ]
        #expect(reading.payee(among: known)?.id == 2)
        #expect(reading.payeeSearches.contains("Heijn"))
        #expect(reading.payeeSearches.first == "AH to go")
        // A branch is only taken when it is the only one.
        let shop = Self.read(["Colruyt", "Totaal\t4,00"])
        let branch = TxFixture.recipient(4, "Colruyt Gent")
        #expect(shop.payee(among: [branch, branch])?.id == 4)
        #expect(shop.payee(among: [branch, TxFixture.recipient(5, "Colruyt Aalst")]) == nil)
        #expect(shop.payee(among: [TxFixture.recipient(6, "Garage")]) == nil)
    }

    @Test(arguments: NumberFormat.allCases)
    func anAmountIsWrittenAsTheFieldReadsIt(_ format: NumberFormat) throws {
        for value in ["24.20", "1234.5", "0.05", "1234567.89"].compactMap({ amount($0) }) {
            #expect(LocaleNumber.parse(LocaleNumber.money(value, format: format), format: format) == value)
        }
        #expect(LocaleNumber.money(try #require(amount("24.2")), format: .eu) == "24,20")
    }
}

/// Receipts in the Add transaction sheet.
@Suite @MainActor struct AddTransactionReceiptTests {
    private static let receipt = [
        ReceiptLine("Bakery Janssens", middle: 0.1, height: 0.02, left: 0.1),
        ReceiptLine("10/10/2026", middle: 0.2, height: 0.02, left: 0.1),
        ReceiptLine("Totaal", middle: 0.3, height: 0.02, left: 0.1),
        ReceiptLine("€ 12,50", middle: 0.3, height: 0.02, left: 0.8),
    ]
    private static let file = AttachmentUpload(name: "scan.pdf", contentType: "application/pdf", data: Data("%PDF".utf8))

    private func opened(
        _ service: FakeTransactionsService = FakeTransactionsService(rows: TxFixture.rows(2)),
        lines: [ReceiptLine] = receipt
    ) async throws -> (TransactionsModel, NativeShellModel, AddTransactionModel) {
        let (model, shell) = try await TxFixture.opened(service, pickers: AddTransactionTests.pickers())
        model.readText = { _ in lines }
        await model.pickers.load()
        model.requestAdd()
        return (model, shell, try #require(model.addForm))
    }

    @Test func aReceiptFillsInTheEmptyFields() async throws {
        let (model, shell, form) = try await opened()
        defer { withExtendedLifetime(shell) {} }
        await model.addReceipts([Self.file])
        #expect(form.draft.amount == "12,50")
        #expect(form.draft.date == "2026-10-10")
        #expect(form.draft.recipientId == 1)
        // The usual category of the payee comes along.
        #expect(form.draft.categoryId == 5)
        #expect(form.receipt?.filled == [.amount, .recipient, .date])
        #expect(form.suggestedPayee == nil)
        #expect(form.filesBeingRead == 0)
        #expect(form.isDirty)
        // The same file does not go along twice.
        await model.addReceipts([Self.file])
        #expect(form.files.count == 1)
        form.removeFile(try #require(form.files.first?.id))
        #expect(form.files.isEmpty && form.receipt == nil && form.draft.amount == "12,50")
    }

    @Test func whatWasTypedStays() async throws {
        let (model, shell, form) = try await opened()
        defer { withExtendedLifetime(shell) {} }
        form.setAmount("99")
        form.setDateChoice(.yesterday)
        await form.selectRecipient(2)
        await model.addReceipts([Self.file])
        #expect(form.draft.amount == "99")
        #expect(form.draft.date == "2026-10-11")
        #expect(form.draft.recipientId == 2)
        #expect(form.receipt?.filled == [])
    }

    @Test func aShopThatIsNoPayeeIsOffered() async throws {
        var lines = Self.receipt
        lines[0] = ReceiptLine("Fietsen Claes", middle: 0.1, height: 0.02, left: 0.1)
        let (model, shell, form) = try await opened(lines: lines)
        defer { withExtendedLifetime(shell) {} }
        await model.addReceipts([Self.file])
        #expect(form.draft.recipientId == nil)
        #expect(form.suggestedPayee == "Fietsen Claes")
        form.setKind(.transfer)
        #expect(form.suggestedPayee == nil)
    }

    @Test func anotherCurrencyIsPointedOut() async throws {
        var lines = Self.receipt
        lines[3] = ReceiptLine("$ 12.50", middle: 0.3, height: 0.02, left: 0.8)
        let (model, shell, form) = try await opened(lines: lines)
        defer { withExtendedLifetime(shell) {} }
        await model.addReceipts([Self.file])
        #expect(form.draft.currencyText == "USD")
        #expect(form.receiptCurrencyMismatch == nil)
        form.pickAccount(name: "BE99 0000", id: 9)
        #expect(form.receiptCurrencyMismatch?.rawValue == "USD")
    }

    @Test func aFileThatIsTooLargeIsRefused() async throws {
        let (model, shell, form) = try await opened()
        defer { withExtendedLifetime(shell) {} }
        let large = AttachmentUpload(
            name: "large.png", contentType: "image/png", data: Data(count: ReceiptFile.sizeLimit + 1))
        await model.addReceipts([large])
        #expect(form.files.isEmpty && form.filesRefused)
        await model.addReceipts([Self.file])
        #expect(!form.filesRefused)
    }

    @Test func theFileGoesOnTheNewTransactionAndUndoTakesBothBack() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(2))
        let (model, shell, form) = try await opened(service)
        defer { withExtendedLifetime(shell) {} }
        let history = FakeUndoRecorder()
        shell.notices.undoRecorder = history
        await model.addReceipts([Self.file])
        form.pickAccount(name: "BE99 0000", id: 9)
        await model.submitAdd()
        #expect(await service.uploads == ["scan.pdf"])
        #expect(try await service.attachments(transactionId: 1001).count == 1)
        #expect(!model.isAddPresented)
        // Its own file does not keep the addition; one added later does.
        #expect(await history.undo())
        #expect(await service.rows.count == 2)
        #expect(await history.redo())
        #expect(await service.uploads == ["scan.pdf", "scan.pdf"])
        let id = try #require(await service.rows.map(\.id).max())
        _ = try await service.uploadAttachment(transactionId: id, file: Self.file)
        #expect(await history.undo() == false)
    }

    @Test func aFileDroppedOnARowGoesOnItAndUndoTakesItOff() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(2))
        let (model, shell, _) = try await opened(service)
        defer { withExtendedLifetime(shell) {} }
        let history = FakeUndoRecorder()
        shell.notices.undoRecorder = history
        let row = try #require(model.rows?.first)
        let before = try await service.attachments(transactionId: row.id).count
        await model.attach([Self.file], toRow: row)
        #expect(try await service.attachments(transactionId: row.id).count == before + 1)
        #expect(model.notice?.kind == .success)
        #expect(await history.undo())
        #expect(try await service.attachments(transactionId: row.id).count == before)
        #expect(await history.redo())
        #expect(try await service.attachments(transactionId: row.id).count == before + 1)
        // The open transaction shows the file and does not take it twice.
        model.select(row.id)
        let open = try #require(model.inspector?.attachments)
        await open.load()
        await model.attach([Self.file], toRow: row)
        #expect(open.items?.count == (open.holds(Self.file) ? before + 1 : before + 2))
    }

    @Test func aReceiptFromOutsideOpensAFreshForm() async throws {
        let (model, shell, form) = try await opened()
        form.setAmount("99")
        // Open already: the form takes it.
        #expect(shell.newTransaction(from: [Self.file]))
        for _ in 0..<100 where form.receipt == nil { await Task.yield() }
        #expect(form.files.count == 1 && form.draft.amount == "99")
        // Closed: another receipt is another transaction.
        model.dismissAdd()
        shell.nativeIntentConsumerDidBecomeReady(for: .transactions)
        #expect(shell.newTransaction(from: [Self.file]))
        let fresh = try #require(model.addForm)
        #expect(model.isAddPresented && fresh !== form)
        for _ in 0..<100 where fresh.receipt == nil { await Task.yield() }
        #expect(fresh.draft.amount == "12,50")
        withExtendedLifetime(shell) {}
    }
}
