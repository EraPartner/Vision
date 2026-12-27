import AppKit
public import SwiftUI
public import VisionNativeCore

public struct StatisticsView: View, Sendable {
    let screens: StatisticsScreens
    let shell: NativeShellModel
    @State private var customize = false
    /// Whether the window reaches `lg`. Assumed until measured.
    @State private var windowIsLarge = true
    /// Whether the window has room for the full tab bar.
    @State private var fitsFullTabs = true
    @State private var pivotWidth: CGFloat = 0
    private let printSection: NativeStatisticsPrintSection?
    @Environment(\.visionTheme) private var theme
    @Environment(\.nativePrintPageWidth) private var printPageWidth

    public init(screens: StatisticsScreens, shell: NativeShellModel) {
        self.screens = screens
        self.shell = shell
        printSection = nil
    }
    init(screens: StatisticsScreens, shell: NativeShellModel, printSection: NativeStatisticsPrintSection) {
        self.screens = screens
        self.shell = shell
        self.printSection = printSection
    }
    private var model: StatisticsModel { screens.model }
    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var currency: CurrencyCode { LedgerCurrency.display(settings) }
    private var languageLocale: Locale { LanguageLocale.locale(strings.language) }
    private func periodLabel(_ period: String) -> String {
        StatisticsPeriodFormat.label(period, locale: languageLocale)
    }
    private func periodShort(_ period: String) -> String {
        StatisticsPeriodFormat.short(period, locale: languageLocale)
    }

