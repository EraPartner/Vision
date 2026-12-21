public import SwiftUI
public import VisionNativeCore

public struct ResearchCompareView: View {
    @Bindable var model: ResearchCompareModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    public init(model: ResearchCompareModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                VisionPageHeader(
                    title: strings.t(.researchCompareTitle), subtitle: strings.t(.researchCompareSubtitle),
                    symbol: VisionPageSymbol.of("/research/compare", fallback: "arrow.triangle.swap"))
                VStack(alignment: .leading, spacing: 10) {
                    if !model.state.symbols.isEmpty {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { selectedSymbols }
                            VStack(alignment: .leading, spacing: 8) { selectedSymbols }
                        }.accessibilityLabel(strings.t(.researchCompareSelected))
                    }
                    if model.state.symbols.count < Destination.Compare.maximumSymbols {
                        ResearchSymbolSearchView(
                            text: Binding(get: { model.search.searchText }, set: { model.search.searchText = $0 }),
                            items: model.search.items, isOpen: model.search.isOpen,
                            isFetching: model.search.isSearching,
                            isUnavailable: model.search.meta?.source == "unavailable",
                            isError: model.search.error != nil,
                            provider: model.search.meta?.provider,
                            placeholder: strings.t(.researchCompareAddPlaceholder),
                            // `leadingIcon={<Plus />}` on each result.
                            leadingSymbol: "plus", shell: shell,
                            onSelect: { item in
                                if let symbol = item.symbol { replace(model.addSymbol(symbol)) }
                            }
                        )
                        .frame(maxWidth: 760, alignment: .leading)
                    }
                }
                // The results popup hangs below the search box as an overlay. `zIndex` orders only
                // siblings, so this whole block must sit above the cards that follow it; otherwise
                // the empty-state card draws over the popup and takes its clicks.
                .zIndex(model.search.isOpen ? 1 : 0)
                if model.state.symbols.isEmpty {
                    ResearchCard {
                        VisionEmptyState(
                            symbol: VisionPageSymbol.of("/research/compare", fallback: "arrow.triangle.swap"),
                            title: strings.t(.researchCompareStartTitle),
                            description: strings.t(.researchCompareStartHint), compact: true
                        ) {}.padding(.vertical, 8)
                        ResearchInstrumentShortcuts(shell: shell) { symbol in
                            replace(model.addSymbol(symbol))
                        }
                    }
                } else {
                    VisionSegmentedControl(
                        selection: Binding(get: { model.state.tab }, set: { replace(model.selectTab($0)) }),
                        options: [
                            VisionSegmentOption(value: ResearchCompareTab.performance, title: strings.t(.researchCompareTabPerformance)),
                            VisionSegmentOption(
                                value: ResearchCompareTab.fundamentals, title: strings.t(.researchCompareTabFundamentals)),
                        ]
                    ).accessibilityLabel(strings.t(.researchCompareTitle)).frame(maxWidth: 440)
                    if model.state.tab == .fundamentals {
                        ResearchCompareFundamentalsView(model: model, shell: shell)
                    } else {
                        performance
                    }
                }
            }.visionPageContent()
        }
    }
    private var selectedSymbols: some View {
        Group {
            if model.state.symbols.isEmpty {
                Text(strings.t(.researchCompareEmpty)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            }
            ForEach(Array(model.state.symbols.enumerated()), id: \.element) { index, symbol in
                HStack(spacing: 6) {
                    Circle().fill(ResearchCompareStyle.color(index, palette: theme.palette)).frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(symbol).font(.visionCallout.monospaced())
                    Button {
                        replace(model.removeSymbol(symbol))
                    } label: {
                        Image(systemName: "xmark").font(.visionCaption)
                    }
                    .buttonStyle(.plain).accessibilityLabel(
                        strings.t(.researchCompareRemoveSymbol, ["symbol": symbol]))
                }.padding(.horizontal, 10).padding(.vertical, 7)
                    .background(theme.foreground.opacity(0.055), in: Capsule())
            }
        }
    }
    private var performance: some View {
        VStack(alignment: .leading, spacing: 20) {
            ResearchCard {
                HStack {
                    Text(strings.t(.researchCompareRebased)).font(.researchCardTitle)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    VisionSegmentedControl(
                        selection: Binding(get: { model.state.range }, set: { replace(model.selectRange($0)) }),
                        values: Destination.Compare.ranges, title: { strings.t("research.range." + $0) }
                    ).accessibilityLabel(strings.t(.researchCompareRebased)).frame(maxWidth: 360)
                }
                Text(strings.t(.researchCompareRebasedHint)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                if model.isLoading || model.isPreparing && model.presentation == nil {
                    ProgressView().frame(maxWidth: .infinity).frame(height: 340).accessibilityLabel(
                        strings.t(.commonLoading))
                } else if let data = model.presentation, !data.rows.isEmpty {
                    ResearchCompareChartView(data: data, shell: shell)
                } else {
                    Text(strings.t(.marketNoChartData)).foregroundStyle(theme.secondaryLabel).frame(
                        maxWidth: .infinity
                    ).frame(height: 340)
                }
                if let error = model.presentationError {
                    Text(error).font(.visionCallout).foregroundStyle(theme.destructive).textSelection(.enabled)
                }
            }
            ResearchCompareStatisticsView(model: model, shell: shell)
            if model.state.symbols.count >= 2 {
                ResearchCompareCorrelationView(model: model, shell: shell)
            }
        }
    }
    private func replace(_ next: Destination.Compare) { shell.replace(with: .researchCompare(next)) }
}

enum ResearchCompareStyle {
    static func color(_ index: Int, palette: ThemePalette) -> Color {
        let colors = [palette.chart1, palette.chart2, palette.chart3, palette.chart4, palette.chart5, palette.chart6]
        return Color(token: colors[index % colors.count])
    }
    /// A fixed number of fraction digits. Pass the app's number-format locale for anything shown
    /// beside app-localized figures; without it the decimals are POSIX (`1234.50`).
    static func fixed(_ value: Decimal?, digits: Int = 2, locale: Locale? = nil) -> String {
        guard let value, !value.isNaN else { return "—" }
        if let locale {
            return value.formatted(
                Decimal.FormatStyle(locale: locale).precision(.fractionLength(digits)).grouping(.never)
                    .rounded(rule: .toNearestOrAwayFromZero))
        }
        let formatter = fixedFormatters.indices.contains(digits) ? fixedFormatters[digits] : fixedFormatter(digits)
        return formatter.string(from: NSDecimalNumber(decimal: value)) ?? VisionFormat.plain(value)
    }
    /// Table cells format one value each; the common digit counts reuse prebuilt formatters,
    /// which are never mutated after creation (NumberFormatter is thread-safe for formatting).
    private static let fixedFormatters: [NumberFormatter] = (0...4).map {
        ResearchCompareStyle.fixedFormatter($0)
    }
    private static func fixedFormatter(_ digits: Int) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        formatter.roundingMode = .halfUp
        return formatter
    }
    static func percent(_ value: Decimal?, settings: NativeAppSettings, signed: Bool = false) -> String {
        guard let value, !value.isNaN else { return "—" }
        let display = value * 100  // Presentation scaling only; the server supplies the fraction.
        let style = Decimal.FormatStyle(locale: settings.numberFormat.locale).precision(.fractionLength(2)).rounded(
            rule: .toNearestOrAwayFromZero)
        return display.formatted(signed ? style.sign(strategy: .always(includingZero: false)) : style) + "%"
    }
    static func compact(_ value: Decimal?) -> String {
        guard let value, !value.isNaN else { return "—" }
        let absolute = value < 0 ? -value : value
        for (threshold, suffix) in [
            (Decimal(1_000_000_000_000), "T"), (Decimal(1_000_000_000), "B"), (Decimal(1_000_000), "M"),
        ] {
            if absolute >= threshold { return fixed(value / threshold) + suffix }
        }
        return VisionFormat.plain(value)
    }
    static func date(_ timestamp: Decimal) -> Date {
        Date(timeIntervalSince1970: NSDecimalNumber(decimal: timestamp).doubleValue / 1000)
    }
    static func dateLabel(_ timestamp: Decimal, settings: NativeAppSettings) -> String {
        VisionFormat.appDate(date(timestamp), format: settings.dateFormat, timeZone: .current)
    }
}
