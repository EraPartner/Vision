import SwiftUI
import VisionNativeCore

private extension VisionTheme {
    func portfolioTaxTone(_ amount: Decimal, settings: NativeAppSettings, cost: Bool = true) -> Color {
        let visible = VisionFormat.displayValue(amount, fractionDigits: settings.showDecimalPlaces)
        if cost { return visible > 0 ? loss : foreground }
        return MoneyTone(visible).color(self, neutral: foreground)
    }
}

/// PortfolioTaxSummaryCards: the year's total costs as the headline on the left and, from `xl`,
/// the supporting figures beside it in three columns (two rows); below `xl` they sit under it.
struct PortfolioTaxSummaryView: View {
    let data: PortfolioTaxDashboard
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var separator: Character? { shell.settings.numberFormat.locale.decimalSeparator?.first }

    var body: some View {
        VisionBreakpointReader(breakpoint: VisionBreakpoint.xl) { wide in
            TaxCard {
                if wide {
                    HStack(alignment: .top, spacing: 24) {
                        hero.frame(width: 260, alignment: .leading)
                        figures
                    }
                } else {
                    hero
                    figures
                }
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(strings.t(.taxTotalCosts)).font(.visionCallout.weight(.medium)).foregroundStyle(theme.secondaryLabel)
            RollingNumber(
                value: money(data.totals.totalTaxesAndFees), decimalSeparator: separator, display: .largeTitle
            )
            .monospacedDigit().foregroundStyle(theme.portfolioTaxTone(data.totals.totalTaxesAndFees, settings: shell.settings))
            Text(strings.t(.taxCombinedTaxesAndFeesYear, ["year": String(data.year)]))
                .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
        }
        .accessibilityElement(children: .combine)
    }

    /// `grid grid-cols-2 gap-x-8 gap-y-6 sm:grid-cols-3`.
    private var figures: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180), spacing: 24, alignment: .topLeading)],
            alignment: .leading, spacing: 24
        ) {
            metric(
                "tax.totalTaxesPaid", amount: data.totals.totalTaxes,
                detail: strings.t(.taxAcrossAllInvestmentsYear, ["year": String(data.year)]), color: theme.loss)
            metric(
                "tax.totalFeesPaid", amount: data.totals.totalFees,
                detail: strings.t(.taxBrokerAndMgmtFeesYear, ["year": String(data.year)]), color: theme.loss)
            effectiveRate
            metric(
                "tax.totalWithPIT", amount: data.totals.portfolioTaxesPlusPIT,
                detail: strings.t(.taxTotalWithPITDesc), color: theme.foreground)
            metric(
                "tax.manualAdjustments", amount: data.totals.totalManualCosts,
                detail: strings.t(.taxManualAdjustmentsDescShort), color: theme.foreground)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var effectiveRate: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(strings.t(.taxEffectiveTaxRate)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            Text(
                VisionFormat.percent(
                    data.totals.effectiveTaxRate, digits: 1, locale: shell.settings.numberFormat.locale)
            )
            .font(Font.visionTitle3).monospacedDigit()
            .foregroundStyle(theme.foreground)
            Text(strings.t(.taxOnRealizedGains)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func metric(_ key: String, amount: Decimal, detail: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(strings.t(key)).visionFigureLabel()
            RollingNumber(value: money(amount), decimalSeparator: separator, display: .title3)
                .foregroundStyle(VisionFormat.displayValue(amount, fractionDigits: shell.settings.showDecimalPlaces) == 0 ? theme.foreground : color)
            Text(detail).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// `fmt(value)`: the amount without a sign, as the web's currency formatter writes it.
    private func money(_ value: Decimal) -> String {
        MoneyText.text(value, currency: data.currency, settings: shell.settings, signed: false)
    }
}

struct PortfolioTaxCostTypesView: View {
    let data: PortfolioTaxDashboard
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        TaxCard(title: strings.t(.taxWidgetTaxTypes), description: strings.t(.taxTaxTypesDesc), fillsRow: true) {
            if !data.taxBreakdown.isEmpty { breakdown("tax.taxes", rows: data.taxBreakdown) }
            if !data.feeBreakdown.isEmpty { breakdown("tax.fees", rows: data.feeBreakdown) }
            Divider()
            Text(strings.t(.taxGainsContext)).font(.headline)
            TaxMoneyRow(
                title: strings.t(.portfolioRealizedGains), amount: data.totals.totalRealizedGain,
                shell: shell, currency: data.currency, signed: true, tone: theme.portfolioTaxTone(data.totals.totalRealizedGain, settings: shell.settings, cost: false))
            TaxMoneyRow(
                title: strings.t(.portfolioUnrealizedGains), amount: data.totals.totalUnrealizedGain,
                shell: shell, currency: data.currency, signed: true, tone: theme.portfolioTaxTone(data.totals.totalUnrealizedGain, settings: shell.settings, cost: false))
        }
    }
    private func breakdown(_ title: String, rows: [PortfolioTaxCostBreakdown]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(strings.t(title)).font(.headline)
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                TaxMoneyRow(title: strings.t(row.nameKey), amount: row.value, shell: shell, currency: data.currency,
                    tone: theme.portfolioTaxTone(row.value, settings: shell.settings))
            }
        }
    }
}

