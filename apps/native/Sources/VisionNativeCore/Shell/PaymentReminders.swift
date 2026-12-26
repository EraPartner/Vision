public import Foundation

/// Settings › Behavior "Payment reminders" (ADR-294): how long before its date macOS reminds of a
/// planned payment.
public enum PaymentReminderChoice: String, CaseIterable, Sendable {
    case off, dueDay, dayBefore, weekBefore

    var leadDays: Int? {
        switch self {
        case .off: return nil
        case .dueDay: return 0
        case .dayBefore: return 1
        case .weekBefore: return 7
        }
    }
}

/// One notification macOS shows by itself at `date`, also while Vision is closed.
public struct PaymentReminder: Equatable, Sendable {
    /// The same payment and date give the same id, so planning again replaces a reminder.
    public let id: String
    public let title: String
    public let body: String
    /// The text a day later, when "tomorrow" no longer holds.
    public let laterBody: String
    public let date: DateComponents
}

public enum PaymentReminders: Sendable {
    /// Reminders of this app start with this, so older ones can be found and dropped.
    public static let idPrefix = "payment."
    /// How far ahead payments are planned. Each start of Vision plans the next stretch.
    public static let horizonDays = 45
    /// The hour a reminder shows.
    static let hour = 9
    /// macOS keeps a limited number of waiting notifications for an app.
    static let limit = 60

    /// The first and last day whose payments can need a reminder.
    public static func window(now: Date, timeZone: TimeZone) -> (start: String, end: String) {
        let calendar = calendar(timeZone)
        let last = calendar.date(byAdding: .day, value: horizonDays, to: now) ?? now
        return (ShellNotificationDate.day(now, timeZone: timeZone), ShellNotificationDate.day(last, timeZone: timeZone))
    }

    /// The reminders still to come, soonest first. A payment whose reminder time has passed gets
    /// none: Home and the Dock badge show it.
    ///
    /// A notification can be read on a locked screen, so while the app lock is on it names no
    /// payee, and it shows no amount while balances are hidden.
    public static func plan(
        _ payments: [OpenAPI.PlannedTransaction], settings: NativeAppSettings, strings: any Localizing, now: Date,
        timeZone: TimeZone
    ) -> [PaymentReminder] {
        guard let lead = settings.paymentReminders.leadDays else { return [] }
        let calendar = calendar(timeZone)
        let isPrivate = settings.appLock != .off
        var planned: [(date: Date, reminder: PaymentReminder)] = []
        for payment in payments where payment.isActive && !(payment.isExecuted && !payment.isRecurring) {
            guard let due = dueDate(payment.plannedDate, calendar: calendar),
                let day = calendar.date(byAdding: .day, value: -lead, to: due),
                let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day), date > now
            else { continue }
            let name = name(of: payment, strings: strings)
            let onDate = strings.t(
                .remindersOnDate, ["date": VisionFormat.appDate(payment.plannedDate, format: settings.dateFormat)])
            let when: String
            switch settings.paymentReminders {
            case .off, .dueDay: when = strings.t(.remindersToday)
            case .dayBefore: when = strings.t(.remindersTomorrow)
            case .weekBefore: when = onDate
            }
            var amount = ""
            if !isPrivate, !settings.hideBalances { amount = self.amount(of: payment, settings: settings) + " · " }
            planned.append(
                (
                    date,
                    PaymentReminder(
                        id: "\(idPrefix)\(payment.id.rawValue).\(payment.plannedDate)",
                        title: isPrivate ? strings.t(.remindersPrivateTitle) : name, body: amount + when,
                        laterBody: amount + onDate,
                        date: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date))
                ))
        }
        return planned.sorted { ($0.date, $0.reminder.id) < ($1.date, $1.reminder.id) }.prefix(limit).map(\.reminder)
    }

    /// The payment's memo, else its payee.
    static func name(of payment: OpenAPI.PlannedTransaction, strings: any Localizing) -> String {
        [payment.memo, payment.recipientName].compactMap { $0 }.first { !$0.isEmpty } ?? strings.t(.upcomingUnnamed)
    }

    static func amount(of payment: OpenAPI.PlannedTransaction, settings: NativeAppSettings) -> String {
        VisionFormat.currency(
            abs(payment.amount), code: payment.currency ?? settings.defaultCurrency,
            locale: settings.numberFormat.locale, fractionDigits: settings.showDecimalPlaces)
    }

    private static func calendar(_ timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    private static func dueDate(_ day: CalendarDay, calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day))
    }
}
