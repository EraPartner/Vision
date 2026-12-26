import AppKit
import Charts
public import SwiftUI
public import VisionNativeCore

public struct HomeView: View {
    let model: HomeModel
    let shell: NativeShellModel
    @State private var customize = false
    @State private var diagnostics = false
    @State private var summaryMonth: String?
    /// Tailwind `lg:`: the multi-column grids of the dashboard. Assumed until measured.
    @State private var isLarge = true
    /// The dashboard's arrival (rolling figures) plays once per session, like the web's
    /// `DashboardPage`; a routine return shows the settled figures.
    @State private var rollsFigures = !HomeArrival.played
    @Environment(\.visionTheme) private var theme

    public init(model: HomeModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var currency: CurrencyCode { LedgerCurrency.display(settings) }

    public var body: some View {
        ScrollView {
            // PageShell rhythm="airy": 32 pt between the header, the cards and the charts.
            // Lazy: the charts below the fold are not built (or measured) for the first frame.
            LazyVStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                // The shared reminder banner is the first thing in the screen, so it scrolls away
                // with it (AppLayout renders it above the routed page inside `<main>`).
                if let notifications = shell.shellNotifications, notifications.upcoming.shouldShow {
                    ShellUpcomingPaymentsBanner(model: notifications.upcoming, shell: shell)
                }
                VisionPageHeader(title: greeting, subtitle: todayLong, symbol: "square.grid.2x2") {
                    VisionMenu {
                        Button(strings.t(.homeCustomize), systemImage: "square.grid.2x2") { customize = true }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .visionMoreActionsMenu()
                    .accessibilityLabel(strings.t(.homeMenu))
                    Button {
                        shell.transactions.requestAdd()
                    } label: {
                        Label(strings.t(.formAddTransactionTitle), systemImage: "plus")
                    }
                    .buttonStyle(.visionPrimary)
                }
                if model.isLoading {
                    PageCardsSkeleton(loadingLabel: strings.t(.commonLoading))
                } else if model.isFullPageError {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(model.errors["settings"] ?? model.errors["monthly"] ?? "").foregroundStyle(
                            theme.destructive)
                        Button(strings.t(.commonRetry)) { Task { await reload(force: true) } }
                            .buttonStyle(.visionOutline)
                    }
                } else {
                    // DashboardPage: the hero and the two-column grid share a `space-y-6` group.
                    VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                        if model.isVisible("hero") { ObservationScope { hero } }
                        mainGrid
                    }
                    chartsGrid
                    if model.isVisible("cashflowComparison") { ObservationScope { forecast } }
                }
            }.visionPageContent(maxWidth: VisionPageLayout.dashboardWidth)
        }
        .insightsWindowIsLarge($isLarge)
        .task(id: DestinationURL.encode(shell.destination) + currency.rawValue + String(shell.settingsRevision)) {
            await reload()
        }
        .onAppear {
            HomeArrival.played = true
            shell.setLeaveGuard(
                NativeLeaveGuard(
                    id: InsightsRoutes.home,
                    hasUnsavedChanges: { shell.transactions.hasUnsavedChanges },
                    discard: { shell.transactions.leaveGuard.discard() }))
        }
        .onDisappear { shell.removeLeaveGuard(id: InsightsRoutes.home) }
        .visionDialog(
            isPresented: $customize, metrics: VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0),
            accessibilityTitle: strings.t(.widgetsTitle)
        ) {
            HomeWidgetsSheet(model: model, strings: strings)
        }
        // `SheetContent side="right" w-full sm:max-w-2xl`: the sheet pads its own scroll area.
        .visionSideSheet(
            isPresented: $diagnostics, metrics: .sideSheet(maxWidth: 672),
            accessibilityTitle: strings.t(.cashflowDiagnosticsTitle)
        ) {
            HomeForecastDiagnostics(model: model, settings: settings, strings: strings)
        }
        // `SheetContent sm:max-w-[470px]`, `p-0`.
        .visionSideSheet(
            isPresented: Binding(
                get: { shell.transactions.isAddPresented },
                set: { if !$0 { shell.transactions.dismissAdd() } }),
            metrics: .sideSheet(maxWidth: 470)
        ) {
            if let form = shell.transactions.addForm {
                TransactionAddSheet(model: shell.transactions, form: form, shell: shell)
            }
        }
    }

    /// The forecast mode and window Home's destination carries.
    private var requestedForecast: Destination.Forecast {
        guard case .home(let forecast) = shell.destination else { return Destination.Forecast() }
        return forecast
    }

    /// Needs category: the uncategorised transactions.
    private static let uncategorisedFilters: TransactionFilters = {
        var filters = TransactionFilters()
        filters.uncategorised = true
        return filters
    }()

    private func reload(force: Bool = false) async {
        async let home: Void = model.appear(settings: settings, forecast: requestedForecast, force: force)
        async let pickers: Void = shell.transactions.pickers.load()
        _ = await (home, pickers)
    }
    private func navigate(_ destination: Destination) { shell.navigate(to: destination) }
    private func money(_ value: Decimal, currency code: CurrencyCode? = nil) -> String {
        MoneyText.text(value, currency: code ?? currency, settings: settings, signed: false)
    }

    private var hero: some View {
        // MonthToDateHero is a headerless card: the eyebrow is its only heading.
        card(nil) {
            if let pace = model.pace {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        heroReadout(pace).frame(minWidth: 240, maxWidth: 360)
                        heroPlot(pace).frame(minWidth: 320)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        heroReadout(pace)
                        heroPlot(pace)
                    }
                }
            } else {
                widgetFailure("hero")
            }
        }
    }
    @ViewBuilder private func paceLink<Label: View>(
        _ pace: HomeSpendingPace, type: TransactionTypeFilter, title: String, @ViewBuilder label: () -> Label
    ) -> some View {
        if let today = CalendarDay(VisionFormat.appDate(Date(), format: .isoDate)),
            let route = InsightsRoutes.paceDrill(pace, today: today, type: type, label: title)
        {
            Button { navigate(route) } label: { label() }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityValue(money(type == .expense ? pace.current_month.total_spending : pace.income))
                .visionTooltip(strings.t(.navTransactions))
        } else {
            label()
        }
    }

    private func heroReadout(_ pace: HomeSpendingPace) -> some View {
        let monthName = paceMonthName(pace)
        return VStack(alignment: .leading, spacing: 12) {
            Text(strings.t(.homeSpentSoFar, ["month": monthName]))
                .font(.visionCallout.weight(.medium))
                .foregroundStyle(theme.secondaryLabel)
            paceLink(pace, type: .expense, title: strings.t(.homeSpentSoFar, ["month": monthName])) {
                MoneyText(
                    amount: pace.current_month.total_spending, currency: currency, settings: settings,
                    signed: false, display: .largeTitle, isExpenseMagnitude: true)
            }
            Text(paceDescription(pace)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            if pace.unconvertedCount > 0 {
                Text(strings.tc("common.fxUnavailableTransactions", pace.unconvertedCount))
                    .font(.visionFootnote).foregroundStyle(theme.warning)
            }
            VisionResponsiveColumns(weights: [1, 1, 1], minimumPageWidth: 480, spacing: 12) {
                paceLink(pace, type: .income, title: strings.t(.homeIncomeSoFar)) {
                    heroFigure(strings.t(.homeIncomeSoFar), amount: pace.income, colored: true)
                }
                Button { navigate(plannedFocus(.incoming)) } label: {
                    heroFigure(strings.t(.homePlannedIn), amount: model.plannedTotals?.restOfMonth.incoming,
                        colored: true, code: model.plannedTotals?.currency)
                }.buttonStyle(.plain)
                Button { navigate(plannedFocus(.outgoing)) } label: {
                    heroFigure(strings.t(.homePlannedOut), amount: model.plannedTotals?.restOfMonth.outgoing,
                        colored: true, code: model.plannedTotals?.currency)
                }.buttonStyle(.plain)
            }.padding(.top, 8)
            if let totals = model.plannedTotals {
                let start = VisionFormat.appDate(totals.today, format: settings.dateFormat)
                let end = VisionFormat.appDate(totals.monthEnd, format: settings.dateFormat)
                let period = start == end ? start : "\(start) – \(end)"
                HStack(spacing: 4) {
                    Label(strings.t(.plannedPageTitle) + " · " + period, systemImage: "calendar")
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    FinancialInspector(shell: shell, source: .home(model))
                }
                if totals.restOfMonth.unconvertedCount > 0 {
                    Text(strings.tc("plannedPage.fxUnavailable", totals.restOfMonth.unconvertedCount))
                        .font(.visionFootnote).foregroundStyle(theme.warning)
                }
            }
        }
    }
    private func heroFigure(_ label: String, amount: Decimal?, colored: Bool, code: CurrencyCode? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).visionFigureLabel()
                .fixedSize(horizontal: false, vertical: true)
            if let amount {
                MoneyText(
                    amount: amount, currency: code ?? currency, settings: settings, signed: amount > 0, colored: colored
                ).font(.headline)
            } else {
                Text(verbatim: "—").font(.headline).foregroundStyle(theme.secondaryLabel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
    private func heroPlot(_ pace: HomeSpendingPace) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HomePaceChart(pace: pace)
                .frame(height: 144)
                .accessibilityElement()
                .accessibilityLabel(strings.t(.homeChartAria))
                .accessibilityValue(Text(verbatim: paceChartValue(pace)))
            HStack {
                Text("1")
                Spacer()
                Text(String(pace.current_month.days_in_month / 2))
                Spacer()
                Text(String(pace.current_month.days_in_month))
            }
            .font(.visionCaption.monospacedDigit())
            .foregroundStyle(theme.secondaryLabel)
            .accessibilityHidden(true)
            FlowLayout(spacing: 12) {
                HStack(spacing: 6) {
                    Capsule().fill(theme.primary).frame(width: 16, height: 2)
                    Text(strings.t(.homeChartThisMonth))
                }
                HStack(spacing: 6) {
                    Path { path in
                        path.move(to: .zero)
                        path.addLine(to: CGPoint(x: 16, y: 0))
                    }
                    .stroke(Color(token: theme.palette.mutedForeground), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                    .frame(width: 16, height: 1)
                    Text(strings.t(.homeChartTypical))
                }
                if Self.showsProjection(pace) {
                    HStack(spacing: 6) {
                        Path { path in
                            path.move(to: .zero)
                            path.addLine(to: CGPoint(x: 16, y: 0))
                        }
                        .stroke(theme.primary.opacity(0.45), style: StrokeStyle(lineWidth: 2, dash: [2, 4]))
                        .frame(width: 16, height: 2)
                        Text(strings.t(.homeChartProjected))
                    }
                }
            }
            .font(.visionCaption)
            .foregroundStyle(theme.secondaryLabel)
            .accessibilityHidden(true)
        }
    }
    /// The chart draws the projection only while the month is still running.
    static func showsProjection(_ pace: HomeSpendingPace) -> Bool {
        pace.comparison.projected_monthly_total > 0 && pace.current_month.days_elapsed < pace.current_month.days_in_month
    }

    /// The plotted values, spoken: this month so far, the typical month, and the projection.
    private func paceChartValue(_ pace: HomeSpendingPace) -> String {
        var parts = ["\(strings.t(.homeChartThisMonth)): \(money(pace.current_month.total_spending))"]
        if pace.past_6_months.avg_monthly_spending > 0 {
            parts.append("\(strings.t(.homeChartTypical)): \(money(pace.past_6_months.avg_monthly_spending))")
        }
        if Self.showsProjection(pace) {
            parts.append("\(strings.t(.homeChartProjected)): \(money(pace.comparison.projected_monthly_total))")
        }
        return parts.joined(separator: ", ")
    }

    private func paceMonthName(_ pace: HomeSpendingPace) -> String {
        let locale = LanguageLocale.locale(strings.language)
        let format = FormatterCache.shared("home.monthName|\(locale.identifier)") { () -> DateFormatter in
            let made = DateFormatter()
            made.locale = locale
            made.dateFormat = "LLLL"
            return made
        }
        let anchor = pace.current_month.daily_data.compactMap { CalendarDay($0.date) }.max()
        return format.string(from: anchor?.date(in: Calendar(identifier: .gregorian)) ?? Date())
    }
    private func paceDescription(_ pace: HomeSpendingPace) -> String {
        if pace.current_month.total_spending <= 0 { return strings.t(.homePaceNothingYet) }
        let projected = pace.comparison.projected_monthly_total
        let typical = pace.comparison.avg_monthly_spending
        let variables = ["projected": money(projected), "diff": money(abs(projected - typical))]
        if pace.past_6_months.months_counted == 0 || typical <= 0 {
            return strings.t(.homePaceNoHistory, variables)
        }
        let difference = projected - typical
        let key =
            abs(difference) < max(typical * Decimal.literal("0.03"), 1)
            ? "even" : difference > 0 ? "over" : "under"
        return strings.t("home.pace.\(key)", variables)
    }
    private func heroSeries(_ pace: HomeSpendingPace) -> [InsightChartSeries] {
        let points = pace.cumulativeSpending
        let elapsed = max(1, pace.current_month.days_elapsed)
        let days = max(1, pace.current_month.days_in_month)
        let key: (Int) -> String = { String(format: "%02d", $0) }
        var series = [
            InsightChartSeries(
                id: "spending", label: strings.t(.homeChartThisMonth),
                points: points.map { InsightChartPoint(key: key(Int($0.key) ?? 0), value: $0.value) }),
            InsightChartSeries(
                id: "typical", label: strings.t(.homeChartTypical),
                points: (0...days).map {
                    InsightChartPoint(
                        key: key($0),
                        value: pace.past_6_months.avg_monthly_spending * Decimal($0) / Decimal(days))
                }, dashed: true),
        ]
        if elapsed < days, let last = points.last, pace.comparison.projected_monthly_total > 0 {
            series.append(
                InsightChartSeries(
                    id: "projected", label: strings.t(.dashboardCashFlowComparison),
                    points: [
                        InsightChartPoint(key: key(elapsed), value: last.value),
                        InsightChartPoint(key: key(days), value: pace.comparison.projected_monthly_total),
                    ], dashed: true))
        }
        return series
    }

    /// DashboardPage's `grid gap-6 lg:grid-cols-5`: attention, summary, bank balances and recent
    /// transactions over three fifths, the net worth, upcoming and accounts cards over two.
    @ViewBuilder private var mainGrid: some View {
        if isLarge {
            InsightsColumns(weights: [3, 2]) {
                leftColumn
                rightColumn
            }
        } else {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                leftColumn
                rightColumn
            }
        }
    }
    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
            // Each widget reads its own data in its own scope (`ObservationScope`).
            if model.isVisible("attention") { ObservationScope { attention } }
            if model.isVisible("statCards") { ObservationScope { summary } }
            if model.isVisible("bankBalances") { ObservationScope { bankBalances } }
            if model.isVisible("recentTransactions") { ObservationScope { recent } }
        }
    }
    private var rightColumn: some View {
        VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
            if model.isVisible("netWorth") { ObservationScope { netWorth } }
            if model.isVisible("upcoming") { ObservationScope { upcoming } }
            if model.isVisible("accounts") { ObservationScope { accounts } }
        }
    }
    /// The chart bento: the trends chart over three fifths, the category donut over two; a lone
    /// chart spans the row (`lg:[&>*:only-child]:col-span-5`).
    @ViewBuilder private var chartsGrid: some View {
        if isLarge {
            InsightsColumns(weights: [3, 2], stretch: true) { chartCards }
        } else {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) { chartCards }
        }
    }
    @ViewBuilder private var chartCards: some View {
        if model.isVisible("monthlyTrends") { ObservationScope { monthlyTrends } }
        if model.isVisible("categoryPie") { ObservationScope { categoryPie } }
    }
    private var categoryPie: some View {
        card(
            "categoryPie.title", subtitle: strings.t(.categoryPieDesc), exclusion: "categoryPie",
            fillsHeight: true
        ) {
            HomeCategoryChart(
                slices: model.categorySlices(strings: strings), strings: strings, navigate: navigate
            )
        }
    }

    private var attention: some View {
        card("home.attention.title") {
            if model.needsCategory > 0 || model.matchCount > 0 || !model.staleAccounts.isEmpty {
                // The web list: one inset surface with hairline dividers and leading glyphs.
                VStack(spacing: 0) {
                    if model.needsCategory > 0 {
                        routeRow(
                            strings.tc("home.attention.needsCategory", model.needsCategory),
                            route: .transactions(.init(filters: Self.uncategorisedFilters)), trailing: strings.t(.homeAttentionReview),
                            symbol: "tag")
                    }
                    if model.matchCount > 0 {
                        if model.needsCategory > 0 { Divider() }
                        routeRow(
                            strings.tc("home.attention.looksPaid", model.matchCount),
                            route: .plannedPayments(showAll: false), subtitle: model.matchPayees.isEmpty ? nil : model.matchPayees.joined(separator: ", "),
                            trailing: strings.t(.homeAttentionConfirm), symbol: "doc.text")
                    }
                    ForEach(model.staleAccounts) { account in
                        if model.needsCategory > 0 || model.matchCount > 0 || account.id != model.staleAccounts.first?.id {
                            Divider()
                        }
                        HStack(spacing: 4) {
                            routeRow(
                                strings.t(
                                    "home.attention.stale",
                                    [
                                        "name": account.name,
                                        "date": VisionFormat.appDate(
                                            account.last_transaction, format: settings.dateFormat),
                                    ]),
                                route: .importExport, trailing: strings.t(.homeAttentionImport),
                                symbol: "square.and.arrow.down")
                            Button {
                                Task { await model.dismissInactivity(account) }
                            } label: {
                                Image(systemName: "xmark").foregroundStyle(theme.secondaryLabel)
                            }
                            .buttonStyle(.vision(.ghost, size: .iconXs))
                            .padding(.trailing, 12)
                            .accessibilityLabel(strings.t(.homeAttentionDismissInactivity, ["name": account.name]))
                        }
                    }
                }
                // Tint only, like the other inset lists of Home: no outline inside the card (#71).
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                        .fill(theme.foreground.opacity(0.025)))
            }
            if model.needsCategory == 0 && model.matchCount == 0 && model.staleAccounts.isEmpty {
                Label(strings.t(.homeAttentionNone), systemImage: "checkmark.circle").foregroundStyle(
                    theme.secondaryLabel)
            }
            if !model.dismissedAccounts.isEmpty {
                Button(strings.t(.homeAttentionRestoreDismissed)) {
                    Task { await model.restoreInactivity() }
                }.buttonStyle(.visionLink)
            }
        }
    }
    private var netWorth: some View {
        card("home.netWorth.title", action: ("home.netWorth.details", .netWorth(period: .year))) {
            if let worth = model.netWorth, worth.hasData {
                MoneyText(
                    amount: worth.current.netWorth, currency: currency, settings: settings, signed: false,
                    colored: false, rolling: rollsFigures, display: .title1)
                netWorthChange(change: worth.monthlyChange, percent: worth.monthlyChangePercent)
                    .font(.visionFootnote).monospacedDigit()
                if !(worth.unconvertedCurrencies ?? []).isEmpty {
                    Text(strings.t(.accountsTotalIncomplete)).font(.visionFootnote).foregroundStyle(theme.warning)
                }
                VStack(spacing: 10) {
                    netWorthBar(
                        "home.netWorth.assets", worth.assets, scale: max(worth.assets, worth.debt, 1),
                        color: theme.gain)
                    netWorthBar(
                        "home.netWorth.debt", worth.debt, scale: max(worth.assets, worth.debt, 1),
                        color: theme.loss)
                }.padding(.top, 4)
            } else if model.errors["netWorth"] != nil {
                widgetFailure("netWorth")
            } else {
                Text(strings.t(.homeNetWorthEmpty)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                Button(strings.t(.homeAccountsTitle)) { navigate(.accounts) }.buttonStyle(.visionLink)
            }
        }
    }
    /// #75: a planned total opens the active payments in its direction and in the totals'
    /// window, today through the month's last day. Before the totals load, only the direction.
    private func plannedFocus(_ direction: Destination.PlannedFocus.Direction) -> Destination {
        let totals = model.plannedTotals
        return .plannedPayments(
            showAll: false,
            focus: Destination.PlannedFocus(direction: direction, from: totals?.today, through: totals?.monthEnd))
    }
    /// NetWorthCard's change line: the whole line takes the sign's colour, and the percent reads
    /// "(+1.1%)" or "(+1,1%)", signed and in the selected number format (#27).
    private func netWorthChange(change: Decimal, percent: Decimal) -> Text {
        let tone = MoneyTone(VisionFormat.displayValue(change, fractionDigits: settings.showDecimalPlaces))
            .color(theme, neutral: theme.secondaryLabel)
        let amount = MoneyText.styled(
            MoneyText.text(change, currency: currency, settings: settings, signed: true),
            decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first, color: tone)
        var rest = " " + strings.t(.homeNetWorthChange)
        if VisionFormat.displayValue(percent, fractionDigits: 1) != 0 {
            let digits = VisionFormat.percent(percent, digits: 1, locale: settings.numberFormat.locale)
            rest += " (" + (change > 0 ? "+" : "") + digits + ")"
        }
        return Text("\(amount)\(Text(verbatim: rest).foregroundStyle(tone))")
    }
    /// NetWorthWidget's bar: the label and amount on one line over a thin rounded track.
    private func netWorthBar(_ key: String, _ amount: Decimal, scale: Decimal, color: Color) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(strings.t(key)).foregroundStyle(theme.secondaryLabel)
                Spacer()
                MoneyText(amount: amount, currency: currency, settings: settings, signed: false, colored: false)
            }.font(.visionFootnote)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(theme.foreground.opacity(0.08))
                    Capsule().fill(color).frame(width: proxy.size.width * ratio(amount, scale: scale))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
    private func ratio(_ value: Decimal, scale: Decimal) -> Double {
        NSDecimalNumber(decimal: min(1, max(0, value / scale))).doubleValue
    }
    private var upcoming: some View {
        card("home.upcoming.title", action: ("home.upcoming.all", .plannedPayments(showAll: false))) {
            let rows = model.upcomingRows
            InsightsInsetList {
                if rows.isEmpty {
                    HomeInsetRow(title: strings.t(.homeUpcomingNone), settings: settings) {
                        HomeInsetGlyph(symbol: "calendar.badge.clock")
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, payment in
                    if index > 0 { InsightsInsetDivider() }
                    HomeInsetRow(
                        title: payment.recipientName ?? payment.bankAccount ?? "",
                        subtitle: upcomingDay(payment.plannedDate),
                        amount: (payment.amount, payment.currency ?? currency), settings: settings,
                        action: { navigate(.plannedPayments(showAll: false)) })
                }
            }
        }
    }
    private var accounts: some View {
        card("home.accounts.title", action: ("home.accounts.showAll", .accounts)) {
            if model.accounts.isEmpty {
                Text(strings.t(.homeAccountsNone)).foregroundStyle(theme.secondaryLabel)
            }
            ForEach(model.sortedAccounts.prefix(6), id: \.id) { account in
                routeRow(
                    account.displayName ?? account.name, route: .accountDetail(account.id, since: nil),
                    subtitle: [
                        strings.t(HomeModel.accountTypeKey(account)),
                        AccountProvenance.text(account, settings: settings, strings: strings),
                    ]
                    .compactMap { $0 }.joined(separator: " · "),
                    trailing: "—", amount: account.computedBalance.map { ($0, account.currency) }, signed: false,
                    colored: false)
            }
        }
    }
    /// The hovered month of the sparkline belongs to the card: a hover re-renders this card, not
    /// the whole dashboard.
    private var summary: some View {
        ChartSelectionScope { selection, rangeStart in
            summaryCard(netSelection: selection, netRange: rangeStart)
        }
    }
    private func summaryCard(netSelection: Binding<String?>, netRange: Binding<String?>) -> some View {
        let months = Array((model.monthly?.orderedMonths ?? []).filter { $0.transaction_count > 0 }.suffix(12))
        let selected = months.first { $0.id == (netSelection.wrappedValue ?? summaryMonth) } ?? months.last
        let net = selected.map { $0.total_income - abs($0.total_spending) }
        let visible = net.map { VisionFormat.displayValue($0, fractionDigits: settings.showDecimalPlaces) }
        let hue: TrendHue.Tone? = visible.flatMap { $0 > 0 ? .gain : $0 < 0 ? .loss : nil }
        return card("dashboard.statCards", hero: hue) {
            if let selected, let net {
                HStack {
                    Text(strings.t(.statsPageNet)).font(.visionBody.weight(.medium))
                    Spacer()
                    Menu {
                        ForEach(months.reversed()) { month in
                            Button(month.id) {
                                netSelection.wrappedValue = nil
                                summaryMonth = month.id
                            }
                        }
                    } label: { Text(selected.id).monospacedDigit() }
                    .fixedSize()
                }.foregroundStyle(theme.secondaryLabel)
                Button {
                    navigate(InsightsRoutes.drill(month: selected, label: strings.t(.statsPageNet)))
                } label: {
                    MoneyText(amount: net, currency: currency, settings: settings, rolling: rollsFigures, display: .largeTitle)
                }
                .buttonStyle(.plain)
                .visionTooltip(strings.t(.navTransactions))
                if selected.total_income > 0 {
                    LabeledContent(
                        strings.t(.dashboardStatSavingsRate),
                        value: VisionFormat.percent(100 * net / selected.total_income, digits: 1, locale: settings.numberFormat.locale))
                }
                HomeIncomeSpendingBar(
                    income: max(selected.total_income, 0), spending: abs(selected.total_spending),
                    currency: currency, settings: settings, strings: strings)
                InsightTimelineChart(
                    series: [
                        InsightChartSeries(
                            id: "net", label: strings.t(.statsPageNet),
                            points: months.map {
                                InsightChartPoint(key: $0.id, value: $0.total_income - abs($0.total_spending))
                            })
                    ],
                    currency: currency, settings: settings,
                    title: strings.t(.dashboardStatNetTrend, ["n": String(months.count)]),
                    areas: true, stackedAreas: false, height: 80,
                    customColors: ["net": MoneyTone(visible ?? 0).color(theme, neutral: theme.secondaryLabel)], sparkline: true,
                    selection: netSelection, rangeStart: netRange)
                routeRow(
                    strings.t(.dashboardStatIncome),
                    route: InsightsRoutes.drill(month: selected, type: "income", label: strings.t(.dashboardStatIncome)),
                    amount: (selected.total_income, currency))
                routeRow(
                    strings.t(.dashboardStatSpending),
                    route: InsightsRoutes.drill(month: selected, type: "expense", label: strings.t(.dashboardStatSpending)),
                    amount: (-abs(selected.total_spending), currency))
                if model.hasExclusions {
                    Text(strings.t(.homeSummaryScope)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
                if let count = model.monthly?.unconverted_count, count > 0 {
                    Text(strings.tc("common.fxUnavailableTransactions", count)).font(.visionFootnote).foregroundStyle(theme.warning)
                }
            } else if model.errors["monthly"] != nil {
                widgetFailure("monthly")
            } else {
                Text(strings.t(.commonNoData2)).foregroundStyle(theme.secondaryLabel)
            }
            routeRow(
                strings.t(.dashboardStatTotalTransactions), route: .transactions(.init()),
                trailing: String(model.transactionCount))
        }
    }
    private var bankBalances: some View {
        card("bankWidget.title") {
            if let balances = model.balances {
                LabeledContent(
                    strings.t(.bankWidgetNetPosition), value: money(balances.total_net_position))
                if balances.unconvertedCount > 0 {
                    Text(strings.t(.accountsTotalIncomplete)).font(.visionFootnote).foregroundStyle(theme.warning)
                }
                ForEach(
                    model.accounts.filter {
                        $0.isActive && !AccountKinds.isHoldingsOnly($0)
                            && $0.computedBalance.map { abs($0) > Decimal.literal("0.000001") } == true
                    }, id: \.id
                ) { account in
                    routeRow(
                        AccountKinds.label(account), route: .accountDetail(account.id, since: nil),
                        subtitle: AccountProvenance.text(account, settings: settings, strings: strings),
                        trailing: money(account.computedBalance ?? 0, currency: account.currency),
                        // The web widget marks an overdrawn balance as a loss.
                        trailingIsLoss: VisionFormat.displayValue(account.computedBalance ?? 0, fractionDigits: settings.showDecimalPlaces) < 0)
                    if let drift = AccountDrift.of(
                        account, today: VisionFormat.appDate(Date(), format: .isoDate), settings: settings,
                        strings: strings)
                    {
                        Text(drift.label).font(.visionCaption).visionTooltip(strings.t(drift.tooltipKey))
                    }
                }
                let series: [InsightChartSeries] = balances.history.keys.sorted().filter { key in
                    balances.history[key]?.contains { abs($0.balance) > Decimal.literal("0.000001") } == true
                }.map { key in
                    let values = Dictionary(
                        (balances.history[key] ?? []).map { ($0.date, $0.balance) },
                        uniquingKeysWith: { _, last in last })
                    let label = model.accounts.first { $0.name == key }.map(AccountKinds.label) ?? key
                    return InsightChartSeries(
                        id: key, label: label,
                        points: balances.total_history.map {
                            InsightChartPoint(key: $0.date, value: values[$0.date] ?? 0)
                        })
                }
                // The hovered point is read in a scope of its own: a hover keeps the series and rows.
                ObservationScope {
                    InsightTimelineChart(
                        series: series, currency: currency, settings: settings,
                        title: strings.t(.bankWidgetBalanceHistory),
                        areas: true, rangeComparison: true, legend: .bottomCenter, yAxis: .full,
                        selection: Binding(get: { model.chartSelection }, set: { model.chartSelection = $0 }),
                        rangeStart: Binding(get: { model.chartRangeStart }, set: { model.chartRangeStart = $0 }))
                }
            } else {
                widgetFailure("bankBalances")
            }
        }
    }
    private var monthlyTrends: some View {
        card(
            "monthlyTrends.title", subtitle: strings.t(.monthlyTrendsDesc), exclusion: "monthlyTrends",
            fillsHeight: true
        ) {
            let months = Array((model.monthlyData(for: "monthlyTrends")?.orderedMonths ?? []).suffix(6))
            ChartSelectionScope { selection, rangeStart in
                InsightTimelineChart(
                    series: [
                        InsightChartSeries(
                            id: "income", label: strings.t(.monthlyTrendsIncome),
                            points: months.map { InsightChartPoint(key: $0.id, value: $0.total_income) }),
                        InsightChartSeries(
                            id: "spending", label: strings.t(.monthlyTrendsSpending),
                            points: months.map { InsightChartPoint(key: $0.id, value: abs($0.total_spending)) }),
                    ], currency: currency, settings: settings, title: strings.t(.monthlyTrendsTitle),
                    bars: true, yAxis: .lengthAware, xLabels: .appMonthYear,
                    selection: selection, rangeStart: rangeStart)
            }
            // `mt-6 grid grid-cols-2 gap-3`: the totals as two tinted tiles.
            HStack(spacing: 12) {
                HomeTotalTile(
                    label: strings.t(.monthlyTrendsTotalIncome),
                    amount: months.reduce(0) { $0 + $1.total_income }, currency: currency, settings: settings,
                    tint: theme.gain)
                HomeTotalTile(
                    label: strings.t(.monthlyTrendsTotalSpending),
                    amount: months.reduce(0) { $0 + abs($1.total_spending) }, currency: currency,
                    settings: settings, tint: theme.loss)
            }.padding(.top, 8)
        }
    }
    private var recent: some View {
        let rows = model.recentRows()
        return card(
            "dashboard.recentTransactions",
            subtitle: strings.t(.dashboardRecentTransactionsSubtitle, ["n": String(rows.count)]),
            action: ("home.recent.seeAll", .transactions(.init())), exclusion: "recentTransactions"
        ) {
            InsightsInsetList {
                if rows.isEmpty && model.isRecentPending {
                    // Pending, not empty: hold the rows' space until the list answers.
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(0..<5, id: \.self) { _ in SkeletonBar(width: nil, height: 36) }
                    }
                    .padding(12)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(strings.t(.commonLoading))
                } else if rows.isEmpty {
                    HomeInsetRow(title: strings.t(.dashboardRecentTransactionsEmpty), settings: settings) {
                        HomeInsetGlyph(symbol: "receipt")
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { InsightsInsetDivider() }
                    let category = row.categoryName.map(CategoryPathText.display) ?? strings.t(.txPageFieldUncategorized)
                    HomeInsetRow(
                        title: row.recipientName ?? strings.t(.txPageFieldUnknown),
                        subtitle: [VisionFormat.appDate(row.transactionDate, format: settings.dateFormat), category]
                            .joined(separator: " \u{00B7} "),
                        amount: (row.amount, row.currency ?? currency), settings: settings, chevron: true,
                        action: { navigate(.transactions(.init(selection: row.id))) }
                    ) {
                        HomeCategoryDot(category: row.categoryName ?? category, isCategorised: row.categoryId != nil)
                    }
                }
            }
        }
    }
    /// The cumulative or daily-net choice and the With planned switch, laid out by the caller.
    @ViewBuilder private var forecastViewControls: some View {
        VisionSegmentedControl(
            selection: Binding(
                get: { model.cumulativeForecast }, set: { model.cumulativeForecast = $0 }),
            options: [
                VisionSegmentOption(value: true, title: strings.t(.cashflowCumulative)),
                VisionSegmentOption(value: false, title: strings.t(.cashflowDailyNet)),
            ], size: .sm
        ).accessibilityLabel(strings.t(.cashflowCumulative)).fixedSize()
        Toggle(
            strings.t(.cashflowWithPlanned),
            isOn: Binding(
                get: { model.forecastOptions.includePlanned },
                set: {
                    model.forecastOptions.includePlanned = $0
                    Task { await model.loadForecast() }
                })
        ).toggleStyle(.visionSwitch).fixedSize()
    }
    /// The web ghost button with the FlaskConical glyph.
    private var forecastDiagnosticsButton: some View {
        Button {
            diagnostics = true
        } label: {
            Label(strings.t(.cashflowDiagnostics), systemImage: "testtube.2")
        }
        .buttonStyle(.vision(.ghost, size: .sm))
    }
    private var forecast: some View {
        card("cashflow.forecastTitle", subtitle: forecastSubtitle) {
            VisionSegmentedControl(
                selection: forecastMode,
                options: [
                    VisionSegmentOption(value: InsightForecastOptions.Mode.month, title: strings.t(.cashflowModeMonth)),
                    VisionSegmentOption(
                        value: InsightForecastOptions.Mode.rolling, title: strings.t(.cashflowModeRolling)),
                ], size: .sm
            ).accessibilityLabel(strings.t(.cashflowForecastTitle)).fixedSize()
            if model.forecastOptions.mode == .rolling {
                HStack(spacing: 12) {
                    Text(strings.t(.cashflowRollingWindow)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    VisionSegmentedControl(
                        selection: rollingDays, values: [30, 60, 90, 180],
                        title: { strings.t(.cashflowWindowDays, ["days": String($0)]) }, size: .sm
                    ).fixedSize()
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(strings.t(.cashflowRollingWindow))
            }
            // One row when it fits; in a narrow card Diagnostics moves below, then the two
            // controls stack, instead of clipping at the card edge (#17).
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    forecastViewControls
                    Spacer()
                    forecastDiagnosticsButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 16) { forecastViewControls }
                    forecastDiagnosticsButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    forecastViewControls
                    forecastDiagnosticsButton
                }
            }
            if model.isForecastLoading {
                ProgressView().frame(height: 240)
            } else if let forecast = model.forecast {
                if forecast.unconvertedCount > 0 {
                    Text(strings.tc("common.fxUnavailableTransactions", forecast.unconvertedCount))
                        .font(.visionFootnote).foregroundStyle(theme.warning)
                }
                let series = forecast.series(
                    cumulative: model.cumulativeForecast, visible: model.visibleMethods,
                    actualLabel: strings.t(.cashflowActualThisMonth))
                ObservationScope {
                    InsightTimelineChart(
                        series: series, currency: forecast.currency, settings: settings,
                        title: strings.t(.dashboardCashFlowComparison), rangeComparison: true,
                        legend: .hidden, yAxis: .full,
                        xLabels: model.forecastOptions.mode == .rolling ? .dayMonth : .dayOfMonth, zeroLine: true,
                        selection: Binding(get: { model.chartSelection }, set: { model.chartSelection = $0 }),
                        rangeStart: Binding(get: { model.chartRangeStart }, set: { model.chartRangeStart = $0 }))
                }
                DisclosureGroup(strings.t(.cashflowCompareMethods)) {
                    Text(strings.t(.cashflowCompareMethodsHelp)).foregroundStyle(theme.secondaryLabel)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190))]) {
                        // The web's fixed "This month" chip marks the actual line; it never toggles.
                        HStack(spacing: 6) {
                            Circle().fill(theme.foreground).frame(width: 8, height: 8)
                            Text(strings.t(.cashflowThisMonth))
                        }
                        .font(.visionFootnote)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(theme.foreground.opacity(0.4)))
                        .accessibilityElement(children: .combine)
                        // Every method stays toggleable; a failed one carries the web's Error badge.
                        ForEach(forecast.methods) { method in
                            InsightToggleButton(
                                isOn: Binding(
                                    get: { model.visibleMethods.contains(method.id) },
                                    set: { _ in model.toggleMethod(method.id) })
                            ) {
                                HStack(spacing: 6) {
                                    Text(method.label)
                                    if method.error != nil {
                                        Text(strings.t(.cashflowMethodError))
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(theme.destructive)
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(theme.destructive.opacity(0.15), in: Capsule())
                                    }
                                }
                            }
                        }
                    }
                }
            } else if let error = model.forecastError {
                Text(error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { Task { await model.loadForecast() } }
                    .buttonStyle(.visionOutline)
            }
        }
    }
    /// CashFlowForecastChart's description: the forecast month in the app's date style, or the
    /// rolling window.
    private var forecastSubtitle: String {
        if model.forecastOptions.mode == .rolling {
            return strings.t(.cashflowRollingDesc, ["n": String(model.forecastOptions.rollingDays)])
        }
        let month = model.forecast?.month ?? String(VisionFormat.appDate(Date(), format: .isoDate).prefix(7))
        return strings.t(
            "cashflow.forecastDesc", ["monthName": VisionFormat.appMonthYear(month, format: settings.dateFormat)])
    }
    private var forecastMode: Binding<InsightForecastOptions.Mode> {
        Binding(
            get: { model.forecastOptions.mode },
            set: { value in
                model.forecastOptions.mode = value
                model.selectedMethods = nil
                shell.replace(with: .home(model.forecastOptions.forecast))
                Task { await model.loadForecast() }
            })
    }
    private var rollingDays: Binding<Int> {
        Binding(
            get: { model.forecastOptions.rollingDays },
            set: { value in
                model.forecastOptions.rollingDays = value
                shell.replace(with: .home(model.forecastOptions.forecast))
                Task { await model.loadForecast() }
            })
    }

    private func widgetFailure(_ key: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let error = model.errors[key] { Text(error).foregroundStyle(theme.destructive) }
            Button(strings.t(.commonRetry)) { Task { await reload(force: true) } }
        }
    }
    private var greeting: String {
        let hour = PlannedDates.local.component(.hour, from: Date())
        return strings.t(
            hour < 12
                ? "dashboard.greetingMorning"
                : hour < 18 ? "dashboard.greetingAfternoon" : "dashboard.greetingEvening")
    }
    private func upcomingDay(_ date: CalendarDay) -> String {
        let day = date.description
        let today = Date()
        if day == VisionFormat.appDate(today, format: .isoDate) {
            return strings.t(.homeUpcomingToday)
        }
        if let tomorrow = PlannedDates.local.date(byAdding: .day, value: 1, to: today),
            day == VisionFormat.appDate(tomorrow, format: .isoDate)
        {
            return strings.t(.homeUpcomingTomorrow)
        }
        return VisionFormat.appDate(day, format: settings.dateFormat)
    }
    private var todayLong: String {
        let locale = LanguageLocale.locale(strings.language)
        let format = FormatterCache.shared("home.todayLong|\(locale.identifier)") { () -> DateFormatter in
            let made = DateFormatter()
            made.locale = locale
            made.dateStyle = .full
            return made
        }
        return format.string(from: Date())
    }
    private func routeRow(
        _ title: String, route: Destination, subtitle: String? = nil, trailing: String? = nil,
        amount: (Decimal, CurrencyCode)? = nil, signed: Bool = true, colored: Bool = true, symbol: String? = nil,
        trailingIsLoss: Bool = false
    ) -> some View {
        Button {
            navigate(route)
        } label: {
            HStack(alignment: .center, spacing: 10) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 15)).foregroundStyle(theme.secondaryLabel)
                        .frame(width: 22).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(theme.foreground)
                    if let subtitle { Text(subtitle).font(.visionFootnote).foregroundStyle(theme.secondaryLabel) }
                }
                Spacer()
                if let amount {
                    MoneyText(
                        amount: amount.0, currency: amount.1, settings: settings, signed: signed, colored: colored
                    ).fontWeight(.medium)
                } else if let trailing {
                    Text(trailing).monospacedDigit().foregroundStyle(trailingIsLoss ? theme.loss : theme.secondaryLabel)
                }
                Image(systemName: "chevron.right").font(.visionCaption).foregroundStyle(theme.tertiaryLabel)
            }
            .padding(.vertical, symbol == nil ? 6 : 10)
            .padding(.horizontal, symbol == nil ? 0 : 12)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func card<Content: View>(
        _ titleKey: String?, subtitle: String? = nil, action: (String, Destination)? = nil, exclusion: String? = nil,
        hero: TrendHue.Tone? = nil, titleFont: Font = Font.visionTitle3, fillsHeight: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if titleKey != nil || action != nil || exclusion != nil {
                cardHeader(titleKey, subtitle: subtitle, action: action, exclusion: exclusion, titleFont: titleFont)
            }
            content()
        }.padding(VisionPageLayout.padding)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? CGFloat.infinity : nil, alignment: .topLeading)
            // NetSummaryCard: TrendHue then the hero CardSheen (ADR-172), above the card fill.
            .background {
                if let hero {
                    ZStack {
                        TrendHue(tone: hero)
                        CardSheen(tier: .hero)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
                }
            }
            .visionCardBackground()
    }
    /// The card header: title and description on the left, the exclusion toggle and the card's
    /// link on the right (`flex-wrap`, so they drop under the title in a narrow card).
    private func cardHeader(
        _ titleKey: String?, subtitle: String?, action: (String, Destination)?, exclusion: String?, titleFont: Font
    ) -> some View {
        InsightsCardHeader(
            title: titleKey.map { strings.t($0) } ?? "", subtitle: subtitle, titleFont: titleFont
        ) {
            if let exclusion, model.hasExclusions {
                InsightsExclusionToggle(
                    isOn: Binding(
                        get: { model.graphExclusions[exclusion] != false },
                        set: { model.graphExclusions[exclusion] = $0 }),
                    strings: strings)
            }
            if let action {
                Button { navigate(action.1) } label: {
                    HStack(spacing: 4) {
                        Text(strings.t(action.0))
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(.visionLink)
                .accessibilityLabel([titleKey.map { strings.t($0) }, strings.t(action.0)].compactMap { $0 }.joined(separator: ", "))
            }
        }
    }
}

/// MonthToDateHero's chart: no axes or grid; the typical month as a dashed muted diagonal, the
/// projection as a faint dotted primary line, this month's running spend as a 2.5 pt primary
/// line ending in a dot. Heights follow the web's 600 × 140 view box, padded 4 × 8.
private struct HomePaceChart: View {
    let pace: HomeSpendingPace
    @Environment(\.visionTheme) private var theme

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let points = pace.cumulativeSpending.map { (Double($0.key) ?? 0, double($0.value)) }
            let days = Double(max(pace.current_month.days_in_month, 1))
            let elapsed = Double(pace.current_month.days_elapsed)
            let typical = double(pace.past_6_months.avg_monthly_spending)
            let projected = double(pace.comparison.projected_monthly_total)
            let total = double(pace.current_month.total_spending)
            let yMax = max(total, typical, projected, 1) * 1.08
            let x = { (day: Double) in 4 + day / days * (size.width - 8) }
            let y = { (value: Double) in size.height - 8 - value / yMax * (size.height - 16) }
            let last = points.last ?? (0, 0)
            ZStack {
                if typical > 0 {
                    Path { path in
                        path.move(to: CGPoint(x: x(0), y: y(0)))
                        path.addLine(to: CGPoint(x: x(days), y: y(typical)))
                    }
                    .stroke(
                        Color(token: theme.palette.mutedForeground).opacity(0.5),
                        style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                }
                if projected > 0 && elapsed < days {
                    Path { path in
                        path.move(to: CGPoint(x: x(last.0), y: y(last.1)))
                        path.addLine(to: CGPoint(x: x(days), y: y(projected)))
                    }
                    .stroke(theme.primary.opacity(0.45), style: StrokeStyle(lineWidth: 2, dash: [2, 4]))
                }
                Path { path in
                    for (index, point) in points.enumerated() {
                        let location = CGPoint(x: x(point.0), y: y(point.1))
                        if index == 0 { path.move(to: location) } else { path.addLine(to: location) }
                    }
                }
                .stroke(theme.primary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                Circle().fill(theme.primary).frame(width: 8, height: 8)
                    .position(x: x(last.0), y: y(last.1))
            }
        }
    }

    private func double(_ value: Decimal) -> Double { NSDecimalNumber(decimal: value).doubleValue }
}

/// `WidgetVisibilityDialog`: a switch per widget with its description, Show all / Hide all
/// on the left of the footer and Reset on the right.
private struct HomeWidgetsSheet: View {
    let model: HomeModel
    let strings: any Localizing
    @Environment(\.visionDismissDialog) private var dismiss
    @Environment(\.visionTheme) private var theme
    /// The list's natural height; the dialog is as tall as its content, as the web's is.
    @State private var listHeight: CGFloat = 0
    /// `max-h-[60vh] overflow-y-auto`: the list scrolls only past 60 % of the window's height.
    private var maxListHeight: CGFloat { (NSApp.keyWindow?.frame.height ?? 1050) * 0.6 }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: strings.t(.widgetsTitle), description: strings.t(.widgetsDescription),
                closeLabel: strings.t(.commonClose), onClose: { dismiss() })
            .keyboardShortcut(.cancelAction)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(InsightWidget.home.enumerated()), id: \.element.id) { index, widget in
                        if index > 0 { Divider() }
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(strings.t(widget.labelKey))
                                    .foregroundStyle(theme.foreground)
                                Text(strings.t("dashboard.widgetDescriptions.\(widget.id)"))
                                    .font(.visionFootnote)
                                    .foregroundStyle(theme.secondaryLabel)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Toggle(
                                isOn: Binding(
                                    get: { model.isVisible(widget.id) },
                                    set: { value in
                                        Task { await model.setWidget(widget.id, visible: value) }
                                    })
                            ) {
                                EmptyView()
                            }
                            .toggleStyle(.visionSwitch)
                            .accessibilityLabel(strings.t(widget.labelKey))
                            .disabled(!model.widgetsLoaded || model.widgetSavePending)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }
                .visionCardBackground()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in listHeight = height }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: listHeight > 0 ? min(listHeight, maxListHeight) : nil)
            if let error = model.widgetError {
                VStack(alignment: .leading, spacing: 2) {
                    Text(strings.t(.settingsSaveFailed)).foregroundStyle(theme.destructive)
                    Text(error).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                }
            }
            HStack(spacing: 8) {
                Button(strings.t(.widgetsShowAll)) { Task { await model.allWidgets(visible: true) } }
                    .buttonStyle(.visionOutline)
                Button(strings.t(.widgetsHideAll)) { Task { await model.allWidgets(visible: false) } }
                    .buttonStyle(.visionOutline)
                Spacer(minLength: 8)
                Button {
                    Task { await model.resetWidgets() }
                } label: {
                    Label(strings.t(.widgetsReset), systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.vision(.ghost, size: .sm))
            }
            .controlSize(.small)
            .disabled(model.widgetSavePending || !model.widgetsLoaded)
        }
        .visionDialogPadding()
        .frame(width: 448)
        .foregroundStyle(theme.foreground)
    }
}

