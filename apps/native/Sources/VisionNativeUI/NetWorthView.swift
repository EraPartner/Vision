public import SwiftUI
public import VisionNativeCore

public struct NetWorthView: View, Sendable {
    let model: NetWorthModel
    let shell: NativeShellModel
    @State private var connectivity = PortfolioConnectivity()
    /// The chart's lines, rebuilt only when the displayed snapshots or the language change: a
    /// daily history is thousands of snapshots.
    @State private var seriesMemo = ChartDerivedMemo<SeriesInput, [InsightChartSeries]>()
    /// The hero's sparkline, kept the same way.
    @State private var trendMemo = ChartDerivedMemo<SeriesInput, [InsightChartSeries]>()
    private struct SeriesInput: Equatable {
        let snapshots: [OpenAPI.NetWorthSnapshot]
        let language: String
    }
    @Environment(\.visionTheme) private var theme
    public init(model: NetWorthModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var currency: CurrencyCode { LedgerCurrency.display(settings) }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                VisionPageHeader(
                    title: strings.t(.networthTitle), subtitle: "",
                    symbol: VisionPageSymbol.of("/portfolio/net-worth", fallback: "wallet.pass"))
                {}
                if model.isLoading || model.currency != currency {
                    // The pages' shared cold-load skeleton, not a lone spinner (UI audit #305).
                    PageCardsSkeleton(loadingLabel: strings.t(.commonLoading))
                } else if let error = model.error {
                    AdminCard {
                        Text(strings.t(.networthUnableToLoad)).font(.headline)
                        Text(error).foregroundStyle(theme.destructive)
                        Button(strings.t(.commonRetry)) { EventTask.start { await reload(force: true) } }
                            .buttonStyle(.visionOutline)
                    }
                } else if let data = model.data, data.current.currency == currency {
                    if model.snapshots.isEmpty {
                        AdminCard {
                            VisionEmptyState(
                                symbol: "chart.xyaxis.line", title: strings.t(.networthEmptyTitle),
                                description: strings.t(.networthEmptyDescription)
                            ) { refreshButton }
                            if !model.isOnline {
                                Text(strings.t(.portfolioRefreshPricesOffline)).foregroundStyle(theme.secondaryLabel)
                            }
                        }
                    } else {
                        stalePrices
                        hero(data)
                        accounts(data)
                        chart
                        // `grid grid-cols-1 gap-4 sm:grid-cols-3`.
                        VisionResponsiveColumns(
                            weights: [1, 1, 1], minimumPageWidth: VisionBreakpoint.sm, spacing: 16
                        ) {
                            stat("networth.peak", value: model.peak.map(money) ?? "—", symbol: "arrow.up.right")
                            stat("networth.lowest", value: model.trough.map(money) ?? "—", symbol: "arrow.down.right")
                            stat(
                                "networth.daysTracked", value: String(model.displaySnapshots.count), symbol: "calendar")
                        }
                        table
                    }
                }
                if let error = model.pricesError { Text(error).font(.visionCallout).foregroundStyle(theme.destructive) }
            }.visionPageContent(maxWidth: VisionPageLayout.dashboardWidth)
        }
        .task(
            id: currency.rawValue + String(settings.defaultPageSize) + DestinationURL.encode(shell.destination)
                + String(shell.settingsRevision)
        ) {
            await reload()
        }
        .onAppear { connectivity.start { model.isOnline = $0 } }
        .onDisappear { connectivity.stop() }
        .overlay(alignment: .bottom) { NoticeBanner(notice: refreshNotice, strings: strings, clear: model.clearNotice) }
    }
    private var refreshNotice: ScreenNotice? {
        guard let notice = model.notice, notice.key == NativeTextKey.portfolioRefreshedPrices.rawValue,
            let result = model.priceRefreshResult, result.staleCount > 0
        else { return model.notice }
        return ScreenNotice(
            id: notice.id, kind: notice.kind, key: notice.key, variables: notice.variables,
            detail: strings.t(
                .portfolioRefreshedPricesStale, ["n": String(result.staleCount), "total": String(result.total ?? 0)]))
    }
    private var refreshButton: some View {
        Button {
            EventTask.start { await model.refreshPrices() }
        } label: {
            if model.isRefreshingPrices { ProgressView().controlSize(.small) }
            Label(strings.t(.portfolioRefreshPrices), systemImage: "arrow.clockwise")
        }.buttonStyle(.visionOutline).disabled(!model.isOnline || model.isRefreshingPrices)
            .help(model.isOnline ? strings.t(.portfolioRefreshPrices) : strings.t(.portfolioRefreshPricesOffline))
    }
    @ViewBuilder private var stalePrices: some View {
        if model.stalePriceCount > 0 {
            AdminCard {
                HStack {
                    Label(
                        strings.t(.portfolioStalePricesBanner, ["n": String(model.stalePriceCount)]),
                        systemImage: "exclamationmark.triangle"
                    )
                    .foregroundStyle(theme.warning)
                    Spacer()
                    refreshButton
                }
                if !model.isOnline {
                    Text(strings.t(.portfolioRefreshPricesOffline)).foregroundStyle(theme.secondaryLabel)
                }
            }
        }
    }
    private func hero(_ data: OpenAPI.NetWorthResponse) -> some View {
        AdminCard(padding: VisionPageLayout.padding) {
            // `grid gap-6 lg:grid-cols-5`: the value on three fifths, the asset bars on two.
            VisionResponsiveColumns(weights: [3, 2]) {
                VStack(alignment: .leading, spacing: 12) {
                    identity(data)
                    if model.displaySnapshots.count > 1 {
                        ViewThatFits(in: .horizontal) {
                            summaryTrend.frame(minWidth: 420)
                            EmptyView()
                        }
                    }
                }
                assetBars(data)
            }
        }
    }
    private var summaryTrend: some View {
        let snapshots = model.displaySnapshots
        let label = strings.t(.networthOverTime)
        let input = SeriesInput(snapshots: snapshots, language: strings.language.rawValue)
        let trend = trendMemo.output(for: input) {
            [InsightChartSeries(id: "netWorth", label: label, points: snapshots.map {
                InsightChartPoint(key: $0.date.description, value: $0.netWorth)
            })]
        }
        return VStack(alignment: .leading, spacing: 4) {
            InsightTimelineChart(
                series: trend,
                currency: currency, settings: settings, title: label,
                areas: true, stackedAreas: false, height: 72,
                customColors: ["netWorth": theme.primary],
                formatPeriod: { VisionFormat.appDate($0, format: settings.dateFormat) }, sparkline: true,
                // A sparkline shows no tooltip. Sharing the history chart's selection made hovering
                // here open that chart's tooltip further down the page.
                selection: .constant(nil), rangeStart: .constant(nil))
            if let first = snapshots.first, let last = snapshots.last {
                HStack {
                    Text(VisionFormat.appDate(first.date.description, format: settings.dateFormat))
                    Spacer()
                    Text(VisionFormat.appDate(last.date.description, format: settings.dateFormat))
                }.font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            }
        }
    }

    private func identity(_ data: OpenAPI.NetWorthResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text(strings.t(.networthTitle))
                    .font(.visionCallout.weight(.medium))
                    .foregroundStyle(theme.secondaryLabel)
                FinancialInspector(shell: shell, source: .worth(model))
            }
            // The same hero figure as Home: `<RollingNumber parts={fmtParts(...)}>` with the small
            // currency symbol and decimals.
            MoneyText(
                amount: data.current.netWorth, currency: currency, settings: settings, signed: false,
                colored: false, rolling: true, display: .largeTitle)
            performance(strings.t(.networthThisMonth), change: data.monthlyChange, percent: data.monthlyChangePercent)
            if let change = model.allTimeChange {
                performance(strings.t(.networthSinceStart), change: change, percent: model.allTimePercent)
            }
            if let stamp = model.priceFreshness {
                Text(
                    stamp.isEmpty
                        ? strings.t(.networthInvestmentPricesNotFetched)
                        : strings.t(
                            .networthInvestmentPricesAsOf, [
                                "date": VisionFormat.appDateTime(
                                    stamp, format: settings.dateFormat, locale: settings.numberFormat.locale)
                            ])
                )
                .font(.visionFootnote).foregroundStyle(theme.tertiaryLabel)
            }
            if !data.unconvertedCurrencies.isEmpty {
                // Balances in a currency without a stored rate are left out (ADR-216).
                Text(strings.t(.accountsTotalIncomplete)).font(.visionFootnote).foregroundStyle(theme.warning)
            }
        }
    }

    private func performance(_ title: String, change: Decimal, percent: Decimal?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.visionCallout.weight(.medium)).foregroundStyle(theme.secondaryLabel)
            FlowLayout(spacing: 6) {
                MoneyText.styled(
                    MoneyText.text(change, currency: currency, settings: settings),
                    decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first, color: tone(change)
                ).monospacedDigit()
                if let percent {
                    Text("(" + signedPercent(percent) + ")").monospacedDigit()
                }
            }.font(.visionCallout).foregroundStyle(tone(change))
        }
        .accessibilityElement(children: .combine)
    }
    private func assetBars(_ data: OpenAPI.NetWorthResponse) -> some View {
        let assets = model.assets ?? 0
        let debt = model.debt ?? 0
        let scale = max(assets, debt, 1)
        return VStack(alignment: .leading, spacing: 16) {
            valueBar("networth.assets", value: assets, scale: scale, color: theme.gain)
            if assets > Decimal.literal("0.005") {
                Text(
                    strings.t(.networthLiquid) + " " + money(data.current.liquid) + " · "
                        + strings.t(.networthInvestments) + " " + money(data.current.investments)
                )
                .font(.visionFootnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
            }
            valueBar("networth.debt", value: debt, scale: scale, color: theme.loss)
        }
    }
    private func valueBar(_ key: String, value: Decimal, scale: Decimal, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(strings.t(key)).foregroundStyle(theme.secondaryLabel)
                Spacer()
                if value <= Decimal.literal("0.005") {
                    Text("—")
                } else {
                    MoneyText(amount: value, currency: currency, settings: settings, signed: false, colored: false)
                }
            }
            .font(.visionFootnote)
            if value > Decimal.literal("0.005") {
                GeometryReader { geometry in
                    Capsule().fill(theme.foreground.opacity(0.06))
                    Capsule().fill(color).frame(
                        width: geometry.size.width
                            * CGFloat(NSDecimalNumber(decimal: min(1, value / scale)).doubleValue))
                }.frame(height: 6).accessibilityHidden(true)
            }
        }
    }
    private func accountRow(_ row: NetWorthAccountRow) -> some View {
        let threshold = Decimal.literal("0.005")
        var details: [String] = []
        if row.accountId == nil {
            details.append(strings.t(.networthByAccountUnassignedHint))
        } else if let type = row.type {
            // An account type the catalog lacks shows the raw type, not the key.
            let key = "accounts.type." + type
            let label = strings.t(key)
            details.append(label == key ? type : label)
        }
        if abs(row.cash) > threshold, abs(row.holdings) > threshold {
            details.append(strings.t(.networthByAccountCash) + " " + money(row.cash))
            details.append(strings.t(.networthByAccountHoldings) + " " + money(row.holdings))
        }
        return insetRow {
            Text(row.label ?? strings.t(.networthByAccountUnassigned))
                .lineLimit(1)
            if !details.isEmpty {
                Text(details.joined(separator: " · "))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .lineLimit(1)
            }
        } trailing: {
            if row.accountId == nil {
                Button(strings.t(.networthByAccountAssign)) { shell.navigate(to: .portfolio(period: .all, fxNeutral: false)) }
                    .buttonStyle(.visionLink)
                    .font(.visionFootnote).padding(.trailing, 12)
            }
            MoneyText(amount: row.total, currency: currency, settings: settings, signed: false, colored: false)
                .foregroundStyle(theme.foreground)
        }
    }

    /// `ListRow` (list.tsx): `min-h-11 py-2.5 gap-3`, a body title over a footnote subtitle, the
    /// trailing slot in body type with tabular digits. Flush with the card's content edge, so the
    /// amounts end where the figures above end (#220).
    private func insetRow<Title: View, Trailing: View>(
        @ViewBuilder title: () -> Title, @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) { title() }
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) { trailing() }
                .monospacedDigit()
                .foregroundStyle(theme.secondaryLabel)
        }
        .font(.visionBody)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }
    @ViewBuilder private func accounts(_ data: OpenAPI.NetWorthResponse) -> some View {
        AdminCard(padding: VisionPageLayout.padding) {
            Text(strings.t(.networthByAccountTitle)).font(Font.visionTitle3)
            Text(strings.t(.networthByAccountDescription)).foregroundStyle(theme.secondaryLabel)
            if let rows = model.accountRows, let total = model.accountsTotal {
                let difference = NetWorthAccountRow.cents(total - data.current.netWorth)
                let withinRounding = NetWorthAccountRow.withinRounding(difference: difference, rowCount: rows.count)
                // `divide-border/50` hairlines inside the card, the displayed total last. No nested
                // surface: its inset pushed the amounts in from the card's edge (#220).
                VStack(spacing: 0) {
                    Rectangle().fill(theme.border.opacity(0.5)).frame(height: 1)
                    if rows.isEmpty {
                        insetRow { Text(strings.t(.networthByAccountNone)) } trailing: { EmptyView() }
                        Rectangle().fill(theme.border.opacity(0.5)).frame(height: 1)
                    }
                    ForEach(rows) { row in
                        accountRow(row)
                        Rectangle().fill(theme.border.opacity(0.5)).frame(height: 1)
                    }
                    insetRow {
                        Text(strings.t(.networthByAccountDisplayedTotal)).fontWeight(.medium)
                        Text(NetWorthAccountRow.comparison(
                            difference: difference, currency: currency, settings: settings, strings: strings))
                        .font(.visionFootnote.weight(withinRounding ? .regular : .medium))
                        .foregroundStyle(withinRounding ? theme.secondaryLabel : theme.warning)
                    } trailing: {
                        MoneyText(amount: total, currency: currency, settings: settings, signed: false, colored: false)
                            .fontWeight(.medium)
                            .foregroundStyle(theme.foreground)
                    }
                }
                if !withinRounding {
                    Text(strings.t(.networthByAccountDifferenceHint)).font(.visionFootnote).foregroundStyle(
                        theme.secondaryLabel)
                }
            } else if model.accountsError != nil {
                Text(strings.t(.networthByAccountUnavailable)).foregroundStyle(theme.warning)
            } else {
                ProgressView()
            }
        }
    }
    private var chartHeading: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(strings.t(.networthOverTime)).font(Font.visionTitle3)
            Text(strings.t(.networthChartDesc)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    private var periodControl: some View {
        VisionSegmentedControl(
            selection: Binding(
                get: { model.period },
                set: { value in
                    model.period = value
                    model.selection = nil
                    model.rangeStart = nil
                    shell.replace(with: .netWorth(period: value))
                }),
            values: NetWorthPeriod.allCases, title: { strings.t(.performancePeriod, of: $0.rawValue) },
            size: .sm, compact: true
        )
        .fixedSize()
        .accessibilityLabel(strings.t(.networthOverTime))
    }
    private var chart: some View {
        AdminCard(padding: VisionPageLayout.padding) {
            // Side by side while the title keeps 240 pt; narrower, the range control moves under
            // it instead of squeezing the title to a word per line (#17).
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top) {
                    chartHeading.frame(minWidth: 240, alignment: .leading)
                    Spacer()
                    periodControl
                }
                VStack(alignment: .leading, spacing: 12) {
                    chartHeading
                    periodControl
                }
            }
            let series = series
            // The hovered point is read in a scope of its own: a hover keeps the page and its table.
            ObservationScope {
                InsightTimelineChart(
                    series: series, currency: currency, settings: settings, title: strings.t(.networthOverTime),
                    areas: true, stackedAreas: false, rangeComparison: true, height: 380,
                    customColors: [
                        "netWorth": theme.primary, "liquid": Color(token: theme.palette.chart2),
                        "investments": Color(token: theme.palette.chart4), "liabilities": theme.loss,
                    ],
                    areaSeries: ["netWorth"], primary: "netWorth",
                    formatPeriod: { VisionFormat.appDate($0, format: settings.dateFormat) }, formatTick: tick,
                    legend: .bottomLeading, legendOrder: ["netWorth", "liquid", "investments", "liabilities"],
                    yAxis: .full,
                    selection: Binding(get: { model.selection }, set: { model.selection = $0 }),
                    rangeStart: Binding(get: { model.rangeStart }, set: { model.rangeStart = $0 }))
            }
        }
    }
    private var series: [InsightChartSeries] {
        let display = model.displaySnapshots
        let input = SeriesInput(snapshots: display, language: strings.language.rawValue)
        return seriesMemo.output(for: input) { makeSeries(display) }
    }
    private func makeSeries(_ display: [OpenAPI.NetWorthSnapshot]) -> [InsightChartSeries] {
        NetWorthColumn.series(display).map { column in
            InsightChartSeries(
                id: column.rawValue, label: strings.t(column.seriesLabelKey),
                points: display.map { snapshot in
                    InsightChartPoint(
                        key: snapshot.date.description, value: column.amount(snapshot) ?? snapshot.netWorth)
                })
        }
    }
    private var table: some View {
        VStack(alignment: .leading, spacing: 8) {
            // `VirtualDataTable` is always a `Card` on the web.
            AdminCard(padding: 0) {
                LocalDataTable(
                    title: strings.t(.networthDailyBreakdown), subtitle: "", columns: columns, rows: model.tableRows,
                    totalCount: model.tableSnapshots.count,
                    query: Binding(get: { model.tableQuery }, set: { model.tableQuery = $0 }),
                    filterValues: model.tableFilterValues, strings: strings, savesWidthsAs: "netWorth",
                    serverTotal: model.tableTotal, isFetchingMore: model.isFetchingMore, hasMore: model.hasMore
                ) {
                    Text(strings.t(model.tableQuery.isNarrowed ? "table.noFilterResults" : "table.noData"))
                }.rowAppeared { id in
                    if model.tableRows.suffix(5).contains(where: { $0.id == id }) { EventTask.start { await model.loadMore() } }
                }
                // `VirtualDataTable maxHeight={520}`: the rows scroll under the fixed header.
                .bodyMaxHeight(520)
                .selectableRows { row, key in row.rawValue(key) }
                .onChange(of: TableValueDisplay(settings), initial: true) { _, display in model.tableDisplay = display }
            }
            if let error = model.tableError {
                Text(error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) {
                    EventTask.start {
                        if model.tableSnapshots.isEmpty { await reload(force: true) } else { await model.loadMore() }
                    }
                }
                .buttonStyle(.visionOutline)
            }
        }
    }
    private var columns: [LocalDataColumn<NetWorthTableRow>] {
        model.tableColumns.map { column in
            LocalDataColumn(
                key: column.rawValue, title: strings.t(column.titleKey), width: 170,
                minWidth: 100, flexible: column.isLeading, alignment: column.isLeading ? .leading : .trailing
            ) { row in
                if column == .date {
                    Text(VisionFormat.appDate(row.snapshot.date, format: settings.dateFormat))
                } else if case .number(let value) = row.rawValue(column) {
                    if column == .change {
                        // Zero is no change: neutral, as in the headline (it was gain-coloured here).
                        Text(MoneyText.text(value, currency: currency, settings: settings)).monospacedDigit()
                            .foregroundStyle(MoneyTone(value).color(theme, neutral: theme.secondaryLabel))
                    } else {
                        MoneyText(
                            amount: value, currency: currency, settings: settings, signed: false, colored: false
                        ).fontWeight(column == .netWorth ? .bold : .regular)
                    }
                } else {
                    Text("—")
                }
            }
        }
    }
    private func stat(_ key: String, value: String, symbol: String) -> some View {
        AdminCard(padding: 20) {
            HStack {
                Text(strings.t(key)).fontWeight(.medium).foregroundStyle(theme.secondaryLabel)
                Spacer()
                Image(systemName: symbol).foregroundStyle(theme.tertiaryLabel).accessibilityHidden(true)
            }
            RollingNumber(value: value, decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first)
                .font(Font.visionTitle1)
        }
    }
    private func signedPercent(_ value: Decimal) -> String {
        (VisionFormat.displayValue(value, fractionDigits: 1) > 0 ? "+" : "")
            + VisionFormat.percent(value, locale: settings.numberFormat.locale)
    }
    private func tick(_ day: String) -> String {
        let parser = FormatterCache.shared("netWorth.day") {
            () -> DateFormatter in
            let made = DateFormatter()
            made.locale = Locale(identifier: "en_US_POSIX")
            made.calendar = Calendar(identifier: .gregorian)
            made.dateFormat = "yyyy-MM-dd"
            return made
        }
        guard let date = parser.date(from: day) else { return day }
        let locale = LanguageLocale.locale(shell.strings.language)
        let format = [.month, .quarter, .halfYear].contains(model.period) ? "d MMM" : "MMM yy"
        let formatter = FormatterCache.shared("netWorth.tick|\(locale.identifier)|\(format)") {
            () -> DateFormatter in
            let made = DateFormatter()
            made.locale = locale
            made.dateFormat = format
            return made
        }
        return formatter.string(from: date)
    }
    private func money(_ amount: Decimal) -> String {
        MoneyText.text(amount, currency: currency, settings: settings, signed: false)
    }
    private func tone(_ value: Decimal) -> Color {
        let displayed = VisionFormat.displayValue(value, fractionDigits: settings.showDecimalPlaces)
        return displayed == 0 ? theme.secondaryLabel : displayed > 0 ? theme.gain : theme.loss
    }
    /// The period the destination carries.
    private var requestedPeriod: NetWorthPeriod {
        guard case .netWorth(let period) = shell.destination else { return .year }
        return period
    }
    private func reload(force: Bool = false) async {
        await model.load(
            currency: currency, pageSize: settings.defaultPageSize, period: requestedPeriod, force: force)
    }
}
