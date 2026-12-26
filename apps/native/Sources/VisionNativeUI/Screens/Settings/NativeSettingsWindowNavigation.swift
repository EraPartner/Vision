import Foundation
import VisionNativeCore

/// A section of the Settings window. The raw value is the one links and the shell use
/// (`DestinationURL.settingsSections`).
enum NativeSettingsWindowSection: String, CaseIterable, Identifiable {
    case general, appearance, statistics, behavior, ai, privacy, backup, about

    var id: String { rawValue }

    var titleKey: NativeTextKey {
        switch self {
        case .general: .settingsTabGeneral
        case .appearance: .settingsTabAppearance
        case .statistics: .settingsSectionStatistics
        case .behavior: .settingsSectionBehavior
        case .ai: .settingsSectionAi
        case .privacy: .settingsSectionPrivacy
        case .backup: .settingsTabBackup
        case .about: .settingsSectionAbout
        }
    }

    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .appearance: "paintpalette"
        case .statistics: "chart.bar"
        case .behavior: "arrow.triangle.branch"
        case .ai: "sparkles"
        case .privacy: "hand.raised"
        case .backup: "externaldrive"
        case .about: "info.circle"
        }
    }

    /// The settings of the section, by the names its rows show: what the window's search finds.
    var settingKeys: [NativeTextKey] {
        switch self {
        case .general:
            [
                .settingsGeneralLanguage, .settingsGeneralCurrency, .settingsGeneralNumberFormat,
                .settingsGeneralDateFormat, .settingsGeneralDecimalPlaces, .settingsGeneralStartOfWeek,
                .settingsGeneralPageSize,
            ]
        case .appearance:
            [
                .settingsAppearanceMode, .settingsAppearanceModesSchedule, .settingsAppearanceVariant,
                .settingsAppearanceSystemAccent, .settingsAppearanceVisualEffects, .settingsAppearanceFullEffects,
                .settingsAppearanceAutoAdaptDisplay, .settingsAppearanceGainLossColors, .settingsAppearanceAssetLogos,
                .settingsAppearanceSidebar,
            ]
        case .statistics:
            [.settingsDashboardExcludeHidden, .settingsDashboardExclusionScope, .transfersIncludeTransfers]
        case .behavior:
            [
                .settingsGeneralStartupSection, .settingsRemindersTitle, .settingsLaunchAtLogin, .settingsMenuBarItem,
                .settingsGeneralAutoClearPlanned,
                .settingsGeneralCostBasisMethod, .settingsBehaviorBrokerageCashCategories,
                .settingsAppRecurringDismissalsReset, .settingsGeneralKeepServicesOnQuit,
            ]
        case .ai:
            [
                .settingsAiChatSection, .settingsAiChatDefaultModel, .settingsAiChatStatus,
                .settingsAnalysisPreferencesTitle, .settingsAnalysisPreferencesAnswerDepth,
                .settingsAnalysisPreferencesBenchmark, .settingsResearchSection,
            ]
        case .privacy:
            [
                .settingsPrivacyHideBalances, .settingsPrivacyAppLock, .settingsPrivacySpotlight,
                .settingsPrivacyOfflineMode, .settingsPrivacyMarketData, .settingsPrivacyPriceRefresh,
                .settingsPrivacyExchangeRates, .settingsPrivacyInflation, .settingsPrivacyUpdateCheck,
                .settingsPrivacyAiLocalOnly, .settingsPrivacyPaletteRecents,
            ]
        case .backup:
            [
                .settingsBackupRunNow, .settingsBackupDirectory, .settingsBackupBackupOnQuit,
                .settingsBackupPassphraseTitle, .settingsRestoreTitle,
            ]
        case .about:
            [
                .settingsAppUpdates, .settingsAppCheckForUpdates, .settingsAppAdminMode,
                .settingsAppOnboardingWizard, .settingsAppResetAll,
            ]
        }
    }

    /// The settings a search for `query` finds in this section; `nil` when the section does not
    /// match at all. A match on the section's own name lists no settings.
    func matches(_ query: String, strings: any Localizing) -> [String]? {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        guard !wanted.isEmpty else { return [] }
        let found = settingKeys.map { strings.t($0) }.filter { $0.localizedStandardContains(wanted) }
        return found.isEmpty && !strings.t(titleKey).localizedStandardContains(wanted) ? nil : found
    }
}
