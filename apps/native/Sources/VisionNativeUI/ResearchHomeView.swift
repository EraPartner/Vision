public import SwiftUI
public import VisionNativeCore

public struct ResearchHomeView: View {
    let model: ResearchHomeModel
    let shell: NativeShellModel
    @State private var visible = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.visionTheme) private var theme
    public init(model: ResearchHomeModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    /// Quote and news polls run while the screen is shown, the app active and the user present (ADR-256 F5).
    private var polling: Bool { visible && scenePhase == .active && model.isOnline && !UserPresence.shared.isAway }
    private var locale: Locale { shell.settings.numberFormat.locale }
    public var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VisionPageHeader(
                        title: shell.strings.t(.researchTitle), subtitle: shell.strings.t(.researchSubtitle),
                        symbol: "binoculars")
                    ResearchSymbolSearchView(
                        text: Binding(get: { model.search.searchText }, set: { model.search.searchText = $0 }),
                        items: model.search.items, isOpen: model.search.isOpen,
                        isFetching: model.search.isSearching, showsLoading: false,
                        isUnavailable: model.search.meta?.source == "unavailable",
                        provider: model.search.meta?.provider,
                        placeholder: shell.strings.t(.researchSearchPlaceholder), autoFocus: true, shell: shell,
                        onSelect: { item in
                            if let symbol = item.symbol { shell.navigate(to: ResearchURLs.market(symbol)) }
                        }
                    ).frame(maxWidth: 760).zIndex(10)
                    snapshot(width: geometry.size.width)
                    // `grid grid-cols-1 gap-6 lg:grid-cols-3`: the watchlist spans two columns.
                    VisionResponsiveColumns(weights: [2, 1]) {
                        watchlist
                        ResearchNewsCard(
                            articles: model.news, isLoading: model.isNewsLoading, error: model.errors["news"],
                            isOnline: model.isOnline, shell: shell)
                    }
                }.padding(VisionPageLayout.padding).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: polling) {
            guard polling else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                await model.refreshQuotes()
            }
        }
        .task(id: polling ? "news-active" : "news-paused") {
            guard polling else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(600)) } catch { return }
                await model.loadNews(force: true)
            }
        }
    }
    private func snapshot(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(shell.strings.t(.researchMarketSnapshot)).font(.headline).foregroundStyle(theme.secondaryLabel)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 12), count: width >= 1024 ? 5 : width >= 640 ? 3 : 2),
                spacing: 12
            ) {
                ForEach(ResearchHomeModel.benchmarks, id: \.symbol) { benchmark in
                    let quote = model.benchmarkQuotes.first { $0.symbol == benchmark.symbol }
                    Button {
                        shell.navigate(to: ResearchURLs.market(benchmark.symbol))
                    } label: {
                        ResearchCard(padding: 16) {
                            HStack(alignment: .top, spacing: 6) {
                                Text(benchmark.label).font(.caption).foregroundStyle(theme.secondaryLabel).lineLimit(1)
                                Spacer(minLength: 0)
                                if let percent = quote?.changePercent { delta(percent) }
                            }
                            Text(
                                quote?.price.map { VisionFormat.decimal($0, fractionDigits: 2, locale: locale) } ?? "—"
                            )
                            .font(.researchCardTitle.monospacedDigit())
                            .foregroundStyle(quote?.price == nil ? theme.tertiaryLabel : theme.foreground)
                            if let change = quote?.change {
                                Text(
                                    (change > 0 ? "+" : "")
                                        + VisionFormat.decimal(change, fractionDigits: 2, locale: locale)
                                )
                                .font(.footnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                            }
                        }
                    }.buttonStyle(.plain).accessibilityLabel(benchmark.label)
                        // Each figure named, the percentage with its sign and percent mark, so a
                        // missing value cannot shift the others' meaning.
                        .accessibilityValue(spokenQuote(quote?.price, change: quote?.change, percent: quote?.changePercent))
                }
            }
        }
    }
    private var watchlist: some View {
        ResearchCard {
            HStack {
                Text(shell.strings.t(.researchWatchlistPreview)).font(.researchCardTitle)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if !model.watchlist.isEmpty {
                    Button {
                        shell.navigate(to: .researchWatchlist)
                    } label: {
                        HStack(spacing: 4) {
                            Text(shell.strings.t(.researchViewAll))
                            Image(systemName: "arrow.right").imageScale(.small).accessibilityHidden(true)
                        }
                    }.buttonStyle(.vision(.ghost, size: .sm))
                }
            }
            if model.watchlist.isEmpty {
                VisionEmptyState(symbol: "star", title: shell.strings.t(.researchWatchlistEmpty)) {
                    Button(shell.strings.t(.researchWatchlistEmptyCta), systemImage: "plus") {
                        shell.navigate(to: .researchWatchlist)
                    }.buttonStyle(.visionOutline)
                }.padding(.vertical, 28)
            } else {
                // The web inset list: one bordered surface, hairlines between rows.
                VStack(spacing: 0) {
                    ForEach(Array(model.watchlist.prefix(9).enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Divider() }
                        if let symbol = item.symbol, !symbol.isEmpty {
                            Button {
                                shell.navigate(to: ResearchURLs.market(symbol))
                            } label: {
                                watchlistRow(item)
                            }
                            .buttonStyle(.plain)
                        } else {
                            watchlistRow(item).opacity(0.6)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                        .fill(theme.foreground.opacity(0.02)))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                        .strokeBorder(theme.border.opacity(0.6), lineWidth: 1))
            }
        }
    }
    private func watchlistRow(_ item: ResearchWatchlistItem) -> some View {
        let quote = item.symbol.flatMap { symbol in model.watchlistQuotes.first { $0.symbol == symbol } }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.symbol ?? item.name).font(.callout.weight(.semibold))
                if item.symbol != nil { Text(item.name).font(.caption).foregroundStyle(theme.secondaryLabel) }
            }
            Spacer()
            if let price = quote?.price {
                MoneyText(
                    amount: price, currency: item.currency, settings: shell.settings, signed: false, colored: false
                )
                .font(.callout)
            } else {
                Text("—").foregroundStyle(theme.tertiaryLabel)
            }
            if let percent = quote?.changePercent { delta(percent) }
            if item.symbol != nil {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(theme.tertiaryLabel)
                    .accessibilityHidden(true)
            }
        }.padding(.vertical, 9).padding(.horizontal, 12).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }
    private func spokenQuote(_ price: Decimal?, change: Decimal?, percent: Decimal?) -> String {
        let strings = shell.strings
        var parts: [String] = []
        if let price {
            parts.append(
                strings.t(.researchBenchmarkSpokenPrice, ["value": VisionFormat.decimal(price, fractionDigits: 2, locale: locale)]))
        }
        if let change {
            let text = (change > 0 ? "+" : "") + VisionFormat.decimal(change, fractionDigits: 2, locale: locale)
            parts.append(strings.t(.researchBenchmarkSpokenChange, ["value": text]))
        }
        if let percent {
            parts.append((percent > 0 ? "+" : "") + VisionFormat.percent(percent, digits: 2, locale: locale))
        }
        return parts.joined(separator: ", ")
    }

    private func delta(_ value: Decimal) -> some View {
        DeltaPill(value, label: (value > 0 ? "+" : "") + VisionFormat.percent(value, digits: 2, locale: locale))
    }
}
