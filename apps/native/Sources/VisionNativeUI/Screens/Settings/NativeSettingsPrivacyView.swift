public import SwiftUI
public import VisionNativeCore

/// Settings › Privacy (ADR-271, ADR-285, ADR-294): offline mode, the data-source switches, the automatic
/// price refresh, the update check, hidden balances, the app lock, Spotlight and AI on this Mac only. Every
/// field lives in `app_settings`; the Bun backend (`lib/networkPolicy.ts`), the Swift backend (`NetworkPolicyFetcher`) and the shell
/// (`NetworkAccess`) read them. Swift app only: the Electron app has no pane for them.
public struct NativeSettingsPrivacyView: View, Sendable {
    let model: NativeSettingsModel
    let shell: NativeShellModel
    public init(model: NativeSettingsModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var offline: Bool { model.appBool("offlineMode", fallback: false) }

    private var policy: NetworkPolicy {
        NetworkPolicy.read(
            bool: { key in
                model.appBool(key, fallback: NetworkPolicy.Source.allCases.contains { $0.settingsField == key })
            },
            string: { model.appString($0, fallback: "") })
    }

    private func allowedSources(_ policy: NetworkPolicy) -> [String] {
        return NetworkPolicy.Source.allCases.filter { policy.allows($0) }.map { source in
            switch source {
            case .marketData: return strings.t(.settingsPrivacyMarketData)
            case .exchangeRates: return strings.t(.settingsPrivacyExchangeRates)
            case .inflation: return strings.t(.settingsPrivacyInflation)
            }
        }
    }

    private func overview(_ policy: NetworkPolicy) -> String {
        var summary: [String] = []
        if policy.allows(.marketData) {
            let frequency: NativeTextKey
            switch policy.priceRefresh {
            case .hourly: frequency = .settingsPrivacyPriceRefreshHourly
            case .daily: frequency = .settingsPrivacyPriceRefreshDaily
            case .manual: frequency = .settingsPrivacyPriceRefreshManual
            }
            summary.append(strings.t(.settingsPrivacyPriceRefresh) + " – " + strings.t(frequency))
        }
        if !policy.offlineMode {
            let manual = model.appString("updateCheck", fallback: UpdateCheck.daily.rawValue) == UpdateCheck.manual.rawValue
            summary.append(strings.t(.settingsPrivacyUpdates) + " – "
                + strings.t(manual ? .settingsPrivacyUpdateCheckManual : .settingsPrivacyUpdateCheckDaily))
        }
        summary.append(strings.t(policy.offlineMode || policy.aiLocalOnly
            ? .settingsPrivacyLocalOnly : .settingsPrivacyRemoteAllowed))
        return summary.joined(separator: " · ")
    }

    public var body: some View {
        let current = policy
        let allowedSources = self.allowedSources(current)
        NativeSettingsSection(title: strings.t(.settingsSectionPrivacy)) {
            NativeSettingsGroup {
                Label(
                    strings.t(.settingsPrivacySources) + " · " + String(allowedSources.count)
                        + " / " + String(NetworkPolicy.Source.allCases.count),
                    systemImage: offline ? "network.slash" : "network"
                ).font(.headline)
                if !allowedSources.isEmpty {
                    Text(allowedSources.joined(separator: " · ")).font(.visionCallout)
                }
                Text(overview(current)).font(.visionFootnote).foregroundStyle(.secondary)
                Divider()
                toggleRow(
                    "offlineMode", fallback: false, title: strings.t(.settingsPrivacyOfflineMode),
                    description: strings.t(.settingsPrivacyOfflineModeHint))
            }
            NativeSettingsGroup(
                title: strings.t(.settingsPrivacyMarketData), description: strings.t(.settingsPrivacySourcesHint)
            ) {
                toggleRow(
                    NetworkPolicy.Source.marketData.settingsField, fallback: true,
                    title: strings.t(.settingsPrivacyMarketData),
                    description: strings.t(.settingsPrivacyMarketDataHint))
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsPrivacyPriceRefresh),
                    description: strings.t(.settingsPrivacyPriceRefreshHint),
                    value: Binding(
                        get: { model.appString("priceRefresh", fallback: PriceRefresh.hourly.rawValue) },
                        set: { model.updateApp(["priceRefresh": .string($0)]) }),
                    options: [
                        .init(
                            value: PriceRefresh.hourly.rawValue,
                            label: strings.t(.settingsPrivacyPriceRefreshHourly)),
                        .init(
                            value: PriceRefresh.daily.rawValue,
                            label: strings.t(.settingsPrivacyPriceRefreshDaily)),
                        .init(
                            value: PriceRefresh.manual.rawValue,
                            label: strings.t(.settingsPrivacyPriceRefreshManual)),
                    ]
                ).disabled(offline || !model.appBool(NetworkPolicy.Source.marketData.settingsField, fallback: true))
            }.disabled(offline)
            NativeSettingsGroup(title: strings.t(.settingsPrivacyFinancialSources)) {
                toggleRow(
                    NetworkPolicy.Source.exchangeRates.settingsField, fallback: true,
                    title: strings.t(.settingsPrivacyExchangeRates),
                    description: strings.t(.settingsPrivacyExchangeRatesHint))
                Divider()
                toggleRow(
                    NetworkPolicy.Source.inflation.settingsField, fallback: true,
                    title: strings.t(.settingsPrivacyInflation),
                    description: strings.t(.settingsPrivacyInflationHint))
            }.disabled(offline)
            NativeSettingsGroup(title: strings.t(.settingsPrivacyUpdates)) {
                NativeSettingsSelectRow(
                    title: strings.t(.settingsPrivacyUpdateCheck),
                    description: strings.t(.settingsPrivacyUpdateCheckHint),
                    value: Binding(
                        get: { model.appString("updateCheck", fallback: UpdateCheck.daily.rawValue) },
                        set: { model.updateApp(["updateCheck": .string($0)]) }),
                    options: [
                        .init(
                            value: UpdateCheck.daily.rawValue, label: strings.t(.settingsPrivacyUpdateCheckDaily)),
                        .init(
                            value: UpdateCheck.manual.rawValue,
                            label: strings.t(.settingsPrivacyUpdateCheckManual)),
                    ])
            }.disabled(offline)
            NativeSettingsGroup(title: strings.t(.settingsPrivacyScreen)) {
                toggleRow(
                    "hideBalances", fallback: false, title: strings.t(.settingsPrivacyHideBalances),
                    description: strings.t(.settingsPrivacyHideBalancesHint))
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsPrivacyAppLock), description: strings.t(.settingsPrivacyAppLockHint),
                    value: Binding(
                        get: { model.appString("appLock", fallback: AppLockMode.off.rawValue) },
                        set: { model.updateApp(["appLock": .string($0)]) }),
                    options: AppLockMode.allCases.map { .init(value: $0.rawValue, label: lockLabel($0)) })
            }
            NativeSettingsGroup {
                toggleRow(
                    "spotlightIndex", fallback: false, title: strings.t(.settingsPrivacySpotlight),
                    description: strings.t(.settingsPrivacySpotlightHint))
            }
            if let palette = shell.commandPalette {
                NativeSettingsGroup {
                    NativeSettingsRow(
                        title: strings.t(.settingsPrivacyPaletteRecents),
                        description: strings.t(.settingsPrivacyPaletteRecentsHint)
                    ) {
                        Button(strings.t(.commandPaletteClearRecent)) { palette.clearRecents() }
                            .buttonStyle(.visionOutline)
                    }
                }
            }
            NativeSettingsGroup(title: strings.t(.settingsSectionAi)) {
                toggleRow(
                    "aiLocalOnly", fallback: false, title: strings.t(.settingsPrivacyAiLocalOnly),
                    description: strings.t(.settingsPrivacyAiLocalOnlyHint))
            }
        }
    }

    private func lockLabel(_ mode: AppLockMode) -> String {
        switch mode {
        case .off: return strings.t(.settingsPrivacyAppLockOff)
        case .launch: return strings.t(.settingsPrivacyAppLockLaunch)
        case .idle1, .idle5, .idle15:
            return strings.t(.settingsPrivacyAppLockIdle, ["minutes": String(Int((mode.idleLimit ?? 0) / 60))])
        }
    }

    private func toggleRow(_ key: String, fallback: Bool, title: String, description: String) -> some View {
        NativeSettingsRow(title: title, description: description) {
            Toggle(
                title,
                isOn: Binding(
                    get: { model.appBool(key, fallback: fallback) },
                    set: { model.updateApp([key: .bool($0)]) })
            )
            .labelsHidden().toggleStyle(.visionSwitchLabelless)
        }
    }
}
