public import Foundation

/// The menu of Vision's icon in the menu bar (ADR-294): what is due this week and a quick way to add
/// a transaction, also while the window is closed. Off until Settings › Behavior turns it on.
public enum MenuBarMenu: Sendable {
    /// The payments listed; the rest is one click away on Planned payments.
    static let limit = 5

    /// - Parameters:
    ///   - payments: the unpaid ones of the coming week, `nil` while they were not read yet.
    ///   - isLocked: a locked Vision shows nothing it knows.
    public static func entries(
        appName: String, strings: any Localizing, payments: [OpenAPI.PlannedTransaction]?, settings: NativeAppSettings,
        isLocked: Bool, now: Date, calendar: Calendar
    ) -> [MenuEntry] {
        let open = MenuEntry.item(MenuItemModel(strings.t(.menuBarOpen, ["app": appName]), .showApp))
        let quit = MenuEntry.item(MenuItemModel(strings.t(.menuQuit, ["app": appName]), .quit))
        guard !isLocked else { return [open, .separator, quit] }
        var entries: [MenuEntry] = [.header(strings.t(.menuBarUpcoming))]
        let due = (payments ?? []).sorted { $0.plannedDate < $1.plannedDate }.prefix(limit)
        entries += due.map { payment in
            .item(
                MenuItemModel(
                    line(payment, strings: strings, settings: settings, now: now, calendar: calendar),
                    .action(.navigate(DestinationURL.encode(.init(.plannedPayments(showAll: false)))))))
        }
        if due.isEmpty { entries.append(.header(strings.t(.menuBarNothingDue))) }
        entries += [
            .separator,
            .item(MenuItemModel(strings.t(.menuNewTransaction), .action(.newTransaction), symbol: "plus")),
            .item(MenuItemModel(strings.t(.menuHideBalances), .action(.toggleBalances), symbol: "eye.slash")),
            .separator,
            open,
            .item(MenuItemModel(strings.t(.menuSettings), .action(.openSettings), symbol: "gearshape")),
            .separator,
            quit,
        ]
        return entries
    }

    /// "Rent · Tomorrow · €900.00", without the amount while balances are hidden.
    static func line(
        _ payment: OpenAPI.PlannedTransaction, strings: any Localizing, settings: NativeAppSettings, now: Date,
        calendar: Calendar
    ) -> String {
        let due = PlannedDueState(dueDate: payment.plannedDate.description, today: now, calendar: calendar)
        var parts = [
            PaymentReminders.name(of: payment, strings: strings), due.text(strings, format: settings.dateFormat),
        ]
        if !settings.hideBalances { parts.append(PaymentReminders.amount(of: payment, settings: settings)) }
        return parts.joined(separator: " · ")
    }
}
