public import SwiftUI
public import VisionNativeCore

public struct ResearchWatchlistView: View, Sendable {
    let model: ResearchWatchlistModel
    let shell: NativeShellModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.visionTheme) private var theme
    public init(model: ResearchWatchlistModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                VisionPageHeader(
                    title: strings.t(.watchlistTitle), subtitle: strings.t(.watchlistSubtitle), symbol: "scope"
                ) {
                    addButton
                }
                if let items = model.page?.items, !items.isEmpty {
                    ResearchQuoteStatus(
                        received: nil, online: model.isOnline, loading: model.isQuotesLoading,
                        failed: model.quotesError != nil,
                        missing: items.contains { item in item.symbol.flatMap { model.quotes[$0]?.price } == nil },
                        strings: strings)
                }
                if model.error != nil {
                    ResearchCard {
                        HStack {
                            Text(strings.t(.commonLoadFailedRetry)).foregroundStyle(theme.destructive)
                            Spacer()
                            Button(strings.t(.commonRetry)) { EventTask.start { await model.load(force: true) } }
                                .buttonStyle(.vision(.outline, size: .sm)).disabled(model.isLoading)
                        }
                    }
                }
                if model.isLoading && model.page == nil {
                    ForEach(0..<3) { _ in ResearchCard { ProgressView().frame(maxWidth: .infinity).padding(20) } }
                } else if let page = model.page {
                    if page.items.isEmpty {
                        ResearchCard {
                            let lines = strings.t(.watchlistEmpty).components(separatedBy: "\n")
                            VisionEmptyState(
                                symbol: "scope", title: lines.first ?? "",
                                description: lines.dropFirst().joined(separator: "\n")
                            ) { addButton }
                        }
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(page.items.enumerated()), id: \.element.id) { index, item in
                                ResearchWatchlistRow(item: item, model: model, shell: shell)
                                if index < page.items.count - 1 { Divider() }
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
                            .visionCardBackground()
                    }
                }
            }.visionPageContent()
        }
        .visionDialog(
            isPresented: Binding(get: { model.add.isPresented }, set: { if !$0 { model.add.close() } }),
            metrics: VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0),
            accessibilityTitle: strings.t(.addWatchlistTitle)
        ) {
            ResearchWatchlistAddSheet(model: model.add, shell: shell)
        }
        .visionDialog(
            item: Binding(get: { model.selectedItem }, set: { if $0 == nil { model.closeChart() } }),
            metrics: VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0)
        ) { item in
            ResearchWatchlistChartSheet(model: model, item: item, shell: shell)
        }
        // The buttons decide: `deleteConfirmed()` reads `deletingItem`, so a dismissal must not
        // clear it before the confirming task runs.
        .visionConfirmationDialog(
            title: strings.t(.watchlistRemoveTitle),
            message: { item in
                strings.t(.watchlistRemoveDesc, ["name": ResearchWatchlistUI.name(item)])
            },
            item: Binding(get: { model.deletingItem }, set: { _ in })
        ) { _ in
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.deletingItem = nil }
            VisionDialogAction(strings.t(.watchlistRemoveConfirm), role: .destructive) {
                EventTask.start { await model.deleteConfirmed() }
            }
        }
        .overlay(alignment: .bottom) {
            NoticeBanner(notice: model.add.notice ?? model.notice, strings: strings) { id in
                model.add.clearNotice(id)
                model.clearNotice(id)
            }
        }
        .task(id: scenePhase == .active && !UserPresence.shared.isAway) {
            guard scenePhase == .active, !UserPresence.shared.isAway else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
                if scenePhase == .active && model.isOnline { await model.poll() }
            }
        }
    }
    private var addButton: some View {
        Button(strings.t(.watchlistAddButton), systemImage: "plus") {
            model.add.begin(numberFormat: shell.settings.numberFormat)
        }.buttonStyle(.visionPrimary)
    }
}

