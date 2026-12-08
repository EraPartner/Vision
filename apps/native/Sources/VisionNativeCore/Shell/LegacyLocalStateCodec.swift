public import Foundation

/// The shell settings under their legacy storage names: the format of a backup bundle's
/// `frontend-state.json` (`{ keys: { name: text } }`, written by the web app, by Electron and by
/// this app) and of version 1 of `raw-state.json`. It is the only place those names exist; the
/// rest of the app reads `NativeShellState`.
///
/// Decoding then encoding gives back every entry byte for byte: a name the model has no setting
/// for, or text a flag cannot hold, is retained verbatim beside the typed settings.
public enum LegacyLocalStateCodec: Sendable {
    /// The names a backup carries, in the order every backup writer has used. Credentials,
    /// in-session values and the exchange-rate notice dismissal are not part of it.
    public static let backupKeys = [
        "vision_theme", "vision_theme_variant", "vision.backup.passphrase.reminder.dismissed",
        "dismissed_upcoming_planned_payments", "vision.home.dismissedAccountInactivity",
        "dismissed_recurring_patterns", "vision.palette.recents", "vision.lastRoute", "vision.language",
        "vision.startupSection", "vision.onboarding.draft.v1", "vision.research.chartBuilder.layouts.v2",
        "vision.analysis.sqlHistory", "vision.sidebar.collapsed", "vision.sidebar.hiddenSections",
    ]

    static let backupReminderKey = "vision.backup.passphrase.reminder.dismissed"
    static let sidebarCollapsedKey = "vision.sidebar.collapsed"
    /// The reminder's only stored form; its absence means not dismissed.
    static let reminderDismissedText = "1"
    static let collapsedFlags: [String: Bool] = ["true": true, "false": false]

    /// The legacy name of a text setting.
    public static func legacyKey(for field: NativeShellState.TextField) -> String {
        switch field {
        case .themeMode: "vision_theme"
        case .themeVariant: "vision_theme_variant"
        case .upcomingDismissals: "dismissed_upcoming_planned_payments"
        case .accountInactivity: "vision.home.dismissedAccountInactivity"
        case .recurringDismissals: "dismissed_recurring_patterns"
        case .deductionDismissals: "dismissed_deduction_candidates_v1"
        case .paletteRecents: "vision.palette.recents"
        case .lastDestination: "vision.lastRoute"
        case .language: "vision.language"
        case .startupSection: "vision.startupSection"
        case .onboardingDraft: "vision.onboarding.draft.v1"
        case .chartLayouts: "vision.research.chartBuilder.layouts.v2"
        case .analysisHistory: "vision.analysis.sqlHistory"
        case .sidebarHiddenSections: "vision.sidebar.hiddenSections"
        case .fxDismissedAt: "fx-status-banner-dismissed-at"
        }
    }

    private static let textFields = Dictionary(
        uniqueKeysWithValues: NativeShellState.TextField.allCases.map { (legacyKey(for: $0), $0) })

    /// The text setting a legacy name stores, if any.
    public static func textField(forLegacyKey key: String) -> NativeShellState.TextField? {
        textFields[key]
    }

    /// Lays legacy entries over `state`. Entries without a setting, and flag text other than the
    /// canonical "1" (the passphrase reminder) or "true"/"false" (the sidebar), go to `retained`
    /// unchanged; a typed entry clears any retained text under its name.
    public static func apply(
        _ values: [String: String], to state: inout NativeShellState, retained: inout [String: String]
    ) {
        for (key, text) in values {
            if let field = textField(forLegacyKey: key) {
                state[text: field] = text
                retained[key] = nil
            } else if key == backupReminderKey {
                let dismissed = text == reminderDismissedText
                state.backupReminderDismissed = dismissed ? true : nil
                retained[key] = dismissed ? nil : text
            } else if key == sidebarCollapsedKey {
                let collapsed = collapsedFlags[text]
                state.sidebarCollapsed = collapsed
                retained[key] = collapsed == nil ? text : nil
            } else {
                retained[key] = text
            }
        }
    }

    /// Every setting and retained entry under its legacy name.
    public static func encode(_ state: NativeShellState, retained: [String: String]) -> [String: String] {
        var values = retained
        for field in NativeShellState.TextField.allCases {
            if let text = state[text: field] { values[legacyKey(for: field)] = text }
        }
        if state.backupReminderDismissed == true { values[backupReminderKey] = reminderDismissedText }
        if let collapsed = state.sidebarCollapsed { values[sidebarCollapsedKey] = collapsed ? "true" : "false" }
        return values
    }
}
