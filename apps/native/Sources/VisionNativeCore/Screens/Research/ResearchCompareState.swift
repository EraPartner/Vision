import Foundation

/// The compare screen's tab.
public enum ResearchCompareTab: String, CaseIterable, Sendable {
    case performance, fundamentals
}

/// The compare screen's symbol rule: trimmed, uppercased, at most 32 characters of the
/// provider-symbol alphabet.
public enum ResearchCompareSymbols: Sendable {
    public static func normalize(_ raw: String) -> String? {
        // The request-text whitespace set (`TextWhitespace` in the backend). Foundation's
        // whitespace also holds U+0085, which the provider-symbol helper rejects.
        let whitespace = CharacterSet(
            charactersIn:
                "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
        )
        let symbol = raw.trimmingCharacters(in: whitespace).uppercased()
        return symbol.range(of: #"\A[A-Z0-9^][A-Z0-9.^=/_-]{0,31}\z"#, options: .regularExpression) == nil
            ? nil : symbol
    }
}

/// The compare screen's edits: each returns the next state.
extension Destination.Compare {
    /// A new symbol is appended while there is room; a repeat or an invalid symbol changes nothing.
    public func adding(_ raw: String) -> Self {
        guard let symbol = ResearchCompareSymbols.normalize(raw), !symbols.contains(symbol),
            symbols.count < Self.maximumSymbols
        else { return self }
        return Self(symbols: symbols + [symbol], range: range, tab: tab, sort: sort)
    }
    public func removing(_ symbol: String) -> Self {
        Self(symbols: symbols.filter { $0 != symbol }, range: range, tab: tab, sort: sort)
    }
    public func settingRange(_ next: String) -> Self {
        Self(symbols: symbols, range: next, tab: tab, sort: sort)
    }
    public func settingTab(_ next: ResearchCompareTab) -> Self {
        Self(symbols: symbols, range: range, tab: next, sort: sort)
    }
    /// The same metric again clears the sort.
    public func togglingSort(_ key: String) -> Self {
        Self(symbols: symbols, range: range, tab: tab, sort: sort == key ? nil : key)
    }
    /// What the reads depend on.
    public var sourceKey: String { symbols.joined(separator: "|") + ":" + range }
}

public struct ResearchCompareMetric: Equatable, Sendable, Identifiable {
    public let id: String
    public let labelKey: String
    public let format: String
    public let higherIsBetter: Bool
    public static let percentFormat = "pct"
    /// The format of the amounts in the company's own currency.
    public static let moneyFormat = "largeNum"
    /// The format of an amount per share, which is written in full.
    public static let perShareFormat = "perShare"
    /// Whether the value has a currency.
    public var isAmount: Bool { format == Self.moneyFormat || format == Self.perShareFormat }
    public static let all: [Self] = [
        .init(id: "pe", labelKey: "market.pe", format: "ratio", higherIsBetter: false),
        .init(id: "forwardPE", labelKey: "market.forwardPE", format: "ratio", higherIsBetter: false),
        .init(id: "marketCap", labelKey: "market.marketCap", format: "largeNum", higherIsBetter: true),
        .init(id: "dividendYield", labelKey: "market.divYield", format: percentFormat, higherIsBetter: true),
        .init(id: "eps", labelKey: "market.eps", format: "perShare", higherIsBetter: true),
        .init(id: "beta", labelKey: "market.beta", format: "ratio", higherIsBetter: false),
        .init(id: "priceToBook", labelKey: "market.priceBook", format: "ratio", higherIsBetter: false),
        .init(id: "profitMargin", labelKey: "research.fundamentals.profitMargin", format: percentFormat, higherIsBetter: true),
        .init(id: "returnOnEquity", labelKey: "research.fundamentals.roe", format: percentFormat, higherIsBetter: true),
        .init(id: "revenue", labelKey: "research.fundamentals.revenue", format: "largeNum", higherIsBetter: true),
        .init(id: "debtToEquity", labelKey: "research.metric.debtToEquity", format: "ratio", higherIsBetter: false),
        .init(id: "currentRatio", labelKey: "research.metric.currentRatio", format: "ratio", higherIsBetter: true),
        .init(id: "revenueGrowth", labelKey: "research.metric.revenueGrowth", format: percentFormat, higherIsBetter: true),
        .init(id: "fcfYield", labelKey: "research.metric.fcfYield", format: percentFormat, higherIsBetter: true),
    ]
    public static var keys: [String] { all.map(\.id) }
}