struct PortfolioTaxRecordedManualView: View {
    let data: PortfolioTaxDashboard
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    var body: some View {
        TaxCard(
            title: shell.strings.t(.taxRecordedVsManual), description: shell.strings.t(.taxRecordedVsManualDesc), fillsRow: true
        ) {
            TaxMoneyRow(
                title: shell.strings.t(.taxRecordedTaxes), amount: data.totals.totalRecordedTaxes,
                shell: shell, currency: data.currency, tone: theme.portfolioTaxTone(data.totals.totalRecordedTaxes, settings: shell.settings))
            TaxMoneyRow(
                title: shell.strings.t(.taxRecordedFees), amount: data.totals.totalRecordedFees,
                shell: shell, currency: data.currency, tone: theme.portfolioTaxTone(data.totals.totalRecordedFees, settings: shell.settings))
            TaxMoneyRow(
                title: shell.strings.t(.taxManualTaxAdjustments), amount: data.totals.totalManualTaxes,
                shell: shell, currency: data.currency, tone: theme.secondaryLabel)
            TaxMoneyRow(
                title: shell.strings.t(.taxManualFeeAdjustments), amount: data.totals.totalManualFees,
                shell: shell, currency: data.currency, tone: theme.secondaryLabel)
            Divider()
            TaxMoneyRow(
                title: shell.strings.t(.taxTotalCosts), amount: data.totals.totalTaxesAndFees,
                shell: shell, currency: data.currency, strong: true, tone: theme.portfolioTaxTone(data.totals.totalTaxesAndFees, settings: shell.settings))
        }
    }
}

struct PortfolioTaxBudgetView: View {
    let data: PortfolioTaxDashboard
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    var body: some View {
        TaxCard(title: shell.strings.t(.taxBudgetTitle), description: shell.strings.t(.taxPortfolioBudgetLikeDesc))
        {
            TaxMoneyRow(
                title: shell.strings.t(.taxCardTotalPIT), amount: data.totals.totalPIT,
                shell: shell, currency: data.currency, tone: theme.portfolioTaxTone(data.totals.totalPIT, settings: shell.settings))
            TaxMoneyRow(
                title: shell.strings.t(.taxTotalTaxesPaid), amount: data.totals.totalTaxes,
                shell: shell, currency: data.currency, tone: theme.portfolioTaxTone(data.totals.totalTaxes, settings: shell.settings))
            Divider()
            TaxMoneyRow(
                title: shell.strings.t(.taxTotalWithPIT), amount: data.totals.portfolioTaxesPlusPIT,
                shell: shell, currency: data.currency, strong: true)
        }
    }
}

