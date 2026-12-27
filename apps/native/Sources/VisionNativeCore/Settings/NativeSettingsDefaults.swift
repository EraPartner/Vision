public import Foundation

public enum NativeSettingsDefaults: Sendable {
    /// About Reset replaces these envelopes, including dropping unknown fields, just like the source store.
    public static let app: TaxValue = .object([
        "defaultCurrency": .string("EUR"), "dateFormat": .string("DD/MM/YYYY"), "numberFormat": .string("eu"),
        "defaultPageSize": .number(50), "startOfWeek": .string("monday"), "showDecimalPlaces": .number(2),
        "language": .string("en"), "costBasisMethod": .string("weighted_avg"), "adminMode": .bool(false),
        "visualEffects": .string("standard"), "autoAdaptDisplay": .bool(true), "fullEffects": .string(FullEffectsChoice.auto.rawValue),
        "startupSection": .string("budgeting"),
        "autoClearPlannedOnMatch": .bool(true), "colorblindGainLoss": .bool(false), "assetLogos": .bool(false),
        // Settings › Privacy (ADR-271).
        "offlineMode": .bool(false), "networkExchangeRates": .bool(true), "networkInflation": .bool(true),
        "networkMarketData": .bool(true), "priceRefresh": .string(PriceRefresh.hourly.rawValue),
        "updateCheck": .string(UpdateCheck.daily.rawValue), "aiLocalOnly": .bool(false),
        // Settings › Privacy (ADR-285).
        "hideBalances": .bool(false), "appLock": .string(AppLockMode.off.rawValue),
        // Spotlight, payment reminders and the menu bar icon (ADR-294).
        "spotlightIndex": .bool(false), "paymentReminders": .string(PaymentReminderChoice.dayBefore.rawValue),
        "menuBarItem": .bool(false),
    ])
    /// The Privacy pane's fields. Reset Preferences keeps them: resetting the look of the app
    /// must not switch offline mode off or turn data sources back on.
    public static let privacyKeys = [
        "offlineMode", "networkExchangeRates", "networkInflation", "networkMarketData", "priceRefresh",
        "updateCheck", "aiLocalOnly", "hideBalances", "appLock", "spotlightIndex",
    ]
    /// `app` as this Mac writes money, numbers and dates (System Settings › General › Language &
    /// Region), for a first start and a reset.
    public static func app(for locale: Locale, preferredLanguages: [String]) -> TaxValue {
        var region = app
        if let currency = locale.currency?.identifier, NativeAppSettings.isCurrencyCode(currency) {
            region["defaultCurrency"] = .string(currency.uppercased())
        }
        region["numberFormat"] = .string(NumberFormat(closestTo: locale).rawValue)
        region["dateFormat"] = .string(AppDateFormat(closestTo: locale).rawValue)
        region["startOfWeek"] = .string((locale.firstDayOfWeek == .sunday ? StartOfWeek.sunday : .monday).rawValue)
        region["language"] = .string(
            ShellStrings.resolveLanguage(requested: nil, preferredLanguages: preferredLanguages).rawValue)
        return region
    }
    /// `defaults` with the privacy fields of `current` carried over.
    public static func resetApp(to defaults: TaxValue = app, keepingPrivacyOf current: TaxValue?) -> TaxValue {
        var reset = defaults
        for key in privacyKeys {
            if let value = current?[key] { reset[key] = value }
        }
        return reset
    }
    public static let dashboard: TaxValue = .object([
        "excludedCategoryIds": .array([]), "excludedRecipientIds": .array([]),
        "excludeHiddenCategories": .bool(true), "exclusionScope": .string("everywhere"),
    ])
    public static let theme: TaxValue = .object([
        "mode": .string("dark"), "schedule": .object(["lightFrom": .string("07:00"), "darkFrom": .string("20:00")]),
        "variant": .string("default"), "systemAccent": .bool(false),
    ])
    /// The source migrates editable state; raw CAS expected.value remains untouched in the writer.
    public static func migrateApp(_ raw: TaxValue?) -> TaxValue {
        guard var fields = raw?.objectValue else { return app }
        for key in (app.objectValue ?? [:]).keys { fields[key] = appValue(key, raw: raw) }
        for key in ["aiDefaultModel", "aiAnswerDepth", "analysisBenchmark"] {
            fields[key] = appValue(key, raw: raw)
        }
        // Retired with the OpenAI route (ADR-229); not carried forward.
        fields["openAiDefaultModel"] = nil
        return .object(fields)
    }
    public static func migrateDashboard(_ raw: TaxValue?) -> TaxValue {
        guard var fields = raw?.objectValue else { return dashboard }
        for key in ["excludedCategoryIds", "excludedRecipientIds"] {
            if let values = fields[key]?.arrayValue, values.allSatisfy({ $0.decimalValue != nil }) { continue }
            fields[key] = .array([])
        }
        if fields["excludeHiddenCategories"]?.boolValue == nil { fields["excludeHiddenCategories"] = .bool(true) }
        if !["everywhere", "dashboard", "statistics"].contains(fields["exclusionScope"]?.stringValue ?? "") {
            fields["exclusionScope"] = .string("everywhere")
        }
        return .object(fields)
    }
    public static func integer(_ value: TaxValue?) -> Int? {
        guard let decimal = value?.decimalValue, !decimal.isNaN,
            decimal >= Decimal(Int.min), decimal <= Decimal(Int.max)
        else { return nil }
        let result = NSDecimalNumber(decimal: decimal).intValue
        return Decimal(result) == decimal ? result : nil
    }
    /// The settings whose stored value is checked before it is used.
    private enum CheckedSetting: String {
        case defaultCurrency, defaultPageSize, showDecimalPlaces, fullEffects, adminMode, autoAdaptDisplay
        case autoClearPlannedOnMatch, colorblindGainLoss, assetLogos, offlineMode, networkExchangeRates
        case networkInflation, networkMarketData, aiLocalOnly, hideBalances, spotlightIndex, menuBarItem
        case analysisBenchmark, aiDefaultModel
    }

