import SwiftUI
import VisionNativeCore

struct ResearchCompareStatisticsView: View {
    let model: ResearchCompareModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    var body: some View {
        ResearchCard(title: shell.strings.t(.researchCompareMetrics)) {
            Text(shell.strings.t(.researchCompareHistoryHint)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            TaxTableViewport(isPrinting: false) {
                Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 14) {
                    GridRow {
                        // `<Table>` is `w-full`: the symbol column takes the spare width.
                        Text(shell.strings.t(.researchCompareSymbol))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(shell.strings.t(.researchCompareReturn)).gridColumnAlignment(.trailing)
                        Text(shell.strings.t(.researchCompareVolatility)).gridColumnAlignment(.trailing)
                        Text(shell.strings.t(.researchCompareMaxDrawdown)).gridColumnAlignment(.trailing)
                    }.font(.visionCaption.weight(.medium)).foregroundStyle(theme.secondaryLabel)
                    ForEach(Array(model.state.symbols.enumerated()), id: \.element) { index, symbol in
                        let stats = model.presentation?.stats.first { $0.symbol == symbol }
                        GridRow {
                            VStack(alignment: .leading, spacing: 4) {
                                ResearchCompareSymbolLabel(symbol: symbol, index: index)
                                if let from = stats?.firstTime, let to = stats?.lastTime {
                                    Text(
                                        shell.strings.t(
                                            "research.compare.historyRange",
                                            [
                                                "from": ResearchCompareStyle.dateLabel(from, settings: shell.settings),
                                                "to": ResearchCompareStyle.dateLabel(to, settings: shell.settings),
                                            ])
                                    ).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                }
                            }
                            if let totalReturn = stats?.totalReturn {
                                DeltaPill(
                                    totalReturn,
                                    label: ResearchCompareStyle.percent(
                                        totalReturn, settings: shell.settings, signed: true))
                            } else {
                                Text(ResearchCompareStyle.percent(nil, settings: shell.settings, signed: true))
                                    .foregroundStyle(theme.secondaryLabel)
                            }
                            Text(
                                ResearchCompareStyle.percent(stats?.volatility, settings: shell.settings, signed: true))
                            Text(
                                ResearchCompareStyle.percent(stats?.maxDrawdown, settings: shell.settings, signed: true)
                            ).foregroundStyle(theme.loss)
                        }.monospacedDigit()
                    }
                }.textSelection(.enabled)
            }
        }
    }
}
struct ResearchCompareCorrelationView: View {
    let model: ResearchCompareModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    var body: some View {
        ResearchCard(title: shell.strings.t(.researchCompareCorrelation)) {
            Text(shell.strings.t(.researchCompareCorrelationHint)).font(.visionCallout).foregroundStyle(
                theme.secondaryLabel)
            if model.isLoading || model.isPreparing && model.presentation == nil {
                ProgressView().frame(maxWidth: .infinity).frame(height: 160)
            } else if let data = model.presentation {
                ScrollView(.horizontal) {
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow {
                            Color.clear.frame(width: 1, height: 1)
                            ForEach(Array(data.symbols.enumerated()), id: \.element) { index, symbol in
                                ResearchCompareSymbolLabel(symbol: symbol, index: index)
                            }
                        }
                        ForEach(Array(data.symbols.enumerated()), id: \.element) { index, symbol in
                            GridRow {
                                ResearchCompareSymbolLabel(symbol: symbol, index: index).gridColumnAlignment(.leading)
                                ForEach(data.symbols.indices, id: \.self) { column in
                                    let value = data.correlation[index][column]
                                    Text(ResearchCompareStyle.fixed(value, locale: shell.settings.numberFormat.locale)).monospacedDigit().font(.visionCallout)
                                        .frame(minWidth: 64).padding(10)
                                        .background(heat(value), in: RoundedRectangle(cornerRadius: 7))
                                        .accessibilityLabel(
                                            symbol + " / " + data.symbols[column] + ": "
                                                + ResearchCompareStyle.fixed(value, locale: shell.settings.numberFormat.locale))
                                }
                            }
                        }
                    }.textSelection(.enabled)
                }
            } else {
                Text("—").foregroundStyle(theme.secondaryLabel)
            }
        }
    }
    private func heat(_ value: Decimal?) -> Color {
        guard let value else { return .clear }
        let intensity = min(abs(NSDecimalNumber(decimal: value).doubleValue), 1) * 0.32
        return (value >= 0 ? theme.gain : theme.loss).opacity(intensity)
    }
}
struct ResearchCompareFundamentalsView: View {
    let model: ResearchCompareModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    var body: some View {
        ResearchCard(title: shell.strings.t(.researchCompareTabFundamentals)) {
            Text(shell.strings.t(.researchCompareFundamentalsHint)).font(.visionCallout).foregroundStyle(
                theme.secondaryLabel)
            if model.fundamentalsLoading {
                ProgressView().frame(maxWidth: .infinity).frame(height: 190)
            } else {
                ScrollView(.horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 14) {
                        GridRow {
                            Text(shell.strings.t(.researchCompareSymbol))
                            Text(shell.strings.t(.researchScorecardHealth))
                            ForEach(ResearchCompareMetric.all) { metric in
                                Button {
                                    shell.replace(with: .researchCompare(model.toggleSort(metric.id)))
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(shell.strings.t(metric.labelKey))
                                        if model.state.sort == metric.id {
                                            Image(systemName: metric.higherIsBetter ? "arrow.down" : "arrow.up")
                                        }
                                    }
                                }.buttonStyle(.plain).font(
                                    .visionCaption.weight(model.state.sort == metric.id ? .semibold : .regular)
                                )
                                .accessibilityLabel(
                                    shell.strings.t(
                                        "research.compare.sortBy", ["metric": shell.strings.t(metric.labelKey)])
                                )
                                .accessibilityAddTraits(model.state.sort == metric.id ? .isSelected : [])
                                .gridColumnAlignment(.trailing)
                            }
                        }.font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                        ForEach(model.sortedFundamentalsSymbols, id: \.self) { symbol in
                            let index = model.state.symbols.firstIndex(of: symbol) ?? 0
                            let snapshot = model.fundamentals[symbol]
                            let unavailable = snapshot?.meta.isUnavailable == true
                            GridRow {
                                VStack(alignment: .leading, spacing: 5) {
                                    ResearchCompareSymbolLabel(symbol: symbol, index: index)
                                    if unavailable {
                                        Text(shell.strings.t(.researchUnavailable)).font(.visionCaption).foregroundStyle(
                                            theme.warning)
                                    } else {
                                        ResearchProvenanceBadge(meta: snapshot?.meta, shell: shell)
                                    }
                                }
                                if let scorecard = snapshot?.data?.scorecard, scorecard.evaluated > 0 {
                                    grade(scorecard)
                                } else {
                                    Text("—").foregroundStyle(theme.secondaryLabel)
                                }
                                ForEach(ResearchCompareMetric.all) { metric in
                                    let flag =
                                        unavailable
                                        ? nil : snapshot?.data?.scorecard.flags.first { $0.metric == metric.id }
                                    let value =
                                        unavailable ? nil : snapshot?.data?.fundamentals[metric.id]?.decimalValue
                                    Text(display(value, metric: metric, currency: model.currency(symbol, of: metric)))
                                        .monospacedDigit()
                                        .foregroundStyle(tone(flag?.severity))
                                        .fontWeight(model.state.sort == metric.id ? .medium : .regular)
                                        .padding(.horizontal, 7).padding(.vertical, 6)
                                        .background(
                                            model.state.sort == metric.id ? theme.foreground.opacity(0.04) : .clear
                                        )
                                        .help(flag?.reason ?? "")
                                }
                            }
                        }
                    }.textSelection(.enabled)
                }
            }
        }
    }
    private func grade(_ scorecard: ResearchScorecard) -> some View {
        HStack(spacing: 5) {
            if let score = scorecard.score { Text(VisionFormat.plain(score)).monospacedDigit() }
            Text(shell.strings.t("research.scorecard.grade." + scorecard.grade))
        }.font(.visionCaption).foregroundStyle(gradeTone(scorecard.grade)).padding(.horizontal, 8).padding(.vertical, 5)
            .background(gradeTone(scorecard.grade).opacity(0.1), in: Capsule())
    }
    private func gradeTone(_ grade: String) -> Color {
        switch ResearchGrade(rawValue: grade) {
        case .strong, .healthy: theme.success
        case .mixed, .weak: theme.warning
        case .poor: theme.destructive
        case nil: theme.secondaryLabel
        }
    }
    private func tone(_ severity: String?) -> Color {
        switch severity.flatMap(ResearchSeverity.init) {
        case .ok: theme.success
        case .caution, .warn: theme.warning
        case .risk: theme.destructive
        case nil: theme.foreground
        }
    }
    /// An amount carries its currency code (Astra report 1, finding 58).
    private func display(_ value: Decimal?, metric: ResearchCompareMetric, currency: String?) -> String {
        switch metric.format {
        case ResearchCompareMetric.percentFormat: return ResearchCompareStyle.percent(value, settings: shell.settings)
        case ResearchCompareMetric.moneyFormat, ResearchCompareMetric.perShareFormat:
            let text =
                metric.format == ResearchCompareMetric.moneyFormat
                ? ResearchCompareStyle.compact(value)
                : ResearchCompareStyle.fixed(value, locale: shell.settings.numberFormat.locale)
            guard value != nil, let currency else { return text }
            return text + " " + currency
        // lint:allow switch-default a format is a word of the metric list
        default: return ResearchCompareStyle.fixed(value, locale: shell.settings.numberFormat.locale)
        }
    }
}
struct ResearchCompareSymbolLabel: View {
    let symbol: String
    let index: Int
    var body: some View {
        HStack(spacing: 7) {
            ResearchCompareSwatch(index: index)
            Text(symbol).font(.visionCallout.monospaced()).fixedSize()
        }
    }
}
/// The look of a symbol's line in the compare chart, beside its name.
struct ResearchCompareSwatch: View {
    let index: Int
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    var body: some View {
        ChartSeriesSwatch(
            color: ResearchCompareStyle.color(index, palette: theme.palette),
            pattern: withoutColor ? .line(index) : nil, diameter: 8)
    }
}
