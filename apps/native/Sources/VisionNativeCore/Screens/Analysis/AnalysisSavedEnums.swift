import Foundation

/// `SavedAnalysis.refreshMode`. The decoder of a saved analysis rejects `.unknown`, as it always rejected other values.
public enum AnalysisRefreshMode: OpenStringEnum, Sendable {
    case live
    case frozen
    case unknown(String)

    public static let allKnownCases: [Self] = [.live, .frozen]

    public var rawValue: String {
        switch self {
        case .live: return "live"
        case .frozen: return "frozen"
        case .unknown(let value): return value
        }
    }
}

/// `SavedAnalysis.refreshStatus`. The decoder of a saved analysis rejects `.unknown`, as it always rejected other values.
public enum AnalysisRefreshStatus: OpenStringEnum, Sendable {
    case neverRun
    case running
    case succeeded
    case failed
    case cancelled
    case unknown(String)

    public static let allKnownCases: [Self] = [.neverRun, .running, .succeeded, .failed, .cancelled]

    public var rawValue: String {
        switch self {
        case .neverRun: return "never-run"
        case .running: return "running"
        case .succeeded: return "succeeded"
        case .failed: return "failed"
        case .cancelled: return "cancelled"
        case .unknown(let value): return value
        }
    }
}
