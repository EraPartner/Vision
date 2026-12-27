public import SwiftUI
public import VisionNativeCore

public struct ResearchMarketsView: View, Sendable {
    let model: ResearchMarketsModel
    let shell: NativeShellModel
    @State private var visible = false
    /// The breakpoint the page width reaches.
    @State private var width: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.visionTheme) private var theme
    public init(model: ResearchMarketsModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var selection: String { model.region.rawValue + "|" + model.sector }
    private var polling: String {
        visible && scenePhase == .active && model.isOnline && !UserPresence.shared.isAway ? selection : "paused"
    }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                VisionPageHeader(
                    title: shell.strings.t(.researchMarketsTitle),
                    subtitle: shell.strings.t(.researchMarketsSubtitle),
                    symbol: "globe")
                filters
                ResearchQuoteStatus(
                    received: model.quotes.allSatisfy { $0.price == nil } ? nil : model.quotesReceived,
                    online: model.isOnline, loading: model.isLoading, failed: model.error != nil,
                    missing: model.symbols.contains { symbol in
                        !model.quotes.contains { $0.symbol == symbol && $0.changePercent != nil }
                    }, strings: shell.strings)
                ForEach(Array(model.groups.enumerated()), id: \.offset) { _, group in
                    VStack(alignment: .leading, spacing: 12) {
                        if model.groups.count > 1, let key = group.titleKey {
                            Text(shell.strings.t(key)).font(.headline).foregroundStyle(theme.secondaryLabel)
                                .accessibilityAddTraits(.isHeader)
                        }
                        if group.entries.isEmpty {
                            ResearchCard {
                                VisionEmptyState(symbol: "globe", title: shell.strings.t(.researchMarketsEmpty)) {}
                                    .padding(.vertical, 24)
                            }
                        } else {
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(group.entries, id: \.symbol) { entry in tile(entry) }
                            }
                        }
                    }
                }
            }.visionPageContent(maxWidth: VisionPageLayout.dashboardWidth)
        }
        .onGeometryChange(for: CGFloat.self) {
            VisionBreakpoint.reached(
                $0.size.width, VisionBreakpoint.sm, VisionBreakpoint.md, VisionBreakpoint.lg)
        } action: {
            width = $0
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: polling) {
            guard polling != "paused" else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                await model.refreshQuotes()
            }
        }
    }
    private var columns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 10),
            count: width >= 1120 ? 6 : width >= 800 ? 4 : width >= 620 ? 3 : width >= 400 ? 2 : 1)
    }
    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                region
                sector
            }
            VStack(alignment: .leading, spacing: 12) {
                region
                sector
            }
        }
    }
    private var region: some View {
        VisionSegmentedControl(
            selection: Binding(get: { model.region }, set: { model.region = $0 }),
            options: ResearchMarketCatalog.regionOptions.map { option in
                VisionSegmentOption(
                    value: ResearchMarketRegion(rawValue: option.id) ?? .worldwide,
                    title: shell.strings.t(option.labelKey))
            }
        ).accessibilityLabel(shell.strings.t(.researchMarketsRegions))
    }
    private var sector: some View {
        VisionSelect(
            selection: Binding(get: { model.sector }, set: { model.sector = $0 }),
            options: ResearchMarketCatalog.sectorOptions.map {
                VisionSelectOption(value: $0.id, title: shell.strings.t($0.labelKey))
            }, accessibilityLabel: shell.strings.t(.researchMarketsSectors), expands: true
        ).frame(width: 220)
    }
    private func tile(_ entry: ResearchMarketEntry) -> some View {
        let quote = model.quotes.first { $0.symbol == entry.symbol }
        let context = ResearchQuoteContext(
            quote: quote, shell: shell, showSession: model.isOnline && model.error == nil)
        let percent = quote?.changePercent.map {
            VisionFormat.displayValue($0, fractionDigits: 2)
        }
        let held = model.isHeld(entry.symbol)
        let color = (percent ?? 0) == 0 ? theme.secondaryLabel : (percent ?? 0) > 0 ? theme.gain : theme.loss
        // The percentage only controls drawing opacity; raw Decimal stays in the readout.
        let intensity = min(abs(NSDecimalNumber(decimal: percent ?? 0).doubleValue) / 3, 1)
        let alpha = 0.04 + intensity * 0.14
        return Button {
            shell.navigate(to: ResearchURLs.market(entry.symbol))
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(entry.label).font(.visionCaption).lineLimit(2, reservesSpace: true).foregroundStyle(theme.secondaryLabel)
                    Spacer(minLength: 0)
                    if held {
                        Image(systemName: "star.fill").font(.visionCaption).foregroundStyle(
                            Color(token: theme.palette.accent)
                        ).accessibilityHidden(
                            true)
                    }
                }
                if let percent {
                    Text(
                        (percent == 0 ? "" : percent > 0 ? "+" : "−")
                            + VisionFormat.percent(abs(percent), digits: 2, locale: shell.settings.numberFormat.locale)
                    )
                    .font(Font.visionTitle1.monospacedDigit())
                } else {
                    Text("—").font(Font.visionTitle1).foregroundStyle(theme.tertiaryLabel)
                }
                Text(entry.symbol).font(.visionCaption.monospaced()).foregroundStyle(theme.secondaryLabel).lineLimit(1)
                context
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if percent != nil {
                        LinearGradient(
                            colors: [color.opacity(alpha), color.opacity(alpha * 0.45)], startPoint: .topLeading,
                            endPoint: .bottomTrailing)
                    } else {
                        theme.foreground.opacity(0.03)
                    }
                }.clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card).stroke(
                        held ? Color(token: theme.palette.accent).opacity(0.7) : theme.border.opacity(0.4)))
        }.buttonStyle(.plain)
            .accessibilityHint(context.description)
            .accessibilityLabel(entry.label + (held ? ", " + shell.strings.t(.researchMarketsHeld) : ""))
            .accessibilityValue(
                percent.map { VisionFormat.percent($0, digits: 2, locale: shell.settings.numberFormat.locale) }
                    ?? shell.strings.t(.researchMappingStatusUnavailable))
    }
}

