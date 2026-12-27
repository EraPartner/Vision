public import SwiftUI
public import VisionNativeCore

public struct ResearchForecastView: View, Sendable {
    let model: ResearchForecastModel
    let shell: NativeShellModel
    @State private var assumptionsOpen = false
    /// The breakpoint the page width reaches.
    @State private var width: CGFloat = 0
    @Environment(\.visionTheme) private var theme
    public init(model: ResearchForecastModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var currency: CurrencyCode { ReportingFallbackCurrency.resolve(shell.settings.defaultCurrency) }
    private var forecast: ResearchForecastData? {
        guard model.currency == currency,
            model.settings.numberFormat == shell.settings.numberFormat,
            let data = model.visibleForecast,
            data.currency == nil || data.currency?.caseInsensitiveCompare(currency.rawValue) == .orderedSame
        else { return nil }
        return data
    }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                VisionPageHeader(
                    title: strings.t(.researchForecastTitle), subtitle: strings.t(.researchForecastSubtitle),
                    symbol: VisionPageSymbol.of("/research/forecast", fallback: "chart.line.flattrend.xyaxis"))
                controls
                if !model.contributionInvalid && !model.targetInvalid {
                    if model.error != nil {
                        ResearchCard {
                            VisionEmptyState(
                                symbol: "exclamationmark.triangle", title: strings.t(.researchForecastError)
                            ) {}
                        }
                    }
                    if let forecast = forecast, !forecast.available {
                        ResearchCard {
                            VisionEmptyState(
                                symbol: "exclamationmark.triangle",
                                title: strings.t(
                                    // lint:allow string-literal-compare the reason as the forecast answers it
                                    forecast.reason == "no_holdings"
                                        ? "research.forecast.noHoldings" : "research.forecast.insufficientHistory")
                            ) {}
                        }
                    } else {
                        summary
                        ResearchCard {
                            HStack {
                                Text(strings.t(.researchForecastChartTitle)).font(.researchCardTitle)
                                    .accessibilityAddTraits(.isHeader)
                                Spacer()
                                if forecast?.lowConfidence == true {
                                    Label(
                                        strings.t(.researchForecastLowConfidence),
                                        systemImage: "exclamationmark.triangle"
                                    )
                                    .font(.visionCaption).foregroundStyle(theme.warning)
                                }
                            }
                            ResearchForecastChart(
                                points: forecast?.points ?? [], currency: currency, shell: shell,
                                isLoading: model.isFetching && forecast == nil)
                        }
                        if let forecast = forecast, forecast.usedForward == true,
                            !forecast.forwardHoldings.isEmpty
                        {
                            ResearchCard(title: strings.t(.researchForecastForwardInputs)) {
                                Text(strings.t(.researchForecastForwardInputsHint)).font(.visionCallout).foregroundStyle(
                                    theme.secondaryLabel)
                                LazyVGrid(
                                    columns: [GridItem(.adaptive(minimum: 180))], alignment: .leading, spacing: 10
                                ) {
                                    ForEach(forecast.forwardHoldings, id: \.symbol) { holding in
                                        HStack(spacing: 8) {
                                            Text(holding.symbol).font(.visionCallout.monospaced())
                                            Text(
                                                ResearchForecastDisplay.percent(
                                                    holding.expectedAnnual, shell: shell, signed: true)
                                            )
                                            .monospacedDigit().foregroundStyle(
                                                holding.expectedAnnual >= 0 ? theme.gain : theme.loss)
                                        }.font(.visionCaption).padding(8).background(
                                            theme.muted, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
                                    }
                                }
                            }
                        }
                    }
                }
            }.visionPageContent(maxWidth: VisionPageLayout.dashboardWidth)
        }
        .onGeometryChange(for: CGFloat.self) {
            VisionBreakpoint.reached(
                $0.size.width, VisionBreakpoint.sm, VisionBreakpoint.md, VisionBreakpoint.lg)
        } action: {
            width = $0
        }
    }
    private var controls: some View {
        ResearchCard {
            configurationRow {
                horizon
            } pair: {
                contribution
                target
            }
            DisclosureGroup(isExpanded: $assumptionsOpen) {
                configurationRow {
                    returnAssumptions
                } pair: {
                    VisionSegmentedControl(
                        selection: binding(\.method),
                        options: [
                            VisionSegmentOption(
                                value: ResearchForecastMethod.parametric,
                                title: strings.t(.researchForecastMethodParametric)),
                            VisionSegmentOption(
                                value: ResearchForecastMethod.blockBootstrap,
                                title: strings.t(.researchForecastMethodBootstrap)),
                        ], label: strings.t(.researchForecastMethod)).fillingWidth()
                    VisionSegmentedControl(
                        selection: binding(\.paths), values: [500, 1000, 2000],
                        title: { VisionFormat.integer($0, locale: shell.settings.numberFormat.locale) },
                        label: strings.t(.researchForecastPaths)).fillingWidth()
                }
                .padding(.top, 14)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    Text(strings.t(.researchForecastAssumptions)).font(.visionCallout.weight(.medium))
                    Text(assumptionSummary).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                }
            }
        }
    }
    /// At intermediate widths keep the two related fields together below the lead control.
    private func configurationRow<Lead: View, Pair: View>(
        @ViewBuilder lead: () -> Lead, @ViewBuilder pair: () -> Pair
    ) -> some View {
        VisionResponsiveColumns(weights: [1, 2], minimumPageWidth: 980, spacing: 18) {
            lead()
            VisionResponsiveColumns(weights: [1, 1], minimumPageWidth: 570, spacing: 18) {
                pair()
            }
        }
    }

    private var returnAssumptions: some View {
        VStack(alignment: .leading, spacing: 10) {
            VisionSegmentedControl(
                selection: binding(\.returnSource),
                values: [ResearchForecastReturnSource.historical, .blended],
                title: { strings.t("research.forecast.source" + ($0 == .historical ? "Historical" : "Blended")) },
                label: strings.t(.researchForecastReturnSource)).fillingWidth()
            if model.returnSource == .blended {
                VStack(spacing: 8) {
                    HStack {
                        Text(
                            String(100 - model.blendPct) + "% " + strings.t(.researchForecastBlendHistorical)
                        )
                        Spacer()
                        Text(String(model.blendPct) + "% " + strings.t(.researchForecastBlendForward))
                    }.font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    Slider(
                        value: Binding(get: { Double(model.blendPct) }, set: { model.blendPct = Int($0) }),
                        in: 0...100, step: 5
                    )
                    .accessibilityLabel(strings.t(.researchForecastBlendLabel))
                    .accessibilityValue(blendLabel)
                }
            }
        }
    }

    private var horizon: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.t(.researchForecastHorizon)).font(.visionCallout.weight(.medium))
            VisionSegmentedControl(
                selection: binding(\.horizonMonths), values: [12, 36, 60, 120],
                title: { strings.t("research.forecast.h" + String($0 / 12) + "y") }
            ).accessibilityLabel(strings.t(.researchForecastHorizon))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var contribution: some View {
        decimalField(
            "research.forecast.monthlyContribution", text: binding(\.contributionText), placeholder: "0",
            invalid: model.contributionInvalid, errorKey: "research.forecast.contributionInvalid")
    }
    private var target: some View {
        decimalField(
            "research.forecast.targetValue", text: binding(\.targetText),
            placeholder: strings.t(.researchForecastTargetPlaceholder),
            invalid: model.targetInvalid, errorKey: "research.forecast.targetInvalid")
    }
    private func decimalField(
        _ key: String, text: Binding<String>, placeholder: String, invalid: Bool, errorKey: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings.t(key) + " (" + currency.rawValue + ")").font(.visionCallout.weight(.medium))
            TextField(placeholder, text: text).textFieldStyle(.vision).accessibilityLabel(
                strings.t(key) + " (" + currency.rawValue + ")"
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control).stroke(invalid ? theme.destructive : .clear)
            )
            if invalid { Text(strings.t(errorKey)).font(.visionCaption).foregroundStyle(theme.destructive) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var blendLabel: String {
        strings.t(
            "research.forecast.blendValue",
            ["historical": String(100 - model.blendPct), "forward": String(model.blendPct)])
    }
    private var assumptionSummary: String {
        [
            strings.t(
                model.returnSource == .historical
                    ? "research.forecast.sourceHistorical" : "research.forecast.sourceBlended")
                + (model.returnSource == .blended ? " (" + blendLabel + ")" : ""),
            strings.t(
                model.method == .parametric
                    ? "research.forecast.methodParametric" : "research.forecast.methodBootstrap"),
            strings.t(.researchForecastPaths) + ": "
                + VisionFormat.integer(model.paths, locale: shell.settings.numberFormat.locale),
        ]
        .joined(separator: " · ")
    }
    private var summary: some View {
        let forecast = self.forecast
        return LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: 16), count: width >= 1024 ? 4 : width >= 640 ? 2 : 1),
            spacing: 16
        ) {
            ResearchForecastStat(
                title: strings.t(.researchForecastProjectedMedian),
                value: ResearchForecastDisplay.money(forecast?.projected?.p50, currency: currency, shell: shell),
                subtitle: forecast.map {
                    ResearchForecastDisplay.money($0.projected?.p10, currency: currency, shell: shell) + " – "
                        + ResearchForecastDisplay.money($0.projected?.p90, currency: currency, shell: shell)
                }, symbol: "wallet.pass", loading: model.isFetching && forecast == nil, rolling: true)
            ResearchForecastStat(
                title: strings.t(.researchForecastExpectedReturn),
                value: ResearchForecastDisplay.percent(forecast?.expectedAnnualReturn, shell: shell, signed: true),
                subtitle: strings.t(
                    forecast?.usedForward == true ? "research.forecast.blendedHint" : "research.forecast.historicalHint"
                ), symbol: "chart.line.uptrend.xyaxis", loading: model.isFetching && forecast == nil)
            ResearchForecastStat(
                title: strings.t(.researchForecastVolatility),
                value: ResearchForecastDisplay.percent(forecast?.annualVolatility, shell: shell),
                subtitle: strings.t(.researchForecastAnnualized), symbol: "waveform.path.ecg",
                loading: model.isFetching && forecast == nil)
            ResearchForecastStat(
                title: strings.t(
                    forecast?.hasTarget == true
                        ? "research.forecast.probTarget" : "research.forecast.probBelowInvested"),
                value: ResearchForecastDisplay.percent(
                    forecast?.hasTarget == true ? forecast?.probTarget : forecast?.probBelowInvested, shell: shell),
                subtitle: ResearchForecastDisplay.money(
                    forecast?.hasTarget == true ? forecast?.targetValue : forecast?.netInvested, currency: currency,
                    shell: shell),
                symbol: "target", loading: model.isFetching && forecast == nil)
        }
    }
    private func binding<Value>(_ key: ReferenceWritableKeyPath<ResearchForecastModel, Value>) -> Binding<Value> {
        Binding(get: { model[keyPath: key] }, set: { model[keyPath: key] = $0 })
    }
}

