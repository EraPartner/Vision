import Foundation
import Testing

@testable import VisionNativeCore

@Suite struct PaymentCalendarFileTests {
    private static let now = Date(timeIntervalSince1970: 1_792_000_000)

    private static func file(_ row: OpenAPI.PlannedTransaction) -> PaymentCalendarFile? {
        PaymentCalendarFile(PlannedFixture.payment(row), now: now)
    }

    private static func rule(
        _ pattern: String?, date: CalendarDay = "2026-10-14", loan: Int? = nil, paid: Int = 0, end: CalendarDay? = nil,
        most: Int? = nil
    ) -> String? {
        let row = OpenAPI.PlannedTransaction(
            id: 7, plannedDate: date, memo: "Rent", amount: -900, currency: "EUR", isRecurring: pattern != nil,
            recurrencePattern: pattern, recurrenceEndDate: end, maxOccurrences: most, isLoan: loan != nil,
            loanTermMonths: loan, isExecuted: false, executionCount: paid, isActive: true, links: [])
        return file(row)?.text.components(separatedBy: "\r\n").first { $0.hasPrefix("RRULE:") }
            .map { String($0.dropFirst(6)) }
    }

    @Test func aPaymentIsAnAllDayEventWithoutItsAmount() throws {
        let file = try #require(Self.file(PlannedFixture.row(id: 7, name: "Rent, 2/3; flat", amount: -900, recipient: "Mr. Müller")))
        #expect(file.name == "Rent, 2-3; flat.ics")
        #expect(
            file.text.components(separatedBy: "\r\n") == [
                "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Vision//Planned payments//EN", "CALSCALE:GREGORIAN",
                "METHOD:PUBLISH", "BEGIN:VEVENT", "UID:planned-payment-7@vision.local", "DTSTAMP:20261014T174640Z",
                "DTSTART;VALUE=DATE:20261014", "SUMMARY:Rent\\, 2/3\\; flat", "DESCRIPTION:Mr. Müller",
                "TRANSP:TRANSPARENT", "END:VEVENT", "END:VCALENDAR", "",
            ])
        #expect(!file.text.contains("900"))
        #expect(Self.file(PlannedFixture.row(id: 7, isExecuted: true)) == nil)
    }

    @Test func theEventRepeatsAsThePaymentDoes() {
        #expect(Self.rule(nil) == nil)
        #expect(Self.rule("weekly") == "FREQ=WEEKLY")
        #expect(Self.rule("biweekly") == "FREQ=WEEKLY;INTERVAL=2")
        #expect(Self.rule("monthly") == "FREQ=MONTHLY")
        #expect(Self.rule("every 10 days") == "FREQ=DAILY;INTERVAL=10")
        // The 31st becomes the last day of a shorter month, as in Vision, not a skipped month.
        #expect(Self.rule("monthly", date: "2026-10-31") == "FREQ=MONTHLY;BYMONTHDAY=28,29,30,31;BYSETPOS=-1")
        #expect(Self.rule("quarterly", date: "2026-10-30") == "FREQ=MONTHLY;INTERVAL=3;BYMONTHDAY=28,29,30;BYSETPOS=-1")
        #expect(Self.rule("yearly", date: "2028-02-29") == "FREQ=MONTHLY;INTERVAL=12;BYMONTHDAY=28,29;BYSETPOS=-1")
    }

    @Test func theEventStopsWithThePayment() {
        #expect(Self.rule("monthly", end: "2027-03-01") == "FREQ=MONTHLY;UNTIL=20270301")
        #expect(Self.rule("monthly", paid: 2, most: 12) == "FREQ=MONTHLY;COUNT=10")
        #expect(Self.rule(nil, loan: 24, paid: 4) == "FREQ=MONTHLY;COUNT=20")
    }

    @Test func aLongLineIsFoldedAt75Bytes() throws {
        let name = String(repeating: "é", count: 60)
        let file = try #require(Self.file(PlannedFixture.row(id: 7, name: name)))
        let lines = file.text.components(separatedBy: "\r\n")
        #expect(lines.allSatisfy { $0.utf8.count <= 75 })
        #expect(file.text.replacingOccurrences(of: "\r\n ", with: "").contains("SUMMARY:" + name))
    }
}

@Suite struct HandedOutFilesTests {
    @Test func aCopyKeepsItsNameUntilTheNextLaunch() throws {
        let file = try HandedOutFiles.write(Data("a".utf8), name: "a/b.csv")
        #expect(file.lastPathComponent == "a_b.csv")
        #expect(FileManager.default.fileExists(atPath: file.path))
        try FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    @Test func clearingRemovesOneAppsCopiesOnly() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let mine = HandedOutFiles.root(temporary: temporary, bundle: "vision")
        let demo = HandedOutFiles.root(temporary: temporary, bundle: "vision.demo")
        for folder in [mine, demo] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        HandedOutFiles.clear(mine)
        #expect(!FileManager.default.fileExists(atPath: mine.path))
        #expect(FileManager.default.fileExists(atPath: demo.path))
    }
}
