import Foundation
import Testing

@testable import VisionNativeCore

/// Regression tests for the transactions screen of the Swift bug sweep (A17 findings).
@MainActor
@Suite struct BugSweepTransactionsScreenTests {
    static func amount(_ text: String) -> Decimal { Decimal(string: text) ?? 0 }

    /// `count` rows of Bakery, newest first; `special` ones are Ikea.
    static func rows(_ count: Int, special: Set<Int> = []) -> [OpenAPI.Transaction] {
        (1...count).map { index in
            TxFixture.wire(
                id: TransactionID(rawValue: index), recipient: special.contains(index) ? "Ikea" : "Bakery", categoryId: 5,
                category: "Food", amount: -10)
        }
    }

    // MARK: A17-1

    @Test func aChangedDefaultCategoryReachesTheAddForm() async throws {
        let pickers = FakePickerService(recipients: [TxFixture.recipient(1, "Colruyt", defaultCategory: 1)])
        let (model, shell) = try await TxFixture.opened(FakeTransactionsService(), pickers: pickers)
        defer { withExtendedLifetime(shell) {} }
        model.requestAdd()
        let form = try #require(model.addForm)
        await form.selectRecipient(1)
        #expect(form.draft.categoryId == 1)
        await pickers.setRecipients([TxFixture.recipient(1, "Colruyt Gent", defaultCategory: 2)])
        model.pickers.reset()
        // The label stays until the refetch answers.
        #expect(model.pickers.recipientName(1) == "Colruyt")
        await form.refreshUsualCategory()
        #expect(form.draft.categoryId == 2)
        #expect(model.pickers.recipientName(1) == "Colruyt Gent")
    }

    // MARK: A17-2

