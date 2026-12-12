public import SwiftUI
public import VisionNativeCore

public struct NetWorthView: View {
    let model: NetWorthModel
    let shell: NativeShellModel
    @State private var connectivity = PortfolioConnectivity()
    /// The chart's lines, rebuilt only when the displayed snapshots or the language change: a
    /// daily history is thousands of snapshots, and the screen body runs on every selection.
    @State private var seriesMemo = ChartDerivedMemo<SeriesInput, [InsightChartSeries]>()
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
                    ProgressView().frame(maxWidth: .infinity).padding(60)
                } else if let error = model.error {
                    AdminCard {
                        Text(strings.t(.networthUnableToLoad)).font(.headline)
                        Text(error).foregroundStyle(theme.destructive)
                        Button(strings.t(.commonRetry)) { Task { await reload(force: true) } }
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
                if let error = model.pricesError { Text(error).font(.callout).foregroundStyle(theme.destructive) }
            }.padding(VisionPageLayout.padding).frame(maxWidth: .infinity, alignment: .leading)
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
        guard let notice = model.notice, notice.key == "portfolio.refreshedPrices",
            let result = model.priceRefreshResult, result.staleCount > 0
        else { return model.notice }
        return ScreenNotice(
            id: notice.id, kind: notice.kind, key: notice.key, variables: notice.variables,
            detail: strings.t(
                "portfolio.refreshedPricesStale", ["n": String(result.staleCount), "total": String(result.total ?? 0)]))
    }
    private var refreshButton: some View {
        Button {
            Task { await model.refreshPrices() }
        } label: {
            if model.isRefreshingPrices { ProgressView().controlSize(.small) }
            Label(strings.t(.portfolioRefreshPrices), systemImage: "arrow.clockwise")
        }.buttonStyle(.visionOutline).disabled(!model.isOnline || model.isRefreshingPrices)
            .visionTooltip(model.isOnline ? strings.t(.portfolioRefreshPrices) : strings.t(.portfolioRefreshPricesOffline))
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
                identity(data)
                assetBars(data)
            }
        }
    }
    private func identity(_ data: OpenAPI.NetWorthResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(strings.t(.networthTitle).uppercased())
                .font(.caption2.weight(.medium)).tracking(1.3)
                .foregroundStyle(Color(token: theme.palette.mutedForeground).opacity(0.8))
            // The same hero figure as Home: `<RollingNumber parts={fmtParts(...)}>` with the small
            // currency symbol and decimals.
            MoneyText(
                amount: data.current.netWorth, currency: currency, settings: settings, signed: false,
                colored: false, rolling: true
            ).font(.visionLargeTitle)
            HStack {
                MoneyText.styled(
                    MoneyText.text(data.monthlyChange, currency: currency, settings: settings),
                    decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first, color: tone(data.monthlyChange)
                ).monospacedDigit()
                    .foregroundStyle(tone(data.monthlyChange))
                Text("(" + signedPercent(data.monthlyChangePercent) + ")")
                    .foregroundStyle(tone(data.monthlyChange))
                Text(strings.t(.networthThisMonth)).foregroundStyle(theme.secondaryLabel)
            }.font(.callout)
            if let stamp = model.priceFreshness {
                Text(
                    stamp.isEmpty
                        ? strings.t(.networthInvestmentPricesNotFetched)
                        : strings.t(
                            "networth.investmentPricesAsOf",
                            [
                                "date": VisionFormat.appDateTime(
                                    stamp, format: settings.dateFormat, locale: settings.numberFormat.locale)
                            ])
                )
                .font(.footnote).foregroundStyle(theme.tertiaryLabel)
            }
            if !data.unconvertedCurrencies.isEmpty {
                // Balances in a currency without a stored rate are left out (ADR-216).
                Text(strings.t(.accountsTotalIncomplete)).font(.footnote).foregroundStyle(theme.warning)
            }
            Text(strings.t(.networthSinceStart)).font(.caption.weight(.medium)).foregroundStyle(theme.tertiaryLabel)
                .padding(.top, 8)
            if let change = model.allTimeChange {
                HStack {
                    Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                    MoneyText.styled(
                        MoneyText.text(change, currency: currency, settings: settings),
                        decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first, color: tone(change)
                    ).monospacedDigit()
                        .foregroundStyle(tone(change))
                    if let percent = model.allTimePercent {
                        Text("(" + signedPercent(percent) + ")").font(.footnote)
                    }
                }.font(.headline).foregroundStyle(tone(change))
            }
        }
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
                .font(.caption).foregroundStyle(theme.tertiaryLabel)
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
            .font(.footnote)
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
                    .font(.footnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .lineLimit(1)
            }
        } trailing: {
            if row.accountId == nil {
                Button(strings.t(.networthByAccountAssign)) { shell.navigate(to: .portfolio(period: .all, fxNeutral: false)) }
                    .buttonStyle(.visionLink)
                    .font(.footnote)
            }
            MoneyText(amount: row.total, currency: currency, settings: settings, signed: false, colored: false)
                .foregroundStyle(theme.foreground)
        }
    }

    /// `ListRow` (list.tsx): `min-h-11 px-4 py-2.5 gap-3`, a body title over a footnote
    /// subtitle, the trailing slot in body type with tabular digits.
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
        .font(.body)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }
    @ViewBuilder private func accounts(_ data: OpenAPI.NetWorthResponse) -> some View {
        AdminCard(padding: VisionPageLayout.padding) {
            Text(strings.t(.networthByAccountTitle)).font(Font.visionTitle3)
            Text(strings.t(.networthByAccountDescription)).foregroundStyle(theme.secondaryLabel)
            if let rows = model.accountRows, let total = model.accountsTotal {
                let difference = NetWorthAccountRow.cents(total - data.current.netWorth)
                let matches = abs(difference) < Decimal.literal("0.005")
                // `<List>`: one `rounded-card` surface (`bg-card/70`, `border-border/60`) with
                // `divide-border/50` hairlines; the displayed total is its last row.
                VStack(spacing: 0) {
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
                        Text(
                            matches
                                ? strings.t(.networthByAccountMatches)
                                : strings.t(difference > 0 ? "networth.byAccount.above" : "networth.byAccount.below")
                                    + " " + money(abs(difference))
                        )
                        .font(.footnote.weight(matches ? .regular : .medium))
                        .foregroundStyle(matches ? theme.secondaryLabel : theme.warning)
                    } trailing: {
                        MoneyText(amount: total, currency: currency, settings: settings, signed: false, colored: false)
                            .fontWeight(.medium)
                            .foregroundStyle(theme.foreground)
                    }
                    .background(theme.foreground.opacity(0.02))
                }
                .background(theme.card.opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                        .strokeBorder(theme.border.opacity(0.6), lineWidth: 1))
                if abs(difference) >= Decimal.literal("0.005") {
                    Text(strings.t(.networthByAccountDifferenceHint)).font(.footnote).foregroundStyle(
                        theme.secondaryLabel)
                }
            } else if model.accountsError != nil {
                Text(strings.t(.networthByAccountUnavailable)).foregroundStyle(theme.warning)
            } else {
                ProgressView()
            }
        }
    }
    private var chart: some View {
        AdminCard(padding: VisionPageLayout.padding) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings.t(.networthOverTime)).font(Font.visionTitle3)
                    Text(strings.t(.networthChartDesc)).font(.callout).foregroundStyle(theme.secondaryLabel)
                }
                Spacer()
                VisionSegmentedControl(
                    selection: Binding(
                        get: { model.period },
                        set: { value in
                            model.period = value
                            model.selection = nil
                            model.rangeStart = nil
                            shell.replace(with: .netWorth(period: value))
                        }),
                    values: NetWorthPeriod.allCases, title: { strings.t("performance.period." + $0.rawValue) },
                    size: .sm, compact: true
                )
                .fixedSize()
                .accessibilityLabel(strings.t(.networthOverTime))
            }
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
                    filterValues: model.tableFilterValues, strings: strings, serverTotal: model.tableTotal,
                    isFetchingMore: model.isFetchingMore, hasMore: model.hasMore
                ) {
                    Text(strings.t(model.tableQuery.isNarrowed ? "table.noFilterResults" : "table.noData"))
                }.rowAppeared { id in
                    if model.tableRows.suffix(5).contains(where: { $0.id == id }) { Task { await model.loadMore() } }
                }
                // `VirtualDataTable maxHeight={520}`: the rows scroll under the fixed header.
                .bodyMaxHeight(520)
            }
            if let error = model.tableError {
                Text(error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) {
                    Task {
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
        (value > 0 ? "+" : "") + VisionFormat.percent(value, locale: settings.numberFormat.locale)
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
        abs(value) <= Decimal.literal("0.005") ? theme.secondaryLabel : value > 0 ? theme.gain : theme.loss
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
