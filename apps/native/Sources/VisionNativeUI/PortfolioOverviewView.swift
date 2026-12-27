public import SwiftUI
public import VisionNativeCore

public struct PortfolioOverviewView: View, Sendable {
    let model: PortfolioModel
    let editing: PortfolioEditingModel
    let shell: NativeShellModel
    @State private var customize = false
    /// The hero chart's two lines, rebuilt only when the snapshots or the language change.
    @State private var heroSeries = ChartDerivedMemo<HeroSeriesInput, [InsightChartSeries]>()
    private struct HeroSeriesInput: Equatable {
        let snapshots: [PortfolioPerformanceSnapshot]
        let language: String
    }
    @Environment(\.visionTheme) private var theme
    public init(model: PortfolioModel, editing: PortfolioEditingModel, shell: NativeShellModel) {
        self.model = model
        self.editing = editing
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var currency: CurrencyCode { shell.settings.portfolioCurrency }
    private var summary: PortfolioSummaryData? { model.summary?.currency == currency ? model.summary : nil }
    private var performance: PortfolioPerformanceData? {
        model.performance?.currency == currency ? model.performance : nil
    }
    private var subtitle: String {
        guard !model.active.isEmpty else { return "" }
        return [
            strings.tc("portfolio.investments", model.active.count),
            PortfolioPricePresentation.freshness(model.active, shell: shell),
        ].compactMap { $0 }.joined(separator: " · ")
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                VisionPageHeader(title: strings.t(.navPortfolio), subtitle: subtitle, symbol: "chart.pie") {
                    if !model.isLoading && model.error == nil {
                        Button {
                            Task { await model.refreshPrices() }
                        } label: {
                            if model.isRefreshingPrices {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }.buttonStyle(.vision(.outline, size: .iconSm))
                            .accessibilityLabel(strings.t(.portfolioRefreshPrices))
                            .help(
                                strings.t(model.isOnline ? "portfolio.refreshPrices" : "portfolio.refreshPricesOffline")
                            )
                            .disabled(model.isRefreshingPrices || !model.isOnline)
                        Menu {
                            Button(strings.t(.portfolioMenuExportPdf), systemImage: "arrow.down.doc") {
                                shell.openPortfolioReport()
                            }
                            Button(strings.t(.portfolioMenuCustomize), systemImage: "square.grid.2x2") { customize = true }
                            Divider()
                            Button(strings.t(.navPortfolioImport), systemImage: "square.and.arrow.down") {
                                shell.navigate(to: .portfolioImport)
                            }
                        } label: {
                            Image(systemName: "ellipsis").visionChipChrome()
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel(strings.t(.portfolioMenu))
                        Button(strings.t(.addInvTitle), systemImage: "plus") { editing.beginAddInvestment() }
                            .buttonStyle(.visionPrimary)
                    }
                }
                if model.isLoading {
                    PageCardsSkeleton(loadingLabel: strings.t(.commonLoading))
                } else if let error = model.error {
                    Text(strings.t(.stocksPageErrorTitle)).font(.title2)
                    Text(error).foregroundStyle(theme.destructive)
                    Button(strings.t(.commonRetry)) { Task { await reload(force: true) } }
                        .buttonStyle(.visionOutline)
                } else {
                    if model.active.isEmpty {
                        AdminCard {
                            VisionEmptyState(
                                symbol: "chart.pie", title: strings.t(.portfolioNoInvestments),
                                description: strings.t(.portfolioNoInvestmentsDesc)
                            ) {
                                Button(strings.t(.addInvTitle)) { editing.beginAddInvestment() }.buttonStyle(.visionPrimary)
                            }
                        }
                    } else if let summary {
                        PortfolioStalePricesBanner(model: model, holdings: model.active, shell: shell)
                        if model.widgets.isVisible("ticker") {
                            PortfolioTickerView(model: model, editing: editing, shell: shell)
                        }
                        hero(summary)
                        figures(summary)
                        // `grid gap-6 lg:grid-cols-3`: Holdings spans two columns, Allocation one.
                        VisionResponsiveColumns(weights: [2, 1]) {
                            if model.widgets.isVisible("investments") { holdings }
                            if model.widgets.isVisible("allocation"), let allocation = allocationSlices {
                                allocationCard(allocation)
                            }
                        }
                        // `grid items-start gap-6 lg:grid-cols-2`: gains and exposure side by side.
                        VisionResponsiveColumns(weights: [1, 1]) {
                            if model.widgets.isVisible("performance") { costs(summary) }
                            if model.widgets.isVisible("exposure") {
                                PortfolioExposureView(model: model, editing: editing, shell: shell)
                            }
                        }
                        PortfolioPerformanceWidgets(model: model, shell: shell)
                        if model.widgets.isVisible("news"), !model.newsSymbols.isEmpty {
                            PortfolioNewsView(model: model, shell: shell)
                        }
                    }
                    if model.widgets.isVisible("archived") { archived }
                }
            }.visionPageContent()
        }
        .task(id: currency.rawValue + DestinationURL.encode(shell.destination) + String(shell.settingsRevision)) {
            await reload()
        }
        .visionDialog(isPresented: $customize, metrics: PortfolioWidgetsSheet.metrics) {
            PortfolioWidgetsSheet(
                definitions: PortfolioWidgetsModel.definitions, visible: model.widgets.isVisible,
                setVisible: model.widgets.setVisible, setAll: model.widgets.setAll, reset: model.widgets.reset,
                reload: model.widgets.load, isLoaded: model.widgets.isLoaded, isSaving: model.widgets.isSaving,
                error: model.widgets.error, strings: strings, inDialog: true)
        }
    }

    private func reload(force: Bool = false) async {
        let view = shell.destination.portfolioView ?? (period: .all, fxNeutral: false)
        await model.load(currency: currency, period: view.period, fxNeutral: view.fxNeutral, force: force)
    }
    /// The web hero (`grid lg:grid-cols-5`): value, period gain and the period segmented
    /// control on the left two fifths, the value chart on the right.
    private func hero(_ summary: PortfolioSummaryData) -> some View {
        AdminCard(padding: 24) {
            // Side by side needs 260 + 24 + 320 pt; a narrower card stacks the chart under the
            // summary instead of squeezing it past its edge (#17).
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 24) {
                    heroSummary(summary)
                        .frame(minWidth: 260, maxWidth: 380, alignment: .leading)
                    heroChart
                        .frame(minWidth: 320, maxWidth: .infinity, alignment: .leading)
                }
                .frame(minWidth: 604)
                VStack(alignment: .leading, spacing: 20) {
                    heroSummary(summary)
                    heroChart
                }
            }
        }
    }
    private func heroSummary(_ summary: PortfolioSummaryData) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(strings.t(.portfolioHeroValue)).visionFigureLabel()
            MoneyText(
                amount: summary.totals.totalPortfolioValue, currency: currency, settings: shell.settings,
                signed: false, colored: false, rolling: true, display: .largeTitle)
            let leftOut = summary.summaries.count { $0.valuationUnavailable }
            if leftOut > 0 {
                Text(strings.tc("portfolio.hero.leftOut", leftOut))
                    .font(.visionFootnote).foregroundStyle(theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let gainUnknown = summary.summaries.count { $0.gainUnavailable }
            if gainUnknown > 0 {
                Text(strings.tc("portfolio.hero.gainLeftOut", gainUnknown))
                    .font(.visionFootnote).foregroundStyle(theme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let gain = periodGain(summary) {
                HStack(spacing: 6) {
                    Text(money(gain.amount, signed: true)).fontWeight(.medium).foregroundStyle(amountTone(gain.amount))
                    if let percent = gain.percent {
                        Text("(" + signedPercent(percent) + ")").foregroundStyle(percentTone(percent))
                    }
                    Text(
                        model.period == .all
                            ? strings.t(.networthAllTime)
                            : strings.t(
                                "portfolio.hero.inPeriod",
                                ["period": strings.t("performance.period." + model.period.rawValue)])
                    )
                    .foregroundStyle(theme.secondaryLabel)
                }.font(.visionCallout).monospacedDigit()
            } else if !model.isFetching {
                Text(strings.t(.performanceEmptyTitle)).font(.visionCallout).foregroundStyle(
                    theme.secondaryLabel)
            }
            VisionSegmentedControl(
                selection: Binding(
                    get: { model.period },
                    set: { shell.replace(with: shell.destination.withPortfolioView(period: $0)) }),
                values: PortfolioPeriod.allCases, title: { strings.t("portfolio.period." + $0.rawValue) },
                size: .sm, compact: true
            )
            .fixedSize()
            .accessibilityElement(children: .contain)
            .accessibilityLabel(strings.t(.portfolioPeriodLabel))
        }
    }
    @ViewBuilder private var heroChart: some View {
        if let data = performance, !data.snapshots.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                PortfolioSeriesChart(
                    series: heroSeries.output(
                        for: HeroSeriesInput(snapshots: data.snapshots, language: strings.language.rawValue)
                    ) {
                        [
                            InsightChartSeries(
                                id: "value", label: strings.t(.portfolioHeroValue),
                                points: data.snapshots.map { InsightChartPoint(key: $0.date, value: $0.value) }),
                            InsightChartSeries(
                                id: "invested", label: strings.t(.portfolioHeroInvested),
                                points: data.snapshots.map { InsightChartPoint(key: $0.date, value: $0.invested) },
                                dashed: true),
                        ]
                    }, title: strings.t(.portfolioHeroChartAria), currency: currency, shell: shell, area: true,
                    height: 200, dayTicks: PortfolioChartTicks.usesDayTicks(model.period),
                    colors: ["value": theme.primary, "invested": theme.secondaryLabel], primary: "value")
                if data.snapshots.last?.isProvisional == true {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(strings.t(.performanceLatestSnapshotProvisional))
                        PortfolioFigureInfo(
                            title: strings.t(.performanceLatestSnapshotProvisional),
                            text: strings.t(.performanceLatestSnapshotProvisionalDescription))
                    }.font(.visionFootnote).foregroundStyle(theme.foreground)
                }
            }
        } else if let error = model.errors[currency.rawValue + "|" + model.period.rawValue] {
            VStack(alignment: .leading, spacing: 8) {
                Text(strings.t(.commonLoadError, ["msg": error])).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { Task { await reload(force: true) } }
                    .buttonStyle(.visionOutline)
            }
        } else if model.isFetching {
            ProgressView().frame(maxWidth: .infinity).frame(height: 200)
        } else {
            VisionEmptyState(
                symbol: "chart.line.uptrend.xyaxis", title: strings.t(.performanceEmptyTitle),
                description: strings.t(.performanceEmptyDescription)
            ) {
                Button(strings.t(.portfolioRefreshPrices)) { Task { await model.refreshPrices() } }
                    .disabled(model.isRefreshingPrices || !model.isOnline)
            }.frame(height: 200)
        }
    }
    private func periodGain(_ summary: PortfolioSummaryData) -> (amount: Decimal, percent: Decimal?)? {
        if model.period == .all { return (summary.totals.totalGainLoss, summary.totals.totalReturnPct) }
        guard let rows = performance?.snapshots, rows.count >= 2, let first = rows.first, let last = rows.last else {
            return nil
        }
        let contributions = last.invested - first.invested
        let amount = last.value - first.value - contributions
        let base = first.value + max(contributions, 0)
        return (amount, base > 0 ? amount / base * 100 : nil)
    }
    private func figures(_ summary: PortfolioSummaryData) -> some View {
        let metrics = performance?.metrics
        let annualHint = metrics.flatMap { _ in
            model.firstInvestmentDate.map {
                strings.t(
                    "portfolio.figure.perYearHint",
                    ["date": VisionFormat.appDate($0, format: shell.settings.dateFormat)])
            }
        }
        return AdminCard(padding: 24) {
            VisionResponsiveColumns(weights: [1, 1], minimumPageWidth: 776, spacing: 20) {
                VisionResponsiveColumns(weights: [1, 1], minimumPageWidth: 364, spacing: 16) {
                    figure(
                        "portfolio.investmentReturn", value: signedPercent(summary.totals.totalReturnPct),
                        detail: money(summary.totals.totalGainLoss, signed: true),
                        hint: strings.t(.portfolioFigureTotalReturnHint),
                        tone: percentTone(summary.totals.totalReturnPct))
                    figure(
                        "portfolio.figure.perYear", value: metrics?.annualizedReturn.map(signedPercent),
                        detail: annualHint.map { $0.hasSuffix(".") ? String($0.dropLast()) : $0 },
                        hint: annualHint ?? strings.t(.performanceEmptyTitle), tone: metrics?.annualizedReturn.map(percentTone))
                }
                VisionResponsiveColumns(weights: [1, 1], minimumPageWidth: 364, spacing: 16) {
                    let inflation = performance?.hasInflationData == true ? metrics : nil
                    figure(
                        "performance.inflationAdjusted",
                        value: inflation?.realReturnPct.map(signedPercent),
                        detail: inflation.map {
                            strings.t(.performanceCumulativeInflation, ["n": unsignedPercent($0.cumulativeInflation)])
                        }
                            ?? strings.t(.portfolioFigureInflationMissing),
                        hint: strings.t(
                            inflation != nil ? "portfolio.figure.afterInflationHint" : "portfolio.figure.inflationMissing"),
                        tone: inflation?.realReturnPct.map(percentTone))
                    let sold = summary.hasSales || summary.totals.totalRealizedGain != 0
                    figure(
                        "portfolio.figure.realized",
                        value: sold ? money(summary.totals.totalRealizedGain, signed: true) : nil,
                        detail: sold ? nil : strings.t(.portfolioFigureNoSales),
                        hint: strings.t(sold ? "portfolio.figure.realizedHint" : "portfolio.figure.noSales"),
                        tone: sold ? amountTone(summary.totals.totalRealizedGain) : nil)
                }
            }
        }
    }
    private func figure(_ key: String, value: String?, detail: String?, hint: String, tone: Color?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(strings.t(key)).visionFigureLabel()
                PortfolioFigureInfo(title: strings.t(.portfolioFigureAbout, ["label": strings.t(key)]), text: hint)
            }
            Text(value ?? "—").font(Font.visionTitle3).monospacedDigit()
                .foregroundStyle(tone ?? theme.tertiaryLabel)
            if let detail { Text(detail).font(.visionFootnote).foregroundStyle(theme.secondaryLabel).monospacedDigit() }
        }
    }
    private var brokerFilterOptions: [VisionSelectOption<PortfolioBrokerFilter>] {
        [VisionSelectOption(value: PortfolioBrokerFilter.all, title: strings.t(.portfolioBrokerFilterAll))]
            + model.brokerOptions.map { option in
                VisionSelectOption(
                    value: option.id,
                    title: option.id == .unassigned ? strings.t(.portfolioBrokerFilterUnassigned) : option.name)
            }
    }
    private var holdings: some View {
        AdminCard(padding: 24) {
            VStack(alignment: .leading, spacing: 14) {
                holdingsHeader
                holdingsList
                holdingsFooter
            }
        }
    }
    private var holdingsHeader: some View {
        let title = Text(strings.t(.portfolioWidgetHoldings)).font(Font.visionTitle3)
            .accessibilityAddTraits(.isHeader)
        let sort = VisionSegmentedControl(
            selection: Binding(get: { model.sort }, set: { model.sort = $0 }),
            options: [
                VisionSegmentOption(value: PortfolioHoldingsSort.value, title: strings.t(.portfolioSortValue)),
                VisionSegmentOption(value: PortfolioHoldingsSort.returnRate, title: strings.t(.portfolioSortReturn)),
            ], size: .sm, compact: true
        )
        .fixedSize()
        .accessibilityElement(children: .contain).accessibilityLabel(strings.t(.portfolioSortLabel))
        let broker = VisionSelect(
            selection: Binding(get: { model.brokerFilter }, set: { model.brokerFilter = $0 }),
            options: brokerFilterOptions, accessibilityLabel: strings.t(.portfolioBrokerFilterLabel),
            expands: true
        ).frame(minWidth: 176).disabled(model.brokerFilterStatusKey != nil)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title
                Spacer(minLength: 4)
                sort
                broker.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    title
                    Spacer(minLength: 0)
                    sort
                }
                broker
            }
        }
    }
    /// The web `<List>`: `divide-y divide-border/50 overflow-hidden rounded-card border
    /// border-border/60 bg-card/70`, rows flush and clipped by the group.
    @ViewBuilder private var holdingsList: some View {
        // Filtered and sorted on every read: once per pass.
        let rows = model.filteredHoldings
        if rows.isEmpty {
            Text(strings.t(.portfolioBrokerFilterEmpty)).foregroundStyle(theme.secondaryLabel)
                .frame(maxWidth: .infinity).padding(.vertical, 24)
        } else {
            // A list inside the card: control radius and a tint, no second outline (#13, #14, #15).
            let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, holding in
                    if index > 0 { Rectangle().fill(theme.border.opacity(0.5)).frame(height: 1) }
                    holdingRow(holding)
                }
            }
            .background(theme.foreground.opacity(0.025), in: shape)
            .clipShape(shape)
        }
    }
    @ViewBuilder private var holdingsFooter: some View {
        if let status = model.brokerFilterStatusKey {
            let unavailable = status == NativeTextKey.portfolioBrokerFilterUnavailable.rawValue
            Text(strings.t(status)).font(.visionFootnote)
                .foregroundStyle(unavailable ? theme.warning : theme.secondaryLabel)
                .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            // `<p class="flex flex-wrap justify-end gap-x-4">`: both subtotals on one line.
            HStack(spacing: 16) {
                subtotal("portfolio.brokerFilter.holdingsSubtotal", model.brokerSubtotal.currentValue)
                subtotal("portfolio.brokerFilter.pnlSubtotal", model.brokerSubtotal.gainLoss, signed: true)
            }
            .font(.visionFootnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    private func subtotal(_ key: String, _ amount: Decimal, signed: Bool = false) -> some View {
        let tone = signed ? amountTone(amount) : theme.foreground
        return Text("\(Text(strings.t(key) + " "))\(Text(money(amount, signed: signed)).foregroundStyle(tone))")
    }
    @ViewBuilder private func holdingRow(_ holding: PortfolioHolding) -> some View {
        VStack(spacing: 0) {
            holdingRowContent(holding)
            if !holding.fullyAssigned {
                // The web `<li className="px-4 pb-3">` under the row.
                PortfolioHoldingsUnassignedView(holding: holding, model: model, editing: editing, shell: shell)
                    .padding(.horizontal, 16).padding(.bottom, 12)
            }
        }
    }
    @ViewBuilder private func holdingRowContent(_ holding: PortfolioHolding) -> some View {
        let metrics = model.metrics(for: holding)
        HStack(spacing: 14) {
            Button {
                Task { await model.openDetail(id: holding.id) }
            } label: {
                HStack(spacing: 14) {
                    AssetLogo(
                        url: shell.settings.showsAssetLogos
                            ? AssetLogoSource.url(symbol: holding.symbol, assetClass: holding.assetClass) : nil, size: 26,
                        plate: holding.assetClass != .crypto
                    ) {
                        VisionSymbol(PortfolioOverviewAsset.symbol(holding.assetClass), size: 13)
                            .foregroundStyle(theme.primary)
                    }
                    .frame(width: 32).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(holding.name).font(.visionCallout.weight(.medium))
                            if metrics.oversold {
                                Label(
                                    strings.t(.portfolioOversoldLabel),
                                    systemImage: "exclamationmark.triangle"
                                )
                                .font(.visionCaption).foregroundStyle(theme.warning).help(
                                    strings.t(.portfolioOversoldDescription))
                            }
                        }
                        Text(
                            [strings.t("portfolio.assetClass." + holding.assetClass.rawValue), holding.symbol].compactMap
                            {
                                $0
                            }.joined(separator: " · ")
                        )
                        .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 5) {
                        if holding.valuationUnavailable {
                            Text(strings.t(holding.missingValueText)).foregroundStyle(theme.secondaryLabel)
                        } else {
                            MoneyText(
                                amount: metrics.currentValue, currency: currency, settings: shell.settings,
                                signed: false,
                                colored: false)
                            if holding.gainUnavailable {
                                Text(strings.t(.portfolioHoldingGainUnavailable)).font(.visionCaption)
                                    .foregroundStyle(theme.secondaryLabel)
                            } else {
                                HStack(spacing: 5) {
                                    MoneyText(amount: metrics.gainLoss, currency: currency, settings: shell.settings)
                                    let percent =
                                        model.brokerFilter.isAll ? holding.gainLossPercent : metrics.returnPercent
                                    Text(signedPercent(percent)).monospacedDigit().foregroundStyle(percentTone(percent))
                                }.font(.visionCaption)
                            }
                        }
                    }
                }
            }
            .buttonStyle(.plain).frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(strings.t(.invDetailTrigger) + ": " + holding.name)
            PortfolioHoldingActionsMenu(actions: actions(holding))
        }.padding(.horizontal, 16).padding(.vertical, 10)
            .contentShape(Rectangle())
            .contextMenu { actions(holding) }
    }
    private func actions(_ holding: PortfolioHolding) -> PortfolioHoldingActions {
        PortfolioHoldingActions(holding: holding, model: model, editing: editing, shell: shell)
    }
    private struct AllocationSlice {
        let key: String
        let value: Decimal
        let colorIndex: Int
    }
    private struct AllocationData {
        let slices: [AllocationSlice]
        let total: Decimal
    }
    /// Group values are the server's totals (ADR-216); only the shares are derived here.
    private var allocationSlices: AllocationData? {
        let slices = PortfolioOverviewAsset.groups.enumerated().map { index, group in
            AllocationSlice(
                key: group.0, value: model.holdingTotals(assetClasses: group.1).totalPortfolioValue,
                colorIndex: index)
        }.filter { $0.value > 0 }
        let total = slices.reduce(0) { $0 + $1.value }
        return total > 0 ? AllocationData(slices: slices, total: total) : nil
    }
    private func allocationCard(_ data: AllocationData) -> some View {
        PortfolioCard(
            title: strings.t(.portfolioWidgetAllocation),
            description: strings.t(.portfolioAllocationByClass),
            accessory: {
                // `Button variant="link"` to the rebalance page, in the card header.
                Button(strings.t(.navRebalance)) { shell.navigate(to: .rebalance(RebalanceDraft.defaults)) }
                    .buttonStyle(.visionLink)
            }
        ) {
            allocationBar(data)
            ForEach(data.slices, id: \.key) { item in
                HStack(spacing: 8) {
                    Circle().fill(PortfolioOverviewAsset.color(item.colorIndex, theme: theme)).frame(
                        width: 10, height: 10
                    )
                    .accessibilityHidden(true)
                    Text(strings.t("portfolio.assetGroup." + item.key)).foregroundStyle(theme.secondaryLabel)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    MoneyText(
                        amount: item.value, currency: currency, settings: shell.settings, signed: false,
                        colored: false)
                    Text(
                        VisionFormat.percent(
                            item.value / data.total * 100, digits: 0, locale: shell.settings.numberFormat.locale)
                    ).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                        .frame(width: 48, alignment: .trailing)
                }.font(.visionFootnote)
            }
        }
    }
    private func allocationBar(_ data: AllocationData) -> some View {
        GeometryReader { geometry in
            HStack(spacing: 1) {
                ForEach(data.slices, id: \.key) { item in
                    Rectangle().fill(PortfolioOverviewAsset.color(item.colorIndex, theme: theme))
                        .frame(
                            width: max(
                                0,
                                (geometry.size.width - CGFloat(data.slices.count - 1))
                                    * CGFloat(NSDecimalNumber(decimal: item.value / data.total).doubleValue)))
                }
            }
        }
        .frame(height: 10).background(theme.foreground.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.chip, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.t(.portfolioAllocationLegendAria))
    }
    private func costs(_ summary: PortfolioSummaryData) -> some View {
        let totals = summary.totals
        return PortfolioCard(title: strings.t(.portfolioGainsIncomeAndCosts)) {
            moneyRow("portfolio.totalInvested", totals.totalInvested)
            moneyRow("portfolio.currentValue", totals.totalPortfolioValue)
            moneyRow("portfolio.realizedGains", totals.totalRealizedGain, signed: true)
            moneyRow("portfolio.unrealizedGains", totals.totalUnrealizedGain, signed: true)
            if model.active.contains(where: { $0.originalCurrency != currency }) {
                moneyRow("portfolio.assetGain", totals.totalAssetGain, signed: true, fallback: totals.usedFallbackRate)
                moneyRow("portfolio.fxEffect", totals.totalFxGain, signed: true, fallback: totals.usedFallbackRate)
            }
            moneyRow("portfolio.totalIncome", totals.totalIncome)
            moneyRow("portfolio.totalFees", -totals.totalFees)
            moneyRow("portfolio.totalTaxes", -totals.totalTaxes)
            if let fees = summary.brokerageCashFees, fees.total > 0 {
                Divider()
                moneyRow("portfolio.brokerAccountFees", -fees.total, fallback: fees.usedFallbackRate)
                moneyRow(
                    "portfolio.gainAfterAccountFees", fees.gainAfterFees, signed: true, fallback: fees.usedFallbackRate)
            }
        }
    }
    private func moneyRow(_ key: String, _ amount: Decimal, signed: Bool = false, fallback: Bool = false) -> some View {
        HStack {
            Text(strings.t(key)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            if fallback {
                PortfolioFigureInfo(
                    title: strings.t(.portfolioFxFallbackNote), text: strings.t(.portfolioFxFallbackNote),
                    symbol: "exclamationmark.circle"
                ).foregroundStyle(theme.warning)
            }
            Spacer()
            let tone = signed ? amountTone(amount) : theme.foreground
            MoneyText.styled(
                money(amount, signed: signed),
                decimalSeparator: shell.settings.numberFormat.locale.decimalSeparator?.first, color: tone
            ).font(.visionBody.weight(.medium)).monospacedDigit().foregroundStyle(tone)
        }.padding(.vertical, 6)
    }
    @ViewBuilder private var archived: some View {
        if let error = model.errors["archive"] {
            PortfolioCard(title: strings.t(.portfolioArchivedInvestments)) {
                Text(error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { Task { await reload(force: true) } }
            }
        } else if !model.archived.isEmpty {
            AdminCard {
                DisclosureGroup {
                    Text(strings.t(.portfolioArchivedInvestmentsDesc)).font(.visionFootnote).foregroundStyle(
                        theme.secondaryLabel)
                    ForEach(model.archived) { holding in
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(holding.name).font(.visionCallout.weight(.medium))
                                Text(
                                    strings.t(
                                        "portfolio.archivedHistory",
                                        ["count": holding.transactionCount.map(String.init) ?? "—"])
                                )
                                .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                            }
                            VisionBadge(text: strings.t(.portfolioArchived), tone: .outline, small: true)
                            Spacer()
                            Button(strings.t(.invDetailTrigger)) { Task { await model.openDetail(id: holding.id) } }
                                .buttonStyle(.visionOutline)
                            Button(strings.t(.portfolioRestoreInvestment), systemImage: "arrow.counterclockwise") {
                                Task { await editing.restoreInvestment(id: holding.id) }
                            }.buttonStyle(.visionOutline).disabled(editing.isMutating)
                        }.padding(.vertical, 10)
                    }
                } label: {
                    HStack {
                        Label(strings.t(.portfolioArchivedInvestments), systemImage: "archivebox").font(.headline)
                        Spacer()
                        Text(String(model.archived.count)).font(.visionCaption).monospacedDigit()
                    }
                }
            }
        }
    }
    private func money(_ value: Decimal, signed: Bool = false) -> String {
        MoneyText.text(value, currency: currency, settings: shell.settings, signed: signed)
    }
    private func unsignedPercent(_ value: Decimal) -> String {
        VisionFormat.percent(value, locale: shell.settings.numberFormat.locale)
    }
    private func signedPercent(_ value: Decimal) -> String {
        let visible = VisionFormat.displayValue(value, fractionDigits: 1)
        return (visible > 0 ? "+" : "") + unsignedPercent(visible)
    }
    private func percentTone(_ value: Decimal) -> Color {
        MoneyTone(VisionFormat.displayValue(value, fractionDigits: 1)).color(theme, neutral: theme.foreground)
    }
    private func amountTone(_ amount: Decimal) -> Color {
        MoneyTone(VisionFormat.displayValue(amount, fractionDigits: shell.settings.showDecimalPlaces))
            .color(theme, neutral: theme.foreground)
    }
}