    @Test func aPickInTheEditedRowSavesTheTypedAmountToo() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(3))
        let (model, shell) = try await TxFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        model.startEditing(try #require(model.row(1)))
        model.rowEditor?.amountText = "-54"
        await model.selectCategory(try #require(model.row(1)), categoryId: 3)
        #expect(model.row(1)?.amount == -54)
        #expect(model.row(1)?.categoryId == 3)
        #expect(model.rowEditor == nil)
        // The payee pick, with a new date.
        model.startEditing(try #require(model.row(2)))
        model.rowEditor?.day = PlannedDay(year: 2026, month: 9, day: 3)
        await model.selectRecipient(try #require(model.row(2)), recipientId: 1)
        #expect(model.row(2)?.day == "2026-09-03")
        // Nothing typed: only the pick is sent.
        model.startEditing(try #require(model.row(3)))
        await model.selectCategory(try #require(model.row(3)), categoryId: 5)
        let last = try #require(await service.patches.last)
        #expect(last.amount == nil)
        #expect(last.transactionDate == nil)
    }

    @Test func anUnreadableAmountKeepsTheEditorOpen() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(1))
        let (model, shell) = try await TxFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        model.startEditing(try #require(model.row(1)))
        model.rowEditor?.amountText = "5x"
        await model.selectCategory(try #require(model.row(1)), categoryId: 3)
        #expect(model.row(1)?.categoryId == 3)
        #expect(model.rowEditor?.amountText == "5x")
        // A refused save keeps a readable amount as well.
        await service.failUpdates(true)
        model.rowEditor?.amountText = "-54"
        await model.selectCategory(try #require(model.row(1)), categoryId: 4)
        #expect(model.rowEditor?.amountText == "-54")
    }

    // MARK: A17-3

    @Test func aColumnFilterFindsRowsOfLaterPages() async throws {
        let service = FakeTransactionsService(rows: Self.rows(120, special: [100]))
        let (model, shell) = try await TxFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        model.columnFilters.set(TransactionColumn.recipient.rawValue, to: "ikea")
        #expect(model.visibleRows.isEmpty)
        await model.fillNarrowed()
        #expect(model.visibleRows.map(\.id) == [100])
        // A reload under the same filter finds it again.
        await model.reload()
        #expect(model.visibleRows.map(\.id) == [100])
    }

    // MARK: A17-4

    @Test func aLinkToAnOldOrExcludedTransactionShowsIt() async throws {
        var list = Self.rows(60)
        list.append(TxFixture.wire(id: 61, isActive: false))
        let (model, shell) = try await TxFixture.opened(FakeTransactionsService(rows: list))
        for id in [TransactionID(rawValue: 60), TransactionID(rawValue: 61)] {
            shell.navigate(to: TransactionsModel.destination(id))
            await model.sync()
            #expect(model.rows?.map(\.id) == [id])
            #expect(model.inspector?.id == id)
        }
    }

    // MARK: A17-5

    @Test func aColumnFilterUnchecksTheRowsItHides() async throws {
        let service = FakeTransactionsService(rows: Self.rows(120, special: [3, 4]))
        let (model, shell) = try await TxFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        model.toggleSelectAll()
        #expect(model.canSelectAllMatching)
        model.selectAllMatching()
        #expect(model.bulkCount == 120)
        model.columnFilters.set(TransactionColumn.recipient.rawValue, to: "ikea")
        #expect(model.bulkCount == 2)
        #expect(model.bulkSelector == .ids([3, 4]))
        #expect(!model.canSelectAllMatching)
        model.selectAllMatching()
        #expect(model.bulkCount == 2)
    }

    // MARK: A17-6

    @Test func aFilterMatchesTheShownText() {
        let settings = NativeAppSettings(dateFormat: .dayMonthYearSlash, numberFormat: .eu)
        let display = TableValueDisplay(settings, trueLabel: "Active", falseLabel: "Inactive")
        let row: [String: TableRawValue] = [
            "amount": .number(Self.amount("-1234.5")), "date": .text("2026-12-24"), "on": .bool(false), "memo": .text("Rent"),
        ]
        func matches(_ key: String, _ text: String) -> Bool {
            var filters = ServerColumnFilters()
            filters.set(key, to: text)
            var query = LocalTableQuery().displayed(display)
            query.setFilter(key, to: text)
            let server = !filters.apply([row], display: display) { $0[$1] ?? .none }.isEmpty
            let local = !query.apply([row], keys: [key]) { $0[$1] ?? .none }.isEmpty
            #expect(server == local)
            return server
        }
        for text in ["-1234.5", "1234,5", "1234,50", "1.234,50"] { #expect(matches("amount", text), "\(text)") }
        for text in ["24/12", "24/12/2026", "2026-12"] { #expect(matches("date", text), "\(text)") }
        #expect(matches("on", "inact"))
        #expect(!matches("on", "Active"))
        #expect(matches("memo", "rent"))
        #expect(!matches("amount", "49"))
        let values = ["date", "amount", "on"].flatMap { (key: String) -> [String] in
            LocalTableQuery.uniqueValues([row], key: key, display: display) { $0[$1] ?? .none }
        }
        #expect(values == ["24/12/2026", "-1234,5", "Inactive"])
    }

    // MARK: A17-8 and A17-9

    @Test func aDeleteRefreshesTheLaterBalances() async throws {
        let service = FakeTransactionsService(rows: Self.rows(60))
        await service.computeRunningBalances(true)
        let (model, shell) = try await TxFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        #expect(model.row(1)?.runningBalance == -600)
        model.requestDelete(try #require(model.row(40)))
        await model.confirmDelete()
        await model.loadMore()
        #expect(model.rows?.count == 59)
        #expect(model.row(1)?.runningBalance == -590)
        #expect(model.row(41)?.runningBalance == -200)
    }

    @Test func aPageOfThePreviousFilterIsNotAppended() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(300))
        let (model, shell) = try await TxFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        let gate = CallGate()
        await service.holdDeletes(gate)
        model.requestDelete(try #require(model.row(1)))
        await model.confirmDelete()
        async let more: Void = model.loadMore()
        var filters = TransactionFilters()
        filters.recipientId = 2
        async let other: Void = model.load(TransactionListQuery(filters: filters, pageSize: 50))
        while await service.deleted.isEmpty { await Task.yield() }
        gate.open()
        _ = await (more, other)
        #expect(model.rows?.allSatisfy { $0.recipientId == 2 } == true)
    }

    // MARK: A17-10

    @Test func excludingARowChangesTheNeedsCategoryCount() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(9))
        let (model, shell) = try await TxFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        await model.refreshNeedsCategoryCount()
        #expect(model.needsCategoryCount == 3)
        await model.toggleActive(try #require(model.row(3)))
        #expect(model.needsCategoryCount == 2)
    }

    // MARK: A17-11

    @Test func theInspectorReadsASmallLetterCurrencyAndRefusesNonsense() async throws {
        let (model, shell) = try await TxFixture.opened(FakeTransactionsService(rows: TxFixture.rows(1)))
        defer { withExtendedLifetime(shell) {} }
        model.select(1)
        let inspector = try #require(model.inspector)
        inspector.startEdit(.currency, row: try #require(model.row(1)), format: .eu)
        for text in ["", "euro"] {
            inspector.editingValue = text
            #expect(inspector.patch(accounts: [], format: .eu) == nil)
            #expect(inspector.currencyError)
        }
        inspector.editingValue = "usd"
        #expect(inspector.patch(accounts: [], format: .eu)?.currency?.rawValue == "USD")
        #expect(!inspector.currencyError)
    }

    // MARK: A17-12

    @Test func anUntouchedAddFormOfYesterdayStartsOnToday() async throws {
        let clock = TestClock()
        let service = FakeTransactionsService()
        let model = TransactionsModel(
            service: service, attachments: service, pickers: FakePickerService(), bulk: FakeTransactionBulkService(),
            splits: FakeSplitsService(), calendar: PlannedFixture.calendar, now: { clock.now })
        model.requestAdd()
        let first = try #require(model.addForm?.draft.date)
        model.dismissAdd()
        clock.advance(86_400)
        model.requestAdd()
        let second = try #require(model.addForm)
        #expect(second.draft.date != first)
        #expect(second.draft.date == model.today.ymd)
        // Entered text is kept.
        second.setMemo("Rent")
        model.dismissAdd()
        clock.advance(86_400)
        model.requestAdd()
        #expect(model.addForm?.draft.memo == "Rent")
    }

    // MARK: A17-13

    @Test func aFailedTagRunKeepsTheChosenTags() async throws {
        let bulk = FakeTransactionBulkService()
        await bulk.fail(true)
        let (model, shell) = try await TxFixture.opened(FakeTransactionsService(rows: TxFixture.rows(2)), bulk: bulk)
        defer { withExtendedLifetime(shell) {} }
        model.toggleSelection(1)
        model.openBulkDialog(.tag)
        model.setBulkTagsToAdd(["food", "work"])
        await model.applyBulkTags()
        #expect(model.bulkDrafts.tagsToAdd == ["food", "work"])
    }

    // MARK: A17-14

    @Test func aDeletedAttachmentLeavesNoCopyBehind() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(1))
        let attachment = TxFixture.attachment("bugsweep-a17-14", transactionId: 1, name: "payslip.pdf")
        await service.setAttachments([attachment])
        let model = TransactionAttachmentsModel(transactionId: 1, service: service, save: { _, _ in true })
        await model.preview(attachment)
        let copy = try #require(model.previewURL)
        #expect(FileManager.default.fileExists(atPath: copy.path))
        model.requestDelete(attachment)
        await model.confirmDelete()
        #expect(!FileManager.default.fileExists(atPath: copy.path))
    }
}

/// Regression tests for the accounts, exchange rates, categories and payees screens of the Swift
/// bug sweep (A18 findings).
@MainActor
@Suite struct BugSweepRecordScreensTests {
    static let today = PlannedDay(year: 2026, month: 12, day: 25)

    // MARK: A18-1

    @Test(arguments: ["200000", "-200000"])
    func anOutstandingDebtIsBookedAsNegative(text: String) {
        var draft = AccountFormDraft(today: Self.today, numberFormat: .eu)
        draft.setName("Mortgage")
        draft.setType(.liability)
        draft.setOpeningBalance(text)
        #expect(draft.openingStamp?.balance == -200_000)
        draft.setType(.checking)
        #expect(draft.openingStamp?.balance == Decimal(string: text))
    }

    // MARK: A18-2 and A18-7

    @Test func aCategoryPickSavesTheTypedNameToo() async throws {
        let service = FakeRecipientsService(payees: RecipientsFixture.payees())
        let (model, shell) = try await RecipientsFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        let payee = try #require(model.rows?.first)
        model.startEditing(payee)
        model.editing?.name = "Delhaize"
        await service.set(writeFailure: .network("offline"))
        await model.setDefaultCategory(payee, to: 5)
        #expect(model.editing?.name == "Delhaize")
        await model.saveEditing()
        #expect(model.editing?.name == "Delhaize")
        await service.set(writeFailure: nil)
        await model.setDefaultCategory(payee, to: 5)
        let body = try #require(await service.bodies.last)
        #expect(body.contains("\"name\":\"Delhaize\""))
        #expect(body.contains("\"default_category_id\":5"))
        #expect(!body.contains("notes"))
        #expect(model.editing == nil)
        // Without a name nothing is sent, and the row stays open.
        model.startEditing(payee)
        model.editing?.name = " "
        await model.setDefaultCategory(payee, to: 6)
        #expect(await service.bodies.count == 1)
        #expect(model.editing != nil)
    }

    // MARK: A18-4 and A18-6

    static func payees(_ count: Int) -> [OpenAPI.Recipient] {
        (1...count).map { index in
            RecipientsFixture.payee(
                RecipientID(rawValue: index), "Payee \(index)", notes: index == 100 ? "Landlord" : nil)
        }
    }

    @Test func aPayeeFilterFindsRowsOfLaterPages() async throws {
        let (model, shell) = try await RecipientsFixture.opened(
            FakeRecipientsService(payees: Self.payees(120)), settings: NativeAppSettings(defaultPageSize: 50))
        defer { withExtendedLifetime(shell) {} }
        var query = model.tableQuery
        query.setFilter(PayeeColumns.notes, to: "landlord")
        await model.apply(query)
        #expect(model.shownRows.map(\.id) == [100])
    }

    @Test func anEditKeepsTheLoadedPayees() async throws {
        let (model, shell) = try await RecipientsFixture.opened(
            FakeRecipientsService(payees: Self.payees(200)), settings: NativeAppSettings(defaultPageSize: 50))
        defer { withExtendedLifetime(shell) {} }
        await model.loadMore()
        await model.loadMore()
        #expect(model.rows?.count == 150)
        await model.setDefaultCategory(try #require(model.rows?.last), to: 5)
        #expect(model.rows?.count == 150)
        #expect(model.hasMore)
    }

    // MARK: A18-5

    @Test func aRefusedStatusChangeSaysWhy() async throws {
        let service = FakeCategoriesService(nodes: CategoriesFixture.tree())
        let (model, shell) = try await CategoriesFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        await service.set(
            writeFailure: .client(
                APIClientError(status: 409, code: .conflict, message: "Move active children first")))
        let nodes = CategoriesFixture.tree()
        await model.toggleStatus(nodes[0])
        #expect(model.notice?.key == "categoriesPage.toggleFailed")
        #expect(model.notice?.detail?.isEmpty == false)
        // Kept sits under the inactive Old, which stays its choice in Edit.
        let kept = nodes[6]
        let tree = CategoryTree(nodes: nodes, showAll: true)
        #expect(tree.parentOptions(editing: kept).contains { $0.id == kept.parentId })
        #expect(!tree.parentOptions(editing: nodes[1]).contains { $0.id == kept.parentId })
    }

    // MARK: A18-8

    @Test func theRatesPageNamesTheNewestDateAndMarksOlderRates() throws {
        func rate(_ currency: CurrencyCode, day: Int) throws -> OpenAPI.ExchangeRate {
            OpenAPI.ExchangeRate(
                currency: currency, rateToEur: 1, rateDate: try #require(CalendarDay(year: 2026, month: 12, day: day)),
                fetchedAt: try #require(Instant("2026-12-\(day)T15:00:00.000Z")))
        }
        let data = OpenAPI.ExchangeRates(
            totalRates: 2, rates: [try rate("AED", day: 16), try rate("USD", day: 24)], source: .database, isStale: true)
        let page = ExchangeRatesPresentation(
            data: data, settings: NativeAppSettings(dateFormat: .dayMonthYearSlash),
            strings: DictionaryStrings(language: .en, table: [:]))
        #expect(page.cards.last?.value == "24/12/2026")
        guard case .table(let table) = page.content else {
            Issue.record("no table")
            return
        }
        #expect(table.rows.map(\.olderRateDate) == ["16/12/2026", nil])
    }

    // MARK: A18-9

    @Test func aCurrencyWithoutAStatementHasNoDifference() throws {
        let account = AccountsFixture.account(
            1, "Wise", multiCurrencyCash: true, parts: [.init(currency: "EUR", balance: 10), .init(currency: "USD", balance: 1234)],
            reconcilableBalance: 10, reconcilableCurrency: "EUR", drift: 0)
        var draft = ReconcileDraft(account: account, today: Self.today, numberFormat: .eu)
        #expect(draft.previewDrift == 0)
        #expect(!draft.readingBlocksResolution)
        draft.selectCurrency("USD")
        #expect(draft.previewDrift == nil)
        #expect(!draft.previewIsZero)
        #expect(draft.readingBlocksResolution)
        draft.setReading("1.200")
        #expect(draft.previewDrift == -34)
        #expect(!draft.readingBlocksResolution)
    }

    // MARK: A18-10

    @Test func tryingAnotherTypeKeepsAHandMadeChoice() {
        var draft = AccountFormDraft(today: Self.today, numberFormat: .eu)
        draft.setName("Savings")
        draft.setType(.savings)
        #expect(!draft.spendable)
        let account = OpenAPI.Account(
            id: 1, name: "Savings", currency: "EUR", type: .savings, liquidityClass: draft.liquidityClass, spendable: true,
            inNetWorth: true, taxWrapper: draft.taxWrapper, owner: .me, multiCurrencyCash: false,
            hasCashSleeve: draft.hasCashSleeve, isActive: true, createdAt: "2026-01-01T00:00:00.000Z",
            updatedAt: "2026-01-01T00:00:00.000Z")
        var edit = AccountFormDraft(editing: account, numberFormat: .eu)
        edit.setType(.liability)
        edit.setType(.savings)
        #expect(edit.spendable)
        #expect(edit.liquidityClass == account.liquidityClass)
    }

    // MARK: A18-11

    @Test func aMergeOpensTheAccountItWentInto() async throws {
        let source = AccountsFixture.account(1, "Old", type: "savings")
        let service = FakeAccountsService(list: [source, AccountsFixture.account(2, "New")])
        let (model, shell) = try await AccountsFixture.opened(service, route: "/accounts/1")
        model.openMerge(source)
        await model.selectMergeTarget(2)
        model.setMergeAcknowledged(true)
        await model.confirmMerge()
        #expect(shell.destination == .accountDetail(2, since: nil))
    }
}
