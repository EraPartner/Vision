import Foundation

public struct RebalanceDraftRow: Equatable, Sendable {
    public var sleeve: String
    public var pct: String
    public init(sleeve: String, pct: String) {
        self.sleeve = sleeve
        self.pct = pct
    }
}
/// The rebalance screen's editable plan: the target source (a model preset or a saved plan),
/// the sleeve rows, the name and the optional cap. A destination carries it (ADR-278).
public struct RebalanceDraft: Equatable, Sendable {
    public var source: String
    public var rows: [RebalanceDraftRow]
    public var name: String
    public var capEnabled: Bool
    public var cap: String
    public static let sleeves = [
        "stocks", "intl_stocks", "bonds", "gold", "commodities", "crypto", "real_estate", "savings",
    ]
    public static var defaults: Self {
        Self(
            source: "model:sixty_forty", rows: [.init(sleeve: "stocks", pct: "60"), .init(sleeve: "bonds", pct: "40")],
            name: "", capEnabled: false, cap: "")
    }
    public init(source: String, rows: [RebalanceDraftRow], name: String, capEnabled: Bool, cap: String) {
        self.source = source
        self.rows = rows
        self.name = name
        self.capEnabled = capEnabled
        self.cap = cap
    }
    public var preset: RebalancePreset? {
        source.hasPrefix("model:") ? RebalancePreset(rawValue: String(source.dropFirst(6))) : nil
    }
    // lint:allow raw-id a plan id is a client-generated UUID inside a settings value, not an API entity
    public var planId: String? { source.hasPrefix("plan:") ? String(source.dropFirst(5)) : nil }  // lint:allow raw-id rebalance plan key in the URL state, not an API entity
}

/// Rules over the rebalance draft a destination carries.
public enum RebalanceDrafts {
    /// The draft as a link keeps it: a preset drops its rows, the text fields are cut to their
    /// link lengths and an unknown source falls back to 60/40 (the codec's write-then-read).
    public static func normalized(_ draft: RebalanceDraft) -> RebalanceDraft {
        guard case .rebalance(let kept)? = DestinationURL.decode(DestinationURL.encode(.rebalance(draft)))?.destination
        else { return .defaults }
        return kept
    }
}