/// The web `NetSummaryCard`'s income-versus-spending split: a two-colour proportional bar (half
/// and half when both are zero), read as one image with both amounts and shares.
struct HomeIncomeSpendingBar: View {
    let income: Decimal
    let spending: Decimal
    let currency: CurrencyCode
    let settings: NativeAppSettings
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme

    /// The income share in percent; 50 when there is nothing to split.
    static func incomeShare(income: Decimal, spending: Decimal) -> Decimal {
        let total = income + spending
        return total > 0 ? income / total * 100 : 50
    }

    var body: some View {
        let incomeShare = Self.incomeShare(income: income, spending: spending)
        let spendingShare = 100 - incomeShare
        let fraction = CGFloat(NSDecimalNumber(decimal: incomeShare / 100).doubleValue)
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(.dashboardStatIncomeVsSpending)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            GeometryReader { geometry in
                // A 2 pt gap of card colour parts the two fills: gain and loss alone differ by
                // about 1.03:1 in luminance, so hue was the only cue.
                HStack(spacing: 2) {
                    Rectangle().fill(theme.gain).frame(width: max(0, geometry.size.width * fraction - 1))
                    Rectangle().fill(theme.loss)
                }
            }
            .frame(height: 10)
            .background(theme.foreground.opacity(0.08))
            .clipShape(Capsule())
            .accessibilityElement()
            .accessibilityAddTraits(.isImage)
            .accessibilityLabel(
                [
                    "\(strings.t(.dashboardStatIncome)): \(amount(income)) (\(percent(incomeShare)))",
                    "\(strings.t(.dashboardStatSpending)): \(amount(spending)) (\(percent(spendingShare)))",
                ].joined(separator: "; "))
            // The shares in words under each end of the bar, so the split does not rest on colour.
            HStack {
                Text(verbatim: "\(strings.t(.dashboardStatIncome)) \(percent(incomeShare))")
                Spacer(minLength: 8)
                Text(verbatim: "\(strings.t(.dashboardStatSpending)) \(percent(spendingShare))")
            }
            .font(.visionCaption).monospacedDigit().foregroundStyle(theme.secondaryLabel)
            .accessibilityHidden(true)
        }
    }

    private func amount(_ value: Decimal) -> String {
        MoneyText.text(value, currency: currency, settings: settings, signed: false)
    }
    private func percent(_ value: Decimal) -> String {
        VisionFormat.percent(value, digits: 1, locale: settings.numberFormat.locale)
    }
}

/// Whether this session's first dashboard visit has played its arrival.
@MainActor enum HomeArrival {
    static var played = false
}
