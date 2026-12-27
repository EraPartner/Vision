public import Foundation

/// Money text for amounts whose currency came from a market data provider as free text (for example a
/// quote in `GBp`). A code that is not three letters has no currency formatting, so the amount is shown
/// with the provider's text after it.
public enum ResearchMoney: Sendable {
    /// Provider units quoted in a currency's hundredth: 250 `GBp` is £2.50, not £250
    /// (Astra report 11 #8). Matched exactly, since `GBp` and `GBP` differ only in case.
    /// The backend stores prices by the same table.
    public static let minorUnits: [String: String] = ["GBp": "GBP", "GBX": "GBP", "ZAc": "ZAR", "ILA": "ILS"]

    public static func code(_ text: String) -> CurrencyCode? {
        CurrencyCode(rawValue: minorUnits[text] ?? text.uppercased())
    }

    /// A provider price in `target`, converted at the stored euro rates (Astra report 11 #9).
    /// A price with no unit is taken as already in `target`; an unknown unit or a missing rate
    /// answers nil, so the comparison shows as unknown rather than wrong.
    public static func converted(
        _ price: Decimal, unit: String?, to target: CurrencyCode, rates: [CurrencyCode: Decimal]
    ) -> Decimal? {
        guard let unit, !unit.isEmpty else { return price }
        guard let from = code(unit) else { return nil }
        let amount = minorUnits[unit] == nil ? price : price / 100
        if from == target { return amount }
        guard let fromRate = rates[from], fromRate > 0, let toRate = rates[target], toRate > 0 else { return nil }
        return amount * fromRate / toRate
    }

    public static func text(_ value: Decimal, currency: String, locale: Locale, fractionDigits: Int) -> String {
        guard let code = code(currency) else {
            return VisionFormat.decimal(value, fractionDigits: fractionDigits, locale: locale) + " " + currency
        }
        let amount = minorUnits[currency] == nil ? value : value / 100
        // A public market price, not one of the user's balances.
        return BalancePrivacy.revealed {
            VisionFormat.currency(amount, code: code, locale: locale, fractionDigits: fractionDigits)
        }
    }
}
