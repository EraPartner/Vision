public import SwiftUI
public import VisionNativeCore

public struct NativeSettingsBehaviorView: View {
    let model: NativeSettingsModel
    let shell: NativeShellModel
    public init(model: NativeSettingsModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    public var body: some View {
        NativeSettingsSection(title: strings.t(.settingsSectionBehavior)) {
            NativeSettingsGroup {
                NativeSettingsSelectRow(
                    title: strings.t(.settingsGeneralStartupSection),
                    description: strings.t(.settingsGeneralStartupSectionHint),
                    value: Binding(
                        get: { model.startupSection.rawValue },
                        set: { model.updateApp(["startupSection": .string($0)]) }),
                    options: [
                        .init(value: StartupSection.budgeting.rawValue, label: strings.t(.navHome)),
                        .init(value: StartupSection.portfolio.rawValue, label: strings.t(.navPortfolio)),
                        .init(value: StartupSection.research.rawValue, label: strings.t(.navResearch)),
                        .init(value: StartupSection.aiChat.rawValue, label: strings.t(.navAiChat)),
                        .init(
                            value: StartupSection.last.rawValue,
                            label: strings.t(.settingsGeneralStartupSectionLast)),
                    ])
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsGeneralCostBasisMethod),
                    description: strings.t(.settingsGeneralCostBasisMethodHint),
                    value: Binding(
                        get: { model.costBasisMethod.rawValue },
                        set: { value in Task { await model.setCostBasisMethod(CostBasisMethod(rawValue: value)) } }),
                    options: CostBasisMethod.allCases.map {
                        .init(
                            value: $0.rawValue,
                            label: strings.t("settings.general.costBasisMethod." + $0.rawValue))
                    })
                Divider()
                NativeSettingsRow(
                    title: strings.t(.settingsGeneralAutoClearPlanned),
                    description: strings.t(.settingsGeneralAutoClearPlannedHint)
                ) {
                    Toggle(
                        strings.t(.settingsGeneralAutoClearPlanned),
                        isOn: Binding(
                            get: { model.appBool("autoClearPlannedOnMatch", fallback: true) },
                            set: { model.updateApp(["autoClearPlannedOnMatch": .bool($0)]) })
                    )
                    .labelsHidden().toggleStyle(.visionSwitchLabelless)
                }
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsRemindersTitle), description: strings.t(.settingsRemindersHint),
                    value: Binding(
                        get: { model.appString("paymentReminders", fallback: PaymentReminderChoice.dayBefore.rawValue) },
                        set: { model.updateApp(["paymentReminders": .string($0)]) }),
                    options: PaymentReminderChoice.allCases.map { .init(value: $0.rawValue, label: reminderLabel($0)) })
                if model.appString("paymentReminders", fallback: PaymentReminderChoice.dayBefore.rawValue)
                    != PaymentReminderChoice.off.rawValue
                {
                    NativeSettingsNotificationHint(shell: shell)
                }
                if model.supportsServices {
                    Divider()
                    NativeSettingsRow(
                        title: strings.t(.settingsGeneralKeepServicesOnQuit),
                        description: strings.t(.settingsGeneralKeepServicesOnQuitHint)
                    ) {
                        Toggle(
                            strings.t(.settingsGeneralKeepServicesOnQuit),
                            isOn: Binding(
                                get: { model.keepServicesOnQuit },
                                set: { value in Task { await model.setKeepServicesOnQuit(value) } })
                        )
                        .labelsHidden().toggleStyle(.visionSwitchLabelless).disabled(model.servicesLoading || model.servicesSaving)
                    }
                }
            }
            NativeSettingsMacGroup(model: model, shell: shell)
            NativeSettingsGroup(
                title: strings.t(.settingsBehaviorBrokerageCashCategories),
                description: strings.t(.settingsBehaviorBrokerageCashCategoriesHint)
            ) {
                ForEach(Array(["dividend", "interest", "fee", "tax"].enumerated()), id: \.offset) { index, kind in
                    if index != 0 { Divider() }
                    let label = strings.t("settings.behavior.brokerageCashCategory." + kind)
                    NativeSettingsRow(title: label) {
                        NativeSettingsBehaviorCategoryPicker(
                            categories: model.categories, value: model.cashCategoryId(kind),
                            disabled: model.cashLoading || model.cashSaving, label: label, strings: strings
                        ) { id in Task { await model.setCashCategory(kind, id) } }
                        .frame(maxWidth: 280)
                    }
                }
            }
            NativeSettingsGroup {
                NativeSettingsRow(
                    title: strings.t(.settingsAppRecurringDismissalsReset),
                    description: strings.t(.settingsAppRecurringDismissalsResetHint), destructive: true
                ) {
                    Button(strings.t(.settingsAppReset), role: .destructive) { Task { await model.resetRecurringDismissals() } }
                        .buttonStyle(.visionOutline)
                }
            }
        }
    }

    private func reminderLabel(_ choice: PaymentReminderChoice) -> String {
        switch choice {
        case .off: return strings.t(.settingsRemindersOff)
        case .dueDay: return strings.t(.settingsRemindersDueDay)
        case .dayBefore: return strings.t(.settingsRemindersDayBefore)
        case .weekBefore: return strings.t(.settingsRemindersWeekBefore)
        }
    }
}
