public import Foundation

/// A planned payment as an iCalendar file (RFC 5545), for Calendar or any other calendar app: an
/// all-day event on the due date that repeats as the payment does. It names the payment and leaves
/// out the amount, because a calendar is often synced with a server or shared.
public struct PaymentCalendarFile: Equatable, Sendable {
    public let name: String
    public let text: String

    /// A payment that is paid for good has nothing left to put in a calendar.
    public static func isAvailable(_ payment: PlannedPayment) -> Bool { !payment.isExecuted }

    /// Nil for a payment that is paid for good, or whose date cannot be read.
    public init?(_ payment: PlannedPayment, now: Date) {
        guard Self.isAvailable(payment), let day = PlannedDay(ymd: payment.dueDate, calendar: Self.gregorian) else { return nil }
        var lines = [
            "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Vision//Planned payments//EN", "CALSCALE:GREGORIAN",
            "METHOD:PUBLISH", "BEGIN:VEVENT",
            // The same payment added again replaces its event in most calendars.
            "UID:planned-payment-\(payment.id.rawValue)@vision.local",
            "DTSTAMP:\(Self.stamp(now))",
            // A date without an end is one whole day.
            "DTSTART;VALUE=DATE:\(Self.compact(day))",
            "SUMMARY:\(Self.escaped(payment.name))",
        ]
        if let recipient = payment.recipient, !recipient.isEmpty, recipient != payment.name {
            lines.append("DESCRIPTION:\(Self.escaped(recipient))")
        }
        if let rule = Self.rule(payment, from: day) { lines.append("RRULE:\(rule)") }
        // An all-day payment does not make the day busy.
        lines += ["TRANSP:TRANSPARENT", "END:VEVENT", "END:VCALENDAR"]
        text = lines.map { Self.folded($0) + "\r\n" }.joined()
        let title = payment.name.map { "/:\\\n\r\t".contains($0) ? "-" : $0 }
        name = String(String(title).prefix(80)) + ".ics"
    }

    /// The recurrence, up to the payment's last date or its remaining number of payments.
    private static func rule(_ payment: PlannedPayment, from day: PlannedDay) -> String? {
        let isLoan = payment.isLoan && (payment.loanTermMonths ?? 0) > 0
        guard payment.isRecurring || isLoan else { return nil }
        var parts: [String]
        switch payment.frequency ?? .monthly {
        case .daily: parts = ["FREQ=DAILY"]
        case .weekly: parts = ["FREQ=WEEKLY"]
        case .biweekly: parts = ["FREQ=WEEKLY", "INTERVAL=2"]
        case .monthly: parts = ["FREQ=MONTHLY"] + monthDay(day)
        case .quarterly: parts = ["FREQ=MONTHLY", "INTERVAL=3"] + monthDay(day)
        case .yearly: parts = ["FREQ=MONTHLY", "INTERVAL=12"] + monthDay(day)
        case .custom:
            guard let days = payment.customIntervalDays, days > 0 else { return nil }
            parts = ["FREQ=DAILY", "INTERVAL=\(days)"]
        }
        let total = payment.wire.maxOccurrences ?? (isLoan ? payment.loanTermMonths : nil)
        if let end = payment.wire.recurrenceEndDate.flatMap({ PlannedDay(ymd: $0.description, calendar: gregorian) }) {
            parts.append("UNTIL=\(compact(end))")
        } else if let total, total > 0 {
            parts.append("COUNT=\(max(total - payment.executionCount, 1))")
        }
        return parts.joined(separator: ";")
    }

    /// Vision moves a payment on the 31st to the last day of a shorter month. A plain monthly rule
    /// would skip that month: this one takes the last of the days that exist.
    private static func monthDay(_ day: PlannedDay) -> [String] {
        guard day.day > 28 else { return [] }
        return ["BYMONTHDAY=" + (28...day.day).map(String.init).joined(separator: ","), "BYSETPOS=-1"]
    }

    private static func compact(_ day: PlannedDay) -> String { day.ymd.replacingOccurrences(of: "-", with: "") }

    private static func stamp(_ date: Date) -> String { date.ISO8601Format().filter { $0 != "-" && $0 != ":" } }

    private static var gregorian: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    private static func escaped(_ text: String) -> String {
        var result = ""
        for character in text {
            switch character {
            case "\\", ";", ",": result += "\\" + String(character)
            case "\n", "\r\n", "\r": result += "\\n"
            default: result.append(character)  // lint:allow switch-default any other character
            }
        }
        return result
    }

    /// A content line is at most 75 bytes; the rest goes on lines that start with a space.
    private static func folded(_ line: String) -> String {
        var result = ""
        var bytes = 0
        for character in line {
            let size = character.utf8.count
            if bytes + size > 75 {
                result += "\r\n "
                bytes = 1
            }
            result.append(character)
            bytes += size
        }
        return result
    }
}
