import Foundation
import Testing

@testable import VisionNativeCore

/// Regression tests for the Planned payments screen of the Swift bug sweep (A19 findings).
@MainActor
@Suite struct BugSweepDashboardsCoreTests {
    /// A19-3: a bill marked as paid stays on its tile and is not due.
    @Test func aPaidBillIsDrawnButNotDue() {
        let paid = PlannedFixture.payment(PlannedFixture.row(id: 1, isExecuted: true))
        for due in [nil, [PlannedCalculation.Line]()] {
            let strip = PlannedStrip(
                payments: [paid], due: due, today: PlannedFixture.today, calendar: PlannedFixture.calendar)
            #expect(strip.dueCount == 0)
            #expect(strip.buckets[2].items.count == 1)
        }
    }

    /// A19-6: a change made while the totals are being read makes them read again.
    @Test func aChangeDuringTheReadOfTheTotalsReadsThemAgain() async {
        let service = FakePlannedService(rows: [PlannedFixture.row(id: 1), PlannedFixture.row(id: 2)])
        await service.setTotals(PlannedFixture.totals(net: -100, windowMissing: 0, monthly: 0, monthlyMissing: 0))
        let gate = CallGate()
        await service.holdTotals(gate)
        let model = PlannedFixture.model(service)
        let opening = Task { await model.appear(showAll: false, defaultCurrency: "EUR") }
        while await service.totalsCurrencies.isEmpty { await Task.yield() }
        while model.payments.isEmpty { await Task.yield() }
        await model.toggleActive(model.payments[0])
        await service.setTotals(PlannedFixture.totals(net: -50, windowMissing: 0, monthly: 0, monthlyMissing: 0))
        gate.open()
        await opening.value
        await model.totalsRefresh?.value
        #expect(model.windowTotal?.net == -50)
        #expect(await service.totalsCurrencies.count == 2)
    }

    /// A19-9: an import, or a saved edit, asks for the match suggestions again.
    @Test func theSuggestionsAreReadAgainAfterAnImportAndAnEdit() async throws {
        let editing = FakePlannedEditingService()
        let model = await EditingFixture.page([PlannedFixture.row(id: 1)], editing: editing)
        await model.loadSuggestions()
        await model.loadSuggestions()
        #expect(await editing.suggestionCalls == 1)
        model.invalidate()
        await model.loadSuggestions()
        #expect(await editing.suggestionCalls == 2)
    }

    /// A19-8: the amount is found as the row shows it, and a failed read says so.
    @Test func markAsPaidFindsTheShownAmountAndReportsAFailedRead() async throws {
        let editing = FakePlannedEditingService()
        let amounts = ["-12.5", "-3.5", "-1234.5"].compactMap { Decimal(string: $0) }
        await editing.setCandidates(
            amounts.enumerated().map {
                PlannedFixture.transaction(TransactionID(rawValue: $0.offset + 1), memo: "Payment", amount: $0.element)
            })
        let model = await EditingFixture.page([PlannedFixture.row(id: 1)], editing: editing)
        model.openLinkDialog(for: model.payments[0], numberFormat: .eu)
        let link = try #require(model.link)
        link.setMatchAmount(false)
        await link.load()
        for (search, found) in [("12,50", [1]), ("12.5", [1]), ("1.234,50", [3]), ("1234,5", [3])] {
            link.search = search
            #expect(link.visibleCandidates.map(\.id.rawValue) == found, "\(search)")
        }
        #expect(link.loadError == nil && !link.isLimited)
        link.search = ""
        await editing.failCandidates(true)
        link.setBankAccount("BE1")
        await link.load()
        #expect(link.loadError != nil && link.visibleCandidates.isEmpty && !link.isLoading)
        await editing.failCandidates(false)
        await link.load()
        #expect(link.loadError == nil && link.visibleCandidates.count == 3)
    }

    /// A19-10: a payment day, principal or rate that cannot be used stops the save.
    @Test func aLoanFieldThatCannotBeUsedStopsTheSave() {
        let form = EditingFixture.form()
        form.name = "Car loan"
        form.pickAccount(name: "Main", id: 7)
        form.isLoan = true
        form.loanPrincipal = "1000"
        form.loanRate = "3,5"
        form.loanTermMonths = "24"
        #expect(form.submit() != nil)
        for day in ["l5", "45", "0"] {
            form.loanPaymentDay = day
            #expect(form.submit() == nil)
            #expect(form.focusField == .loanPaymentDay)
        }
        form.loanPaymentDay = "5"
        form.loanPrincipal = "0"
        #expect(form.submit() == nil && form.focusField == .loanPrincipal)
        form.loanPrincipal = "1000"
        form.loanRate = "101"
        #expect(form.submit() == nil && form.focusField == .loanRate)
        form.loanRate = "0"
        #expect(form.submit()?.create.loanPaymentDay == 5)
    }
}
