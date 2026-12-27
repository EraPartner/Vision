import SwiftUI
import VisionNativeCore

struct NativeSettingsAppearanceView: View {
    let model: NativeSettingsModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var mode: String { model.themeString("mode", fallback: "dark") }
    private var capped: Bool { model.appBool("autoAdaptDisplay", fallback: true) && model.isLargeDisplay }
    private var variant: String { model.themeString("variant", fallback: "default") }
    var body: some View {
        NativeSettingsSection(title: strings.t(.settingsTabAppearance)) {
            NativeSettingsGroup {
                NativeSettingsRow(
                    title: strings.t(.settingsAppearanceVariant),
                    description: strings.t(.settingsAppearanceVariantHint), stacked: true
                ) {
                    VStack(spacing: 8) {
                        ForEach(ThemeVariant.allCases, id: \.rawValue) { item in
                            variantButton(item)
                        }
                    }
                }
            }
            NativeSettingsGroup {
                NativeSettingsSelectRow(
                    title: strings.t(.settingsAppearanceSidebar),
                    description: strings.t(.settingsAppearanceSidebarHint),
                    value: Binding(
                        get: { shell.isSidebarVisible ? SidebarStyle.labels.rawValue : SidebarStyle.icons.rawValue },
                        set: { shell.setSidebarVisible($0 == SidebarStyle.labels.rawValue) }),
                    options: SidebarStyle.allCases.map {
                        .init(value: $0.rawValue, label: strings.t("settings.appearance.sidebar." + $0.rawValue))
                    })
            }
            NativeSettingsGroup(title: strings.t(.settingsGroupColorMode)) {
                NativeSettingsSelectRow(
                    title: strings.t(.settingsAppearanceMode),
                    description: strings.t(.settingsAppearanceModeHint),
                    value: themeString("mode", fallback: "dark"),
                    options: ["light", "dark", "system", NativeSettingsModel.scheduledMode].map {
                        .init(value: $0, label: strings.t("settings.appearance.modes." + $0))
                    })
                if mode == NativeSettingsModel.scheduledMode {
                    Divider()
                    NativeSettingsRow(title: strings.t(.settingsAppearanceModesSchedule), stacked: true) {
                        HStack(spacing: 16) {
                            schedule("lightFrom", title: "settings.appearance.lightFrom", fallback: "07:00")
                            schedule("darkFrom", title: "settings.appearance.darkFrom", fallback: "20:00")
                        }
                    }
                }
                Divider()
                NativeSettingsRow(
                    title: strings.t(.settingsAppearanceSystemAccent),
                    description: strings.t(.settingsAppearanceSystemAccentHint)
                ) {
                    Toggle(
                        strings.t(.settingsAppearanceSystemAccent),
                        isOn: Binding(
                            get: { model.themeBool("systemAccent", fallback: false) },
                            set: { model.updateTheme(["systemAccent": .bool($0)]) })
                    )
                    .labelsHidden().toggleStyle(.visionSwitchLabelless)
                }
            }
            NativeSettingsGroup(title: strings.t(.settingsGroupVisualEffects)) {
                NativeSettingsSelectRow(
                    title: strings.t(.settingsAppearanceVisualEffects),
                    description: strings.t(.settingsAppearanceVisualEffectsHint),
                    value: Binding(
                        get: { model.effectiveVisualEffects.rawValue },
                        set: { model.selectVisualEffects(VisualEffects(rawValue: $0)) }),
                    options: VisualEffects.allCases.map {
                        .init(value: $0.rawValue, label: strings.t("settings.appearance.visualEffects." + $0.rawValue))
                    })
                if capped {
                    Text(
                        strings.t(
                            model.effectiveVisualEffects == .reduced
                                ? "settings.appearance.visualEffectsAutoNote"
                                : "settings.appearance.visualEffectsOverrideNote")
                    )
                    .font(.visionCaption).foregroundStyle(
                        model.effectiveVisualEffects == .reduced ? theme.primary : theme.warning
                    )
                    .padding(.horizontal, 16).padding(.bottom, 12)
                }
                Divider()
                NativeSettingsRow(
                    title: strings.t(.settingsAppearanceAutoAdaptDisplay),
                    description: strings.t(.settingsAppearanceAutoAdaptDisplayHint)
                ) {
                    Toggle(
                        strings.t(.settingsAppearanceAutoAdaptDisplay),
                        isOn: Binding(
                            get: { model.appBool("autoAdaptDisplay", fallback: true) },
                            set: { model.setAutoAdaptDisplay($0) })
                    )
                    .labelsHidden().toggleStyle(.visionSwitchLabelless)
                }
                Divider()
                NativeSettingsRow(
                    title: strings.t(.settingsAppearanceFullEffects),
                    description: strings.t(.settingsAppearanceFullEffectsHint)
                ) {
                    Toggle(
                        strings.t(.settingsAppearanceFullEffects),
                        isOn: Binding(
                            get: { model.fullEffects },
                            set: { model.setFullEffects($0) })
                    )
                    .labelsHidden().toggleStyle(.visionSwitchLabelless)
                }
            }
            NativeSettingsGroup(title: strings.t(.settingsGroupAccessibility)) {
                NativeSettingsRow(
                    title: strings.t(.settingsAppearanceGainLossColors),
                    description: strings.t(.settingsAppearanceGainLossColorsHint)
                ) {
                    VisionSelect(
                        selection: Binding(
                            get: { model.appBool("colorblindGainLoss", fallback: false) ? GainLossColors.colorblind : .classic },
                            set: { model.updateApp(["colorblindGainLoss": .bool($0 == .colorblind)]) }),
                        options: gainLossOptions, accessibilityLabel: strings.t(.settingsAppearanceGainLossColors),
                        expands: true
                    )
                    // At least 200 pt, wider when the chosen name needs it (`Kleurenblindveilig
                    // (oranje verlies)` is 220 pt of text); the row stacks when it no longer fits.
                    .frame(minWidth: 200)
                }
            }
            NativeSettingsGroup(title: strings.t(.navPortfolio)) {
                NativeSettingsRow(
                    title: strings.t(.settingsAppearanceAssetLogos),
                    description: strings.t(.settingsAppearanceAssetLogosHint)
                ) {
                    Toggle(
                        strings.t(.settingsAppearanceAssetLogos),
                        isOn: Binding(
                            get: { model.appBool("assetLogos", fallback: false) },
                            set: { model.updateApp(["assetLogos": .bool($0)]) })
                    )
                    .labelsHidden().toggleStyle(.visionSwitchLabelless)
                }
            }
        }
    }
    private enum SidebarStyle: String, CaseIterable { case labels, icons }
    private enum GainLossColors: String, CaseIterable { case colorblind, classic }
    private var gainLossOptions: [VisionSelectOption<GainLossColors>] {
        GainLossColors.allCases.map { skin in
            VisionSelectOption(
                value: skin, title: strings.t("settings.appearance.gainLossColors." + skin.rawValue),
                swatch: Color(
                    token: skin == .colorblind ? theme.palette.colorblindLoss : theme.palette.destructive))
        }
    }
    private func variantButton(_ item: ThemeVariant) -> some View {
        let key = item == .highContrast ? "highContrast" : item.rawValue
        let preview = VisionTheme(selection: ThemeSelection(
            variant: item, appearance: shell.theme.appearance, colorblindGainLoss: shell.theme.colorblindGainLoss))
        return Button {
            model.updateTheme(["variant": .string(item.rawValue)])
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings.t("settings.appearance.variants." + key)).font(.visionBody)
                    Text(strings.t("settings.appearance.variantsDesc." + key)).font(.visionCaption).foregroundStyle(
                        theme.secondaryLabel)
                }
                Spacer()
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "chart.pie").foregroundStyle(preview.primary)
                        Text(verbatim: "Vision").font(.visionDisplayHeadline).foregroundStyle(preview.foreground)
                    }
                    HStack(spacing: 10) {
                        Text("+" + VisionFormat.percent(2, locale: shell.settings.numberFormat.locale))
                            .foregroundStyle(preview.gain)
                        Text(VisionFormat.percent(-1, locale: shell.settings.numberFormat.locale))
                            .foregroundStyle(preview.loss)
                    }.font(.visionCaption.weight(.medium)).monospacedDigit()
                }
                .padding(8).background(preview.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
                .accessibilityHidden(true)
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    variant == item.rawValue ? theme.primary.opacity(0.08) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8).stroke(
                        variant == item.rawValue ? theme.primary.opacity(0.6) : theme.border))
        }.buttonStyle(.plain).accessibilityAddTraits(variant == item.rawValue ? [.isSelected] : [])
    }
    private func themeString(_ key: String, fallback: String) -> Binding<String> {
        Binding(get: { model.themeString(key, fallback: fallback) }, set: { model.updateTheme([key: .string($0)]) })
    }
    private func schedule(_ key: String, title: String, fallback: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(title)).font(.visionCaption)
            NativeSettingsAppearanceTimeField(
                value: model.themeScheduleString(key, fallback: fallback), label: strings.t(title), strings: strings
            ) {
                model.updateThemeSchedule([key: .string($0)])
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A time input keeps partial typing local, as HTML time inputs cannot emit malformed values.
/// It accepts `7:30`, `07:30` and `7.30` (saved as `07:30`); text that is no time stays in the
/// field with a message when the field is left, instead of silently reverting.
struct NativeSettingsAppearanceTimeField: View {
    let value: String
    let label: String
    var strings: (any Localizing)? = nil
    let change: (String) -> Void
    @State private var text = ""
    @State private var invalid = false
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme

    /// The `HH:mm` form of a typed time, or nil when it is no time (yet); an emptied field is none.
    nonisolated static func normalized(_ typed: String) -> String? {
        let trimmed = typed.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: trimmed.contains(":") ? ":" : ".", omittingEmptySubsequences: false)
        guard parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
            parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
            let hour = Int(parts[0]), let minute = Int(parts[1]), (0...23).contains(hour), (0...59).contains(minute)
        else { return nil }
        return String(format: "%02d:%02d", hour, minute)
    }

    private var message: String {
        strings?.t(.settingsAppearanceInvalidTime) ?? "HH:mm"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("HH:mm", text: $text).textFieldStyle(.vision).focused($focused).accessibilityLabel(label)
                .accessibilityHint(Text(verbatim: invalid ? message : ""))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                        .strokeBorder(invalid ? theme.destructive : Color.clear, lineWidth: 1)
                )
                .onAppear { text = value }
                .onChange(of: value) { _, next in if !focused { text = next } }
                .onChange(of: text) { _, next in
                    if invalid { invalid = false }
                    if let time = Self.normalized(next), time.count == next.count, time != value {
                        change(time)
                    }
                }
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            if invalid {
                Text(message).font(.visionFootnote).foregroundStyle(theme.destructive)
                    .task { AccessibilityNotification.Announcement(message).post() }
            }
        }
    }

    private func commit() {
        guard let time = Self.normalized(text) else {
            invalid = true
            return
        }
        invalid = false
        text = time
        if time != value { change(time) }
    }
}
