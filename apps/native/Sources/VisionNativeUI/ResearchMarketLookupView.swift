public import SwiftUI
public import VisionNativeCore

public struct ResearchMarketLookupView: View, Sendable {
    @Bindable var model: ResearchMarketLookupModel
    let watchlistAdd: ResearchWatchlistAddModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    @Environment(\.scenePhase) private var scenePhase
    @State private var retrying = false
    public init(model: ResearchMarketLookupModel, watchlistAdd: ResearchWatchlistAddModel, shell: NativeShellModel) {
        self.model = model
        self.watchlistAdd = watchlistAdd
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // The web PageHeader: the sidebar icon tile and the title, without a subtitle.
                VisionPageHeader(title: strings.t(.marketLookupTitle), subtitle: "", symbol: "chart.xyaxis.line") {
                    if let quote = model.quote, !model.isProviderAsset {
                        Menu {
                            Button(strings.t(.addWatchlistTitle)) {
                                watchlistAdd.begin(
                                    prefill: .init(
                                        symbol: quote.symbol, name: quote.name ?? quote.symbol, type: quote.type,
                                        currency: quote.currency, price: quote.price),
                                    numberFormat: shell.settings.numberFormat)
                            }
                            Button(strings.t(.researchMappingButton)) { EventTask.start { await model.mapping.begin() } }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .visionMoreActionsMenu().accessibilityLabel(strings.t(.marketLookupMenu))
                        addPortfolioButton
                    }
                }
                ResearchSymbolSearchView(
                    text: Binding(get: { model.search.searchText }, set: { model.search.searchText = $0 }),
                    items: model.search.items, isOpen: model.search.isOpen, isFetching: model.search.isSearching,
                    isError: model.search.error != nil, placeholder: strings.t(.marketSearchPlaceholder),
                    autoFocus: true, shell: shell
                ) { item in
                    if let symbol = item.symbol { shell.navigate(to: .researchMarketLookup(model.selectSymbol(symbol))) }
                }.frame(maxWidth: 760, alignment: .leading).zIndex(model.search.isOpen ? 1 : 0)
                if let symbol = model.state.symbol {
                    ResearchCard {
                        let quoteFailed = model.errors[model.isProviderAsset ? "chart" : "quote"] != nil
                        if !model.isResolvingProvider {
                            ResearchQuoteStatus(
                                received: model.quote?.price == nil || model.isProviderAsset ? nil : model.quoteReceived,
                                online: model.isOnline, loading: model.isQuoteFetching, failed: quoteFailed,
                                missing: model.quote != nil && model.quote?.price == nil, strings: strings)
                            if quoteFailed && model.isOnline && !model.isQuoteFetching {
                                retryButton
                            }
                        }
                        if model.isResolvingProvider {
                            ProgressView().frame(maxWidth: .infinity).frame(height: 130)
                        } else if let quote = model.quote {
                            quoteHero(quote)
                        } else if !model.isQuoteFetching && !quoteFailed && model.isOnline {
                            Text(strings.t(.marketNoQuote, ["symbol": symbol])).foregroundStyle(theme.secondaryLabel)
                                .padding(.vertical, 30).frame(maxWidth: .infinity)
                        }
                    }
                    ResearchCard {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(strings.t(.marketPriceChart)).font(.researchCardTitle).fixedSize()
                                Spacer()
                                rangePicker.fixedSize(horizontal: true, vertical: false)
                            }
                            VStack(alignment: .leading, spacing: 10) {
                                Text(strings.t(.marketPriceChart)).font(.researchCardTitle)
                                rangePicker
                            }
                        }
                        if model.errors["chart"] != nil && !model.isChartFetching && !model.isProviderAsset && model.isOnline {
                            Label(strings.t(.marketChartRefreshFailed), systemImage: "exclamationmark.triangle")
                                .font(.visionFootnote).foregroundStyle(theme.warning)
                            retryButton
                        }
                        if model.isChartFetching || model.isResolvingProvider {
                            ProgressView(strings.t(.commonLoading)).controlSize(.small)
                                .frame(maxWidth: .infinity).padding(.vertical, model.chart == nil ? 24 : 0)
                        }
                        if let chart = model.chart, let latest = chart.points.last(where: { $0.close != nil }) {
                            Text(strings.t(.marketLastChartDate, [
                                "date": ResearchCompareStyle.dateLabel(latest.time, settings: shell.settings),
                            ]))
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                            ResearchMarketChartView(
                                data: chart, range: model.state.range.range, positive: (model.quote?.change ?? 0) >= 0,
                                showsVolume: !model.isProviderAsset, shell: shell)
                        } else if !model.isChartFetching && !model.isResolvingProvider && model.errors["chart"] == nil {
                            Label(strings.t(.marketNoChartData), systemImage: "chart.xyaxis.line")
                                .foregroundStyle(theme.secondaryLabel).frame(maxWidth: .infinity).padding(.vertical, 24)
                        }
                    }
                    if !model.isProviderAsset {
                        if let quote = model.quote { tradingInfo(quote) }
                        ResearchCard {
                            Text(strings.t(.researchDetails)).font(.researchCardTitle)
                            VisionSegmentedControl(
                                selection: Binding(
                                    get: { model.state.tab }, set: { shell.replace(with: .researchMarketLookup(model.selectTab($0))) }),
                                options: [
                                    VisionSegmentOption(value: ResearchLookupTab.fundamentals, title: strings.t(.marketFundamentals)),
                                    VisionSegmentOption(value: ResearchLookupTab.analyst, title: strings.t(.marketAnalystRatings)),
                                    VisionSegmentOption(value: ResearchLookupTab.news, title: strings.t(.marketLatestNews)),
                                ]
                            ).accessibilityLabel(strings.t(.researchDetails)).frame(maxWidth: 500)
                            if model.isDetailFetching {
                                ProgressView(strings.t(.commonLoading)).controlSize(.small)
                            } else if model.errors[model.state.tab.rawValue] != nil {
                                Label(strings.t(.researchUnavailable), systemImage: "exclamationmark.triangle")
                                    .font(.visionFootnote).foregroundStyle(theme.warning)
                                if model.isOnline { retryButton }
                            }
                            switch model.state.tab {
                            case .analyst:
                                if model.analyst != nil { ResearchMarketAnalystView(model: model, shell: shell) }
                            case .news:
                                if let news = model.news { ResearchMarketNewsView(snapshot: news, shell: shell) }
                            case .fundamentals:
                                if let data = model.fundamentals { ResearchMarketFundamentalsView(snapshot: data, shell: shell) }
                            }
                        }
                    }
                } else if !model.isOnline {
                    Label(strings.t(.researchQuotesOffline), systemImage: "wifi.slash")
                        .font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                }
            }.visionPageContent(maxWidth: VisionPageLayout.dashboardWidth)
        }
        .overlay(alignment: .bottom) {
            NoticeBanner(notice: watchlistAdd.notice ?? actionNotice, strings: strings) {
                watchlistAdd.clearNotice($0)
                model.action.clearNotice($0)
            }
        }
        .task(id: scenePhase == .active && model.isOnline && !UserPresence.shared.isAway) {
            guard scenePhase == .active, model.isOnline, !UserPresence.shared.isAway else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
                guard !Task.isCancelled else { return }
                await model.refreshQuotes()
            }
        }
        .visionDialog(
            isPresented: Binding(get: { model.mapping.isPresented }, set: { if !$0 { model.mapping.close() } }),
            metrics: VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0),
            accessibilityTitle: strings.t(.researchMappingTitle)
        ) {
            ResearchMarketMappingSheet(model: model.mapping, shell: shell)
        }
        // Presented from the screen, above the mapping dialog, as the web `AlertDialog` is. The
        // buttons decide: `remove()` reads `pendingRemoval`, so a dismissal must not clear it first.
        .visionConfirmationDialog(
            title: strings.t(.researchMappingRemove),
            message: { mapping in
                strings.t(
                    .researchMappingRemoveDesc, ["provider": mapping.provider, "symbol": mapping.providerSymbol ?? "—"])
            },
            item: Binding(get: { model.mapping.pendingRemoval }, set: { _ in })
        ) { _ in
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.mapping.pendingRemoval = nil }
            VisionDialogAction(strings.t(.commonDelete), role: .destructive) {
                EventTask.start { await model.mapping.remove() }
            }
        }
        .visionDialog(
            isPresented: Binding(get: { model.action.isPresented }, set: { if !$0 { model.action.close() } }),
            metrics: VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0)
        ) {
            ResearchMarketActionSheet(model: model.action, shell: shell)
        }
        .visionDialog(
            isPresented: Binding(get: { watchlistAdd.isPresented }, set: { if !$0 { watchlistAdd.close() } }),
            metrics: VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0)
        ) {
            ResearchWatchlistAddSheet(model: watchlistAdd, shell: shell)
        }
    }
    private func rangeLabel(_ range: String) -> String {
        strings.t(.researchRange, of: range)
    }

    private var rangePicker: some View {
        VisionSegmentedControl(
            selection: Binding(
                get: { model.state.range.range },
                set: { shell.replace(with: .researchMarketLookup(model.selectRange($0))) }),
            values: ResearchRangeOption.lookup.map(\.range),
            title: { rangeLabel($0) }
        ).accessibilityLabel(strings.t(.marketPriceChart)).frame(maxWidth: 510)
    }

    private var retryButton: some View {
        Button(strings.t(.commonRetry)) {
            guard !retrying else { return }
            retrying = true
            EventTask.start {
                defer { retrying = false }
                await model.retryFailedReads()
            }
        }
        .buttonStyle(.vision(.outline, size: .sm))
        .disabled(retrying || model.isQuoteFetching || model.isChartFetching || model.isDetailFetching)
    }

    private var actionNotice: ScreenNotice? {
        guard !model.action.globalNoticesAttached else { return nil }
        guard let notice = model.action.notice else { return nil }
        var variables = notice.variables
        if let type = variables["type"] { variables["type"] = strings.t(.portfolioTxnType, of: type) }
        return .init(id: notice.id, kind: notice.kind, key: notice.key, variables: variables, detail: notice.detail)
    }
    private var addPortfolioButton: some View {
        Button(
            strings.t(model.existingHolding == nil ? "portfolio.addInvestment" : "form.addTransaction.title"),
            systemImage: "plus"
        ) {
            let date = VisionFormat.appDate(Date(), format: shell.settings.dateFormat, timeZone: .current)
            EventTask.start { await model.action.begin(notes: strings.t(.addInvFromMarketNotesDefault, ["date": date])) }
        }.buttonStyle(.visionPrimary)
    }
    private func quoteHero(_ quote: ResearchQuote) -> some View {
        VisionResponsiveColumns(weights: [3, 2], minimumPageWidth: 570, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                FlowLayout(spacing: 8) {
                    Text(quote.symbol).font(Font.visionTitle1).accessibilityAddTraits(
                        .isHeader)
                    if let type = quote.type, !type.isEmpty { VisionBadge(text: type, tone: .secondary, small: true) }
                    if let exchange = quote.exchange {
                        Text(exchange).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    }
                }
                if let name = quote.name { Text(name).foregroundStyle(theme.secondaryLabel) }
                FlowLayout(spacing: 12) {
                    if let price = quote.price {
                        Text(ResearchMarketDisplay.money(price, currency: quote.currency, shell: shell, digits: 2))
                            .font(.visionLargeTitle.monospacedDigit())
                    } else {
                        Text(verbatim: "—").font(.visionLargeTitle).foregroundStyle(theme.secondaryLabel)
                            .accessibilityLabel(strings.t(.researchUnavailable))
                    }
                    let changeLabel = quoteChangeLabel(quote)
                    if !changeLabel.isEmpty {
                        DeltaPill(quote.changePercent ?? quote.change ?? 0, label: changeLabel)
                    }
                }.padding(.top, 14)
                ResearchQuoteContext(
                    quote: quote, shell: shell, showSession: model.isOnline && model.errors["quote"] == nil,
                    showSparkline: model.chart?.currency != quote.currency)
            }
            VStack(alignment: .trailing, spacing: 6) {
                if let chart = model.chart, chart.currency == quote.currency {
                    let closes = chart.points.compactMap(\.close)
                    if closes.count > 1 {
                        AccountSparkline(points: closes, trend: AccountsModel.trend(closes))
                            .frame(maxWidth: 150).frame(height: 36)
                            .accessibilityHidden(true)
                        Text(rangeLabel(model.state.range.range))
                            .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                }
                if !model.isProviderAsset && model.isOnline && model.errors["quote"] == nil && quote.price != nil {
                    Label(strings.t(.marketAutoRefresh), systemImage: "clock").font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    private func quoteChangeLabel(_ quote: ResearchQuote) -> String {
        var parts: [String] = []
        if let amount = quote.change {
            parts.append(
                (amount >= 0 ? "+" : "")
                    + ResearchMarketDisplay.money(amount, currency: quote.currency, shell: shell, digits: 2))
        }
        if let percentage = quote.changePercent {
            parts.append(
                "(" + (percentage >= 0 ? "+" : "")
                    + VisionFormat.percent(percentage, digits: 2, locale: shell.settings.numberFormat.locale)
                    + ")")
        }
        return parts.joined(separator: " ")
    }
    private func tradingInfo(_ quote: ResearchQuote) -> some View {
        ResearchCard(title: strings.t(.marketTradingInfo)) {
            // `grid-cols-[repeat(auto-fit,minmax(min(100%,20rem),1fr))] gap-3`: two bordered lists.
            VisionResponsiveColumns(weights: [1, 1], minimumPageWidth: 700, spacing: 12) {
                VStack(spacing: 0) {
                    metric(
                        "market.open",
                        quote.open.map {
                            ResearchMarketDisplay.money($0, currency: quote.currency, shell: shell, digits: 2)
                        })
                    metric(
                        "market.dayHigh",
                        quote.dayHigh.map {
                            ResearchMarketDisplay.money($0, currency: quote.currency, shell: shell, digits: 2)
                        })
                    metric(
                        "market.dayLow",
                        quote.dayLow.map {
                            ResearchMarketDisplay.money($0, currency: quote.currency, shell: shell, digits: 2)
                        })
                    metric(
                        "market.prevClose",
                        quote.prevClose.map {
                            ResearchMarketDisplay.money($0, currency: quote.currency, shell: shell, digits: 2)
                        }, last: true)
                }.visionListSurface()
                VStack(spacing: 0) {
                    metric("market.volume", quote.volume.map { ResearchMarketDisplay.compact($0, shell: shell) })
                    metric("market.avgVolume", quote.avgVolume.map { ResearchMarketDisplay.compact($0, shell: shell) })
                    metric(
                        "market.52wRange",
                        quote.low52w.flatMap { low in
                            quote.high52w.map {
                                ResearchMarketDisplay.money(low, currency: quote.currency, shell: shell, digits: 2)
                                    + " – "
                                    + ResearchMarketDisplay.money($0, currency: quote.currency, shell: shell, digits: 2)
                            }
                        }, last: true)
                }.visionListSurface()
            }
        }
    }
    /// A `ListRow` (`min-h-10`): the label on the left, the value on the right, a hairline below
    /// every row but the last of its list.
    private func metric(_ key: String, _ value: String?, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    Text(strings.t(key)).foregroundStyle(theme.secondaryLabel).fixedSize()
                    Spacer()
                    Text(value ?? "—").monospacedDigit().foregroundStyle(theme.foreground).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(strings.t(key)).foregroundStyle(theme.secondaryLabel)
                    Text(value ?? "—").monospacedDigit().foregroundStyle(theme.foreground)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(strings.t(key))
            .accessibilityValue(value ?? strings.t(.researchUnavailable))
            .padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 40)
            if !last { VisionListDivider() }
        }
    }
}

enum ResearchMarketDisplay {
    @MainActor static func money(_ value: Decimal, currency: String, shell: NativeShellModel, digits: Int? = nil)
        -> String
    {
        ResearchMoney.text(
            value, currency: currency, locale: shell.settings.numberFormat.locale,
            fractionDigits: digits ?? shell.settings.showDecimalPlaces)
    }
    @MainActor static func number(_ value: Decimal, shell: NativeShellModel, digits: Int? = nil) -> String {
        value.formatted(
            Decimal.FormatStyle(locale: shell.settings.numberFormat.locale).precision(
                .fractionLength(0...(digits ?? shell.settings.showDecimalPlaces))))
    }
    @MainActor static func compact(_ value: Decimal, shell: NativeShellModel) -> String {
        value.formatted(
            Decimal.FormatStyle(locale: shell.settings.numberFormat.locale).notation(.compactName).precision(
                .fractionLength(0...shell.settings.showDecimalPlaces)))
    }
    static func date(_ value: Decimal) -> Date {
        Date(timeIntervalSince1970: NSDecimalNumber(decimal: value).doubleValue / 1000)
    }
}
