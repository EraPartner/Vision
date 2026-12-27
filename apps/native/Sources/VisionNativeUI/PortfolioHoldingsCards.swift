import SwiftUI
import VisionNativeCore

/// What can be done with a holding: the items of its ••• menu and of a right click.
struct PortfolioHoldingActions: View {
    let holding: PortfolioHolding
    let model: PortfolioModel
    let editing: PortfolioEditingModel
    let shell: NativeShellModel
    var page = PortfolioHoldingsPage.stocks
    private var strings: any Localizing { shell.strings }
    private var deleteKey: String { page.deleteKey }

    var body: some View {
        Button(strings.t(.invDetailTrigger), systemImage: "info.circle") {
            EventTask.start { await model.openDetail(id: holding.id) }
        }
        if holding.isActive, let investment = model.investment(id: holding.id) {
            Button(strings.t(.formAddTransactionTitle), systemImage: "plus") {
                EventTask.start {
                    guard await model.loadHistory(investmentId: investment.id),
                        model.historyInvestmentId == investment.id
                    else { return }
                    editing.bindTransactions(model.transactions)
                    editing.beginAddTransaction(investment: investment, bookingCurrency: holding.currency)
                }
            }
            Button(strings.t(.portfolioClassifyMenu), systemImage: "tag") {
                EventTask.start { await editing.classification.open(investmentIds: [holding.id]) }
            }
            Divider()
            Button(strings.t(.portfolioArchiveInvestment), systemImage: "archivebox") {
                editing.confirmArchive(investment: investment)
            }
            Button(strings.t(deleteKey), systemImage: "trash", role: .destructive) {
                editing.confirmDeleteInvestment(
                    investment: investment, titleKey: deleteKey, descriptionKey: deleteKey + "Desc")
            }
        }
    }
}

struct PortfolioHoldingActionsMenu: View {
    let actions: PortfolioHoldingActions

    var body: some View {
        let label = actions.shell.strings.t(.portfolioRowMenu, ["name": actions.holding.name])
        Menu { actions } label: { Image(systemName: "ellipsis") }
            .buttonStyle(.vision(.ghost, size: .iconSm)).menuStyle(.button).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(label)
            .help(label)
    }
}