struct ResearchForecastStat: View {
    let title: String
    let value: String
    let subtitle: String?
    let symbol: String
    let loading: Bool
    var rolling = false
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    init(title: String, value: String, subtitle: String?, symbol: String, loading: Bool, rolling: Bool = false) {
        self.title = title
        self.value = value
        self.subtitle = subtitle
        self.symbol = symbol
        self.loading = loading
        self.rolling = rolling
    }
    var body: some View {
        ResearchCard(padding: 20) {
            HStack(spacing: 8) {
                Text(title).font(.visionBody.weight(.medium)).foregroundStyle(theme.secondaryLabel)
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.visionCallout).foregroundStyle(theme.tertiaryLabel).accessibilityHidden(true)
            }
            if loading {
                RoundedRectangle(cornerRadius: 5).fill(theme.muted).frame(width: 112, height: 30)
                    .accessibilityLabel(title)
            } else {
                RollingNumber(value: value, animate: rolling).font(Font.visionTitle1)
            }
            if let subtitle { Text(subtitle).font(.visionFootnote).foregroundStyle(theme.secondaryLabel) }
        }
    }
}

@MainActor enum ResearchForecastDisplay {
    static func money(_ value: Decimal?, currency: CurrencyCode, shell: NativeShellModel) -> String {
        guard let value, !value.isNaN else { return "—" }
        return VisionFormat.currency(
            value, code: currency, locale: shell.settings.numberFormat.locale, fractionDigits: 0)
    }
    static func percent(_ fraction: Decimal?, shell: NativeShellModel, signed: Bool = false, compact: Bool = false)
        -> String
    {
        guard let fraction, !fraction.isNaN else { return "—" }
        let style = Decimal.FormatStyle.Percent(locale: shell.settings.numberFormat.locale).precision(
            compact ? .fractionLength(0...1) : .fractionLength(1)
        )
        .rounded(rule: .toNearestOrAwayFromZero)
        let result =
            signed ? fraction.formatted(style.sign(strategy: .always(includingZero: false))) : fraction.formatted(style)
        return compact ? result : result.replacingOccurrences(of: #"\s+%"#, with: "%", options: .regularExpression)
    }
}