    private var includesPivot: Bool {
        guard let printSection else { return true }
        if case .pivotTable = printSection { return true }
        return false
    }
    private var displayedPivotPeriods: [String] {
        guard case .pivotTable(let page) = printSection else { return model.pivotPeriods }
        return Array(model.pivotPeriods.dropFirst(page * 4).prefix(4))
    }
    private var pivotLabelWidth: CGFloat {
        guard isPrinting else { return 220 }
        return min(120, max(0, (printPageWidth ?? 544) - 32) * 0.25)
    }
    /// The narrowest a value column may get: the widest amount the table shows, at the 0.8
    /// scale it may shrink to, plus the `px-3` padding (84 pt cut `-1.234.567,12 €`). The
    /// table scrolls sideways when the columns no longer fit.
    private var pivotAmountFloor: CGFloat {
        var values = Array(model.pivotColumnTotals.values) + [model.pivotGrandTotal]
        for group in model.pivotGroups {
            values.append(contentsOf: group.values.values)
            values.append(group.total)
        }
        let extremes = [values.min(), values.max()].compactMap { $0 }.map(money)
        return StatisticsPivotMetrics.columnFloor(amounts: extremes)
    }
    private var pivotColumnWidth: CGFloat {
        // The table fills the card (`w-full`, `min-w-[800px]`) and its auto-layout columns are as
        // narrow as a `px-3` amount, so twelve months and the total fit a wide card. A 110 pt floor
        // pushed the last months past the card's edge: the table opened scrolled to the left, so
        // it seemed to end two months early. Amounts scale down to 0.8 before they would clip.
        guard isPrinting else {
            let shared = (pivotWidth - pivotLabelWidth) / CGFloat(displayedPivotPeriods.count + 1)
            return max(pivotAmountFloor, shared.isFinite ? shared : 0)
        }
        let available = max(0, (printPageWidth ?? 544) - 32 - pivotLabelWidth)
        return min(72, available / CGFloat(displayedPivotPeriods.count + 1))
    }
    private var isPrinting: Bool { printSection != nil }
    /// Tailwind `lg:`: two-column grids (never in a print report, which has its own pages).
    private var isLarge: Bool { !isPrinting && windowIsLarge }
    private func includes(_ section: NativeStatisticsPrintSection) -> Bool {
        printSection == nil || printSection == section
    }
    public var body: some View {
        if let printSection {
            printContent(printSection)
        } else {
            liveContent
        }
    }
    private var liveContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                VisionPageHeader(
                    title: strings.t(.statsPageTitle), subtitle: strings.t(.statsPageSubtitle), symbol: "chart.bar"
                ) {
                    VisionSegmentedControl(
                        selection: Binding(
                            get: { model.window },
                            set: { value in
                                shell.replace(with: .statistics(tab: model.tab, window: value))
                            }),
                        options: [
                            VisionSegmentOption(
                                value: StatisticsWindow.rolling24, title: strings.t(.statsPageWindowRolling24)),
                            VisionSegmentOption(
                                value: StatisticsWindow.all, title: strings.t(.statsPageWindowAllTime)),
                        ]
                    ).accessibilityLabel(strings.t(.statsPageWindowLabel))
                    Menu {
                        if model.hasData {
                            Button(strings.t(.statsPageMenuExportPdf)) { shell.openStatisticsReport() }
                        }
                        Button(strings.t(.statsPageMenuCustomize)) { customize = true }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .visionMoreActionsMenu()
                    .accessibilityLabel(strings.t(.statsPageMenuLabel))
                }
                if model.isLoading {
                    PageCardsSkeleton(loadingLabel: strings.t(.commonLoading))
                } else if let error = model.error, !model.hasData {
                    Text(strings.t(.statsPageError, ["msg": error])).foregroundStyle(theme.destructive)
                    Button(strings.t(.commonRetry)) { Task { await reload(force: true) } }
                        .buttonStyle(.visionOutline)
                } else if !model.hasData {
                    Text(strings.t(.statsPageNoDataTitle)).font(.title2)
                    Text(strings.t(.statsPageNoDataDesc)).foregroundStyle(theme.secondaryLabel)
                    Button(strings.t(.statsPageImportBtn)) { shell.navigate(to: .importExport) }.buttonStyle(.visionPrimary)
                } else {
                    // The monthly summary covers every transaction of the window (ADR-216).
                    if let unconverted = model.unfiltered?.monthly.unconvertedCount, unconverted > 0 {
                        Text(strings.tc("common.fxUnavailableTransactions", unconverted))
                            .font(.visionFootnote).foregroundStyle(theme.warning)
                    }
                    // `<Tabs className="space-y-4">`: the tab bar sits 16 pt above its content.
                    LazyVStack(alignment: .leading, spacing: 16) {
                        VisionSegmentedControl(
                            selection: Binding(
                                get: { model.tab },
                                set: { value in
                                    model.selectTab(value)
                                    shell.replace(with: .statistics(tab: value, window: model.window))
                                }),
                            values: StatisticsTab.allCases, title: { strings.t($0.labelKey) }, compact: !fitsFullTabs
                        ).accessibilityLabel(strings.t(.statsPageTitle))
                        VisionListDivider()
                        content
                    }
                }
            }.visionPageContent()
        }
        .insightsWindowIsLarge($windowIsLarge)
        .insightsWindowIsLarge($fitsFullTabs, from: 1000)
        .task(id: DestinationURL.encode(shell.destination) + currency.rawValue + String(shell.settingsRevision)) {
            await reload()
        }
        // Saved-chart notices go to the shell's notice host, like the screens it wires itself.
        .onDisappear {
            model.printLocalState = .init()
            screens.saved.printLocalState = .init()
        }
        .visionDialog(
            isPresented: $customize, metrics: PortfolioWidgetsSheet.metrics,
            accessibilityTitle: strings.t(.widgetsTitle)
        ) { StatisticsWidgetsSheet(model: model, strings: strings) }
        // Presented from the screen, not the tab: the overlay takes the size of the view it modifies.
        .visionDialog(
            isPresented: Binding(get: { screens.saved.draft != nil }, set: { if !$0 { screens.saved.close() } }),
            metrics: SavedChartsModel.builderMetrics
        ) {
            if let snapshot = model.filtered {
                CustomChartBuilderSheet(model: screens.saved, snapshot: snapshot, settings: settings, strings: strings)
            }
        }
        .onChange(of: model.recipientQuery) { _, _ in model.recipientVisibleCount = settings.defaultPageSize }
        .onChange(of: TableValueDisplay(settings), initial: true) { _, display in model.tableDisplay = display }
    }

    @ViewBuilder private var content: some View {
        switch model.tab {
        case .overview: overview
        case .categories: categories
        case .recipients:
            // Sections that read no page `@State` read the model in their own scope.
            if model.isVisible("topRecipients") { ObservationScope { recipients } }
        case .yearly: ObservationScope { yearly }
        case .flow: ObservationScope { flow }
        case .custom:
            if let snapshot = model.filtered {
                SavedChartsView(
                    model: screens.saved, snapshot: snapshot, settings: settings, strings: strings, isLarge: isLarge)
            }
        }
    }
    /// The tab and window the destination carries.
    private var requested: (StatisticsTab, StatisticsWindow) {
        guard case .statistics(let tab, let window) = shell.destination else { return (.overview, .all) }
        return (tab, window)
    }
    private func reload(force: Bool = false) async {
        let (tab, window) = requested
        async let stats: Void = model.appear(settings: settings, tab: tab, window: window, force: force)
        async let digest: Void = screens.digest.load(force: force)
        _ = await (stats, digest)
    }
    private func money(_ value: Decimal) -> String {
        MoneyText.text(value, currency: currency, settings: settings, signed: false)
    }
    /// Overview charts use a month identifier rather than an index because exclusions
    /// can remove different months from each series.
    private func selection(for key: String) -> Binding<String?> {
        // lint:allow string-literal-compare the page's own chart ids
        let selectionKey = key == "netTrend" || key == "rhythm" ? "monthly" : key
        let point = model.points[selectionKey]
        if isPrinting { return .constant(point.selection) }
        return Binding(get: { point.selection }, set: { point.selection = $0 })
    }
    private func rangeStart(for key: String) -> Binding<String?> {
        let point = model.points[key]
        if isPrinting { return .constant(point.rangeStart) }
        return Binding(get: { point.rangeStart }, set: { point.rangeStart = $0 })
    }

    private func chart(
        _ series: [InsightChartSeries], key: String, bars: Bool = false, areas: Bool = false,
        rangeComparison: Bool = false, legend: ChartLegendPlacement? = nil, colors: [String: Color] = [:],
        periodLabels: [String: String] = [:]
    ) -> some View {
        // The hovered point is read in a scope of its own: a hover keeps the page and the series.
        ObservationScope {
            InsightTimelineChart(
                series: series, currency: currency, settings: settings, title: strings.t(.statsPageTitle),
                bars: bars, areas: areas, stackedAreas: false, rangeComparison: rangeComparison,
                customColors: colors,
                formatPeriod: periodLabels.isEmpty ? nil : { periodLabels[$0] ?? $0 },
                formatTick: periodLabels.isEmpty ? nil : { periodLabels[$0] == nil ? $0 : $0 + "*" },
                legend: legend,
                selection: selection(for: key), rangeStart: rangeStart(for: key))
        }
    }
    /// Lazy on screen so the cards below the fold are built on scroll; a printed page lays out
    /// every card eagerly, since nothing scrolls to them.
    @ViewBuilder private var overview: some View {
        if isPrinting {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) { overviewCards }
        } else {
            LazyVStack(alignment: .leading, spacing: VisionPageLayout.spacing) { overviewCards }
        }
    }
    @ViewBuilder private var overviewCards: some View {
        if includes(.rhythm), model.isVisible("summaryCards"), let snapshot = model.filtered {
            ObservationScope { rhythm(snapshot) }
        }
        if includes(.digest) {
            StatisticsDigestView(
                model: screens.digest, settings: settings, strings: strings, isPrinting: isPrinting)
        }
        if includes(.monthly), model.isVisible("monthly") {
            ObservationScope { monthlyCard }
        }
        if includes(.netTrend), model.isVisible("netTrend") {
            ObservationScope { netTrendCard }
        }
    }
    private var monthlyCard: some View {
        cardWithControls(
            "statsPage.chart.monthlyTitle", subtitle: strings.t(.statsPageChartMonthlyDesc),
            graph: "monthly"
        ) {
            if !isPrinting {
                // MonthlyChart's `<Toggle size="sm">`, at the right of the header.
                InsightsLabelToggle(
                    title: strings.t(.statsPageToggleRollingAvg, ["n": "3"]),
                    isOn: Binding(
                        get: { model.rollingAverage }, set: { model.rollingAverage = $0 }))
            }
        } content: {
            chart(
                monthlySeries(model.data(for: "monthly"), average: model.rollingAverage),
                key: "monthly", bars: true)
        }
    }
    private var netTrendCard: some View {
        card(
            "statsPage.chart.netTitle", subtitle: strings.t(.statsPageChartNetDesc), graph: "netTrend"
        ) {
            chart(
                [
                    InsightChartSeries(
                        id: "net", label: strings.t(.statsPageNet),
                        points: (model.data(for: "netTrend")?.monthly.orderedMonths ?? []).map {
                            InsightChartPoint(key: $0.id, value: $0.total_income - abs($0.total_spending))
                        })
                ], key: "netTrend", areas: true)
        }
    }
    private func rhythm(_ snapshot: StatisticsSnapshot) -> some View {
        StatisticsRhythmCard(
            snapshot: snapshot, currentPeriod: model.currentPeriod, currency: currency, settings: settings,
            strings: strings, isPrinting: isPrinting,
            selection: selection(for: "rhythm"), periodLabel: periodLabel,
            openMonth: { month in
                shell.navigate(to: InsightsRoutes.drill(month: month, label: periodLabel(month.id)))
            })
    }
    private func monthlySeries(_ snapshot: StatisticsSnapshot?, average: Bool) -> [InsightChartSeries] {
        let months = snapshot?.monthly.orderedMonths ?? []
        let income = months.map { InsightChartPoint(key: $0.id, value: $0.total_income) }
        let spending = months.map { InsightChartPoint(key: $0.id, value: abs($0.total_spending)) }
        var series = [
            InsightChartSeries(id: "income", label: strings.t(.statsPageIncome), points: income),
            InsightChartSeries(id: "spending", label: strings.t(.statsPageSpending), points: spending),
        ]
        if average {
            let mean: ([InsightChartPoint]) -> [InsightChartPoint] = { points in
                points.indices.filter { $0 >= 2 }.map { index in
                    InsightChartPoint(
                        key: points[index].key, value: points[(index - 2)...index].reduce(0) { $0 + $1.value } / 3)
                }
            }
            series += [
                InsightChartSeries(
                    id: "incomeAvg", label: strings.t(.statsPageIncomeAvg, ["n": "3"]), points: mean(income),
                    dashed: true),
                InsightChartSeries(
                    id: "spendingAvg", label: strings.t(.statsPageSpendingAvg, ["n": "3"]), points: mean(spending),
                    dashed: true),
            ]
        }
        return series
    }

    /// CategoriesTab: the donut and the trend chart side by side from `lg`, the pivot below.
    private var categories: some View {
        let ring = categoryPieRows
        let trends = categoryTrendRows
        let slots = CategoryColorSlots.chartSlots(ring: ring, trends: trends)
        let palette = CategoryColorSlots.listPalette(
            ring: model.isVisible("categoryPie") ? ring : [],
            trends: model.isVisible("categoryTrend") ? trends : [], slots: slots)
        return VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
            if isLarge {
                InsightsColumns(weights: [1, 1], stretch: true) {
                    categoryCards(ring: ring, trends: trends, slots: slots)
                }
            } else {
                VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                    categoryCards(ring: ring, trends: trends, slots: slots)
                }
            }
            if includesPivot, model.isVisible("pivotTable") { pivot }
        }
        .onChange(of: palette, initial: true) { _, value in
            if !isPrinting { model.categoryListPalette = value }
        }
    }
    @ViewBuilder private func categoryCards(
        ring: [StatisticsCategory], trends: [StatisticsCategory], slots: [String: CategoryColorSlots.Slot]
    ) -> some View {
        if includes(.categoryPie), model.isVisible("categoryPie") { categoryPieCard(rows: ring, slots: slots) }
        if includes(.categoryTrend), model.isVisible("categoryTrend") { categoryTrendCard(rows: trends, slots: slots) }
    }
    private func categoryPieCard(rows: [StatisticsCategory], slots: [String: CategoryColorSlots.Slot]) -> some View {
        cardWithControls(
            "statsPage.chart.categoryPieTitle", subtitle: strings.t(.statsPageChartCategoryPieDesc),
            graph: "categoryPie", fillsHeight: true
        ) {
            if !isPrinting {
                yearPicker(Binding(get: { model.categoryYear }, set: { model.categoryYear = $0 }))
            }
        } content: {
            if isPrinting {
                HStack {
                    Spacer()
                    yearPicker(Binding(get: { model.categoryYear }, set: { model.categoryYear = $0 }))
                }
            }
            StatisticsCategoryDonut(
                rows: rows, slots: slots,
                settings: settings, currency: currency, strings: strings,
                // Read only for a print, as in `flowChart`.
                initialSelection: isPrinting ? model.points["categoryPie"].selection : nil,
                onSelectionChange: { if !isPrinting { model.points["categoryPie"].selection = $0 } })
        }
    }
    private func categoryTrendCard(rows: [StatisticsCategory], slots: [String: CategoryColorSlots.Slot]) -> some View {
        card(
            "statsPage.chart.categoryTrendTitle", subtitle: strings.t(.statsPageChartCategoryTrendDesc),
            graph: "categoryTrend", fillsHeight: true
        ) {
            let snapshot = model.data(for: "categoryTrend")
            chart(
                rows.map { row in
                    InsightChartSeries(
                        id: row.id, label: CategoryPathText.title(row.name, ids: row.categoryIds, strings: strings),
                        points: (snapshot?.periods ?? []).map {
                            InsightChartPoint(key: $0, value: row.values[$0] ?? 0)
                        })
                }, key: "categoryTrend", legend: .bottomLeading,
                colors: slots.mapValues { StatisticsCategoryDonut.color($0, theme: theme) })
        }
    }
    /// The donut's slices: the ten largest expense categories of the chosen year.
    private var categoryPieRows: [StatisticsCategory] {
        let snapshot = model.data(for: "categoryPie")
        let periods = snapshot?.periods.filter { period in
            model.categoryYear.map { year in period.hasPrefix(String(year) + "-") } ?? true
        }
        return Array(
            (snapshot?.categories(metric: .expense, periods: periods.map(Set.init)) ?? []).filter {
                $0.total > 0
            }.prefix(10))
    }
    private var categoryTrendRows: [StatisticsCategory] {
        let snapshot = model.data(for: "categoryTrend")
        return Array((snapshot?.categories(metric: .expense) ?? []).filter { $0.total > 0 }.prefix(5))
    }

    /// CategoryPivotTable: the metric and year selects, Collapse all and the exclusion toggle in
    /// the header; a pager above the table; group rows tinted, empty cells as a dash.
    private var pivot: some View {
        cardWithControls(
            "statsPage.pivotTitle", subtitle: strings.t(.statsPagePivotDesc), graph: "pivotTable"
        ) {
        } content: {
            if !isPrinting {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { pivotControls }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) { pivotControls }
                }
            }
            pivotBody
        }
    }
    @ViewBuilder private var pivotControls: some View {
        VisionSelect(
            selection: Binding(get: { model.categoryMetric }, set: { model.categoryMetric = $0 }),
            options: StatisticsMetric.allCases.map {
                VisionSelectOption(value: $0, title: strings.t("statsPage.pivot.metric.\($0.rawValue)"))
            }, accessibilityLabel: strings.t(.statsPagePivotMetric)
        ).fixedSize(horizontal: true, vertical: false).frame(minWidth: 170, alignment: .leading)
        yearPicker(Binding(get: { model.pivotYear }, set: { model.pivotYear = $0 }), width: 140)
        if !model.pivotExpandableGroupIds.isEmpty {
            Button(
                strings.t(model.pivotAllCollapsed ? "statsPage.pivot.expandAll" : "statsPage.pivot.collapseAll")
            ) { model.toggleAllGroups() }
            .buttonStyle(.vision(.outline, size: .sm))
        }
    }
    private var pivotRangeText: String {
        displayedPivotPeriods.first.map { first in
            periodShort(first) + " \u{2013} " + periodShort(displayedPivotPeriods.last ?? first)
        } ?? "\u{2014}"
    }
    @ViewBuilder private var pivotBody: some View {
        if isPrinting {
            Text(
                strings.t("statsPage.pivot.metric.\(model.categoryMetric.rawValue)") + " \u{00B7} "
                    + (model.pivotYear.map(String.init) ?? strings.t(.statsPageAllYears)))
            Text(pivotRangeText).font(.visionCaption)
            printPivotGrid
        } else {
            if model.pivotPageCount > 1 { pivotPager }
            pivotTable
        }
    }
    /// `‹ Previous · range · Next ›`, right-aligned above the table.
    private var pivotPager: some View {
        ViewThatFits(in: .horizontal) {
            pivotNavigation(compact: false).fixedSize(horizontal: true, vertical: false)
            pivotNavigation(compact: true)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private func pivotNavigation(compact: Bool) -> some View {
        HStack(spacing: 8) {
            Button {
                model.pivotPage += 1
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)
                    if !compact { Text(strings.t(.commonPrevious)) }
                }
            }
            .accessibilityLabel(strings.t(.commonPrevious))
            .buttonStyle(.vision(.outline, size: .sm)).disabled(!model.pivotHasPrevious)
            Text(pivotRangeText).font(.visionFootnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button {
                model.pivotPage = max(0, model.pivotPage - 1)
            } label: {
                HStack(spacing: 4) {
                    if !compact { Text(strings.t(.commonNext)) }
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(strings.t(.commonNext))
            .buttonStyle(.vision(.outline, size: .sm)).disabled(model.pivotPage == 0)
        }
    }

    private enum PivotRowKind { case header, group, child, total }
    /// One table row: `py-2` high, with the hairline under it (`border-border/50`), a tint on
    /// the group rows, the heavier rule above the footer and under the header.
    private func pivotRowChrome<Content: View>(
        _ kind: PivotRowKind, @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(height: Self.pivotRowHeight)
            .background(kind == .group ? theme.foreground.opacity(0.03) : Color.clear)
            .overlay(alignment: kind == .total ? .top : .bottom) {
                Rectangle()
                    .fill(kind == .header || kind == .total ? theme.border : theme.border.opacity(0.5))
                    .frame(height: kind == .total ? 2 : 1)
            }
    }
    private static let pivotRowHeight: CGFloat = 36

    /// The label column stays outside the scrolling month columns, preserving the web table's
    /// sticky category labels in narrow windows.
    private var pivotTable: some View {
        HStack(alignment: .top, spacing: 0) {
            pivotLabelColumn
            horizontalContent { pivotValueColumns }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pivotWidth = $0 }
    }
    private var pivotLabelColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            pivotRowChrome(.header) {
                Text(strings.t(.statsPageCategory)).font(.visionFootnote.weight(.medium))
                    .foregroundStyle(theme.secondaryLabel)
                    .padding(.horizontal, 12).frame(width: pivotLabelWidth, alignment: .leading)
            }
            ForEach(model.pivotGroups) { group in
                pivotRowChrome(.group) {
                    pivotGroupLabel(group).font(.headline)
                        .padding(.horizontal, 12).frame(width: pivotLabelWidth, alignment: .leading)
                }
                if group.isExpandable, model.isGroupExpanded(group.id) {
                    ForEach(group.children) { child in
                        pivotRowChrome(.child) {
                            Text(CategoryPathText.display(child.name)).lineLimit(1)
                                .foregroundStyle(Color(token: theme.palette.mutedForeground))
                                .padding(.leading, CGFloat(child.path.count) * 20 + 8)
                                .frame(width: pivotLabelWidth, alignment: .leading)
                        }
                    }
                }
            }
            pivotRowChrome(.total) {
                Text(strings.t(.statsPageTotal)).font(.headline)
                    .padding(.horizontal, 12).frame(width: pivotLabelWidth, alignment: .leading)
            }
        }.frame(width: pivotLabelWidth, alignment: .leading)
    }
    @ViewBuilder private func pivotGroupLabel(_ group: StatisticsCategoryGroup) -> some View {
        if group.isExpandable {
            Button {
                model.toggleGroup(group.id)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: model.isGroupExpanded(group.id) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold)).frame(width: 16)
                        .accessibilityHidden(true)
                    Text(CategoryPathText.title(group.name, ids: group.categoryIds, strings: strings)).lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                strings.t(
                    model.isGroupExpanded(group.id) ? "statsPage.pivot.collapseGroup" : "statsPage.pivot.expandGroup",
                    ["name": CategoryPathText.title(group.name, ids: group.categoryIds, strings: strings)]))
        } else {
            Text(CategoryPathText.title(group.name, ids: group.categoryIds, strings: strings)).lineLimit(1).padding(.leading, 20)
        }
    }
    private var pivotValueColumns: some View {
        VStack(alignment: .leading, spacing: 0) {
            pivotRowChrome(.header) {
                HStack(spacing: 0) {
                    ForEach(displayedPivotPeriods, id: \.self) { period in
                        Text(periodShort(period)).padding(.horizontal, 12)
                            .frame(width: pivotColumnWidth, alignment: .trailing)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                    Text(strings.t(.statsPageTotal)).padding(.horizontal, 12)
                        .frame(width: pivotColumnWidth, alignment: .trailing)
                }.font(.visionFootnote.weight(.medium))
            }
            ForEach(model.pivotGroups) { group in
                pivotRowChrome(.group) {
                    pivotRow(
                        values: group.values, ids: group.categoryIds, name: CategoryPathText.title(group.name, ids: group.categoryIds, strings: strings),
                        uncategorised: group.categoryIds.isEmpty
                    ).font(.headline)
                }
                if group.isExpandable, model.isGroupExpanded(group.id) {
                    ForEach(group.children) { child in
                        pivotRowChrome(.child) {
                            pivotRow(values: child.values, ids: child.categoryIds, name: CategoryPathText.display(child.name))
                        }
                    }
                }
            }
            pivotRowChrome(.total) {
                HStack(spacing: 0) {
                    ForEach(displayedPivotPeriods, id: \.self) { period in
                        pivotCell(
                            model.pivotColumnTotals[period] ?? 0, ids: [],
                            period: period, name: strings.t(.statsPageTotal))
                    }
                    pivotCell(
                        model.pivotGrandTotal, ids: [], period: nil, name: strings.t(.statsPageTotal))
                }.font(.headline)
            }
        }
    }
    private var printPivotGrid: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 10) {
            GridRow {
                printPivotLabel(strings.t(.categoriesTitle))
                ForEach(displayedPivotPeriods, id: \.self) { period in
                    Text(periodShort(period)).frame(width: pivotColumnWidth).fixedSize(horizontal: false, vertical: true)
                }
                Text(strings.t(.statsPageTotal)).frame(width: pivotColumnWidth)
                    .fixedSize(horizontal: false, vertical: true)
            }.font(.visionCaption.weight(.semibold))
            ForEach(model.pivotGroups) { group in
                printPivotRow(name: CategoryPathText.title(group.name, ids: group.categoryIds, strings: strings), values: group.values).fontWeight(.semibold)
                if group.isExpandable, model.isGroupExpanded(group.id) {
                    ForEach(group.children) { child in
                        printPivotRow(
                            name: CategoryPathText.display(child.name), values: child.values,
                            indentation: CGFloat(max(1, child.path.count - 1)) * 10)
                    }
                }
            }
            GridRow {
                printPivotLabel(strings.t(.statsPageTotal))
                ForEach(displayedPivotPeriods, id: \.self) { period in
                    printPivotAmount(model.pivotColumnTotals[period] ?? 0)
                }
                printPivotAmount(model.pivotGrandTotal)
            }.fontWeight(.semibold)
        }
    }
    private func printPivotRow(name: String, values: [String: Decimal], indentation: CGFloat = 0) -> some View {
        GridRow {
            printPivotLabel(name, indentation: indentation)
            ForEach(displayedPivotPeriods, id: \.self) { period in printPivotAmount(values[period] ?? 0) }
            printPivotAmount(values.values.reduce(0, +))
        }
    }
    private func printPivotLabel(_ text: String, indentation: CGFloat = 0) -> some View {
        Text(text).padding(.leading, indentation).frame(width: pivotLabelWidth, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func printPivotAmount(_ value: Decimal) -> some View {
        Text(money(value)).monospacedDigit().frame(width: pivotColumnWidth, alignment: .trailing)
            .fixedSize(horizontal: false, vertical: true)
    }
    private func pivotRow(values: [String: Decimal], ids: [CategoryID], name: String, uncategorised: Bool = false) -> some View
    {
        HStack(spacing: 0) {
            ForEach(displayedPivotPeriods, id: \.self) { period in
                pivotCell(values[period] ?? 0, ids: ids, period: period, name: name, uncategorised: uncategorised)
            }
            pivotCell(values.values.reduce(0, +), ids: ids, period: nil, name: name, uncategorised: uncategorised)
        }
    }
    private func pivotCell(
        _ value: Decimal, ids: [CategoryID], period: String?, name: String, uncategorised: Bool = false
    ) -> some View {
        Group {
            if isPrinting {
                printPivotAmount(value)
            } else if value == 0 {
                // An empty cell is a dash, not "0,00 €".
                Text("\u{2014}")
                    .foregroundStyle(Color(token: theme.palette.mutedForeground).opacity(0.4))
                    .padding(.horizontal, 12)
                    .frame(width: pivotColumnWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            } else {
                // The web DrillCellLink (`tone="inherit"`): right-aligned foreground figures, not
                // link green, so a negative net reads as a loss.
                Button {
                    shell.navigate(
                        to: model.pivotDrill(
                            categoryIds: ids, period: period, label: name, uncategorised: uncategorised))
                } label: {
                    Text(money(value))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(pivotColor(value))
                        .padding(.horizontal, 12)
                        .frame(width: pivotColumnWidth, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).monospacedDigit()
                .help(money(value))
                // The period is part of the name (each month's button read the same), and the
                // amount is the value, not only the tooltip's hint.
                .accessibilityLabel(
                    Text(verbatim: strings.t(.statsPagePivotDrillAria, ["label": name]) + ", "
                        + (period.map(periodLabel) ?? strings.t(.statsPageTotal))))
                .accessibilityValue(Text(verbatim: money(value)))
            }
        }
    }

    private func pivotColor(_ value: Decimal) -> Color {
        if value == 0 { return theme.tertiaryLabel }
        return value < 0 ? theme.loss : theme.foreground
    }

    private var recipients: some View {
        VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
            recipientOverview
            // Web order: the month-over-month card sits above the (long) details table.
            recipientMonthChanges
            if let data = model.filtered?.recipients {
                if isPrinting {
                    recipientPrintTable
                } else {
                    recipientTable(data)
                }
            }
        }
    }
    /// VirtualDataTable (`maxHeight={700}`): a rank column and rows that scroll inside the card.
    private func recipientTable(_ data: StatisticsRecipientInsights) -> some View {
        let visible = Array(model.recipientRows.prefix(model.recipientVisibleCount))
        let ranks = Dictionary(
            visible.enumerated().map { index, row in (row.id, index + 1) }, uniquingKeysWith: { first, _ in first })
        // `VirtualDataTable` is always a `Card` on the web.
        return AdminCard(padding: 0) {
            LocalDataTable(
                title: strings.t(.insightsDetailsTitle), subtitle: strings.t(.insightsDetailsSubtitle),
                columns: [recipientRankColumn(ranks)] + recipientColumns,
                rows: visible,
                totalCount: data.topMerchants.count,
                query: Binding(get: { model.recipientQuery }, set: { model.recipientQuery = $0 }),
                filterValues: model.recipientFilterValues, strings: strings, savesWidthsAs: "insightsPayees",
                serverTotal: model.recipientRows.count,
                hasMore: model.recipientVisibleCount < model.recipientRows.count
            ) {
                Text(
                    strings.t(
                        model.recipientQuery.isNarrowed ? "table.noFilterResults" : "insights.detailsEmpty"))
            }
            .rowAppeared { id in
                if model.recipientRows.prefix(model.recipientVisibleCount).suffix(5).contains(where: {
                    $0.id == id
                }
                ) {
                    model.loadMoreRecipients(pageSize: settings.defaultPageSize)
                }
            }
            .bodyMaxHeight(700)
            // A double click opens the payee's transactions, as the pivot cells drill into theirs.
            .rowDoubleClicked { row in
                shell.navigate(to: model.recipientDrill(row.recipientId, label: row.name))
            }
            .selectableRows { row, key in row.rawValue(key) }
        }
    }
    /// The "#" column: the row's position in the list, not sortable or filterable.
    private func recipientRankColumn(_ ranks: [RecipientID: Int]) -> LocalDataColumn<StatisticsRecipientInsights.Merchant> {
        LocalDataColumn(
            key: "rank", title: "#", width: 56, minWidth: 40, sortable: false
        ) { row in
            Text(String(ranks[row.id] ?? 0)).fontWeight(.medium).foregroundStyle(theme.secondaryLabel)
                .monospacedDigit()
        }
    }
    private var recipientOverview: some View {
        VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
            if let data = model.filtered?.recipients {
                // The web KPI cards (StatCard): a label with its icon, the figure, a footnote.
                let top10 = Array(data.topMerchants.prefix(10))
                let total = top10.reduce(Decimal(0)) { $0 + $1.totalSpend }
                let transactions = top10.reduce(0) { $0 + $1.transactionCount }
                // Three across while each keeps 180 pt; narrower, they stack instead of cutting
                // the payee and the totals to "KBC W…" and "67.622,…" (#17).
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        recipientStats(top10: top10, total: total, transactions: transactions, minWidth: 180)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        recipientStats(top10: top10, total: total, transactions: transactions, minWidth: nil)
                    }
                }
            }
            recipientCharts
        }
    }
    @ViewBuilder private func recipientStats(
        top10: [StatisticsRecipientInsights.Merchant], total: Decimal, transactions: Int, minWidth: CGFloat?
    ) -> some View {
        StatisticsStatCard(title: strings.t(.insightsTopRecipient), symbol: "storefront") {
            Text(top10.first?.name ?? "\u{2014}").lineLimit(1).truncationMode(.tail)
        } subtitle: {
            if let first = top10.first {
                MoneyText(
                    amount: first.totalSpend, currency: currency, settings: settings, signed: false,
                    colored: false)
            } else {
                Text(strings.t(.insightsNoDataFallback))
            }
        }
        .frame(minWidth: minWidth)
        StatisticsStatCard(title: strings.t(.insightsTop10Total, ["count": String(top10.count)]), symbol: "banknote") {
            MoneyText(amount: total, currency: currency, settings: settings, signed: false, colored: false)
        } subtitle: {
            Text("\(transactions) " + strings.t(.insightsTransactionCount).lowercased())
        }
        .frame(minWidth: minWidth)
        StatisticsStatCard(title: strings.t(.insightsAvgTransaction), symbol: "number") {
            MoneyText(
                amount: transactions > 0 ? total / Decimal(transactions) : 0, currency: currency,
                settings: settings, signed: false, colored: false)
        } subtitle: {
            Text(strings.t(.insightsAcrossTop10, ["count": String(top10.count)]))
        }
        .frame(minWidth: minWidth)
    }
    @ViewBuilder private var recipientCharts: some View {
        if model.isVisible("topRecipients") {
            cardWithControls(
                "statsPage.chart.topRecipientsTitle", subtitle: strings.t(.statsPageChartTopRecipientsDesc),
                graph: "topRecipients"
            ) {
                if !isPrinting {
                    yearPicker(Binding(get: { model.recipientYear }, set: { model.recipientYear = $0 }))
                }
            } content: {
                if isPrinting {
                    HStack {
                        Spacer()
                        yearPicker(Binding(get: { model.recipientYear }, set: { model.recipientYear = $0 }))
                    }
                }
                let snapshot = model.data(for: "topRecipients")
                let rows = recipientBars(snapshot)
                InsightRankedChart(
                    rows: rows, settings: settings, currency: currency, strings: strings,
                    // Read only for a print, as in `flowChart`.
                    initialSelection: isPrinting ? model.points["topRecipients"].selection : nil,
                    onSelectionChange: { if !isPrinting { model.points["topRecipients"].selection = $0 } })
            }
        }
    }
    /// The web "Month-over-month changes" card: increases (loss arrow) then decreases (gain
    /// arrow), each a list row "You spent n more at name this month" over "previous → current".
    @ViewBuilder private var recipientMonthChanges: some View {
        if let data = model.filtered?.recipients, !data.monthOverMonth.isEmpty {
            let increases = data.monthOverMonth.filter { $0.changePercent > 0 }
            let decreases = data.monthOverMonth.filter { $0.changePercent < 0 }
            InsightsCard(title: strings.t(.insightsMomChanges), subtitle: strings.t(.insightsMomDesc)) {
                VStack(alignment: .leading, spacing: 12) {
                    if !increases.isEmpty { momList(increases, increase: true) }
                    if !decreases.isEmpty { momList(decreases, increase: false) }
                }
            }
        }
    }
    private func momList(_ changes: [StatisticsRecipientInsights.Change], increase: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(changes.enumerated()), id: \.element.id) { position, change in
                if position > 0 { Divider().padding(.leading, 44) }
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: increase ? "chart.line.uptrend.xyaxis" : "chart.line.downtrend.xyaxis")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(increase ? theme.loss : theme.gain)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(
                            strings.t(
                                increase ? "insights.spentMoreAt" : "insights.spentLessAt",
                                [
                                    "n": VisionFormat.decimal(
                                        abs(change.changePercent), fractionDigits: 1,
                                        locale: settings.numberFormat.locale) + "%",
                                    "name": change.name,
                                ])
                        )
                        .font(.visionBody)
                        HStack(spacing: 4) {
                            Text(money(change.previousSpend))
                            Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold))
                                .accessibilityHidden(true)
                            Text(money(change.currentSpend))
                        }
                        .font(.visionFootnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
        }
        // Tint only, like the shared inset lists: no outline inside the card (#13, #15).
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                .fill(theme.foreground.opacity(0.025)))
    }
    private func recipientBars(_ snapshot: StatisticsSnapshot?) -> [CustomChartEntity] {
        if let year = model.recipientYear {
            return (snapshot?.recipientYears.recipientsByYear[String(year)] ?? []).prefix(10).map {
                CustomChartEntity(id: String($0.id.rawValue), name: $0.name, values: ["total": $0.totalSpend])
            }
        }
        return (snapshot?.recipients.topMerchants.prefix(10) ?? []).map {
            CustomChartEntity(id: String($0.id.rawValue), name: $0.name, values: ["total": $0.totalSpend])
        }
    }
    private var recipientColumns: [LocalDataColumn<StatisticsRecipientInsights.Merchant>] {
        let headers = [
            "name": "txPage.col.recipient", "totalSpend": "insights.col.totalSpend",
            "transactionCount": "insights.transactionCount", "avgAmount": "insights.col.avgAmount",
            "firstSeen": "insights.col.firstSeen", "lastSeen": "insights.col.lastSeen",
        ]
        return StatisticsRecipientInsights.Merchant.Column.allCases.map { column in
            let key = column.rawValue
            return LocalDataColumn(
                key: key, title: strings.t(headers[key] ?? key), width: column == .name ? 240 : 150,
                minWidth: 90, flexible: column == .name, alignment: column == .name ? .leading : .trailing
            ) { row in
                switch column {
                case .totalSpend, .avgAmount:
                    MoneyText(
                        amount: column == .totalSpend ? row.totalSpend : row.avgAmount,
                        currency: currency, settings: settings, signed: false, colored: false)
                case .firstSeen, .lastSeen:
                    Text(
                        VisionFormat.appDate(
                            column == .firstSeen ? row.firstSeen : row.lastSeen, format: settings.dateFormat))
                case .name, .transactionCount:
                    Text(row.rawValue(key).string ?? "")
                }
            }
        }
    }
    private var yearly: some View {
        VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
            if isPrinting, let month = model.comparisonThroughMonth {
                Text(yearToDateLabel(month: month)).font(.visionCallout)
            } else if !isPrinting, let month = model.filtered?.yearToDateMonth, (1...11).contains(month) {
                yearToDatePicker(month: month)
            }
            if includes(.yearlyComparison), model.isVisible("yearlyComparison") {
                card(
                    "statsPage.chart.yearlyTitle", subtitle: strings.t(.statsPageChartYearlyDesc),
                    graph: "yearlyComparison"
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(strings.t(.statisticsAvailablePeriodsHint))
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        let years = model.yearlyComparison
                        let labels = partialYearLabels(years)
                        if !labels.isEmpty {
                            Text("* " + labels.sorted { $0.key < $1.key }.map(\.value).joined(separator: " · "))
                                .font(.visionFootnote.weight(.medium))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        chart(
                            [
                                InsightChartSeries(
                                    id: "income", label: strings.t(.statsPageIncome),
                                    points: years.map { InsightChartPoint(key: String($0.year), value: $0.income) }),
                                InsightChartSeries(
                                    id: "spending", label: strings.t(.statsPageSpending),
                                    points: years.map { InsightChartPoint(key: String($0.year), value: $0.spending) }),
                            ], key: "yearlyComparison", bars: true, periodLabels: labels)
                    }
                }
            }
            if includes(.yearlySummary), model.isVisible("yearlySummary") {
                card("statsPage.yearly.title") {
                    yearlySummaryTable
                    if !isPrinting, model.yearlySummary.contains(where: { $0.count > 0 }) {
                        Text(strings.t(.statsPageYearlyDrillHint))
                            .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
    /// YearlySummaryTable: a full-width table with a header rule and a divider under each year.
    private var yearlySummaryTable: some View {
        let years = model.yearlySummary
        // A grid, not five equal columns: amounts keep one line at their own width and the year
        // column takes what is left, so a narrow card wraps "2026 · in progress" instead of
        // breaking "10.778,17 €" before its symbol (#17).
        return Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 0) {
            yearlyRow(
                year: Text(strings.t(.statsPageYearlyYear)), income: Text(strings.t(.statsPageYearlyIncome)),
                spending: Text(strings.t(.statsPageYearlySpending)), net: Text(strings.t(.statsPageYearlyNet)),
                count: Text(strings.t(.statsPageYearlyTransactions)), header: true)
            Divider()
            ForEach(years) { year in
                yearlyRow(
                    year: Text(yearLabel(year, isFirst: year.id == years.first?.id)).fontWeight(.medium),
                    income: Text(money(year.income)).foregroundStyle(theme.gain),
                    spending: Text(money(year.spending)).foregroundStyle(theme.loss),
                    net: Text(money(year.net)).fontWeight(.medium)
                        .foregroundStyle(MoneyTone(year.net).color(theme, neutral: theme.foreground)),
                    count: yearlyCount(year), header: false)
                .background {
                    // The chart's hovered year, read in a scope of its own.
                    ObservationScope {
                        !isPrinting && model.points["yearlyComparison"].selection == String(year.year)
                            ? theme.primary.opacity(0.10) : Color.clear
                    }
                }
                Divider().opacity(0.5)
            }
        }
        .monospacedDigit().textSelection(.enabled)
    }
    /// Full years, or every year cut at the latest month with records so a year in progress
    /// compares with the same months of earlier years (#249).
    private func partialYearLabels(_ years: [StatisticsYear]) -> [String: String] {
        var labels: [String: String] = [:]
        for year in years {
            let label = yearLabel(year, isFirst: year.id == years.first?.id)
            let key = String(year.year)
            if label != key { labels[key] = label }
        }
        return labels
    }

    private func yearToDateLabel(month: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = LanguageLocale.locale(strings.language)
        let through = calendar.standaloneMonthSymbols[month - 1]
        return strings.t(.statisticsYearToDate, ["month": through])
    }
    private func yearToDatePicker(month: Int) -> some View {
        Picker(
            strings.t(.statisticsYearPeriod),
            selection: Binding(
                get: { model.yearToDate }, set: { model.yearToDate = $0 })
        ) {
            Text(strings.t(.statisticsFullYears)).tag(false)
            Text(yearToDateLabel(month: month)).tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(strings.t(.statisticsYearPeriod))
    }
    /// The current year is in progress; the first year with data is partial when its records
    /// start after January, so its totals do not compare with a full year (#245).
    private func yearLabel(_ year: StatisticsYear, isFirst: Bool) -> String {
        if String(year.year) == String(model.currentPeriod.prefix(4)) {
            return strings.t(.statisticsCurrentYear, ["year": String(year.year)])
        }
        if isFirst, let first = year.firstMonth, (2...12).contains(first) {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = LanguageLocale.locale(strings.language)
            let month = calendar.standaloneMonthSymbols[first - 1]
            return strings.t(.statisticsPartialYear, ["year": String(year.year), "month": month])
        }
        return String(year.year)
    }
    @ViewBuilder private func yearlyCount(_ year: StatisticsYear) -> some View {
        let count = Text(String(year.count))
        if !isPrinting, year.count > 0,
            let destination = model.filtered?.yearlyDrill(year: year.year, throughMonth: model.comparisonThroughMonth)
        {
            Button {
                shell.navigate(to: destination)
            } label: {
                count.foregroundStyle(theme.primary).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(strings.t(.accountsOpenTransactions))
            .accessibilityLabel("\(strings.t(.accountsOpenTransactions)) · \(String(year.year))")
            .accessibilityValue(count)
            .accessibilityHint(strings.t(.statsPageYearlyDrillHint))
        } else {
            count
        }
    }
    private func yearlyRow(year: Text, income: Text, spending: Text, net: Text, count: some View, header: Bool)
        -> some View
    {
        // The 12 pt insets sit on the outer cells so the dividers keep the full width. The year
        // keeps room for "2024" (a 96 pt amount minimum broke it to "202 / 4" at about 560 pt);
        // a longer "2026 · in progress" wraps between words.
        GridRow {
            year.padding(.leading, 12).frame(minWidth: 72, maxWidth: .infinity, alignment: .leading)
                .gridColumnAlignment(.leading)
            income.lineLimit(1).fixedSize()
            spending.lineLimit(1).fixedSize()
            net.lineLimit(1).fixedSize()
            count.lineLimit(1).fixedSize().padding(.trailing, 12)
        }
        .font(header ? .visionFootnote.weight(.medium) : .visionBody)
        .foregroundStyle(header ? theme.secondaryLabel : theme.foreground)
        .padding(.vertical, 8)
    }
    private var flow: some View {
        cardWithControls(
            "statsPage.sankey.title",
            subtitle: strings.t(.statsPageSankeyDescription, ["year": String(model.flowYear)]),
            graph: "sankey", exclusionLeading: true
        ) {
            if !isPrinting {
                VisionSelect(
                    selection: Binding(
                        get: { model.flowYear },
                        set: { value in
                            model.flowYear = value
                            Task { await model.loadFlow() }
                        }),
                    options: model.flowYears.map { VisionSelectOption(value: $0, title: String($0)) },
                    accessibilityLabel: strings.t(.statisticsSelectYear)
                ).frame(width: 110)
            }
        } content: {
            if isPrinting {
                Text(String(model.flowYear))
            }
            flowBody
        }
    }
    @ViewBuilder private var flowBody: some View {
        if model.isFlowLoading {
            ProgressView().frame(height: 380)
        } else if let flow = model.flow {
            if flow.unconvertedCount > 0 {
                Text(strings.tc("common.fxUnavailableTransactions", flow.unconvertedCount))
                    .font(.visionFootnote).foregroundStyle(theme.warning)
            }
            if flow.nodes.isEmpty {
                Text(strings.t(.statsPageSankeyNoData)).foregroundStyle(theme.secondaryLabel)
            } else {
                // The flow needs 720 pt. A card that wide or wider gives it its full width; a
                // narrower one (a small window with the sidebar open) scrolls it sideways instead
                // of the page clipping its right side. Inside a scroll view on a wide card the flow
                // took its 720 pt minimum instead of the card's width, hence `ViewThatFits`.
                Group {
                    if isPrinting {
                        flowChart(flow)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            flowChart(flow).frame(minWidth: StatisticsView.flowMinimumWidth)
                            // With overlay scrollbars hidden, the cut-off category side read as
                            // missing data. The system preference can hide even a `.visible` bar,
                            // so a fade on the trailing edge also says the chart continues.
                            ScrollView(.horizontal) {
                                flowChart(flow).frame(width: StatisticsView.flowMinimumWidth)
                            }
                            .scrollIndicators(.visible)
                            .scrollIndicatorsFlash(onAppear: true)
                            .overlay(alignment: .trailing) {
                                LinearGradient(colors: [theme.card.opacity(0), theme.card], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: 40).allowsHitTesting(false).accessibilityHidden(true)
                            }
                        }
                    }
                    // `SankeyChart height = 420`.
                }.frame(height: 420)
                StatisticsFlowTable(flow: flow, settings: settings, currency: currency, strings: strings)
            }
        } else if let error = model.flowError {
            Text(error).foregroundStyle(theme.destructive)
            if !isPrinting {
                Button(strings.t(.commonRetry)) { Task { await model.loadFlow() } }
                    .buttonStyle(.visionOutline)
            }
        }
    }
    static let flowMinimumWidth: CGFloat = 720

    private func flowChart(_ flow: StatisticsFlow) -> some View {
        StatisticsFlowView(
            flow: flow, settings: settings, currency: currency, strings: strings,
            // Read only for a print: on screen the chart owns its hover, and reading
            // it here would redraw the whole page on every pointer move.
            initialNode: isPrinting ? model.points["flowNode"].selection : nil,
            initialLink: isPrinting ? model.points["flowLink"].selection : nil,
            onHoverChange: { node, link in
                if !isPrinting {
                    model.points["flowNode"].selection = node
                    model.points["flowLink"].selection = link
                }
            }
        )
    }

    @ViewBuilder private func yearPicker(_ binding: Binding<Int?>, width: CGFloat = 140) -> some View {
        if isPrinting {
            Text(binding.wrappedValue.map(String.init) ?? strings.t(.statsPageAllYears))
        } else {
            // The web ChartControls `w-[140px]` select: no visible "Select year" label.
            VisionSelect(
                selection: Binding(
                    get: { binding.wrappedValue ?? Self.allYearsTag },
                    set: { binding.wrappedValue = $0 == Self.allYearsTag ? nil : $0 }),
                options: yearOptions, accessibilityLabel: strings.t(.statisticsSelectYear)
            ).frame(width: width)
        }
    }
    /// The select's tag for "All years": a year is never 0, and the bound year is nil for it.
    private static let allYearsTag = 0
    private var yearOptions: [VisionSelectOption<Int>] {
        var options = [VisionSelectOption(value: Self.allYearsTag, title: strings.t(.statsPageAllYears))]
        options += model.offeredYears.map { VisionSelectOption(value: $0, title: String($0)) }
        return options
    }
    @ViewBuilder private func horizontalContent<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if isPrinting { content() } else { ScrollView(.horizontal) { content() } }
    }
    private var recipientPrintTable: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(strings.t(.insightsDetailsTitle)).font(.headline)
            Text(strings.t(.insightsDetailsSubtitle)).font(.visionCaption)
            if !model.recipientQuery.search.isEmpty { Text(model.recipientQuery.search) }
            ForEach(model.recipientQuery.filters) { filter in Text(filter.key + ": " + filter.value) }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow { ForEach(recipientColumns) { column in Text(column.title).font(.visionCaption.weight(.semibold)) } }
                ForEach(Array(model.recipientRows.prefix(model.recipientVisibleCount))) { row in
                    GridRow {
                        ForEach(recipientColumns) { column in column.cell(row).font(.visionCaption).minimumScaleFactor(0.5) }
                    }
                }
            }
            let rows = Array(model.recipientRows.prefix(model.recipientVisibleCount))
            let totalCount = model.filtered?.recipients.topMerchants.count ?? 0
            Text(
                rows.count != totalCount
                    ? strings.t(
                        "table.shownOfFiltered",
                        ["shown": String(rows.count), "total": String(model.recipientRows.count)])
                    : strings.t(
                        "table.loadedOf", ["loaded": String(totalCount), "total": String(model.recipientRows.count)])
            )
            .font(.visionFootnote)
            if model.recipientRows.isEmpty {
                Text(strings.t(model.recipientQuery.isNarrowed ? "table.noFilterResults" : "insights.detailsEmpty"))
            }
        }
    }

    /// Only frozen print instances enter this path; live tables retain their
    /// existing controls, scrolling and loaded-row behavior.
    @MainActor func rowAwarePrintBlocks(presentation: NativeStatisticsPrintPresentation, width: CGFloat) -> [NSView]? {
        guard let printSection else { return nil }
        switch printSection {
        case .pivotTable(let page):
            guard model.isVisible("pivotTable") else { return [] }
            let periods = displayedPivotPeriods
            let groups = model.pivotGroups
            var rows: [NativeStatisticsPrintTable.Row] = []
            for group in groups {
                rows.append(
                    .init(
                        id: group.id,
                        values: [CategoryPathText.title(group.name, ids: group.categoryIds, strings: strings)] + periods.map { money(group.values[$0] ?? 0) } + [money(group.total)],
                        emphasized: true))
                if group.isExpandable, model.isGroupExpanded(group.id) {
                    rows += group.children.map { child in
                        .init(
                            id: group.id + "." + child.id,
                            values: [CategoryPathText.display(child.name)] + periods.map { money(child.values[$0] ?? 0) } + [money(child.total)],
                            indentation: CGFloat(max(1, child.path.count - 1)) * 10)
                    }
                }
            }
            var headings = [strings.t(.statsPagePivotTitle)]
            if model.showsExclusionToggle {
                headings.append(
                    strings.t(
                        model.graphExclusions["pivotTable"] != false
                            ? "exclusion.filtersActive" : "exclusion.filtersIgnored"))
            }
            headings += [
                strings.t("statsPage.pivot.metric.\(model.categoryMetric.rawValue)") + " · "
                    + (model.pivotYear.map(String.init) ?? strings.t(.statsPageAllYears)),
                periods.first.map { periodShort($0) + " – " + periodShort(periods.last ?? $0) } ?? "—",
            ]
            let footer = NativeStatisticsPrintTable.Row(
                id: "total",
                values: [strings.t(.statsPageTotal)]
                    + periods.map { period in money(groups.reduce(0) { $0 + ($1.values[period] ?? 0) }) }
                    + [money(groups.reduce(0) { $0 + $1.total })], emphasized: true)
            return [
                NativeStatisticsPrintTable(
                    id: "statistics.pivotTable:\(page)", headings: headings,
                    columns: [strings.t(.categoriesTitle)] + periods.map(periodShort) + [strings.t(.statsPageTotal)],
                    rows: rows, footer: footer
                ).block(presentation: presentation, width: width)
            ]
        case .yearlySummary:
            guard model.isVisible("yearlySummary") else { return [] }
            let years = model.yearlySummary
            var headings = [strings.t(.statsPageYearlyTitle)]
            if let month = model.comparisonThroughMonth { headings.append(yearToDateLabel(month: month)) }
            let table = NativeStatisticsPrintTable(
                id: "statistics.yearlySummary", headings: headings,
                columns: ["year", "income", "spending", "net", "transactions"].map {
                    strings.t("statsPage.yearly.\($0)")
                },
                rows: years.map { year in
                    .init(
                        id: String(year.year),
                        values: [
                            yearLabel(year, isFirst: year.id == years.first?.id),
                            money(year.income), money(year.spending), money(year.net),
                            String(year.count),
                        ])
                })
            return [table.block(presentation: presentation, width: width)]
        case .recipients:
            guard model.filtered?.recipients != nil else { return [] }
            let visible = Array(model.recipientRows.prefix(model.recipientVisibleCount))
            let totalCount = model.filtered?.recipients.topMerchants.count ?? 0
            var headings = [strings.t(.insightsDetailsTitle), strings.t(.insightsDetailsSubtitle)]
            if !model.recipientQuery.search.isEmpty { headings.append(model.recipientQuery.search) }
            headings += model.recipientQuery.filters.map { $0.key + ": " + $0.value }
            var notes = [
                visible.count != totalCount
                    ? strings.t(
                        "table.shownOfFiltered",
                        ["shown": String(visible.count), "total": String(model.recipientRows.count)])
                    : strings.t(
                        "table.loadedOf", ["loaded": String(totalCount), "total": String(model.recipientRows.count)])
            ]
            if model.recipientRows.isEmpty {
                notes.append(
                    strings.t(model.recipientQuery.isNarrowed ? "table.noFilterResults" : "insights.detailsEmpty"))
            }
            let table = NativeStatisticsPrintTable(
                id: "statistics.recipients", headings: headings, columns: recipientColumns.map(\.title),
                rows: visible.map { row in
                    .init(
                        id: String(row.recipientId.rawValue),
                        values: [
                            row.name, money(row.totalSpend), String(row.transactionCount), money(row.avgAmount),
                            VisionFormat.appDate(row.firstSeen, format: settings.dateFormat),
                            VisionFormat.appDate(row.lastSeen, format: settings.dateFormat),
                        ])
                }, notes: notes)
            return [
                printHost(recipientOverview, presentation: presentation, width: width),
                printHost(
                    VStack(alignment: .leading, spacing: 20) { recipientMonthChanges }, presentation: presentation,
                    width: width),
                table.block(presentation: presentation, width: width),
            ]
        case nil, .header?, .rhythm?, .digest?, .monthly?, .netTrend?, .categoryPie?, .categoryTrend?,
            .yearlyComparison?, .flow?, .customHeader?, .customStatus?, .savedChart?:
            return nil
        }
    }

    @MainActor private func printHost<Content: View>(
        _ content: Content, presentation: NativeStatisticsPrintPresentation, width: CGFloat
    ) -> NSView {
        NativePrintHostingView(
            rootView: content.frame(width: width, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .environment(\.locale, presentation.snapshot.settings.numberFormat.locale)
                .environment(\.visionTheme, VisionTheme(selection: presentation.snapshot.theme, isPrintReport: true))
                .environment(\.nativePrintPageWidth, width)
                .preferredColorScheme(.light))
    }

    @ViewBuilder private func printContent(_ section: NativeStatisticsPrintSection) -> some View {
        switch section {
        case .header:
            VisionPageHeader(
                title: strings.t(.statsPageTitle), subtitle: strings.t(.statsPageSubtitle), symbol: "chart.bar"
            ) { EmptyView() }
            Text(
                strings.t(model.tab.labelKey) + " · "
                    + strings.t(model.window == .all ? "statsPage.window.allTime" : "statsPage.window.rolling24"))
        case .rhythm, .digest, .monthly, .netTrend: overview
        case .categoryPie, .categoryTrend, .pivotTable: categories
        case .recipients: recipients
        case .yearlyComparison, .yearlySummary: yearly
        case .flow: flow
        case .customHeader, .customStatus, .savedChart: EmptyView()
        }
    }
    /// A chart or table section (`ChartCard`): the title with its description on the left, the
    /// card's own controls and the exclusion toggle on the right.
    private func card<Content: View>(
        _ title: String, subtitle: String? = nil, graph: String? = nil, fillsHeight: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        cardWithControls(
            title, subtitle: subtitle, graph: graph, fillsHeight: fillsHeight, controls: { EmptyView() },
            content: content)
    }
    /// `exclusionLeading`: SankeyTab puts its exclusion chip before the year select; ChartCard
    /// puts it after the card's own controls.
    @ViewBuilder private func cardWithControls<Controls: View, Content: View>(
        _ title: String, subtitle: String? = nil, graph: String? = nil, fillsHeight: Bool = false,
        exclusionLeading: Bool = false,
        @ViewBuilder controls: @escaping () -> Controls, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        if isPrinting {
            printCard(title, graph: graph, content: content)
        } else {
            InsightsCard(
                title: strings.t(title), subtitle: subtitle, fillsHeight: fillsHeight,
                actions: {
                    if exclusionLeading { exclusionToggle(graph) }
                    controls()
                    if !exclusionLeading { exclusionToggle(graph) }
                },
                content: content)
        }
    }
    @ViewBuilder private func exclusionToggle(_ graph: String?) -> some View {
        if let graph, model.showsExclusionToggle {
            InsightsExclusionToggle(
                isOn: Binding(
                    get: { model.graphExclusions[graph] != false },
                    set: { value in
                        model.graphExclusions[graph] = value
                        // lint:allow string-literal-compare the page's own chart ids
                        if graph == "sankey" { Task { await model.loadFlow() } }
                    }),
                strings: strings)
        }
    }
    /// The report's card: a plain title with the exclusion state as text.
    private func printCard<Content: View>(
        _ title: String, graph: String?, @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        AdminCard(padding: VisionPageLayout.padding) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(strings.t(title)).font(Font.visionTitle3).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let graph, model.showsExclusionToggle {
                        Text(
                            strings.t(
                                model.graphExclusions[graph] != false
                                    ? "exclusion.filtersActive" : "exclusion.filtersIgnored")
                        ).font(.visionCaption)
                    }
                }
                content()
            }
        }
    }
}