struct PortfolioAssetCard: View {
    let holding: PortfolioHolding
    let model: PortfolioModel
    let editing: PortfolioEditingModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var isProperty: Bool { holding.assetClass == .realEstate }
    private var maturity: Date? { holding.maturityDate.flatMap { VisionFormat.parseTimestamp($0 + "T00:00:00") } }
    private var days: Int? {
        maturity.map {
            PlannedDates.local.dateComponents(
                [.day], from: PlannedDates.local.startOfDay(for: Date()), to: PlannedDates.local.startOfDay(for: $0)
            ).day ?? 0
        }
    }
    private var currency: CurrencyCode { shell.settings.portfolioCurrency }
    private func money(_ amount: Decimal, signed: Bool = false) -> String {
        MoneyText.text(amount, currency: currency, settings: shell.settings, signed: signed)
    }
    private func percent(_ value: Decimal, digits: Int, signed: Bool = false) -> String {
        let visible = VisionFormat.displayValue(value, fractionDigits: digits)
        return (signed && visible > 0 ? "+" : "") + VisionFormat.percent(visible, digits: digits, locale: shell.settings.numberFormat.locale)
    }
    private func amountTone(_ amount: Decimal) -> Color {
        MoneyTone(VisionFormat.displayValue(amount, fractionDigits: shell.settings.showDecimalPlaces))
            .color(theme, neutral: theme.foreground)
    }
    private var actions: PortfolioHoldingActions {
        PortfolioHoldingActions(
            holding: holding, model: model, editing: editing, shell: shell,
            page: isProperty ? .realEstate : .savings)
    }
    private var actionsMenu: some View { PortfolioHoldingActionsMenu(actions: actions) }
    /// The web property `CardHeader`: a 40 pt icon tile, the serif title and the location.
    private var propertyHeader: some View {
        HStack(alignment: .top, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "building.2").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(theme.primary).frame(width: 40, height: 40)
                    .background(
                        theme.primary.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Button(holding.name) { EventTask.start { await model.openDetail(id: holding.id) } }
                        .buttonStyle(.plain).font(Font.visionTitle3).lineLimit(1)
                    if let location = holding.location, !location.isEmpty {
                        Label(location, systemImage: "mappin").font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            actionsMenu
        }
    }
    /// The value as a `type-title-2` amount, or why there is none.
    @ViewBuilder private var currentValueText: some View {
        if holding.valuationUnavailable {
            Text(strings.t(holding.missingValueText)).font(.visionCardTitle).foregroundStyle(theme.secondaryLabel)
        } else {
            MoneyText(
                amount: holding.currentValue, currency: currency, settings: shell.settings, signed: false,
                colored: false, display: .title2)
        }
    }
    private var isSavings: Bool { holding.assetClass == .savings }
    private var isMatured: Bool { days.map { $0 <= 0 } ?? false }
    private var maturingSoon: Bool { days.map { $0 > 0 && $0 <= 30 } ?? false }
    /// SavingsPage `CardHeader`: a 40 pt tinted tile (PiggyBank on primary for savings, Shield on
    /// accent for bonds), the title, then the type badge and the accent `x % p.a.` rate.
    private var savingsHeader: some View {
        let tint = isSavings ? theme.primary : theme.accent
        return HStack(alignment: .top, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: isSavings ? "banknote" : "shield").font(.system(size: 17, weight: .medium))
                    .foregroundStyle(tint).frame(width: 40, height: 40)
                    .background(
                        tint.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                    )
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Button(holding.name) { EventTask.start { await model.openDetail(id: holding.id) } }
                        .buttonStyle(.plain).font(Font.visionTitle3).lineLimit(1)
                    HStack(spacing: 8) {
                        VisionBadge(text: strings.t(isSavings ? "portfolio.savings" : "portfolio.bond"), small: true)
                        if holding.interestRate != 0 {
                            Text(
                                VisionFormat.percent(
                                    holding.interestRate, digits: 2, locale: shell.settings.numberFormat.locale)
                                    + " " + strings.t(.savingsPa)
                            )
                            .font(.visionCallout).monospacedDigit().foregroundStyle(theme.accent)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            actionsMenu
        }
    }
    /// SavingsPage `CardContent`: the balance and the interest earned side by side as `type-title-2`
    /// amounts, then the `FactRow` list between hairlines.
    @ViewBuilder private var savingsBody: some View {
        let earned = holding.totalIncome
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(strings.t(.portfolioCurrentBalance)).visionFigureLabel()
                currentValueText
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(strings.t(.portfolioInterestEarned)).font(.visionCaption).foregroundStyle(theme.tertiaryLabel)
                MoneyText(amount: earned, currency: currency, settings: shell.settings)
                    .font(.visionCardTitle)
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        let projects = holding.interestRate != 0 && holding.projectedAnnualInterest > 0
        let charged = holding.totalFees > 0 || holding.totalTaxes > 0
        if projects || holding.accruedInterest > 0 || holding.maturityDate != nil || charged {
            VStack(spacing: 0) {
                Rectangle().fill(theme.border.opacity(0.5)).frame(height: 1)
                if projects {
                    factRow(
                        strings.t(.portfolioProjectedAnnualInterest),
                        money(holding.projectedAnnualInterest, signed: true), tone: theme.secondaryLabel)
                }
                if holding.accruedInterest > 0 {
                    factRow(
                        strings.t(.portfolioAccruedUnpaid), money(holding.accruedInterest, signed: true),
                        tone: theme.foreground)
                }
                if let date = holding.maturityDate {
                    maturityRow(date)
                }
                if charged {
                    factRow(
                        strings.t(.portfolioFeesAndTaxesPaid), money(-(holding.feesAndTaxes ?? 0), signed: true),
                        tone: amountTone(-(holding.feesAndTaxes ?? 0)))
                }
            }
        }
    }
    private func maturityRow(_ date: String) -> some View {
        let tone: Color? = isMatured ? theme.accent : maturingSoon ? theme.primary : nil
        let label = strings.t(isMatured ? "portfolio.matured" : "portfolio.matures")
        let detail = !isMatured ? days.map { strings.t(.portfolioDaysRemaining, ["days": String($0)]) } : nil
        return VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Label(label, systemImage: "calendar").font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(VisionFormat.appDate(date, format: shell.settings.dateFormat)).font(.visionBody.weight(.medium))
                        .monospacedDigit().foregroundStyle(tone ?? theme.foreground)
                    if let detail {
                        Text(detail).font(.visionCaption).monospacedDigit().foregroundStyle(theme.tertiaryLabel)
                    }
                }.multilineTextAlignment(.trailing)
            }.padding(.vertical, 8)
            Rectangle().fill(theme.border.opacity(0.5)).frame(height: 1)
        }
    }
    /// The web property body: purchase price and current value side by side as large serif
    /// amounts, then a `dl` of label-left / value-right rows between hairlines.
    @ViewBuilder private var propertyBody: some View {
        let monthly = holding.monthlyRent ?? 0
        let yield = holding.currentValue > 0 ? monthly * 12 / holding.currentValue * 100 : 0
        let returnAmount = holding.propertyReturn ?? 0
        let roi = holding.totalBuyCost > 0 ? returnAmount / holding.totalBuyCost * 100 : 0
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(strings.t(.portfolioPurchasePrice)).visionFigureLabel()
                MoneyText(
                    amount: holding.totalBuyCost, currency: currency, settings: shell.settings, signed: false,
                    colored: false, display: .title2)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(strings.t(.portfolioCurrentValue)).visionFigureLabel()
                currentValueText
            }.frame(maxWidth: .infinity, alignment: .trailing)
        }
        VStack(spacing: 0) {
            Rectangle().fill(theme.border.opacity(0.5)).frame(height: 1)
            factRow(
                strings.t(.portfolioAppreciation), money(holding.totalAppreciation, signed: true),
                tone: amountTone(holding.totalAppreciation))
            factRow(
                strings.t(.portfolioRentalIncome), money(holding.totalIncome, signed: true),
                detail: monthly > 0 ? "~" + money(monthly) + strings.t(.realestatePerMonth) : nil,
                tone: amountTone(holding.totalIncome))
            factRow(strings.t(.portfolioYield), percent(yield, digits: 1) + " " + strings.t(.portfolioAnnual))
            factRow(strings.t(.portfolioTotalROI)) {
                DeltaPill(VisionFormat.displayValue(roi, fractionDigits: 1), label: percent(roi, digits: 1, signed: true))
            }
            if holding.totalFees + holding.totalTaxes > 0 {
                factRow(
                    strings.t(.portfolioFeesAndTaxes), money(-(holding.feesAndTaxes ?? 0), signed: true),
                    tone: amountTone(-(holding.feesAndTaxes ?? 0)))
            }
        }
        if holding.municipality?.isEmpty == false || holding.cadastralIncome != nil || holding.municipalityTaxRate != nil {
            VStack(spacing: 0) {
                if let municipality = holding.municipality, !municipality.isEmpty {
                    factRow(strings.t(.invDetailMunicipality), municipality)
                }
                if let cadastral = holding.cadastralIncome {
                    factRow(
                        strings.t(.invDetailCadastralIncome),
                        MoneyText.text(
                            cadastral, currency: holding.originalCurrency, settings: shell.settings, signed: false))
                }
                if let rate = holding.municipalityTaxRate {
                    factRow(strings.t(.invDetailMunicipalityTaxRate), percent(rate, digits: 2))
                }
            }.visionInsetPanel(padding: 12)
        }
    }
    /// `FactRow`: `flex justify-between gap-4 py-2`, the label in the footnote size on the left,
    /// the value right-aligned with an optional caption under it, a hairline between rows.
    private func factRow(_ label: String, _ value: String, detail: String? = nil, tone: Color? = nil) -> some View {
        factRow(label, detail: detail) {
            MoneyText.styled(
                value, decimalSeparator: shell.settings.numberFormat.locale.decimalSeparator?.first,
                color: tone ?? theme.foreground
            ).monospacedDigit().foregroundStyle(tone ?? theme.foreground)
        }
    }
    private func factRow<Value: View>(
        _ label: String, detail: String? = nil, @ViewBuilder value: () -> Value
    ) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Text(label).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    value().font(.visionBody)
                    if let detail {
                        Text(detail).font(.visionCaption).monospacedDigit().foregroundStyle(theme.tertiaryLabel)
                    }
                }.multilineTextAlignment(.trailing)
            }.padding(.vertical, 8)
            Rectangle().fill(theme.border.opacity(0.5)).frame(height: 1)
        }
    }
    var body: some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 16) {
                if isProperty { propertyHeader } else { savingsHeader }
                if isProperty {
                    propertyBody
                    PropertyHistory(holding: holding, model: model, shell: shell)
                } else {
                    savingsBody
                }
            }.frame(maxHeight: .infinity, alignment: .topLeading)
        }.overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card).stroke(
                isProperty ? Color.clear : isMatured ? theme.accent.opacity(0.6)
                    : maturingSoon ? theme.primary.opacity(0.6) : .clear))
        .contextMenu { actions }
    }
}