private struct ResearchWatchlistRow: View {
    let item: ResearchWatchlistItem
    let model: ResearchWatchlistModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var metric: ResearchWatchlistMetrics? { model.metrics[item.id.rawValue] }
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VisionSymbol(
                item.assetClass == OpenAPI.AssetClass.crypto.rawValue
                    ? "hexagon"
                    : item.assetClass == OpenAPI.AssetClass.metals.rawValue
                        ? VisionSymbol.goldBar : "chart.line.uptrend.xyaxis",
                size: 13
            )
            .foregroundStyle(theme.secondaryLabel).frame(width: 24).padding(.top, 4).accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    identity.frame(minWidth: 240, maxWidth: .infinity, alignment: .leading)
                    prices(.trailing).frame(minWidth: 180, alignment: .trailing)
                }
                // Stacked, the block fills the row and its prices align with the name: without
                // the frame the row shrank to its text and sat centred (#17).
                VStack(alignment: .leading, spacing: 12) {
                    identity
                    prices(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 5) {
                Button {
                    EventTask.start { await model.openChart(id: item.id) }
                } label: {
                    Image(systemName: "chart.xyaxis.line")
                }
                .buttonStyle(.vision(.ghost, size: .iconSm)).accessibilityLabel(
                    strings.t(.watchlistOpenChart) + ": " + ResearchWatchlistUI.name(item)
                )
                .help(strings.t(.watchlistOpenChart))
                Menu {
                    rowActions
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel(strings.t(.watchlistRowMenu, ["name": ResearchWatchlistUI.name(item)]))
            }.padding(.top, 4)
        }.padding(18).background(metric?.isAtOrBelowTarget == true ? theme.success.opacity(0.06) : .clear)
            .contentShape(Rectangle())
            .contextMenu { rowActions }
    }
    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private var rowActions: some View {
        Button(strings.t(.watchlistOpenChart), systemImage: "chart.xyaxis.line") {
            EventTask.start { await model.openChart(id: item.id) }
        }
        Button(strings.t(.watchlistOpenLookup), systemImage: "magnifyingglass", action: lookup).disabled(
            item.symbol?.isEmpty ?? true)
        Divider()
        Button(strings.t(.ariaRemoveFromWatchlist), systemImage: "trash", role: .destructive) {
            model.deletingItem = item
        }
        .disabled(model.isMutating)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let symbol = item.symbol, !symbol.isEmpty {
                    Button(action: lookup) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(symbol).font(.visionBody.monospaced().weight(.semibold))
                            if symbol != ResearchWatchlistUI.name(item) {
                                Text(ResearchWatchlistUI.name(item)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                            }
                        }
                    }.buttonStyle(.visionLink).multilineTextAlignment(.leading)
                } else {
                    Text(ResearchWatchlistUI.name(item)).font(.headline)
                }
            }
            Text(assetClassLabel(item.assetClass)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            if let value = metric?.sinceAddedPercent {
                HStack(spacing: 6) {
                    Text(
                        strings.t(
                            "watchlist.sinceAdded",
                            ["date": VisionFormat.appDate(item.createdAt, format: shell.settings.dateFormat)]))
                    DeltaPill(
                        value, label: (value > 0 ? "+" : "") + ResearchWatchlistUI.percent(value, digits: 1, shell: shell))
                }.font(.visionCaption)
            }
            if let notes = item.notes, !notes.isEmpty {
                Text(notes).font(.visionCaption).foregroundStyle(theme.secondaryLabel).fixedSize(
                    horizontal: false, vertical: true)
            }
        }
    }
    private func prices(_ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 5) {
            if let quote = item.symbol.flatMap({ model.quotes[$0] }), let price = quote.price {
                Text(ResearchMarketDisplay.money(price, currency: quote.currency, shell: shell)).font(.headline).monospacedDigit()
                ResearchQuoteContext(quote: quote, shell: shell, showSession: !model.quotesUnavailable)
            } else {
                Text("—").font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                    .accessibilityLabel(strings.t(.watchlistQuoteUnavailable))
            }
            Text(
                strings.t(.watchlistTargetPrice) + " "
                    + ResearchWatchlistUI.money(item.targetPrice, currency: item.currency, shell: shell)
            )
            .font(.visionFootnote).monospacedDigit().foregroundStyle(theme.secondaryLabel)
            if let percent = metric?.absoluteDistancePercent, let signed = metric?.distancePercent, signed < 0 {
                Label(ResearchWatchlistUI.percent(percent, digits: 1, shell: shell) + " "
                    + strings.t(.watchlistChartBelowTarget), systemImage: "checkmark")
                    .font(.visionCaption.weight(.medium)).foregroundStyle(theme.success)
            } else if metric?.isAtOrBelowTarget == true {
                Label(strings.t(.watchlistAtTargetShort), systemImage: "checkmark").font(.caption2.weight(.medium))
                    .foregroundStyle(theme.success).padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(theme.success.opacity(0.15)))
                    .overlay(Capsule().strokeBorder(theme.success.opacity(0.3), lineWidth: 1))
                    .help(strings.t(.watchlistAtTarget))
            } else if let percent = metric?.absoluteDistancePercent, let signed = metric?.distancePercent, signed > 0 {
                DeltaPill(
                    signed,
                    label: ResearchWatchlistUI.percent(percent, digits: 1, shell: shell) + " "
                        + strings.t(.watchlistAboveTarget), invert: true)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
    /// `addWatchlist.<class>` covers the four classes the add form offers; a row may also carry
    /// another portfolio asset class (bond, savings, real_estate).
    private func assetClassLabel(_ value: String) -> String {
        for key in ["addWatchlist." + value, "portfolio.assetClass." + value] where strings.t(key) != key {
            return strings.t(key)
        }
        return value
    }
    private func lookup() {
        guard let symbol = item.symbol else { return }
        shell.navigate(to: .researchMarketLookup(.init(symbol: symbol)))
    }
}

enum ResearchWatchlistUI {
    static func name(_ item: ResearchWatchlistItem) -> String { item.name.isEmpty ? item.symbol ?? "" : item.name }
    @MainActor static func money(_ value: Decimal, currency: CurrencyCode, shell: NativeShellModel) -> String {
        VisionFormat.currency(
            value, code: currency, locale: shell.settings.numberFormat.locale,
            fractionDigits: shell.settings.showDecimalPlaces)
    }
    @MainActor static func percent(_ value: Decimal, digits: Int, shell: NativeShellModel) -> String {
        VisionFormat.percent(value, digits: digits, locale: shell.settings.numberFormat.locale)
    }
}
