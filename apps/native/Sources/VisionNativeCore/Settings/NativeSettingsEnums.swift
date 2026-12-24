import Foundation

// The string-valued `app_settings` fields as types. Each keeps the raw value the web app stores, so a
// persisted settings document is unchanged, and decodes any other value to `.unknown` instead of
// failing, so a setting written by a newer client never breaks the settings decode.

/// `AppSettings.language` (`Language` in apps/frontend/src/types/i18n.ts). The generated investigation
/// request models the same value set, so it is reused.
public typealias AppLanguage = AIInvestigationLanguage

/// `AppSettings.aiAnswerDepth`. The generated investigation request models the same value set.
public typealias AIAnswerDepth = AIInvestigationDepth

/// `AppSettings.startOfWeek` in apps/frontend/src/stores/settingsStore.ts.
/// A value this client does not know decodes to `.unknown` and encodes back unchanged.
public enum StartOfWeek: OpenStringEnum, Sendable {
    case monday
    case sunday
    case unknown(String)

    public static let allKnownCases: [Self] = [.monday, .sunday]

    public var rawValue: String {
        switch self {
        case .monday: return "monday"
        case .sunday: return "sunday"
        case .unknown(let value): return value
        }
    }
}

/// `CostBasisMethod` in apps/frontend/src/stores/settingsStore.ts (also the `cost_basis_method` setting).
/// A value this client does not know decodes to `.unknown` and encodes back unchanged.
public enum CostBasisMethod: OpenStringEnum, Sendable {
    case weightedAvg
    case fifo
    case lifo
    case unknown(String)

    public static let allKnownCases: [Self] = [.weightedAvg, .fifo, .lifo]

    public var rawValue: String {
        switch self {
        case .weightedAvg: return "weighted_avg"
        case .fifo: return "fifo"
        case .lifo: return "lifo"
        case .unknown(let value): return value
        }
    }
}

/// `StartupSection` in apps/frontend/src/stores/settingsStore.ts: the section the app opens on at launch.
/// A value this client does not know decodes to `.unknown` and encodes back unchanged.
public enum StartupSection: OpenStringEnum, Sendable {
    case budgeting
    case portfolio
    case research
    case aiChat
    case last
    case unknown(String)

    public static let allKnownCases: [Self] = [.budgeting, .portfolio, .research, .aiChat, .last]

    public var rawValue: String {
        switch self {
        case .budgeting: return "budgeting"
        case .portfolio: return "portfolio"
        case .research: return "research"
        case .aiChat: return "ai-chat"
        case .last: return "last"
        case .unknown(let value): return value
        }
    }
}

/// `VisualEffectsTier` in apps/frontend/src/stores/settingsStore.ts (ADR-075): the atmosphere/material tier.
/// A value this client does not know decodes to `.unknown` and encodes back unchanged.
public enum VisualEffects: OpenStringEnum, Sendable {
    case reduced
    case standard
    case enhanced
    case unknown(String)

    public static let allKnownCases: [Self] = [.reduced, .standard, .enhanced]

    public var rawValue: String {
        switch self {
        case .reduced: return "reduced"
        case .standard: return "standard"
        case .enhanced: return "enhanced"
        case .unknown(let value): return value
        }
    }
}

/// `AppSettings.fullEffects` (`FullEffectsChoice`, settingsStore.ts; ADR-255): `auto` follows the
/// tier the user chose, `on` and `off` are the user's own choice from the Appearance switch.
public enum FullEffectsChoice: String, Codable, Hashable, Sendable, CaseIterable {
    case auto
    case on
    case off

    /// The stored value as the web store reads it: a choice, or the pre-ADR-255 boolean. A stored
    /// `false` cannot be told apart from the old untouched default, so it becomes `auto`; `true` is
    /// `on`. Anything else is `nil` (the caller falls back to the default).
    public init?(stored: TaxValue?) {
        self.init(raw: stored?.stringValue, flag: stored?.boolValue)
    }

    /// The same reading of the settings blob's JSON field.
    public init?(stored: JSONValue?) {
        self.init(raw: stored?.stringValue, flag: stored?.boolValue)
    }

    private init?(raw: String?, flag: Bool?) {
        if let raw, let choice = Self(rawValue: raw) {
            self = choice
        } else if let flag {
            self = flag ? .on : .auto
        } else {
            return nil
        }
    }

    /// `resolveFullEffects`: `auto` is on for the chosen Standard tier only (not the display-capped one).
    public func resolved(chosenTier: VisualEffects) -> Bool {
        switch self {
        case .auto: return chosenTier == .standard
        case .on: return true
        case .off: return false
        }
    }
}