/// The web WidgetVisibilityDialog, shared with the portfolio and tax pages.
private struct StatisticsWidgetsSheet: View {
    let model: StatisticsModel
    let strings: any Localizing
    var body: some View {
        PortfolioWidgetsSheet(
            definitions: InsightWidget.statistics, visible: { model.isVisible($0) },
            setVisible: { id, value in await model.setWidget(id, visible: value) },
            setAll: { value in await model.allWidgets(visible: value) }, reset: { await model.resetWidgets() },
            reload: {}, isLoaded: model.widgetsLoaded, isSaving: model.widgetSavePending,
            error: model.widgetError, strings: strings, inDialog: true)
    }
}

/// The web `StatCard` (components/shared/StatCard.tsx): label and tertiary icon on one row,
/// the title-1 figure, a secondary footnote.
private struct StatisticsStatCard<Value: View, Subtitle: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let value: () -> Value
    @ViewBuilder let subtitle: () -> Subtitle
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(theme.secondaryLabel)
                Spacer(minLength: 8)
                Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(theme.tertiaryLabel)
                    .accessibilityHidden(true)
            }
            value()
                .font(Font.visionTitle1)
                .monospacedDigit()
                .foregroundStyle(theme.foreground)
                .padding(.top, 10)
            subtitle()
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .padding(.top, 8)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .visionCardBackground()
        .accessibilityElement(children: .combine)
    }
}

enum StatisticsPivotMetrics {
    static let minimumColumn: CGFloat = 84
    /// The `minimumScaleFactor` the amounts may shrink to.
    static let scale: CGFloat = 0.8
    static func columnFloor(amounts: [String]) -> CGFloat {
        let font = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.preferredFont(forTextStyle: .body).pointSize, weight: .regular)
        let widest = amounts.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return max(minimumColumn, ceil(widest * scale) + 26)
    }
}
