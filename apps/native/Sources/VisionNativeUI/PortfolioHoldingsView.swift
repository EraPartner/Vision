public import SwiftUI
public import VisionNativeCore

/// The five asset pages share actions but retain table, property and deposit layouts.
public struct PortfolioHoldingsView: View, Sendable {
    let model: PortfolioModel
    let editing: PortfolioEditingModel
    let shell: NativeShellModel
    let page: PortfolioHoldingsPage
    private var assetClass: OpenAPI.AssetClass { page.assetClass }
    @State private var query = LocalTableQuery()
    @State private var optionalColumns = Set<HoldingColumn>()
    @State private var selectedBond: InvestmentID?
    @ScaledMetric(relativeTo: .title3) private var figureWidth: CGFloat = 164
    @Environment(\.visionTheme) private var theme

    public init(
        model: PortfolioModel, editing: PortfolioEditingModel, shell: NativeShellModel, page: PortfolioHoldingsPage
    ) {
        self.model = model
        self.editing = editing
        self.shell = shell
        self.page = page
    }
    private var strings: any Localizing { shell.strings }
    private var prefix: String { page.stringsPrefix }
    private var classes: [OpenAPI.AssetClass] { page.assetClasses }
    private var symbol: String {
        switch assetClass {
        case .crypto: "hexagon"
        case .metals: VisionSymbol.goldBar
        case .realEstate: "building.2"
        case .savings, .bond: "banknote"
        case .stock, .etf, .unknown: "chart.line.uptrend.xyaxis"
        }
    }
    /// `byAssetClass([...classes])`: grouped in the screen's class order (savings before bonds).
    private var holdings: [PortfolioHolding] {
        let active = model.active
        return classes.flatMap { assetClass in active.filter { $0.assetClass == assetClass } }
    }
    private var isUnitBased: Bool { ![.realEstate, .savings, .bond].contains(assetClass) }
    private var isRealEstate: Bool { assetClass == .realEstate }
    /// `findHoldingTotals`: the screen figures are the server's totals of these classes (ADR-216).
    private var totals: PortfolioHoldingTotals { model.holdingTotals(assetClasses: classes) }
    /// RealEstatePage: a property's rent without a stored rate makes the monthly rent unavailable.
    private var missingRentRate: Bool { isRealEstate && totals.monthlyRentRateMissing }
    public var body: some View {
        ScrollViewReader { proxy in screen { proxy.scrollTo($0) } }
    }
    private func screen(reveal: @escaping (PortfolioHolding.ID) -> Void) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VisionPageHeader(title: strings.t(prefix + ".title"), subtitle: "", symbol: symbol) {
                    if !model.isLoading {
                        Menu {
                            if assetClass != .crypto {
                                Button(strings.t(.portfolioMenuExportPdf), systemImage: "arrow.down.doc") {
                                    shell.openPortfolioReport()
                                }
                            }
                            Button(strings.t(.navPortfolioImport), systemImage: "square.and.arrow.down") {
                                shell.navigate(to: .portfolioImport)
                            }
                        } label: {
                            Image(systemName: "ellipsis").visionChipChrome()
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(strings.t(.portfolioMenu))
                        Button(strings.t(.addInvTitle), systemImage: "plus") {
                            editing.beginAddInvestment(allowedAssetClasses: classes)
                        }
                        .buttonStyle(.visionPrimary)
                    }
                }
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(60)
                } else if let error = model.error ?? (missingRentRate ? strings.t(.realestateMissingRentRate) : nil) {
                    Text(strings.t(prefix + ".pageErrorTitle")).font(.title2)
                    Text(error).foregroundStyle(theme.destructive)
                    Button(strings.t(.commonRetry)) { EventTask.start { await reload(force: true) } }
                        .buttonStyle(.visionOutline)
                } else if holdings.isEmpty {
                    AdminCard {
                        VisionEmptyState(
                            symbol: symbol, title: strings.t(page.emptyKey),
                            description: strings.t(page.emptyKey + "Desc")
                        ) {
                            Button(strings.t(.addInvTitle)) {
                                editing.beginAddInvestment(allowedAssetClasses: classes)
                            }
                            .buttonStyle(.visionPrimary)
                        }
                    }
                } else {
                    if isUnitBased { PortfolioStalePricesBanner(model: model, holdings: holdings, shell: shell) }
                    summary
                    if isUnitBased {
                        holdingsTable(reveal: reveal)
                    } else {
                        if page == .savings { maturityTimeline }
                        assetCards
                    }
                    if isUnitBased {
                        PortfolioBasisHelp(settings: shell.settings, strings: strings)
                    } else {
                        Text(strings.t(page.howItWorksKey))
                            .font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                    }
                }
            }.visionPageContent()
        }
        .task(id: shell.settings.defaultCurrency.rawValue + String(shell.settingsRevision)) { await reload() }
        .onChange(of: page) { _, _ in
            query.clearAll()
            optionalColumns = []
        }
    }
    private func reload(force: Bool = false) async {
        await model.load(currency: shell.settings.portfolioCurrency, force: force)
    }
    private func money(_ amount: Decimal, currency: CurrencyCode? = nil, signed: Bool = false) -> String {
        MoneyText.text(
            amount, currency: currency ?? shell.settings.portfolioCurrency, settings: shell.settings, signed: signed)
    }
    /// The web hero card (`grid gap-6 lg:grid-cols-5`): the value on two fifths, the figures in a
    /// three column grid (`grid-cols-2 sm:grid-cols-3`) on the other three.
    private var summary: some View {
        AdminCard(padding: 24) {
            VisionResponsiveColumns(weights: [2, 3]) {
                summaryHero
                summaryFigures
            }
        }
    }
    private var summaryHero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(
                    strings.t(
                        assetClass == .realEstate || isUnitBased ? "portfolio.totalValue" : "portfolio.totalBalance")
                )
            } icon: {
                Image(systemName: "banknote").font(.system(size: 12))
            }
            .font(.visionCaption.weight(.medium)).foregroundStyle(theme.secondaryLabel)
            MoneyText(
                amount: totals.totalPortfolioValue, currency: shell.settings.portfolioCurrency,
                settings: shell.settings, signed: false, colored: false, rolling: true, display: .largeTitle)
            if isUnitBased {
                PortfolioPriceFreshnessCaption(holdings: holdings, shell: shell)
            } else if assetClass == .realEstate {
                // `Total cost <Money>` under the hero value.
                Text(strings.t(.portfolioTotalCost) + " " + money(totals.totalInvested))
                    .font(.visionFootnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
            }
        }
    }
    private var summaryFigures: some View {
        ViewThatFits(in: .horizontal) {
            if isUnitBased {
                figureGrid(columns: 3).frame(minWidth: 3 * figureWidth + 40)
            }
            figureGrid(columns: 2).frame(minWidth: 2 * figureWidth + 20)
            figureGrid(columns: 1)
        }
    }

    private func figureGrid(columns: Int) -> some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: 20, alignment: .topLeading), count: columns),
            alignment: .leading, spacing: 16
        ) {
            if isUnitBased {
                figure("portfolio.realizedPnl", totals.totalRealizedGain, signed: true)
                figure("portfolio.unrealizedPnl", totals.totalUnrealizedGain, signed: true)
                if assetClass != .crypto {
                    figure("portfolio.dividends", totals.totalDividends, signed: true)
                } else if columns > 1 {
                    Color.clear.frame(height: 1).accessibilityHidden(true)
                }
                figure("portfolio.feesAndTaxes", -totals.totalFeesAndTaxes, signed: true)
                // Custody fees and standalone deductions sit in the server's net return; the
                // pages add only the income they show (crypto shows no dividends).
                figure(
                    "portfolio.netReturn",
                    assetClass == .crypto ? totals.netReturnExcludingIncome : totals.netReturnWithDividends,
                    signed: true)
            } else if assetClass == .realEstate {
                realEstateFigures
            } else {
                savingsFigures
            }
        }
    }
    @ViewBuilder private var realEstateFigures: some View {
        let value = totals.totalPortfolioValue
        let rent = totals.estimatedMonthlyRent
        let returned = totals.totalPropertyReturn
        let cost = totals.totalInvested
        let roi = VisionFormat.displayValue(cost > 0 ? returned / cost * 100 : 0, fractionDigits: 1)
        figure("portfolio.appreciation", totals.totalAppreciation, signed: true)
        figure(
            "portfolio.rentalIncome", totals.totalIncome, signed: true,
            detail: "~" + money(rent) + strings.t(.realestatePerMonth))
        figureCell(label: strings.t(.portfolioYield), detail: strings.t(.portfolioAnnual)) {
            Text(
                VisionFormat.percent(
                    value > 0 ? rent * 12 / value * 100 : 0, digits: 1, locale: shell.settings.numberFormat.locale)
            ).font(Font.visionTitle3).monospacedDigit()
        }
        figureCell(label: strings.t(.portfolioTotalReturn)) {
            MoneyText.styled(
                money(returned, signed: true),
                decimalSeparator: shell.settings.numberFormat.locale.decimalSeparator?.first,
                color: amountColor(returned)
            ).font(Font.visionTitle3).monospacedDigit().foregroundStyle(amountColor(returned))
        } detailView: {
            HStack(spacing: 6) {
                DeltaPill(
                    roi,
                    label: (roi > 0 ? "+" : "")
                        + VisionFormat.percent(roi, digits: 1, locale: shell.settings.numberFormat.locale))
                Text(strings.t(.portfolioTotalROI))
            }
        }
    }
    @ViewBuilder private var savingsFigures: some View {
        figureCell(label: strings.t(.portfolioAvgInterestRate)) {
            Text(
                VisionFormat.percent(
                    totals.valueWeightedInterestRate, digits: 2, locale: shell.settings.numberFormat.locale)
            ).font(Font.visionTitle3).monospacedDigit()
        }
        // As on the cards (#211): earned interest is a signed gain; projected and accrued
        // interest carry their sign but stay neutral, since neither has been received.
        figure("portfolio.interestEarned", totals.totalIncome, signed: true)
        figure("portfolio.projectedAnnual", totals.totalProjectedAnnualInterest, signed: true, colored: false)
        if totals.totalAccruedInterest > 0 {
            figure("portfolio.accruedUnpaid", totals.totalAccruedInterest, signed: true, colored: false)
        }
    }
    /// The web `Figure`: a caption label, a title-3 value and an
    /// optional footnote line.
    private func figureCell<Value: View, Detail: View>(
        label: String, detail: String? = nil, @ViewBuilder value: () -> Value,
        @ViewBuilder detailView: () -> Detail
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).fixedSize(horizontal: false, vertical: true)
                .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            value().fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail).font(.visionFootnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            detailView().font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
    private func figureCell<Value: View>(
        label: String, detail: String? = nil, @ViewBuilder value: () -> Value
    ) -> some View {
        figureCell(label: label, detail: detail, value: value) { EmptyView() }
    }
    private func figure(
        _ key: String, _ amount: Decimal, signed: Bool = false, colored: Bool = true,
        detail: String? = nil
    ) -> some View {
        let color = signed && colored ? amountColor(amount) : theme.foreground
        return figureCell(label: strings.t(key), detail: detail) {
            MoneyText.styled(
                money(amount, signed: signed),
                decimalSeparator: shell.settings.numberFormat.locale.decimalSeparator?.first, color: color
            )
            .font(Font.visionTitle3).monospacedDigit().foregroundStyle(color)
        }
    }
    private func amountColor(_ amount: Decimal) -> Color {
        let visible = VisionFormat.displayValue(amount, fractionDigits: shell.settings.showDecimalPlaces)
        return MoneyTone(visible).color(theme, neutral: theme.foreground)
    }

    private func holdingsTable(reveal: @escaping (PortfolioHolding.ID) -> Void) -> some View {
        let columns = tableColumns
        let keys = columns.map(\.key)
        let rows = query.displayed(TableValueDisplay(shell.settings)).apply(holdings, keys: keys, value: rawValue)
        return AdminCard(padding: 24) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(strings.t(.portfolioHoldings)).font(Font.visionTitle3)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Menu {
                        ForEach(
                            HoldingColumn.optional.filter {
                                ($0 != .dividends || assetClass != .crypto)
                                    && ($0 != .fx || holdings.contains { $0.originalCurrency != $0.currency })
                            }, id: \.self
                        ) { key in
                            Toggle(
                                strings.t(key.titleKey),
                                isOn: Binding(
                                    get: { optionalColumns.contains(key) },
                                    set: { enabled in
                                        if enabled { optionalColumns.insert(key) } else { optionalColumns.remove(key) }
                                    }))
                        }
                    } label: {
                        Text(strings.t(.portfolioColumns))
                    }
                    // StocksPage: `<Button variant="outline" size="sm">` as the dropdown trigger.
                    .menuStyle(.button).buttonStyle(.vision(.outline, size: .sm)).menuIndicator(.hidden).fixedSize()
                }
                FlowLayout(spacing: 16) {
                    if let freshness = PortfolioPricePresentation.freshness(holdings, shell: shell) {
                        PortfolioPriceDisclosure(label: strings.t(.portfolioPrice), explanation: freshness)
                            .accessibilityLabel(
                                strings.t(
                                    "portfolio.priceFreshnessLabel",
                                    [
                                        "price": strings.t(.portfolioPrice), "freshness": freshness,
                                    ]))
                    }
                    if optionalColumns.contains(.fx) {
                        PortfolioPriceDisclosure(
                            label: strings.t(.portfolioFxPnl), explanation: strings.t(.portfolioFxEffect))
                    }
                }.font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                LocalDataTable(
                    title: "", subtitle: "", columns: columns, rows: rows, totalCount: holdings.count,
                    query: $query,
                    filterValues: { key in
                        LocalTableQuery.uniqueValues(
                            holdings, key: key, display: TableValueDisplay(shell.settings), value: rawValue)
                    },
                    strings: strings, savesWidthsAs: "holdings"
                ) {
                    Text(strings.t(.tableNoFilterResults))
                }.rowDoubleClicked { holding in EventTask.start { await model.openDetail(id: holding.id) } }
                .rowContextMenu { holding in actions(holding) }
                .selectableRows(value: rawValue)
                .revealsRows(reveal)
                // The web `Table` has no search field or count, so a short list drops them too.
                .minimalChrome(holdings.count <= Self.minimalChromeLimit)
            }
        }
    }
    private var tableColumns: [LocalDataColumn<PortfolioHolding>] {
        var result: [LocalDataColumn<PortfolioHolding>] = [
            LocalDataColumn(
                key: HoldingColumn.name.rawValue, title: strings.t(HoldingColumn.name.titleKey), width: 250, minWidth: 200, flexible: true,
                cell: { holding in
                    HStack(spacing: 10) {
                    // The company or coin logo when there is one; otherwise `rounded-full
                    // bg-primary/12 text-primary`, 32 pt, with the screen icon.
                    let glyph = VisionSymbol(symbol, size: 14, weight: .medium)
                        .foregroundStyle(theme.primary)
                        .frame(width: 32, height: 32)
                        .background(theme.primary.opacity(0.12), in: Circle())
                    Group {
                        if shell.settings.showsAssetLogos,
                            let url = AssetLogoSource.url(symbol: holding.symbol, assetClass: holding.assetClass) {
                            AssetLogo(url: url, plate: holding.assetClass != .crypto) { glyph }
                                .id(url)
                        } else {
                            glyph
                        }
                    }
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        if let symbol = holding.symbol {
                            Button(symbol) {
                                shell.navigate(
                                    to: .researchMarketLookup(
                                        .init(symbol: symbol, investmentText: String(holding.id.rawValue))))
                            }
                            .buttonStyle(.plain)
                            // `font-mono` at the cell's body size, the name under it `type-footnote`.
                            .font(.system(size: 14, design: .monospaced))
                        }
                        Button(holding.name) { EventTask.start { await model.openDetail(id: holding.id) } }.buttonStyle(.plain)
                            .font(holding.symbol == nil ? .visionBody.weight(.semibold) : .visionFootnote)
                            .foregroundStyle(holding.symbol == nil ? theme.foreground : theme.secondaryLabel)
                        if holding.oversold {
                            VisionBadge(text: strings.t(.portfolioOversoldLabel), tone: .warning, small: true)
                        }
                    }
                    }
                }),
            LocalDataColumn(
                key: HoldingColumn.units.rawValue, title: strings.t(HoldingColumn.units.titleKey), width: 130, minWidth: 90, alignment: .trailing,
                cell: { h in
                    Text(h.formattedUnits(h.totalUnits, locale: shell.settings.numberFormat.locale)).monospacedDigit()
                }),
        ]
        if optionalColumns.contains(.avgCost) {
            result.append(
                LocalDataColumn(
                    key: HoldingColumn.avgCost.rawValue, title: strings.t(HoldingColumn.avgCost.titleKey), width: 155, minWidth: 110,
                    alignment: .trailing,
                    cell: { h in
                        Text(h.costFigure(h.avgCostBasis).map { money($0, currency: h.currency) } ?? "—").monospacedDigit()
                    }))
        }
        result.append(
            LocalDataColumn(
                key: HoldingColumn.price.rawValue, title: strings.t(HoldingColumn.price.titleKey), width: 150, minWidth: 120, alignment: .trailing,
                cell: { h in
                    HStack {
                        Text(money(h.currentPrice, currency: h.currency)).monospacedDigit()
                        PortfolioStalePriceIndicator(holding: h, shell: shell)
                    }
                }))
        result.append(
            LocalDataColumn(
                key: HoldingColumn.value.rawValue, title: strings.t(HoldingColumn.value.titleKey), width: 155, minWidth: 110, alignment: .trailing,
                cell: { h in
                    if h.valuationUnavailable {
                        Text(strings.t(h.missingValueText)).foregroundStyle(theme.secondaryLabel)
                    } else {
                        Text(money(h.currentValue, currency: h.currency)).monospacedDigit()
                    }
                }))
        result.append(
            LocalDataColumn(
                key: HoldingColumn.unrealized.rawValue, title: strings.t(HoldingColumn.unrealized.titleKey), width: 224, minWidth: 136,
                alignment: .trailing,
                cell: { h in
                    if h.valuationUnavailable {
                        Text(strings.t(h.missingValueText)).foregroundStyle(theme.secondaryLabel)
                    } else if h.gainUnavailable {
                        Text(strings.t(.portfolioHoldingGainUnavailable)).foregroundStyle(theme.secondaryLabel)
                            .help(strings.t(.portfolioHoldingGainUnavailableHint))
                    } else {
                        let amount = Text(money(h.unrealizedGain, signed: true))
                            .foregroundStyle(amountColor(h.unrealizedGain)).monospacedDigit()
                        let badge = unrealizedBadge(h.openPositionPercent).frame(minWidth: 88, alignment: .trailing)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                amount
                                badge
                            }.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .trailing, spacing: 4) {
                                amount
                                badge
                            }
                        }
                    }
                }))
        if optionalColumns.contains(.realized) {
            result.append(amountColumn(.realized, pick: { $0.realizedGain }, signed: true))
        }
        if optionalColumns.contains(.fx) {
            result.append(
                LocalDataColumn(
                    key: HoldingColumn.fx.rawValue, title: strings.t(HoldingColumn.fx.titleKey), width: 160, minWidth: 120, alignment: .trailing,
                    cell: { h in
                        VStack(alignment: .trailing) {
                            Text(
                                h.originalCurrency == h.currency || h.gainUnavailable
                                    ? "—" : h.fxGain.map { money($0, signed: true) } ?? "—"
                            )
                            .monospacedDigit()
                            if h.usedFallbackRate == true {
                                PortfolioPriceDisclosure(
                                    label: "", explanation: strings.t(.portfolioFxFallbackNote),
                                    symbol: "exclamationmark.triangle"
                                )
                                .foregroundStyle(theme.warning)
                            }
                        }
                    }))
        }
        if optionalColumns.contains(.dividends) {
            result.append(amountColumn(.dividends, pick: { $0.totalDividends }))
        }
        result.insert(
            LocalDataColumn(
                key: HoldingColumn.actions.rawValue, title: "", width: 40, minWidth: 40,
                cell: { h in
                    PortfolioHoldingActionsMenu(actions: actions(h))
                }), at: 0)
        return result
    }
    private func actions(_ holding: PortfolioHolding) -> PortfolioHoldingActions {
        PortfolioHoldingActions(holding: holding, model: model, editing: editing, shell: shell, page: page)
    }
    @ViewBuilder private func unrealizedBadge(_ percent: Decimal?) -> some View {
        if let percent {
            DeltaPill(
                VisionFormat.displayValue(percent, fractionDigits: 2),
                label: VisionFormat.percent(percent, digits: 2, locale: shell.settings.numberFormat.locale))
        } else {
            Text("—").foregroundStyle(theme.secondaryLabel)
        }
    }
    private func amountColumn(
        _ column: HoldingColumn, pick: @escaping (PortfolioHolding) -> Decimal, signed: Bool = false
    ) -> LocalDataColumn<PortfolioHolding> {
        LocalDataColumn(
            key: column.rawValue, title: strings.t(column.titleKey), width: 155, minWidth: 110, alignment: .trailing,
            cell: { h in
                if let amount = h.costFigure(pick(h)) {
                    Text(money(amount, signed: signed)).monospacedDigit().foregroundStyle(
                        signed ? amountColor(amount) : theme.foreground)
                } else {
                    Text("—").foregroundStyle(theme.secondaryLabel)
                }
            })
    }
    private func rawValue(_ h: PortfolioHolding, _ key: String) -> TableRawValue {
        switch HoldingColumn(rawValue: key) {
        case .name: .text(h.name + " " + (h.symbol ?? ""))
        case .units: .number(h.totalUnits)
        case .price: .number(h.currentPrice)
        case .avgCost: h.costFigure(h.avgCostBasis).map(TableRawValue.number) ?? .none
        case .value: .number(h.currentValue)
        case .unrealized: h.costFigure(h.unrealizedGain).map(TableRawValue.number) ?? .none
        case .realized: h.costFigure(h.realizedGain).map(TableRawValue.number) ?? .none
        case .fx: h.fxGain.map(TableRawValue.number) ?? .none
        case .dividends: h.costFigure(h.totalDividends).map(TableRawValue.number) ?? .none
        case .actions, nil: .none
        }
    }
    /// Lists up to this many rows show no search field or count footer.
    private static let minimalChromeLimit = 10
    /// Real estate: `grid grid-cols-1 gap-4 lg:grid-cols-2`; savings: `md:grid-cols-2`.
    @ViewBuilder private var maturityTimeline: some View {
        let bonds = holdings.filter { $0.assetClass == .bond && $0.maturityDate != nil }
            .sorted { ($0.maturityDate ?? "", $0.name) < ($1.maturityDate ?? "", $1.name) }
        if !bonds.isEmpty {
            AdminCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(strings.t(.portfolioMaturityTimeline)).font(.visionBody.weight(.medium))
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(bonds) { bond in
                            if let date = bond.maturityDate {
                                Button {
                                    selectedBond = bond.id
                                } label: {
                                    HStack(spacing: 12) {
                                        Rectangle().fill(theme.border).frame(width: 1)
                                            .overlay { Circle().fill(theme.primary).frame(width: 8, height: 8) }
                                            .padding(.horizontal, 4)
                                        Text(VisionFormat.appDate(date, format: shell.settings.dateFormat))
                                            .monospacedDigit().foregroundStyle(theme.secondaryLabel)
                                        Text(bond.name).padding(.vertical, 8)
                                        Spacer()
                                        if bond.valuationUnavailable {
                                            Text(strings.t(bond.missingValueText)).foregroundStyle(theme.secondaryLabel)
                                        } else {
                                            Text(money(bond.currentValue, currency: bond.currency)).monospacedDigit()
                                        }
                                    }.contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.font(.visionCallout)
                }
            }.task(id: selectedBond) {
                guard let id = selectedBond else { return }
                await model.openDetail(id: id)
                if !Task.isCancelled { selectedBond = nil }
            }
        }
    }

    /// Real estate and savings cards share the same adaptive grid.
    private var assetCards: some View {
        VisionResponsiveColumns(
            weights: [1, 1], minimumPageWidth: assetClass == .realEstate ? VisionBreakpoint.lg : VisionBreakpoint.md,
            spacing: 16, loneChildSpans: false, alignRowHeights: true
        ) {
            ForEach(holdings) { holding in
                PortfolioAssetCard(holding: holding, model: model, editing: editing, shell: shell)
            }
        }
    }
}

/// The holdings table columns; the raw value is the web column key the table query stores.
private enum HoldingColumn: String, CaseIterable, Hashable {
    case name, units, avgCost, price, value, unrealized, realized, fx, dividends, actions

    /// The columns the Columns menu toggles, in its order.
    static let optional: [HoldingColumn] = [.avgCost, .realized, .fx, .dividends]

    var titleKey: String {
        switch self {
        case .name: "portfolio.asset"
        case .fx: "portfolio.fxPnl"
        case .actions: ""
        case .units, .avgCost, .price, .value, .unrealized, .realized, .dividends: "portfolio." + rawValue
        }
    }
}
