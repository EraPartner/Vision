import Foundation

/// The `kind` of a research presentation request. A kind this client does not know is rejected.
public enum ResearchPresentationKind: OpenStringEnum, Sendable {
    case compare
    case chart
    case watchlist
    case watchlistBatch
    case providerQuote
    case analyst
    case marketAdd
    case unknown(String)

    public static let allKnownCases: [Self] = [
        .compare, .chart, .watchlist, .watchlistBatch, .providerQuote, .analyst, .marketAdd,
    ]

    public var rawValue: String {
        switch self {
        case .compare: return "compare"
        case .chart: return "chart"
        case .watchlist: return "watchlist"
        case .watchlistBatch: return "watchlistBatch"
        case .providerQuote: return "providerQuote"
        case .analyst: return "analyst"
        case .marketAdd: return "marketAdd"
        case .unknown(let value): return value
        }
    }
}
