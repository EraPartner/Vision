import SwiftUI
import VisionNativeCore

struct NativeSettingsGeneralView: View {
    let model: NativeSettingsModel
    let shell: NativeShellModel
    private var strings: any Localizing { shell.strings }
    private let currencies = [
        "EUR", "USD", "GBP", "CHF", "JPY", "CAD", "AUD", "SEK", "NOK", "DKK", "PLN", "CZK", "HUF", "RON", "BGN", "HRK",
        "TRY", "SAR", "AED", "INR", "BRL", "MXN", "ZAR", "SGD", "HKD", "NZD", "KRW", "THB", "MYR", "PHP",
    ]
    var body: some View {
        NativeSettingsSection(title: strings.t(.settingsTabGeneral)) {
            NativeSettingsGroup(title: strings.t(.settingsGroupFormatting)) {
                NativeSettingsSelectRow(
                    title: strings.t(.settingsGeneralCurrency),
                    description: strings.t(.settingsGeneralCurrencyHint),
                    value: string("defaultCurrency", fallback: "EUR"),
                    options: currencies.map { .init(value: $0, label: $0) })
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsGeneralNumberFormat), value: string("numberFormat", fallback: "eu"),
                    options: ["eu", "us", "ch", "in"].map {
                        .init(value: $0, label: strings.t("settings.numberFormat." + $0))
                    })
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsGeneralDecimalPlaces),
                    value: integer("showDecimalPlaces", fallback: 2),
                    options: decimalOptions)
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsGeneralDateFormat),
                    value: string("dateFormat", fallback: "DD/MM/YYYY"),
                    options: [
                        ("DD/MM/YYYY", "ddmmyyyy"), ("MM/DD/YYYY", "mmddyyyy"), ("YYYY-MM-DD", "yyyymmdd"),
                        ("DD.MM.YYYY", "ddmmyyyy2"), ("DD-MM-YYYY", "ddmmyyyy3"),
                    ].map { .init(value: $0.0, label: strings.t("settings.dateFormat." + $0.1)) })
            }
            NativeSettingsGroup(title: strings.t(.settingsGroupLocaleDisplay)) {
                NativeSettingsSelectRow(
                    title: strings.t(.settingsGeneralLanguage),
                    description: strings.t(.settingsGeneralLanguageHint),
                    value: string("language", fallback: AppLanguage.en.rawValue),
                    options: AppLanguage.allCases.map {
                        .init(value: $0.rawValue, label: strings.t("settings.general.lang." + $0.rawValue))
                    })
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsGeneralStartOfWeek),
                    value: string("startOfWeek", fallback: StartOfWeek.monday.rawValue),
                    options: StartOfWeek.allCases.map {
                        .init(value: $0.rawValue, label: strings.t("settings.general." + $0.rawValue))
                    })
                Divider()
                NativeSettingsSelectRow(
                    title: strings.t(.settingsGeneralPageSize),
                    description: strings.t(.settingsGeneralPageSizeHint),
                    value: integer("defaultPageSize", fallback: 50),
                    options: [25, 50, 100, 200].map {
                        .init(value: String($0), label: String($0) + " " + strings.t(.settingsGeneralRows))
                    })
            }
        }
    }
    private var decimalOptions: [NativeSettingsOption] {
        let locale =
            NumberFormat(rawValue: model.appString("numberFormat", fallback: "eu"))?.locale ?? NumberFormat.eu.locale
        return (0...3).map { digits in
            .init(
                value: String(digits),
                label: String(digits) + " ("
                    + VisionFormat.decimal(Decimal.literal("1234.567"), fractionDigits: digits, locale: locale) + ")")
        }
    }
    private func string(_ key: String, fallback: String) -> Binding<String> {
        Binding(get: { model.appString(key, fallback: fallback) }, set: { model.updateApp([key: .string($0)]) })
    }
    private func integer(_ key: String, fallback: Int) -> Binding<String> {
        Binding(
            get: { String(model.appInt(key, fallback: fallback)) },
            set: {
                if let number = Int($0) { model.updateApp([key: .number(Decimal(number))]) }
            })
    }
}