struct PortfolioTaxProfileInputsView: View {
    let inputs: TaxDashboardCurrentInputs
    let overview: OpenAPI.BelgianTaxOverview
    let shell: NativeShellModel
    private var strings: any Localizing { shell.strings }
    var body: some View {
        TaxCard(title: strings.t(.taxProfileCurrentInputs), description: strings.t(.taxPortfolioProfileInputsDesc))
        {
            LabeledContent(strings.t(.taxProfileFieldEmploymentType)) {
                VisionBadge(text: strings.t("tax.profile.employment." + inputs.employmentType + ".label"))
            }
            TaxMoneyRow(
                title: strings.t(.taxProfileFieldGrossAnnualIncome), amount: inputs.grossAnnualIncome, shell: shell)
            TaxMoneyRow(
                title: strings.t(.taxProfileFieldOtherTaxableIncome), amount: inputs.otherTaxableIncome,
                shell: shell)
            TaxMoneyRow(
                title: strings.t(.taxProfileFieldPersonalExemption),
                amount: overview.calculation.personalExemptionAmount, shell: shell)
            LabeledContent(
                strings.t(.taxProfileFieldDependents),
                value:
                    "\(inputs.dependentChildren) \(strings.t(.taxProfileFieldChildren)) / \(inputs.dependentOtherPersons) \(strings.t(.taxProfileFieldOthers))"
            )
            LabeledContent(
                strings.t(.taxProfileFieldDisabilityExemptions),
                value:
                    strings.t(inputs.isDisabled || inputs.isSpouseDisabled ? "common.applied" : "common.none"))
        }
    }
}

struct PortfolioTaxInvestmentBreakdownView: View {
    let data: PortfolioTaxDashboard
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        TaxCard(
            title: strings.t(.taxWidgetInvestmentBreakdown), description: strings.t(.taxInvestmentBreakdownDesc)
        ) {
            ForEach(data.investmentBreakdown, id: \.id) { investment in
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(investment.name).fontWeight(.medium)
                            if let symbol = investment.symbol {
                                Text(symbol).font(.visionCaption.monospaced()).foregroundStyle(theme.secondaryLabel)
                            }
                            VisionBadge(text: strings.t("portfolio.assetClass." + investment.assetClass.rawValue))
                        }
                        Text(
                            strings.t(.taxTaxes) + ": " + money(investment.recordedTaxes) + " + "
                                + money(investment.manualTaxes))
                        Text(
                            strings.t(.taxFees) + ": " + money(investment.recordedFees) + " + "
                                + money(investment.manualFees))
                        if investment.realizedGain != 0 {
                            Text(
                                strings.t(.taxRealized) + ": "
                                    + MoneyText.text(
                                        investment.realizedGain,
                                        currency: data.currency, settings: shell.settings, signed: true)
                            )
                            .foregroundStyle(theme.portfolioTaxTone(investment.realizedGain, settings: shell.settings, cost: false))
                        }
                    }.font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(money(investment.total)).font(.headline).monospacedDigit()
                            .foregroundStyle(theme.portfolioTaxTone(investment.total, settings: shell.settings))
                        Text(strings.t(.taxTotalCosts)).font(.visionCaption).foregroundStyle(theme.tertiaryLabel)
                    }
                }.padding(.vertical, 8).accessibilityElement(children: .combine)
                if investment.id != data.investmentBreakdown.last?.id { Divider() }
            }
        }
    }
    private func money(_ value: Decimal) -> String {
        MoneyText.text(value, currency: data.currency, settings: shell.settings, signed: false)
    }
}