    public static func appValue(_ key: String, raw: TaxValue?) -> TaxValue? {
        guard let value = raw?[key] else { return app[key] }
        let choices: [String: [String]] = [
            "dateFormat": AppDateFormat.allCases.map(\.rawValue), "numberFormat": NumberFormat.allCases.map(\.rawValue),
            "language": AppLanguage.allCases.map(\.rawValue), "startOfWeek": StartOfWeek.allCases.map(\.rawValue),
            "costBasisMethod": CostBasisMethod.allCases.map(\.rawValue),
            "visualEffects": VisualEffects.allCases.map(\.rawValue),
            "startupSection": StartupSection.allCases.map(\.rawValue),
            "aiAnswerDepth": AIAnswerDepth.allCases.map(\.rawValue),
            "priceRefresh": PriceRefresh.allCases.map(\.rawValue),
            "updateCheck": UpdateCheck.allCases.map(\.rawValue),
            "appLock": AppLockMode.allCases.map(\.rawValue),
            "paymentReminders": PaymentReminderChoice.allCases.map(\.rawValue),
        ]
        if let allowed = choices[key] { return value.stringValue.map(allowed.contains) == true ? value : app[key] }
        switch CheckedSetting(rawValue: key) {
        case .defaultCurrency:
            return value.stringValue.map(NativeAppSettings.isCurrencyCode) == true ? value : app[key]
        case .defaultPageSize: return integer(value).map { $0 > 0 } == true ? value : app[key]
        case .showDecimalPlaces: return integer(value).map { (0...20).contains($0) } == true ? value : app[key]
        case .fullEffects:
            return FullEffectsChoice(stored: value).map { .string($0.rawValue) } ?? app[key]
        case .adminMode, .autoAdaptDisplay, .autoClearPlannedOnMatch, .colorblindGainLoss, .assetLogos,
            .offlineMode, .networkExchangeRates, .networkInflation, .networkMarketData, .aiLocalOnly,
            .hideBalances, .spotlightIndex, .menuBarItem:
            return value.boolValue != nil ? value : app[key]
        case .analysisBenchmark:
            guard let raw = value.stringValue, let symbol = ResearchCompareSymbols.normalize(raw),
                symbol.utf16.count <= 32
            else { return nil }
            return .string(symbol)
        case .aiDefaultModel: return value.stringValue != nil ? value : nil
        case nil: return value
        }
    }
}

extension NumberFormat {
    /// The format with the separators of `locale`; a space between thousands counts as a point.
    init(closestTo locale: Locale) {
        if locale.region == .india {
            self = .in
        } else if locale.decimalSeparator == "," {
            self = .eu
        } else {
            self = locale.region == .switzerland || locale.region == .liechtenstein ? .ch : .us
        }
    }
}

extension AppDateFormat {
    /// The format with the order and the marks of `locale`'s short date.
    init(closestTo locale: Locale) {
        let pattern = DateFormatter.dateFormat(fromTemplate: "yyyyMMdd", options: 0, locale: locale) ?? ""
        let leading: [Character: AppDateFormat] = ["y": .isoDate, "M": .monthDayYearSlash]
        let marks: [Character: AppDateFormat] = [".": .dayMonthYearDot, "-": .dayMonthYearDash]
        self =
            pattern.first(where: \.isLetter).flatMap { leading[$0] }
            ?? pattern.lazy.compactMap { marks[$0] }.first ?? .dayMonthYearSlash
    }
}
