public import SwiftUI
public import VisionNativeCore

public struct ResearchHomeView: View, Sendable {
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
                        isUnavailable: model.search.meta?.isUnavailable == true,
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
                            articles: model.news, reads: model.newsReads, isLoading: model.isNewsLoading, error: model.errors["news"],
                            isOnline: model.isOnline, shell: shell)
                    }
                }.visionPageContent(maxWidth: VisionPageLayout.dashboardWidth)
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
            ResearchQuoteStatus(
                received: model.benchmarkQuotes.allSatisfy { $0.price == nil } ? nil : model.benchmarkQuotesReceived,
                online: model.isOnline, loading: model.isBenchmarksLoading, failed: model.errors["benchmarks"] != nil,
                missing: ResearchHomeModel.benchmarks.contains { benchmark in
                    !model.benchmarkQuotes.contains { $0.symbol == benchmark.symbol && $0.price != nil }
                }, strings: shell.strings)
            let columns = width >= 1060 ? 5 : width >= 660 ? 3 : width >= 440 ? 2 : 1
            let benchmarks = ResearchHomeModel.benchmarks
            ForEach(Array(stride(from: 0, to: benchmarks.count, by: columns)), id: \.self) { start in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(benchmarks.dropFirst(start).prefix(columns), id: \.symbol) { benchmark in
                        snapshotTile(benchmark).frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func snapshotTile(_ benchmark: ResearchBenchmark) -> some View {
        let quote = model.benchmarkQuotes.first { $0.symbol == benchmark.symbol }
        let context = ResearchQuoteContext(
            quote: quote, shell: shell, showSession: model.isOnline && model.errors["benchmarks"] == nil)
        return Button {
            shell.navigate(to: ResearchURLs.market(benchmark.symbol))
        } label: {
            ResearchCard(padding: 16) {
                FlowLayout(spacing: 6) {
                    Text(benchmark.label).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    if let percent = quote?.changePercent { delta(percent) }
                }
                Text(
                    quote?.price.map { VisionFormat.decimal($0, fractionDigits: 2, locale: locale) } ?? "—"
                )
                .font(.researchCardTitle.monospacedDigit())
                .foregroundStyle(quote?.price == nil ? theme.tertiaryLabel : theme.foreground)
                if let rawChange = quote?.change {
                    let change = VisionFormat.displayValue(rawChange, fractionDigits: 2)
                    Text(
                        (change > 0 ? "+" : "")
                            + VisionFormat.decimal(change, fractionDigits: 2, locale: locale)
                    )
                    .font(.visionFootnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                }
                context
            }
        }.buttonStyle(.plain).accessibilityLabel(benchmark.label)
            .accessibilityHint(context.description)
            // Each figure named, the percentage with its sign and percent mark, so a
            // missing value cannot shift the others' meaning.
            .accessibilityValue(spokenQuote(quote?.price, change: quote?.change, percent: quote?.changePercent))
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
            if model.isWatchlistLoading && model.watchlist.isEmpty {
                ProgressView(shell.strings.t(.commonLoading)).controlSize(.small)
            } else if model.errors["watchlist"] != nil && model.watchlist.isEmpty {
                Text(shell.strings.t(.commonLoadFailedRetry)).foregroundStyle(theme.secondaryLabel)
                Button(shell.strings.t(.commonRetry)) { EventTask.start { await model.load(force: true) } }
                    .buttonStyle(.vision(.outline, size: .sm))
            } else if model.watchlist.isEmpty {
                VisionEmptyState(symbol: "star", title: shell.strings.t(.researchWatchlistEmpty)) {
                    Button(shell.strings.t(.researchWatchlistEmptyCta), systemImage: "plus") {
                        shell.navigate(to: .researchWatchlist)
                    }.buttonStyle(.visionOutline)
                }.padding(.vertical, 28)
            } else {
                ResearchQuoteStatus(
                    received: model.watchlistQuotes.allSatisfy { $0.price == nil } ? nil : model.watchlistQuotesReceived,
                    online: model.isOnline, loading: model.isWatchlistQuotesLoading,
                    failed: model.errors["quotes"] != nil || model.errors["watchlist"] != nil,
                    missing: model.watchlistPreview.compactMap(\.symbol).contains { symbol in
                        !model.watchlistQuotes.contains { $0.symbol == symbol && $0.price != nil }
                    }, strings: shell.strings)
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
                // Tint only, like the shared inset lists: no outline inside the card (#13, #15).
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
                        .fill(theme.foreground.opacity(0.025)))
            }
        }
    }
    private func watchlistRow(_ item: ResearchWatchlistItem) -> some View {
        let quote = item.symbol.flatMap { symbol in model.watchlistQuotes.first { $0.symbol == symbol } }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.symbol ?? item.name).font(.visionCallout.weight(.semibold))
                if item.symbol != nil { Text(item.name).font(.visionCaption).foregroundStyle(theme.secondaryLabel) }
                ResearchQuoteContext(
                    quote: quote, shell: shell, showSession: model.isOnline && model.errors["quotes"] == nil)
            }
            Spacer()
            if let quote, let price = quote.price {
                Text(ResearchMarketDisplay.money(price, currency: quote.currency, shell: shell))
                    .font(.visionCallout)
            } else {
                Text("—").foregroundStyle(theme.tertiaryLabel)
            }
            if let percent = quote?.changePercent { delta(percent) }
            if item.symbol != nil {
                Image(systemName: "chevron.right").font(.visionCaption).foregroundStyle(theme.tertiaryLabel)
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
            let shown = VisionFormat.displayValue(change, fractionDigits: 2)
            let text = (shown > 0 ? "+" : "") + VisionFormat.decimal(shown, fractionDigits: 2, locale: locale)
            parts.append(strings.t(.researchBenchmarkSpokenChange, ["value": text]))
        }
        if let percent {
            parts.append(deltaLabel(percent))
        }
        return parts.isEmpty ? strings.t(.researchMappingStatusUnavailable) : parts.joined(separator: ", ")
    }

    private func deltaLabel(_ value: Decimal) -> String {
        let shown = VisionFormat.displayValue(value, fractionDigits: 2)
        return (shown > 0 ? "+" : "") + VisionFormat.percent(shown, digits: 2, locale: locale)
    }

    private func delta(_ value: Decimal) -> some View {
        DeltaPill(VisionFormat.displayValue(value, fractionDigits: 2), label: deltaLabel(value))
    }
}