struct PortfolioTaxRulesView: View {
    let data: PortfolioTaxDashboard
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        TaxCard(title: strings.t(.taxWidgetBelgianRules), description: strings.t(.taxBelgianRulesDesc)) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 200), alignment: .leading)], alignment: .leading, spacing: 20
            ) {
                dividendMetric(
                    "tax.dividendIncomeTracked", value: data.dividend.totalDividendIncome,
                    detail: strings.t(.taxFromDividendTransactions), tone: theme.foreground)
                dividendMetric(
                    "tax.dividendWhtPaid", value: data.dividend.grossDividendWht,
                    detail: strings.t(.taxWitheldAtSource), tone: theme.loss)
                dividendMetric(
                    "tax.dividendWhtReclaim", value: data.dividend.dividendWhtReclaim,
                    detail: strings.t(.taxFirstExemptBelgianDividends) + " (" + money(data.dividend.dividendExemption)
                        + ")", tone: theme.gain)
                dividendMetric(
                    "tax.dividendWhtNetCost", value: data.dividend.dividendWhtNetCost,
                    detail: strings.t(.taxAfterReclaim), tone: theme.loss)
            }
            if data.dividend.unknownDividendConventionCount > 0 {
                Label(
                    strings.tc("tax.dividendConventionIncomplete", data.dividend.unknownDividendConventionCount),
                    systemImage: "exclamationmark.triangle"
                )
                .font(.visionCallout).foregroundStyle(theme.warning)
            }
            Divider()
            estimate(
                "tax.tobRecorded", badge: strings.t(.taxTransactionTax), description: "tax.tobTrackedFromBuyTaxes",
                amount: data.estimates.tobRecorded)
            estimate(
                "tax.tobAutoEstimate", badge: strings.t(.taxEstimated), description: "tax.tobAutoEstimateDesc",
                amount: data.estimates.tobAutoEstimate)
            if data.estimates.tacrEstimate > 0 {
                estimate(
                    "tax.tacrEstimate", badge: rate(data.taxTable.badgePercent.securitiesAccountTaxRate, digits: 2),
                    description: "tax.tacrEstimateDesc", amount: data.estimates.tacrEstimate)
            }
            if data.estimates.cgtEstimate > 0 {
                estimate(
                    "tax.cgtEstimate", badge: rate(data.taxTable.badgePercent.capitalGainsTaxRate, digits: 0),
                    description: "tax.cgtEstimateDesc", amount: data.estimates.cgtEstimate)
            }
            if data.estimates.reyndersEstimate > 0 {
                estimate(
                    "tax.reyndersEstimate", badge: rate(data.taxTable.badgePercent.reyndersTaxRate, digits: 0),
                    description: "tax.reyndersEstimateDesc", amount: data.estimates.reyndersEstimate)
            }
            Divider()
            note("tax.currentlyAutomaticLabel", text: "tax.currentlyAutomaticPortfolio")
            note("tax.manualAdjustmentsLabel", text: "tax.manualAdjustmentsDesc")
            note("tax.notAutomaticLabel", text: "tax.notAutomaticPortfolio")
        }
    }
    private func dividendMetric(_ title: String, value: Decimal?, detail: String, tone: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(strings.t(title)).visionFigureLabel()
            Text(value.map(money) ?? strings.t(.taxIncomplete)).font(.title3).monospacedDigit()
                .foregroundStyle(value.map {
                    VisionFormat.displayValue($0, fractionDigits: shell.settings.showDecimalPlaces) == 0 ? theme.foreground : tone
                } ?? theme.secondaryLabel)
            Text(detail).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
        }.accessibilityElement(children: .combine)
    }
    private func estimate(_ title: String, badge: String, description: String, amount: Decimal) -> some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(strings.t(title)).fontWeight(.medium)
                    VisionBadge(text: badge)
                }
                Text(strings.t(description)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            }
            Spacer(minLength: 0)
            Text(money(amount)).font(.headline).monospacedDigit()
                .foregroundStyle(theme.portfolioTaxTone(amount, settings: shell.settings))
        }.padding(.vertical, 4).accessibilityElement(children: .combine)
    }
    private func note(_ title: String, text: String) -> some View {
        Text("\(Text(strings.t(title)).fontWeight(.semibold))\(Text(" " + strings.t(text)))")
            .font(.visionCallout).foregroundStyle(theme.secondaryLabel)
    }
    private func money(_ value: Decimal) -> String {
        MoneyText.text(value, currency: data.currency, settings: shell.settings, signed: false)
    }
    private func rate(_ percent: Decimal, digits: Int) -> String {
        VisionFormat.percent(percent, digits: digits, locale: shell.settings.numberFormat.locale)
    }
}