/// Show the recorded changes in their own currencies. Aggregating these would need the
/// historical exchange rates used by the portfolio summary.
private struct PropertyHistory: View {
    let holding: PortfolioHolding
    let model: PortfolioModel
    let shell: NativeShellModel
    @State private var expanded = false
    @State private var history: [PortfolioTransaction]?
    @State private var failed = false
    @State private var retry = 0
    private var strings: any Localizing { shell.strings }

    var body: some View {
        DisclosureGroup(strings.t(.portfolioValuationHistory), isExpanded: $expanded) {
            if expanded {
                entries.task(id: model.historyVersion) { await load() }.id(retry)
            }
        }
    }

    @ViewBuilder private var entries: some View {
        if failed {
            Button(strings.t(.commonRetry)) { retry += 1 }.buttonStyle(.visionOutline)
        } else if let history {
            if history.isEmpty {
                Text(strings.t(.invDetailNoTransactions))
            } else {
                ScrollView {
                    LazyVStack {
                        ForEach(history) { event in
                            let delta = event.type == .sell || event.type == .returnOfCapital
                                ? -event.amount : event.amount
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(VisionFormat.appDate(event.date, format: shell.settings.dateFormat))
                                    Text(strings.t(valuationLabel(event.type)))
                                        .font(.visionCaption)
                                }
                                Spacer()
                                Text(MoneyText.text(delta, currency: event.currency, settings: shell.settings, signed: true))
                                    .monospacedDigit()
                            }.accessibilityElement(children: .combine)
                        }
                    }
                }.frame(height: min(200, CGFloat(history.count) * 50))
            }
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private func valuationLabel(_ type: OpenAPI.PortfolioTxnType) -> NativeTextKey {
        if type == .returnOfCapital { return .portfolioTxnTypeReturnOfCapital }
        if type == .buy { return .portfolioTxnTypeBuy }
        if type == .sell { return .portfolioTxnTypeSell }
        return .portfolioTxnTypeAppreciation
    }

    private func load() async {
        failed = false
        history = nil
        do {
            let events = try await model.independentHistory(investmentId: holding.id)
            let today = VisionFormat.appDate(Date(), format: .isoDate)
            history = events.filter {
                $0.date.prefix(10) <= today && [.buy, .sell, .appreciation, .returnOfCapital].contains($0.type)
            }.sorted { ($0.date, $0.id.rawValue) > ($1.date, $1.id.rawValue) }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
