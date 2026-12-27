import Foundation

/// Where the forecast's expected return comes from (`forwardBlend` is zero for `historical`).
public enum ResearchForecastReturnSource: OpenStringEnum, Sendable {
    case historical
    case blended
    case unknown(String)

    public static let allKnownCases: [Self] = [.historical, .blended]

    public var rawValue: String {
        switch self {
        case .historical: return "historical"
        case .blended: return "blended"
        case .unknown(let value): return value
        }
    }
}

/// The Monte Carlo method of a forecast (`ForecastRequest.method`).
public enum ResearchForecastMethod: OpenStringEnum, Sendable {
    case parametric
    case blockBootstrap
    case unknown(String)

    public static let allKnownCases: [Self] = [.parametric, .blockBootstrap]

    public var rawValue: String {
        switch self {
        case .parametric: return "parametric"
        case .blockBootstrap: return "block_bootstrap"
        case .unknown(let value): return value
        }
    }
}
