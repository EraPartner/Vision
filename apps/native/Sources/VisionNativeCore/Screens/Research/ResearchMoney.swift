public import Foundation

/// Money text for amounts whose currency came from a market data provider as free text (for example a
/// quote in `GBp`). A code that is not three letters has no currency formatting, so the amount is shown
/// with the provider's text after it.
public enum ResearchMoney {
    /// Provider units quoted in a currency's hundredth: 250 `GBp` is £2.50, not £250
    /// (Astra report 11 #8). Matched exactly, since `GBp` and `GBP` differ only in case.
    static let minorUnits: [String: String] = ["GBp": "GBP", "GBX": "GBP", "ZAc": "ZAR", "ILA": "ILS"]

    public static func code(_ text: String) -> CurrencyCode? {
        CurrencyCode(rawValue: minorUnits[text] ?? text.uppercased())
    }

    public static func text(_ value: Decimal, currency: String, locale: Locale, fractionDigits: Int) -> String {
        guard let code = code(currency) else {
            return VisionFormat.decimal(value, fractionDigits: fractionDigits, locale: locale) + " " + currency
        }
        let amount = minorUnits[currency] == nil ? value : value / 100
        return VisionFormat.currency(amount, code: code, locale: locale, fractionDigits: fractionDigits)
    }
}
