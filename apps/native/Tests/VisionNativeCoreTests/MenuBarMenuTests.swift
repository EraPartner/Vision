import Foundation
import Testing

@testable import VisionNativeCore

/// ADR-294: the menu of the menu bar icon.
@MainActor @Suite struct MenuBarMenuTests {
    private let strings = DictionaryStrings(
        language: .en,
        table: [
            "menuBar.open": "Open {app}", "menuBar.upcoming": "Upcoming payments",
            "menuBar.nothingDue": "Nothing due this week", "menu.quit": "Quit {app}",
            "plannedPage.due.tomorrow": "Tomorrow", "plannedPage.due.inDays": "In {n} days",
        ])
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Helsinki") ?? .gmt
        return calendar
    }
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 9)) ?? .distantPast }

    private func payment(_ id: Int, _ memo: String, _ day: String) throws -> OpenAPI.PlannedTransaction {
        OpenAPI.PlannedTransaction(
            id: PlannedTransactionID(id), plannedDate: try #require(CalendarDay(day)), recipientName: nil, memo: memo,
            amount: -20, currency: "EUR", isRecurring: false, isExecuted: false, executionCount: 0, isActive: true,
            links: [])
    }

    private func entries(
        _ payments: [OpenAPI.PlannedTransaction]?, settings: NativeAppSettings = .defaults, isLocked: Bool = false
    ) -> [MenuEntry] {
        MenuBarMenu.entries(
            appName: "Vision", strings: strings, payments: payments, settings: settings, isLocked: isLocked, now: now,
            calendar: calendar)
    }

    private func titles(_ entries: [MenuEntry]) -> [String] {
        entries.compactMap { entry in
            switch entry {
            case .item(let item): item.title
            case .header(let title): title
            case .separator, .submenu: nil
            }
        }
    }

    @Test func listsTheNextPaymentsSoonestFirst() throws {
        let shown = titles(entries([try payment(2, "Rent", "2026-12-26"), try payment(1, "Gym", "2026-12-24")]))
        #expect(shown[0] == "Upcoming payments")
        #expect(shown[1].hasPrefix("Gym · Tomorrow · "))
        #expect(shown[2].hasPrefix("Rent · In 3 days · "))
        #expect(shown.contains("Quit Vision"))
    }

    @Test func hidesAmountsWithTheBalances() throws {
        var settings = NativeAppSettings.defaults
        settings.hideBalances = true
        #expect(titles(entries([try payment(1, "Gym", "2026-12-24")], settings: settings))[1] == "Gym · Tomorrow")
    }

    @Test func aLockedVisionNamesNothing() throws {
        let shown = titles(entries([try payment(1, "Gym", "2026-12-24")], isLocked: true))
        #expect(shown == ["Open Vision", "Quit Vision"])
    }

    @Test func saysWhenNothingIsDueAndKeepsTheListShort() throws {
        #expect(titles(entries([]))[1] == "Nothing due this week")
        let many = try (1...9).map { try payment($0, "P\($0)", "2026-12-24") }
        #expect(titles(entries(many)).filter { $0.hasPrefix("P") }.count == MenuBarMenu.limit)
    }

    @Test func theChosenLanguageMovesToTheFrontWithItsRegion() {
        #expect(ShellStrings.preferredLanguages(["en-FI", "nl-BE", "fi"], first: .nl) == ["nl-BE", "en-FI", "fi"])
        #expect(ShellStrings.preferredLanguages(["fi-FI"], first: .en) == ["en", "fi-FI"])
        #expect(ShellStrings.preferredLanguages(["en-US", "nl"], first: .en) == ["en-US", "nl"])
    }

    @Test func theIconIsOffUntilSettingsTurnsItOn() {
        #expect(!NativeAppSettings.defaults.menuBarItem)
        #expect(NativeAppSettings.migrate(.object(["menuBarItem": .bool(true)])).menuBarItem)
    }
}
