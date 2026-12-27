import Foundation

/// A one-tap chart builder arrangement. A preset this client does not know changes nothing.
public enum ResearchChartBuilderPreset: OpenStringEnum, Sendable {
    case priceVolume
    case sma
    case bollinger
    case rsi
    case macd
    case rebased
    case unknown(String)

    public static let allKnownCases: [Self] = [.priceVolume, .sma, .bollinger, .rsi, .macd, .rebased]

    public var rawValue: String {
        switch self {
        case .priceVolume: return "priceVolume"
        case .sma: return "sma"
        case .bollinger: return "bollinger"
        case .rsi: return "rsi"
        case .macd: return "macd"
        case .rebased: return "rebased"
        case .unknown(let value): return value
        }
    }
}
