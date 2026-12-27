import Foundation
import Testing

@testable import VisionNativeCore

/// ADR-295: what the shortcuts add and answer.
@MainActor @Suite struct ShortcutAnswersTests {
    private let strings = DictionaryStrings(
        language: .en,
        table: [
            "shortcuts.addExpense": "Add {amount} to {payee} from {account}?",
            "shortcuts.addIncome": "Add {amount} from {payee} to {account}?",
            "shortcuts.added": "Added {amount} for {payee}.", "menuBar.nothingDue": "Nothing due this week",
            "shortcuts.due.one": "1 payment is due this week: {payments}.",
            "shortcuts.due.other": "{count} payments are due this week: {payments}.",
            "shortcuts.spent": "Spent in {month} so far: {amount}. {pace}",
            "plannedPage.due.tomorrow": "Tomorrow", "plannedPage.due.inDays": "In {n} days",
            "home.pace.under": "On pace for {projected}, about {diff} less.",
        ])
    private let shop = OpenAPI.Recipient(id: 4, name: "Albert Heijn", defaultCategoryId: 5, isActive: true, links: [])

    private func transaction(_ kind: TransactionKind = .expense, amount: Decimal = 12.5) throws -> ShortcutTransaction {
        try #require(
            ShortcutTransaction(
                kind: kind, amount: amount, currency: "EUR", account: 1, payee: shop, day: "2026-10-12",
                note: "  lunch "))
    }

    @Test func anExpenseLeavesWithThePayeesUsualCategory() throws {
        let body = try transaction().body(allowsDuplicate: false)
        #expect(body.amount == -12.5 && body.categoryId == 5 && body.memo == "lunch" && body.allowDuplicate == nil)
        // Siri may hear a minus; the type says which way the money goes.
        #expect(try transaction(.income, amount: -12.5).body(allowsDuplicate: true).amount == 12.5)
        #expect(
            ShortcutTransaction(
                kind: .expense, amount: 0, currency: "EUR", account: 1, payee: shop, day: "2026-10-12", note: nil)
                == nil)
    }

    @Test func theQuestionNamesTheCentsAlsoWhenTheyAreHidden() throws {
        var settings = NativeAppSettings.defaults
        settings.showDecimalPlaces = 0
        let question = ShortcutAnswers.confirmation(
            try transaction(), accountName: "Checking", strings: strings, settings: settings)
        #expect(question.hasSuffix(" to Albert Heijn from Checking?") && question.contains("50"))
        let income = ShortcutAnswers.confirmation(
            try transaction(.income), accountName: "Checking", strings: strings, settings: settings)
        #expect(income.hasSuffix(" from Albert Heijn to Checking?"))
    }

    @Test func anAdditionShowsAtOnceAndCanBeTakenBack() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(2))
        let (model, shell) = try await TxFixture.opened(service)
        let history = FakeUndoRecorder()
        shell.notices.undoRecorder = history
        #expect(try await model.add(try transaction(), allowsDuplicate: false))
        #expect(model.rows?.count == 3 && history.undoable.map(\.name) == [.undoAddTransaction])
        #expect(await history.undo())
        #expect(await service.rows.count == 2)
    }

    @Test func theSameTransactionIsAskedAbout() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(1))
        let (model, shell) = try await TxFixture.opened(service)
        await service.conflictCreates(true)
        #expect(try await model.add(try transaction(), allowsDuplicate: false) == false)
        #expect(await service.rows.count == 1)
        await service.conflictCreates(false)
        await service.failCreates(true)
        await #expect(throws: (any Error).self) { try await model.add(try transaction(), allowsDuplicate: false) }
        withExtendedLifetime(shell) {}
    }

    @Test func upcomingPaymentsReadAsOneSentence() throws {
        let calendar = PlannedFixture.calendar
        let payments = [
            PlannedFixture.row(id: 2, name: "Rent", date: "2026-10-15"),
            PlannedFixture.row(id: 1, name: "Gym", date: "2026-10-13"),
        ]
        var settings = NativeAppSettings.defaults
        settings.hideBalances = true
        let lines = ShortcutAnswers.upcomingLines(
            payments, strings: strings, settings: settings, now: PlannedFixture.today, calendar: calendar)
        #expect(lines == ["Gym · Tomorrow", "Rent · In 3 days"])
        #expect(
            ShortcutAnswers.upcoming(lines, strings: strings)
                == "2 payments are due this week: Gym · Tomorrow; Rent · In 3 days.")
        #expect(
            ShortcutAnswers.upcoming(["Gym · Tomorrow"], strings: strings)
                == "1 payment is due this week: Gym · Tomorrow.")
        #expect(ShortcutAnswers.upcoming([], strings: strings) == "Nothing due this week")
    }

    @Test func spendingReadsLikeHome() throws {
        let pace = try JSONDecoder().decode(
            HomeSpendingPace.self,
            from: Data(
                """
                {"past_6_months":{"avg_monthly_spending":500,"months_counted":6},
                 "current_month":{"daily_data":[{"date":"2026-10-03","spending":80,"income":0}],"total_spending":80,
                 "days_elapsed":3,"days_in_month":31},
                 "comparison":{"projected_monthly_total":400,"avg_monthly_spending":500}}
                """.utf8))
        let answer = ShortcutAnswers.spending(pace, currency: "EUR", strings: strings, settings: .defaults)
        #expect(answer.hasPrefix("Spent in October so far: ") && answer.contains("80"))
        #expect(answer.contains("On pace for ") && answer.contains("100"))
    }
}
