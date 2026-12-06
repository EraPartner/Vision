import SwiftUI
public import VisionNativeCore
public import SwiftUICore

/// Settings › Privacy (ADR-271): offline mode, the data-source switches, the automatic price
/// refresh, the update check and AI on this Mac only. Every field lives in `app_settings`; the
/// Bun backend (`lib/networkPolicy.ts`), the Swift backend (`NetworkPolicyFetcher`) and the shell
/// (`NetworkAccess`) read them. Swift app only: the Electron app has no pane for them.
public struct NativeSettingsPrivacyView: View {
    let model: NativeSettingsModel
    let shell: NativeShellModel
    public init(model: NativeSettingsModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var offline: Bool { model.appBool("offlineMode", fallback: false) }

    public var body: some View {
        NativeSettingsSection(title: strings.t(.settingsSectionPrivacy)) {
            NativeSettingsGroup {
                toggleRow(
                    "offlineMode", fallback: false, title: strings.t(.settingsPrivacyOfflineMode),
                    description: strings.t(.settingsPrivacyOfflineModeHint))
            }
            NativeSettingsGroup(
                title: strings.t(.settingsPrivacySources), description: strings.t(.settingsPrivacySourcesHint)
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
                Divider()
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
            NativeSettingsGroup(title: strings.t(.settingsSectionAi)) {
                toggleRow(
                    "aiLocalOnly", fallback: false, title: strings.t(.settingsPrivacyAiLocalOnly),
                    description: strings.t(.settingsPrivacyAiLocalOnlyHint))
            }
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
