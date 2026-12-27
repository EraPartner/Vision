import Foundation
import Testing

@testable import VisionNativeCore

/// ADR-294: payment reminders and Spotlight names.
@MainActor @Suite struct PaymentRemindersTests {
    private let zone = TimeZone(identifier: "Europe/Helsinki")!
    private let strings = DictionaryStrings(
        language: .en,
        table: [
            "reminders.today": "Due today", "reminders.tomorrow": "Due tomorrow", "reminders.onDate": "Due on {date}",
            "reminders.privateTitle": "Planned payment", "upcoming.unnamed": "Unnamed",
        ])

    private func instant(_ text: String) throws -> Date { try #require(ISO8601DateFormatter().date(from: text)) }

    private func payment(
        _ id: Int, on day: String, memo: String? = nil, payee: String? = "Landlord", amount: Int = -750,
        recurring: Bool = false, executed: Bool = false
    ) throws -> OpenAPI.PlannedTransaction {
        OpenAPI.PlannedTransaction(
            id: PlannedTransactionID(id), plannedDate: try #require(CalendarDay(day)), recipientName: payee,
            memo: memo, amount: Decimal(amount), currency: "EUR", isRecurring: recurring, isExecuted: executed,
            executionCount: 0, isActive: true, links: [])
    }

    private func plan(
        _ payments: [OpenAPI.PlannedTransaction], now: String, _ change: (inout NativeAppSettings) -> Void = { _ in }
    ) throws -> [PaymentReminder] {
        var settings = NativeAppSettings.defaults
        change(&settings)
        return PaymentReminders.plan(
            payments, settings: settings, strings: strings, now: try instant(now), timeZone: zone)
    }

    @Test func aReminderComesTheMorningBeforeSoonestFirst() throws {
        let payments = [
            try payment(1, on: "2026-12-30"), try payment(2, on: "2026-12-25", memo: "Rent"),
            try payment(3, on: "2026-12-26", executed: true),
            try payment(4, on: "2026-12-27", payee: nil, recurring: true, executed: true),
        ]
        let reminders = try plan(payments, now: "2026-12-23T10:00:00Z")
        #expect(
            reminders.map(\.id) == ["payment.2.2026-12-25", "payment.4.2026-12-27", "payment.1.2026-12-30"])
        #expect(reminders.map(\.title) == ["Rent", "Unnamed", "Landlord"])
        #expect(reminders[0].body.hasSuffix(" · Due tomorrow") && reminders[0].body.contains("750"))
        #expect(reminders[0].laterBody.hasSuffix(" · Due on 25/12/2026"))
        #expect(reminders[0].date == DateComponents(year: 2026, month: 12, day: 24, hour: 9, minute: 0))
    }

    @Test func aPassedMomentGetsNoReminder() throws {
        let tomorrow = [try payment(1, on: "2026-12-24")]
        // 09:00 in Helsinki is 07:00 UTC.
        #expect(try plan(tomorrow, now: "2026-12-23T06:59:00Z").count == 1)
        #expect(try plan(tomorrow, now: "2026-12-23T07:00:00Z").isEmpty)
        #expect(try plan(tomorrow, now: "2026-12-23T07:00:00Z") { $0.paymentReminders = .dueDay }.count == 1)
        #expect(try plan(tomorrow, now: "2026-12-01T07:00:00Z") { $0.paymentReminders = .off }.isEmpty)
        let early = try plan(tomorrow, now: "2026-12-01T07:00:00Z") { $0.paymentReminders = .weekBefore }
        #expect(early.first?.date.day == 17 && early.first?.body.hasSuffix("Due on 24/12/2026") == true)
    }

    @Test func aLockOrHiddenBalancesKeepDetailsOffTheLockedScreen() throws {
        let payments = [try payment(1, on: "2026-12-30", memo: "Rent")]
        let hidden = try plan(payments, now: "2026-12-23T10:00:00Z") { $0.hideBalances = true }
        #expect(hidden.map(\.title) == ["Rent"] && hidden.map(\.body) == ["Due tomorrow"])
        let locked = try plan(payments, now: "2026-12-23T10:00:00Z") { $0.appLock = .launch }
        #expect(locked.map(\.title) == ["Planned payment"] && locked.map(\.body) == ["Due tomorrow"])
    }

    @Test func theWindowCoversTheHorizon() throws {
        let window = PaymentReminders.window(now: try instant("2026-12-23T23:30:00Z"), timeZone: zone)
        #expect(window.start == "2026-12-24" && window.end == "2027-02-07")
    }

    @Test func settingsKeepTheChoices() {
        #expect(NativeAppSettings.defaults.paymentReminders == .dayBefore && !NativeAppSettings.defaults.spotlightIndex)
        let settings = NativeAppSettings.migrate(
            .object(["paymentReminders": .string("off"), "spotlightIndex": .bool(true)]))
        #expect(settings.paymentReminders == .off && settings.spotlightIndex)
        #expect(NativeAppSettings.migrate(.object(["paymentReminders": .string("x")])).paymentReminders == .dayBefore)
        let reset = NativeSettingsDefaults.resetApp(keepingPrivacyOf: .object(["spotlightIndex": .bool(true)]))
        #expect(reset["spotlightIndex"] == .bool(true) && reset["paymentReminders"] == .string("dayBefore"))
    }

    @Test func spotlightLinksOpenTheirPage() throws {
        let node = try JSONDecoder().decode(
            OpenAPI.CategoryNode.self,
            from: Data(
                """
                {"id":7,"name":"Rent","pathIds":[3,7],"path":["Home","Rent"],"category_name":"HOME:Rent","depth":1,
                 "is_active":true,"hierarchyOnly":false,"legacyCompatible":true}
                """.utf8))
        let entry = try #require(SpotlightEntry.categories([node]).first)
        #expect(entry.title == "Home › Rent" && entry.kind == .category)
        guard case .transactions(let page)? = DestinationURL.decode(entry.link)?.destination else {
            Issue.record("not a transactions link")
            return
        }
        #expect(page.filters.categoryId == 7 && page.filters.filterLabel == "Rent")
    }
}
