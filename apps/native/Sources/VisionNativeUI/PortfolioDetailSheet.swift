import SwiftUI
import VisionNativeCore

struct PortfolioDetailSheet: View {
    /// `InvestmentDetailDialog`'s `max-w-2xl` panel.
    static let metrics = VisionDialogMetrics(maxWidth: 672)
    let model: PortfolioModel
    let editing: PortfolioEditingModel
    let shell: NativeShellModel
    private enum Tab: Hashable { case performance, transactions, lots }
    @State private var tab = Tab.performance
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let error = model.error {
                Text(error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) {
                    EventTask.start { await model.load(currency: shell.settings.portfolioCurrency, force: true) }
                }.buttonStyle(.visionOutline)
            }
            if let holding = model.selectedInvestment {
                header(holding)
                if !holding.isActive {
                    Label(strings.t(.portfolioArchivedExcluded), systemImage: "archivebox")
                        .font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            theme.foreground.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
                }
                let tabs = detailTabs(holding)
                ViewThatFits(in: .horizontal) {
                    VisionSegmentedControl(selection: $tab, options: tabs)
                        .fixedSize(horizontal: true, vertical: false)
                    VisionSegmentedControl(selection: $tab, options: tabs, vertical: true)
                }
                .accessibilityElement(children: .contain).accessibilityLabel(strings.t(.invDetailBreakdown))
                .frame(maxWidth: .infinity)
                .onChange(of: holding.id) { tab = .performance }
                if tab == .performance {
                    ScrollView { performance(holding) }.frame(minHeight: 280, idealHeight: 520, maxHeight: 620)
                } else {
                    PortfolioDetailHistoryTable(
                        model: model, editing: editing, holding: holding, shell: shell, lotsOnly: tab == .lots)
                        .id(tab)
                        .frame(minHeight: 280, idealHeight: 520, maxHeight: 620)
                }
                if holding.isActive, let investment = model.investment(id: holding.id) {
                    HStack {
                        Spacer()
                        Button(strings.t(.formAddTransactionTitle), systemImage: "plus") {
                            // Only a complete history may seed the instrument's broker default.
                            if model.historyComplete && !model.historyLoading {
                                editing.bindTransactions(model.transactions)
                            }
                            editing.beginAddTransaction(investment: investment, bookingCurrency: holding.currency)
                        }.buttonStyle(.visionPrimary)
                    }
                }
            } else {
                if model.isFetching || model.historyLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(50)
                } else if model.error == nil {
                    Text(strings.t(.commonNotFound))
                        .foregroundStyle(theme.secondaryLabel).frame(maxWidth: .infinity).padding(50)
                    Button(strings.t(.commonRetry)) {
                        EventTask.start { await model.load(currency: shell.settings.portfolioCurrency, force: true) }
                    }.buttonStyle(.visionOutline)
                }
                Button(strings.t(.commonClose)) { model.closeDetail() }
                    .buttonStyle(.visionOutline).keyboardShortcut(.cancelAction)
            }
        }
            .onChange(of: model.selectedInvestment?.isActive) { previous, current in
                if previous == true && current != true && model.error == nil { model.closeDetail() }
            }
    }
    private func detailTabs(_ holding: PortfolioHolding) -> [VisionSegmentOption<Tab>] {
        var tabs: [VisionSegmentOption<Tab>] = [
            VisionSegmentOption(value: .performance, title: strings.t(.invDetailTabPerformance)),
            VisionSegmentOption(
                value: .transactions,
                title: strings.t(.invDetailTabTransactions, ["n": String(model.transactions.count)])),
        ]
        if PortfolioAssetKinds.unitBased(holding.assetClass) {
            tabs.append(VisionSegmentOption(value: .lots, title: strings.t(.invDetailTabLots)))
        }
        return tabs
    }

    /// `InvestmentDetailDialog`'s header: symbol, linked name and badges on one line, the
    /// close control top right, then the outline Edit and Archive actions.
    private func header(_ holding: PortfolioHolding) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                if let symbol = holding.symbol {
                    Text(symbol).font(.headline.monospaced()).foregroundStyle(theme.primary)
                    Button(holding.name) { research(holding, symbol: symbol) }.buttonStyle(.visionLink)
                        .font(.visionCardTitle).lineLimit(1).accessibilityAddTraits(.isHeader)
                } else {
                    Text(holding.name).font(.visionCardTitle).foregroundStyle(theme.foreground).lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                VisionBadge(text: assetClassLabel(holding.assetClass.rawValue), small: true)
                if !holding.isActive { VisionBadge(text: strings.t(.portfolioArchived), tone: .outline, small: true) }
                if holding.oversold {
                    VisionBadge(text: strings.t(.portfolioOversoldLabel), tone: .warning, small: true)
                        .help(strings.t(.portfolioOversoldDescription))
                }
                Spacer(minLength: 0)
                FinancialInspector(shell: shell, source: .holding(holding, model))
                VisionDialogCloseButton(label: strings.t(.commonClose)) { model.closeDetail() }
                    .keyboardShortcut(.cancelAction)
            }
            if holding.isActive, let investment = model.investment(id: holding.id) {
                HStack(spacing: 8) {
                    Button(strings.t(.commonEdit), systemImage: "pencil") {
                        editing.beginEditInvestment(investment: investment)
                    }
                    .accessibilityLabel(strings.t(.commonEdit) + ": " + holding.name)
                    .disabled(!model.historyComplete || model.historyLoading)
                    Menu {
                        Button(strings.t(.portfolioArchiveInvestment), systemImage: "archivebox") {
                            editing.confirmArchive(investment: investment)
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 24, height: 20)
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(strings.t(.portfolioMenu))
                    .accessibilityLabel(strings.t(.portfolioMenu) + ": " + holding.name)
                    .disabled(!model.historyComplete || model.historyLoading)
                }
                .buttonStyle(.visionOutline).controlSize(.small)
            }
        }
    }
    /// `getAssetClassLabel`: the raw class when no `portfolio.assetClass.*` label exists.
    private func assetClassLabel(_ value: String) -> String {
        let key = "portfolio.assetClass." + value
        let text = strings.t(key)
        return text == key ? value : text
    }
    private func research(_ holding: PortfolioHolding, symbol: String) {
        model.closeDetail()
        shell.navigate(
            to: .researchMarketLookup(.init(symbol: symbol, investmentText: String(holding.id.rawValue))))
    }
    private func performance(_ holding: PortfolioHolding) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 30) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(strings.t(.invDetailCurrentValue)).visionFigureLabel()
                    if holding.valuationUnavailable {
                        Text(strings.t(holding.missingValueText)).font(.largeTitle)
                            .foregroundStyle(theme.secondaryLabel)
                    } else {
                        Text(money(holding.currentValue, currency: holding.currency)).font(.largeTitle).monospacedDigit()
                    }
                    PortfolioPriceFreshnessCaption(holdings: [holding], shell: shell)
                    // A manual price has no live freshness caption; its valuation date is when it was
                    // last entered (UI audit #194).
                    if (holding.priceProvider ?? .manual) == .manual, let stamp = holding.priceUpdatedAt {
                        Label(
                            strings.t(.portfolioStalePriceTooltip, [
                                "date": VisionFormat.appDateTime(
                                    stamp, format: shell.settings.dateFormat,
                                    locale: shell.settings.numberFormat.locale)
                            ]), systemImage: "clock"
                        )
                        .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                }
                Spacer()
                if !holding.valuationUnavailable, !holding.gainUnavailable {
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(strings.t(.invDetailTotalGainLoss)).visionFigureLabel()
                        MoneyText(amount: holding.gainLoss, currency: holding.currency, settings: shell.settings)
                            .font(.title)
                        Text(
                            VisionFormat.percent(
                                holding.gainLossPercent, digits: 2, locale: shell.settings.numberFormat.locale)
                        ).monospacedDigit()
                    }
                }
            }
            AdminCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(strings.t(.invDetailBreakdown)).font(.headline)
                    if holding.gainUnavailable {
                        Text(strings.t(.portfolioHoldingGainUnavailableHint))
                            .font(.visionFootnote).foregroundStyle(theme.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    row("invDetail.totalCost", holding.costFigure(holding.totalBuyCost), currency: holding.currency)
                    if [.stock, .etf, .crypto, .metals].contains(holding.assetClass) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(strings.t(.invDetailUnitsHeld))
                            Spacer()
                            Text(holding.formattedUnits(holding.totalUnits, locale: shell.settings.numberFormat.locale))
                                .monospacedDigit()
                        }.accessibilityElement(children: .combine)
                        row("invDetail.avgCostPerUnit", holding.costFigure(holding.avgCostBasis), currency: holding.currency)
                        PortfolioBasisHelp(settings: shell.settings, strings: strings)
                        if holding.currentPrice != 0 {
                            row("invDetail.currentPrice", holding.currentPrice, currency: holding.currency)
                        }
                    }
                    if [.savings, .bond].contains(holding.assetClass), holding.interestRate != 0 {
                        LabeledContent(
                            strings.t(.invDetailInterestRate),
                            value: VisionFormat.percent(
                                holding.interestRate, digits: 2, locale: shell.settings.numberFormat.locale))
                    }
                    if holding.assetClass == .realEstate {
                        if let place = holding.municipality {
                            LabeledContent(strings.t(.invDetailMunicipality), value: place)
                        }
                        if let cadastral = holding.cadastralIncome {
                            row("invDetail.cadastralIncome", cadastral, currency: holding.originalCurrency)
                        }
                        if let rate = holding.municipalityTaxRate {
                            LabeledContent(
                                strings.t(.invDetailMunicipalityTaxRate),
                                value: VisionFormat.percent(rate, digits: 2, locale: shell.settings.numberFormat.locale)
                            )
                        }
                    }
                    Divider()
                    row(
                        "invDetail.realizedGain", holding.costFigure(holding.realizedGain), currency: holding.currency,
                        signed: true)
                    if !holding.valuationUnavailable {
                        row(
                            "invDetail.unrealizedGain", holding.costFigure(holding.unrealizedGain),
                            currency: holding.currency, signed: true)
                    }
                    if holding.totalIncome != 0 {
                        row("invDetail.totalIncome", holding.totalIncome, currency: holding.currency)
                    }
                    if holding.totalFees + holding.totalTaxes != 0 {
                        row(
                            "invDetail.feesAndTaxes", -(holding.totalFees + holding.totalTaxes),
                            currency: holding.currency, signed: true
                        )
                    }
                }
            }
            if holding.originalCurrency != holding.currency, holding.fxGain != nil, !holding.gainUnavailable {
                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(strings.t(.invDetailFxAttribution)).font(.headline)
                        row(
                            "portfolio.nativeValue", holding.nativeCurrentValue, currency: holding.originalCurrency,
                            params: ["currency": holding.originalCurrency.rawValue])
                        row(
                            "invDetail.investedAtHistoricalRates", holding.totalInvested, currency: holding.currency,
                            params: ["currency": holding.currency.rawValue])
                        row("portfolio.assetGain", holding.assetGain, currency: holding.currency, signed: true)
                        row("portfolio.fxEffect", holding.fxGain, currency: holding.currency, signed: true)
                        if holding.usedFallbackRate == true {
                            Text(strings.t(.portfolioFxFallbackNote)).font(.visionCaption).foregroundStyle(theme.warning)
                        }
                    }
                }
            }
            if [.savings, .bond].contains(holding.assetClass), holding.interestRate != 0 {
                AdminCard {
                    row(
                        "portfolio.projectedAnnualInterest", holding.projectedAnnualInterest, currency: holding.currency
                    )
                    if holding.accruedInterest > 0 {
                        row("portfolio.accruedUnpaid", holding.accruedInterest, currency: holding.currency)
                    }
                }
            }
            if holding.assetClass == .realEstate {
                AdminCard {
                    row(
                        "invDetail.totalAppreciation", holding.totalAppreciation, currency: holding.currency,
                        signed: true)
                    row("portfolio.rentalIncome", holding.totalIncome, currency: holding.currency)
                }
            }
            if let error = model.historyError {
                Text(error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { EventTask.start { await model.openDetail(id: holding.id) } }
                    .buttonStyle(.visionOutline)
            }
        }.padding(.trailing, 4)
    }
    private func row(
        _ key: String, _ amount: Decimal?, currency: CurrencyCode, signed: Bool = false, params: [String: String] = [:]
    ) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(strings.t(key, params))
            Spacer()
            if let amount {
                MoneyText(amount: amount, currency: currency, settings: shell.settings, signed: signed, colored: signed)
            } else {
                Text("—")
            }
        }.accessibilityElement(children: .combine)
    }
    private func money(_ amount: Decimal, currency: CurrencyCode, signed: Bool = false) -> String {
        MoneyText.text(amount, currency: currency, settings: shell.settings, signed: signed)
    }
}
