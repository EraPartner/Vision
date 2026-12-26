public import Foundation

/// The hero's sentences, for Home and for the spending shortcut (`ShortcutAnswers`).
extension HomeSpendingPace {
    /// The month of the figures, by its name in the app's language.
    public func monthName(_ strings: any Localizing) -> String {
        let language = strings.language.rawValue
        let format = SharedFormatters.shared("home.monthName|\(language)") { () -> DateFormatter in
            let made = DateFormatter()
            made.locale = Locale(identifier: language)
            made.dateFormat = "LLLL"
            return made
        }
        let anchor = current_month.daily_data.compactMap { CalendarDay($0.date) }.max()
        return format.string(from: anchor?.date(in: Calendar(identifier: .gregorian)) ?? Date())
    }

    /// Where the month is heading, next to a typical one.
    public func outlook(_ strings: any Localizing, money: (Decimal) -> String) -> String {
        if current_month.total_spending <= 0 { return strings.t(.homePaceNothingYet) }
        let projected = comparison.projected_monthly_total
        let typical = comparison.avg_monthly_spending
        let difference = projected - typical
        let variables = ["projected": money(projected), "diff": money(abs(difference))]
        if past_6_months.months_counted == 0 || typical <= 0 { return strings.t(.homePaceNoHistory, variables) }
        if abs(difference) < max(typical * Decimal.literal("0.03"), 1) { return strings.t(.homePaceEven, variables) }
        return strings.t(difference > 0 ? .homePaceOver : .homePaceUnder, variables)
    }
}