struct ResearchQuoteContext: View {
    let quote: ResearchQuote?
    let shell: NativeShellModel
    let showSession: Bool
    var showSparkline = true
    @Environment(\.visionTheme) private var theme

    private func timestamp(_ time: Date) -> String {
        let day = VisionFormat.appDate(time, format: shell.settings.dateFormat)
        let clock = VisionFormat.time(time, locale: shell.settings.numberFormat.locale, timeZone: .current)
        return day + " " + clock
    }

    private func sessionLabel(_ session: ResearchMarketObservation.Session?) -> String? {
        guard showSession, let session else { return nil }
        switch session {
        case .regular: return shell.strings.t(.researchMarketRegular)
        case .pre: return shell.strings.t(.researchMarketPre)
        case .post: return shell.strings.t(.researchMarketPost)
        case .closed: return shell.strings.t(.researchMarketClosed)
        }
    }

    private func sampleLabel(_ observation: ResearchMarketObservation) -> String? {
        guard showSparkline, let from = observation.from else { return nil }
        return shell.strings.t(
            .researchMarketSamples, ["from": timestamp(from), "to": timestamp(observation.time)])
    }

    var description: String {
        guard let observation = quote?.observation else { return "" }
        return [
            shell.strings.t(.researchMarketAsOf, ["date": timestamp(observation.time)]),
            sessionLabel(observation.session), sampleLabel(observation),
        ].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        if let observation = quote?.observation {
            VStack(alignment: .leading, spacing: 3) {
                if let label = sampleLabel(observation) {
                    AccountSparkline(points: observation.prices, trend: AccountsModel.trend(observation.prices))
                        .frame(width: 92, height: 22).help(label).accessibilityLabel(label)
                }
                if let state = sessionLabel(observation.session) { Text(state) }
                Text(shell.strings.t(.researchMarketAsOf, ["date": timestamp(observation.time)]))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
        }
    }
}

struct ResearchQuoteStatus: View {
    let received: Date?
    let online: Bool
    let loading: Bool
    let failed: Bool
    let missing: Bool
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme
    var body: some View {
        Group {
            if !online {
                Label(strings.t(.researchQuotesOffline), systemImage: "wifi.slash")
            } else if loading {
                ProgressView(strings.t(.commonLoading)).controlSize(.small)
            } else if failed {
                Label(strings.t(.researchQuotesFailed), systemImage: "exclamationmark.triangle")
            } else if missing {
                Label(strings.t(.researchQuotesMissing), systemImage: "info.circle")
            }
        }.font(.visionCallout).foregroundStyle(theme.secondaryLabel)
        if let received {
            TimelineView(.periodic(from: received, by: 60)) { context in
                let minutes = Int(context.date.timeIntervalSince(received) / 60)
                if minutes >= 1 {
                    Label(strings.t(.researchQuotesAge, ["minutes": String(minutes)]), systemImage: "clock")
                        .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                }
            }
        }
    }
}
