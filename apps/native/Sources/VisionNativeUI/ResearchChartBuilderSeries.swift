import SwiftUI
import VisionNativeCore

struct ResearchChartBuilderSeriesView: View {
    @Bindable var model: ResearchChartBuilderModel
    let shell: NativeShellModel
    /// Whether the recent and portfolio symbol shortcuts can add a series (storage loaded).
    var shortcutsEnabled = true
    @State private var showsEconomicHelp = false
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    private var strings: any Localizing { shell.strings }
    private let providers = ["", "yahoo", "twelve_data", "finnhub", "fmp", "alpha_vantage"]
    var body: some View {
        ResearchCard(title: strings.t(.researchBuilderSeries)) {
            // One instruction at a time: the start help and the empty hint both said to add
            // symbols, one under the other (#257).
            if !model.state.series.isEmpty {
                Text(strings.t(.researchBuilderStartHelp)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            }
            ForEach(Array(model.state.series.enumerated()), id: \.element.id) { index, series in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        ChartSeriesSwatch(
                            color: ResearchCompareStyle.color(index, palette: theme.palette),
                            pattern: withoutColor && series.type == .line ? .line(index) : nil)
                        Text(series.macro?.title ?? series.symbol).font(.visionCallout.weight(.medium)).lineLimit(2).help(
                            series.macro?.title ?? series.symbol)
                        if series.field == .volume {
                            Text(strings.t(.researchBuilderVolume)).font(.visionCaption).foregroundStyle(
                                theme.secondaryLabel)
                        }
                        Spacer()
                        Menu {
                            Button(strings.t(.researchBuilderRemoveSeries), role: .destructive) {
                                model.removeSeries(id: series.id)
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuIndicator(.hidden).accessibilityLabel(strings.t(.researchBuilderSeriesMenu, ["name": label(series)]))
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { seriesControls(series) }
                        VStack(alignment: .leading, spacing: 10) { seriesControls(series) }
                    }
                }.padding(.vertical, 8)
            }
            if model.state.series.isEmpty {
                Text(strings.t(.researchBuilderEmptyHint)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            }
            if model.state.series.count < 5 { ResearchChartBuilderSearchView(model: model, shell: shell) }
            // Inside the card, under the search it shortcuts, not loose below it (#258).
            if model.state.series.isEmpty {
                ResearchInstrumentShortcuts(shell: shell) { model.addSeries(symbol: $0) }
                    .disabled(!shortcutsEnabled)
            }
            DisclosureGroup(isExpanded: $showsEconomicHelp) {
                Text(strings.t(.researchBuilderEconomicHint)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                    .padding(.top, 8)
            } label: {
                Text(strings.t(.researchBuilderSourceHelp)).font(.visionCallout)
            }
            if model.state.series.contains(where: { $0.field == .price }) {
                ResearchChartBuilderIndicatorsView(model: model, shell: shell)
            }
        }.disabled(!model.isStorageLoaded || model.isStorageAction).zIndex(model.isSearchOpen ? 20 : 0)
    }
    @ViewBuilder private func seriesControls(_ series: ResearchChartBuilderSeries) -> some View {
        if series.field != .volume {
            VisionSelect(
                selection: field(series, \.type), options: typeOptions(series),
                accessibilityLabel: strings.t(.customChartChartType) + ": " + label(series)
            ).frame(minWidth: 110)
        }
        VisionSelect(
            selection: field(series, \.axis),
            options: [
                VisionSelectOption(value: ResearchChartAxis.left, title: strings.t(.researchBuilderAxisLeft)),
                VisionSelectOption(value: ResearchChartAxis.right, title: strings.t(.researchBuilderAxisRight)),
            ], accessibilityLabel: strings.t(.researchBuilderAxisLabel) + ": " + label(series)
        ).frame(minWidth: 120)
        if let macro = series.macro {
            VisionBadge(text: macro.provider.capitalized, tone: .secondary, small: true)
                .accessibilityLabel(strings.t(.researchBuilderProviderLabel) + ": " + macro.provider)
            if let month = model.snapshots[series.fetchKey]?.data.lastMonth(format: shell.settings.dateFormat) {
                Text(strings.t(.researchBuilderLastValue, ["month": month])).font(.visionCaption)
                    .foregroundStyle(theme.secondaryLabel)
            }
        } else {
            VisionSelect(
                selection: field(series, \.provider), options: providerOptions,
                accessibilityLabel: strings.t(.researchBuilderProviderLabel) + ": " + label(series)
            ).frame(minWidth: 150)
            // Another provider answers when the chosen one has no key or no data (ADR-081).
            ResearchProvenanceBadge(meta: model.snapshots[series.fetchKey]?.meta, shell: shell)
        }
    }
    private func typeOptions(_ series: ResearchChartBuilderSeries) -> [VisionSelectOption<ResearchChartSeriesKind>] {
        var options = [
            VisionSelectOption(value: ResearchChartSeriesKind.line, title: strings.t(.researchBuilderTypeLine)),
            VisionSelectOption(value: ResearchChartSeriesKind.area, title: strings.t(.researchBuilderTypeArea)),
        ]
        if series.macro == nil {
            options.append(
                VisionSelectOption(value: ResearchChartSeriesKind.candlestick, title: strings.t(.researchBuilderTypeCandlestick)))
        }
        return options
    }
    private var providerOptions: [VisionSelectOption<String>] {
        providers.map { provider in
            VisionSelectOption(
                value: provider,
                title: provider.isEmpty
                    ? strings.t(.researchBuilderProviderAuto) : provider.replacingOccurrences(of: "_", with: " "))
        }
    }
    private func field<Value>(
        _ series: ResearchChartBuilderSeries, _ path: WritableKeyPath<ResearchChartBuilderSeries, Value>
    ) -> Binding<Value> {
        .init(
            get: { model.state.series.first { $0.id == series.id }?[keyPath: path] ?? series[keyPath: path] },
            set: { value in model.updateSeries(id: series.id) { $0[keyPath: path] = value } })
    }
    private func label(_ series: ResearchChartBuilderSeries) -> String {
        (series.macro?.title ?? series.symbol)
            + (series.field == .volume ? " (" + strings.t(.researchBuilderVolume) + ")" : "")
    }
}

struct ResearchChartBuilderIndicatorsView: View {
    private func indicatorHelp(_ kind: ResearchChartIndicatorKind) -> String {
        switch kind {
        case .sma: return strings.t(.researchBuilderSmaHelp)
        case .ema: return strings.t(.researchBuilderEmaHelp)
        case .bollinger: return strings.t(.researchBuilderBandsHelp)
        }
    }

    @Bindable var model: ResearchChartBuilderModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            Text(strings.t(.researchBuilderIndicators)).font(.headline)
            Text(strings.t(.researchBuilderIndicatorHelp)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            FlowLayout(spacing: 8) {
                ForEach(ResearchChartIndicatorKind.allCases, id: \.self) { type in
                    Button {
                        model.addIndicator(type: type)
                    } label: {
                        Label(type.rawValue.uppercased(), systemImage: "plus")
                    }.buttonStyle(.vision(.outline, size: .sm)).disabled(model.state.indicators.count >= 20)
                        .help(indicatorHelp(type))
                        .accessibilityHint(indicatorHelp(type))
                }
            }
            ForEach(model.state.indicators) { indicator in
                HStack {
                    let name = indicator.type.label
                    Text(name).font(.visionCallout.monospaced().weight(.medium)).frame(width: 55, alignment: .leading)
                        .help(indicatorHelp(indicator.type))
                    Text(strings.t(.researchBuilderPeriod)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    ResearchChartIndicatorPeriodField(
                        model: model, indicator: indicator,
                        label: strings.t(.researchBuilderIndicatorPeriod, ["indicator": name]))
                    Menu {
                        Button(strings.t(.researchBuilderRemoveIndicator), role: .destructive) {
                            model.removeIndicator(id: indicator.id)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuIndicator(.hidden).accessibilityLabel(
                        strings.t(
                            "research.builder.indicatorMenu",
                            ["indicator": name + " (" + String(indicator.period) + ")"]))
                }.frame(maxWidth: 430, alignment: .leading)
            }
        }
    }
}

/// The period of one indicator. The text is the field's own while it is typed: the model takes only
/// periods it can use, and writing its number back would turn "14" into "24".
private struct ResearchChartIndicatorPeriodField: View {
    let model: ResearchChartBuilderModel
    let indicator: ResearchChartBuilderIndicator
    let label: String
    @State private var text: String
    @FocusState private var focused: Bool
    init(model: ResearchChartBuilderModel, indicator: ResearchChartBuilderIndicator, label: String) {
        self.model = model
        self.indicator = indicator
        self.label = label
        _text = State(initialValue: String(indicator.period))
    }
    var body: some View {
        TextField("", text: $text).textFieldStyle(.vision).multilineTextAlignment(.center).frame(width: 75)
            .focused($focused)
            .onKeyPress(.upArrow) { step(1) }
            .onKeyPress(.downArrow) { step(-1) }
            .onSubmit { commit() }
            .onChange(of: text) { _, typed in model.typeIndicatorPeriod(id: indicator.id, raw: typed) }
            .onChange(of: focused) { _, isFocused in if !isFocused { commit() } }
            .onChange(of: indicator.period) { _, period in if Int(text) != period { text = String(period) } }
            .accessibilityLabel(label)
    }
    private var period: Int { model.state.indicators.first { $0.id == indicator.id }?.period ?? indicator.period }
    private func step(_ change: Int) -> KeyPress.Result {
        model.setIndicatorPeriod(id: indicator.id, raw: String(period + change))
        text = String(period)
        return .handled
    }
    /// A period below the smallest one becomes it; an empty or unusable text gives way to the period in use.
    private func commit() {
        if !text.isEmpty, Int(text) != period { model.setIndicatorPeriod(id: indicator.id, raw: text) }
        text = String(period)
    }
}
