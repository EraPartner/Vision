import Foundation

/// How a piece of evidence relates to the thesis. The dossier decoder rejects `.unknown`, as it always rejected other values.
public enum ResearchDossierStance: OpenStringEnum, Sendable {
    case support
    case oppose
    case context
    case unknown(String)

    public static let allKnownCases: [Self] = [.support, .oppose, .context]

    public var rawValue: String {
        switch self {
        case .support: return "support"
        case .oppose: return "oppose"
        case .context: return "context"
        case .unknown(let value): return value
        }
    }
}

/// Who wrote a piece of evidence. The dossier decoder rejects `.unknown`, as it always rejected other values.
public enum ResearchDossierOrigin: OpenStringEnum, Sendable {
    case user
    case aiDraft
    case unknown(String)

    public static let allKnownCases: [Self] = [.user, .aiDraft]

    public var rawValue: String {
        switch self {
        case .user: return "user"
        case .aiDraft: return "ai-draft"
        case .unknown(let value): return value
        }
    }
}

/// What a dossier link points at. The dossier decoder rejects `.unknown`, as it always rejected other values.
public enum ResearchDossierLinkKind: OpenStringEnum, Sendable {
    case category
    case investment
    case savedAnalysis
    case unknown(String)

    public static let allKnownCases: [Self] = [.category, .investment, .savedAnalysis]

    public var rawValue: String {
        switch self {
        case .category: return "category"
        case .investment: return "investment"
        case .savedAnalysis: return "saved-analysis"
        case .unknown(let value): return value
        }
    }
}

/// Whether a dossier link still resolves. The dossier decoder rejects `.unknown`, as it always rejected other values.
public enum ResearchDossierLinkStatus: OpenStringEnum, Sendable {
    case live
    case deleted
    case unknown(String)

    public static let allKnownCases: [Self] = [.live, .deleted]

    public var rawValue: String {
        switch self {
        case .live: return "live"
        case .deleted: return "deleted"
        case .unknown(let value): return value
        }
    }
}