private struct PortfolioFigureInfo: View {
    let title: String
    let text: String
    var symbol = "info.circle"
    @State private var open = false
    var body: some View {
        Button {
            open = true
        } label: {
            Image(systemName: symbol).font(.visionCaption)
        }
        .buttonStyle(.plain).help(text).accessibilityLabel(title)
        .popover(isPresented: $open) { Text(text).font(.visionCallout).padding(16).frame(maxWidth: 340) }
    }
}

enum PortfolioOverviewAsset {
    static let groups: [(String, [OpenAPI.AssetClass])] = [
        ("stocksEtfs", [.stock, .etf]), ("crypto", [.crypto]),
        ("metals", [.metals]), ("realEstate", [.realEstate]), ("savingsBonds", [.savings, .bond]),
    ]
    static func symbol(_ asset: OpenAPI.AssetClass) -> String {
        switch asset {
        case .crypto: "hexagon"
        case .metals: VisionSymbol.goldBar
        case .realEstate: "building.2"
        case .savings, .bond: "banknote"
        case .stock, .etf, .unknown: "chart.line.uptrend.xyaxis"
        }
    }
    static func color(_ index: Int, theme: VisionTheme) -> Color {
        Color(
            token: [
                theme.palette.chart1, theme.palette.chart2, theme.palette.chart3, theme.palette.chart4,
                theme.palette.chart5,
            ][index % 5])
    }
}
