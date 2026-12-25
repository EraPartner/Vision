public import Foundation

/// A transaction a shortcut adds without the form (`AddTransactionIntent`). It gets the payee's
/// usual category, as a pick in the form does.
public struct ShortcutTransaction: Equatable, Sendable {
    public let kind: TransactionKind
    public let amount: Decimal
    public let currency: CurrencyCode
    public let account: AccountID
    public let payee: OpenAPI.Recipient
    public let day: CalendarDay
    public let note: String?

    /// `nil` for an amount of zero.
    public init?(
        kind: TransactionKind, amount: Decimal, currency: CurrencyCode, account: AccountID, payee: OpenAPI.Recipient,
        day: CalendarDay, note: String?
    ) {
        guard amount != 0 else { return nil }
        self.kind = kind
        self.amount = abs(amount)
        self.currency = currency
        self.account = account
        self.payee = payee
        self.day = day
        self.note = AddTransactionModel.trimmedOrNil(String((note ?? "").prefix(AddTransactionModel.memoMaxLength)))
    }

    func body(allowsDuplicate: Bool) -> OpenAPI.TransactionCreate {
        OpenAPI.TransactionCreate(
            transactionDate: day, accountId: account, recipientId: payee.id, memo: note, amount: kind.signed(amount),
            currency: currency, categoryId: payee.defaultCategoryId, allowDuplicate: allowsDuplicate ? true : nil)
    }
}

/// What Vision's shortcuts say, to Siri, Spotlight and the Shortcuts app (ADR-295).
public enum ShortcutAnswers: Sendable {
    /// The question before a transaction is added.
    public static func confirmation(
        _ transaction: ShortcutTransaction, accountName: String, strings: any Localizing, settings: NativeAppSettings
    ) -> String {
        strings.t(
            transaction.kind == .income ? .shortcutsAddIncome : .shortcutsAddExpense,
            variables(transaction, settings: settings).merging(["account": accountName]) { first, _ in first })
    }

    public static func added(
        _ transaction: ShortcutTransaction, strings: any Localizing, settings: NativeAppSettings
    ) -> String {
        strings.t(.shortcutsAdded, variables(transaction, settings: settings))
    }

    private static func variables(_ transaction: ShortcutTransaction, settings: NativeAppSettings) -> [String: String] {
        // The amount as it was given: a setting that hides the cents must not hide a slip here.
        let amount = VisionFormat.currency(
            transaction.amount, code: transaction.currency, locale: settings.numberFormat.locale, fractionDigits: 2)
        return ["amount": amount, "payee": transaction.payee.name]
    }

    /// The coming week's payments as the menu bar icon lists them, one line each.
    public static func upcomingLines(
        _ payments: [OpenAPI.PlannedTransaction], strings: any Localizing, settings: NativeAppSettings, now: Date,
        calendar: Calendar
    ) -> [String] {
        payments.sorted { $0.plannedDate < $1.plannedDate }.map {
            MenuBarMenu.line($0, strings: strings, settings: settings, now: now, calendar: calendar)
        }
    }

    public static func upcoming(_ lines: [String], strings: any Localizing) -> String {
        lines.isEmpty
            ? strings.t(.menuBarNothingDue)
            : strings.tc("shortcuts.due", lines.count, ["payments": lines.joined(separator: "; ")])
    }

    /// Home's hero in words: what this month cost so far and where it is heading.
    public static func spending(
        _ pace: HomeSpendingPace, currency: CurrencyCode, strings: any Localizing, settings: NativeAppSettings
    ) -> String {
        let money = { (value: Decimal) in
            VisionFormat.currency(
                value, code: currency, locale: settings.numberFormat.locale, fractionDigits: settings.showDecimalPlaces)
        }
        return strings.t(
            .shortcutsSpent,
            [
                "month": pace.monthName(strings), "amount": money(pace.current_month.total_spending),
                "pace": pace.outlook(strings, money: money),
            ])
    }
}
