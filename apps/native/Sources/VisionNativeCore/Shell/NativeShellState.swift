public import Foundation

/// The shell's per-device settings: what this Mac remembers between launches and what a backup
/// carries. Version 2 of `raw-state.json` persists exactly this value (ADR-275 §5).
///
/// Flags are booleans. Text settings are either free text (a language, a startup section, the last
/// destination's link) or a JSON document that one component owns and reads itself (the dismissal
/// lists, the palette recents, the onboarding draft, the chart layout library, the SQL history):
/// the settings model names and persists such a document but never reinterprets it, so a value
/// keeps every byte it was written or restored with.
public struct NativeShellState: Codable, Equatable, Sendable {
    /// The text settings, addressable by name for the components that own them.
    public enum TextField: String, CaseIterable, Codable, Sendable {
        case themeMode, themeVariant
        case upcomingDismissals, accountInactivity, recurringDismissals, deductionDismissals
        case paletteRecents, lastDestination, language, startupSection
        case onboardingDraft, chartLayouts, analysisHistory
        case sidebarHiddenSections, fxDismissedAt
    }

    /// The appearance a backup from before the typed theme settings carried; the settings model
    /// migrates it when its own theme settings hold none.
    public var themeMode: String?
    public var themeVariant: String?
    /// `true` once the backup passphrase reminder was dismissed; never stored as `false`.
    public var backupReminderDismissed: Bool?
    public var upcomingDismissals: String?
    public var accountInactivity: String?
    public var recurringDismissals: String?
    public var deductionDismissals: String?
    public var paletteRecents: String?
    /// The link of the destination shown when the app last quit.
    public var lastDestination: String?
    public var language: String?
    public var startupSection: String?
    public var onboardingDraft: String?
    public var chartLayouts: String?
    public var analysisHistory: String?
    public var sidebarCollapsed: Bool?
    public var sidebarHiddenSections: String?
    /// When the exchange-rate status notice was last dismissed, as its owner wrote it.
    public var fxDismissedAt: String?

    public init() {}

    public subscript(text field: TextField) -> String? {
        get {
            switch field {
            case .themeMode: themeMode
            case .themeVariant: themeVariant
            case .upcomingDismissals: upcomingDismissals
            case .accountInactivity: accountInactivity
            case .recurringDismissals: recurringDismissals
            case .deductionDismissals: deductionDismissals
            case .paletteRecents: paletteRecents
            case .lastDestination: lastDestination
            case .language: language
            case .startupSection: startupSection
            case .onboardingDraft: onboardingDraft
            case .chartLayouts: chartLayouts
            case .analysisHistory: analysisHistory
            case .sidebarHiddenSections: sidebarHiddenSections
            case .fxDismissedAt: fxDismissedAt
            }
        }
        set {
            switch field {
            case .themeMode: themeMode = newValue
            case .themeVariant: themeVariant = newValue
            case .upcomingDismissals: upcomingDismissals = newValue
            case .accountInactivity: accountInactivity = newValue
            case .recurringDismissals: recurringDismissals = newValue
            case .deductionDismissals: deductionDismissals = newValue
            case .paletteRecents: paletteRecents = newValue
            case .lastDestination: lastDestination = newValue
            case .language: language = newValue
            case .startupSection: startupSection = newValue
            case .onboardingDraft: onboardingDraft = newValue
            case .chartLayouts: chartLayouts = newValue
            case .analysisHistory: analysisHistory = newValue
            case .sidebarHiddenSections: sidebarHiddenSections = newValue
            case .fxDismissedAt: fxDismissedAt = newValue
            }
        }
    }
}
