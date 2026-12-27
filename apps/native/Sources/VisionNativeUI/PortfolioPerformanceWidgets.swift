import SwiftUI
import VisionNativeCore

struct PortfolioPerformanceWidgets: View {
    let model: PortfolioModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    /// The chart series built from the snapshots, kept until the snapshots, the broker rows, the
    /// language or the fx-neutral switch change (a hover or a theme pass re-evaluates the body).
    @State private var derivedSeries = ChartDerivedMemo<DerivedInput, DerivedSeries>()
    private struct DerivedInput: Equatable {
        let snapshots: [PortfolioPerformanceSnapshot]
        let startDate: String
        let endDate: String
        let broker: PortfolioBrokerPerformance?
        let language: String
        let showFxNeutral: Bool
    }
    private struct DerivedSeries {
        let hasFxNeutral: Bool
        let value: [InsightChartSeries]
        let relative: [InsightChartSeries]
        let broker: [InsightChartSeries]
    }
    private var data: PortfolioPerformanceData? {
        guard model.performance?.currency == shell.settings.portfolioCurrency else { return nil }
        return model.performance
    }
    var body: some View {
        if let data {
            let derived = derivedSeries.output(
                for: DerivedInput(
                    snapshots: data.snapshots, startDate: data.startDate, endDate: data.endDate,
                    broker: model.brokerPerformance, language: shell.strings.language.rawValue,
                    showFxNeutral: model.showFxNeutral)
            ) { derive(data) }
            if model.widgets.isVisible("valueChart"), data.snapshots.count > 1 {
                PortfolioCard(
                    title: shell.strings.t(.performanceValueOverTime),
                    description: shell.strings.t(.performanceChartDesc, ["period": period])
                ) {
                    PortfolioSeriesChart(
                        series: derived.value, title: shell.strings.t(.performanceValueOverTime),
                        currency: data.currency, shell: shell, area: true, dayTicks: dayTicks, colors: colors,
                        primary: "value")
                    if derived.hasFxNeutral {
                        HStack {
                            Toggle(
                                shell.strings.t(.performanceFxNeutral),
                                isOn: Binding(
                                    get: { model.showFxNeutral },
                                    set: { shell.replace(with: shell.destination.withPortfolioView(fxNeutral: $0)) })
                            ).toggleStyle(.visionSwitch)
                            PortfolioInlineDisclosure(
                                label: "ⓘ", explanation: shell.strings.t(.performanceFxNeutralDesc))
                        }
                    }
                }
            }
            if model.widgets.isVisible("brokerChart"), let broker = model.brokerPerformance,
                broker.currency == data.currency, !broker.series.isEmpty, broker.dates.count > 1
            {
                PortfolioCard(
                    title: shell.strings.t(.performanceByBrokerTitle),
                    description: shell.strings.t(.performanceByBrokerDescription)
                ) {
                    PortfolioSeriesChart(
                        series: derived.broker,
                        title: shell.strings.t(.performanceByBrokerTitle), currency: data.currency, shell: shell,
                        area: true, dayTicks: dayTicks)
                }
            }
            if model.widgets.isVisible("relativeChart"), data.snapshots.count > 1 {
                PortfolioCard(
                    title: shell.strings.t(.performanceRelativeTitle),
                    description: shell.strings.t(.performanceRelativeDesc, ["period": period])
                ) {
                    PortfolioSeriesChart(
                        series: derived.relative, title: shell.strings.t(.performanceRelativeTitle),
                        currency: data.currency, shell: shell, percent: true, area: true, dayTicks: dayTicks, colors: colors,
                        primary: "value")
                }
            }
            if model.widgets.isVisible("breakdown"), !data.snapshots.isEmpty, !data.breakdownSummary.isEmpty {
                PortfolioBreakdownView(data: data, shell: shell)
            }
        }
    }
    private var dayTicks: Bool { PortfolioChartTicks.usesDayTicks(model.period) }
    private var period: String { shell.strings.t(.performancePeriod, of: model.period.rawValue) }
    private var colors: [String: Color] {
        [
            "stocksEtfs": Color(token: theme.palette.chart1),
            "crypto": Color(token: theme.palette.chart2), "metals": Color(token: theme.palette.chart3),
            "inflation": Color(token: theme.palette.chart6), "fxNeutral": Color(token: theme.palette.chart7),
            "value": theme.primary,
        ]
    }
    private func derive(_ data: PortfolioPerformanceData) -> DerivedSeries {
        let fxNeutral = hasFxNeutral(data)
        return DerivedSeries(
            hasFxNeutral: fxNeutral, value: valueSeries(data, hasFxNeutral: fxNeutral),
            relative: relativeSeries(data),
            broker: model.brokerPerformance.map { brokerSeries($0, data: data) } ?? [])
    }
    private func hasFxNeutral(_ data: PortfolioPerformanceData) -> Bool {
        data.snapshots.contains { snapshot in
            snapshot.valueFxNeutral.map { abs($0 - snapshot.value) > Decimal(1) / 100 } ?? false
        }
    }
    private func line(
        _ id: String, _ key: String, _ data: PortfolioPerformanceData,
        dashed: Bool = false, amount: (PortfolioPerformanceSnapshot) -> Decimal?
    ) -> InsightChartSeries {
        InsightChartSeries(
            id: id, label: shell.strings.t(key),
            points: data.snapshots.compactMap { row in
                amount(row).map { InsightChartPoint(key: row.date, value: $0) }
            }, dashed: dashed)
    }
    private func valueSeries(_ data: PortfolioPerformanceData, hasFxNeutral: Bool) -> [InsightChartSeries] {
        var lines = [
            line("stocksEtfs", "performance.relativeStocksEtfs", data) { $0.stocksEtfsValue },
            line("crypto", "performance.crypto", data) { $0.cryptoValue },
            line("metals", "performance.metals", data) { $0.metalsValue },
            line("inflation", "performance.inflationAdjusted", data) { $0.inflationAdjustedValue },
            line("value", "portfolio.portfolioValue", data) { $0.value },
        ]
        if model.showFxNeutral && hasFxNeutral {
            lines.append(line("fxNeutral", "performance.fxNeutral", data, dashed: true) { $0.valueFxNeutral })
        }
        return lines
    }
    private func relativeSeries(_ data: PortfolioPerformanceData) -> [InsightChartSeries] {
        func rate(_ value: Decimal, _ invested: Decimal) -> Decimal { invested > 0 ? (value / invested - 1) * 100 : 0 }
        return [
            line("value", "performance.relativePortfolio", data) { rate($0.value, $0.invested) },
            line("stocksEtfs", "performance.relativeStocksEtfs", data) {
                rate($0.stocksEtfsValue, $0.stocksEtfsInvested)
            },
            line("crypto", "performance.crypto", data) { rate($0.cryptoValue, $0.cryptoInvested) },
            line("metals", "performance.metals", data) { rate($0.metalsValue, $0.metalsInvested) },
            line("inflation", "performance.inflationAdjusted", data, dashed: true) {
                rate($0.inflationAdjustedValue, $0.invested)
            },
        ]
    }
    private func brokerSeries(_ broker: PortfolioBrokerPerformance, data: PortfolioPerformanceData)
        -> [InsightChartSeries]
    {
        broker.series.map { entry in
            InsightChartSeries(
                id: entry.accountKey,
                label: entry.assignment == .unassigned
                    ? shell.strings.t(.portfolioBrokerFilterUnassigned) : entry.accountName,
                points: broker.rows.filter {
                    $0.accountKey == entry.accountKey && $0.date >= data.startDate && $0.date <= data.endDate
                }
                .sorted { $0.date < $1.date }.map { InsightChartPoint(key: $0.date, value: $0.value) })
        }
    }
}

struct PortfolioBreakdownView: View {
    let data: PortfolioPerformanceData
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    /// The holdings grouped by asset class, in the order each class first appears in the
    /// breakdown (`Map` insertion order in PerformanceBreakdown.tsx), not alphabetically.
    private var groups: [(OpenAPI.AssetClass, [PortfolioPerformanceBreakdown])] {
        var order: [OpenAPI.AssetClass] = []
        var rows: [OpenAPI.AssetClass: [PortfolioPerformanceBreakdown]] = [:]
        for row in data.breakdownSummary {
            if rows[row.assetClass] == nil { order.append(row.assetClass) }
            rows[row.assetClass, default: []].append(row)
        }
        return order.map { ($0, rows[$0] ?? []) }
    }
    var body: some View {
        // `grid gap-4 sm:grid-cols-2 lg:grid-cols-3` of compact (`p-4`) cards.
        VisionResponsiveGrid(columns: 3, spacing: 16) {
            ForEach(groups, id: \.0) { group, rows in
                let value = rows.reduce(0) { $0 + $1.currentValue }
                let gain = rows.reduce(0) { $0 + $1.gainLoss }
                let invested = rows.reduce(0) { $0 + $1.totalInvested }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(shell.strings.t(.performance, of: group.rawValue))
                            .font(.visionCaption).foregroundStyle(theme.tertiaryLabel)
                        Spacer(minLength: 8)
                        Text(shell.strings.tc("performance.holdings", rows.count))
                            .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                    .padding(.bottom, 4)
                    MoneyText(
                        amount: value, currency: data.currency, settings: shell.settings, signed: false, colored: false,
                        display: .title3
                    )
                    .monospacedDigit().foregroundStyle(theme.foreground)
                    HStack(spacing: 4) {
                        MoneyText(amount: gain, currency: data.currency, settings: shell.settings)
                        if invested > 0 {
                            let percent = VisionFormat.displayValue(gain / invested * 100, fractionDigits: 1)
                            Text("(" + signedPercent(percent) + ")").monospacedDigit()
                                .foregroundStyle(MoneyTone(percent).color(theme, neutral: theme.foreground))
                        }
                    }
                    .font(.visionFootnote)
                    Text(shell.strings.t(.portfolioInvested, ["amount": money(invested)]))
                        .font(.visionCaption).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                }
                .visionCard(padding: 16)
            }
        }
        if !data.heatmap.years.isEmpty {
            PortfolioCard(
                title: shell.strings.t(.performanceMonthlyHeatmap),
                description: shell.strings.t(.performanceHeatmapDesc), large: true
            ) {
                let monthNames = (1...12).map { monthLabel($0) }
                // `<table className="w-full">`: the year column is `w-16`, the months and the
                // year-to-date column share the card; a narrow card scrolls sideways.
                ScrollView(.horizontal) {
                    VisionTable(
                        columns: [.leading] + Array(repeating: .center, count: 13), columnSpacing: 8,
                        fixedColumns: [0]
                    ) {
                        Group {
                            Text(shell.strings.t(.performanceYear)).frame(width: 48, alignment: .leading)
                            ForEach(1...12, id: \.self) { month in Text(monthNames[month - 1]).frame(minWidth: 48) }
                            Text(shell.strings.t(.performanceYtd)).frame(minWidth: 56)
                        }
                        .font(.visionCaption.weight(.medium)).foregroundStyle(theme.secondaryLabel).padding(.vertical, 8)
                        ForEach(data.heatmap.years, id: \.self) { year in
                            if let months = data.heatmap.data[String(year)] {
                                Text(String(year)).font(.visionCaption.weight(.medium)).monospacedDigit()
                                    .padding(.vertical, 4)
                                ForEach(0..<12, id: \.self) { index in
                                    let cell: Decimal? = index < months.count ? months[index] : nil
                                    let cellText = cell.map { signedPercent($0, digits: 2) }
                                    heatCell(cell, text: cellText)
                                        .accessibilityLabel("\(monthNames[index]) \(year)")
                                        .accessibilityValue(cellText ?? shell.strings.t(.commonNoData2))
                                }
                                let yearly = yearReturn(months)
                                heatCell(yearly, text: yearly.map { signedPercent($0, digits: 2) })
                            }
                        }
                    }
                    .containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in max(length, 760) }
                }
                HStack(spacing: 4) {
                    Text(shell.strings.t(.performanceLoss))
                    ForEach([-3, -2, -1, 0, 1, 2, 3], id: \.self) { value in
                        Rectangle().fill(
                            value == 0
                                ? theme.foreground.opacity(0.08)
                                : (value > 0 ? theme.gain : theme.loss).opacity(Double(abs(value)) * 0.22)
                        )
                        .frame(width: 25, height: 16).clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    Text(shell.strings.t(.performanceGain))
                }.font(.visionCaption).foregroundStyle(theme.secondaryLabel).frame(maxWidth: .infinity)
            }
        }
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 20) {
                performers(top: true)
                performers(top: false)
            }
            VStack(spacing: 20) {
                performers(top: true)
                performers(top: false)
            }
        }
    }
    private func performers(top: Bool) -> some View {
        PortfolioCard(title: shell.strings.t(top ? "performance.topPerformers" : "performance.bottomPerformers")) {
            ForEach(
                data.breakdownSummary.filter { $0.gainUnavailable != true }.sorted {
                    top ? $0.gainLossPercent > $1.gainLossPercent : $0.gainLossPercent < $1.gainLossPercent
                }.prefix(5)
            ) { row in
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(row.name).font(.visionCallout.weight(.medium))
                        Text(row.symbol ?? shell.strings.t(.portfolioAssetClass, of: row.assetClass.rawValue)).font(.visionCaption)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        let percentage = VisionFormat.displayValue(row.gainLossPercent, fractionDigits: 1)
                        Text(signedPercent(percentage)).monospacedDigit().foregroundStyle(
                            percentage == 0 ? theme.secondaryLabel : (percentage > 0 ? theme.gain : theme.loss))
                        MoneyText(amount: row.gainLoss, currency: data.currency, settings: shell.settings).font(
                            .visionCaption)
                        if let fx = row.fxGain, row.currency != data.currency {
                            PortfolioInlineDisclosure(
                                label: shell.strings.t(.portfolioFxShort) + " " + money(fx, signed: true),
                                explanation: shell.strings.t(.portfolioFxEffect)
                            )
                            .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                        }
                    }
                }.padding(.vertical, 6)
            }
        }.frame(minWidth: 280)
    }
    private func heatCell(_ value: Decimal?, text: String?) -> some View {
        let amount = value ?? 0
        let magnitude = abs(amount)
        let ratio = magnitude / max(data.heatmap.maxAbsPct, 1)
        let opacity =
            magnitude >= Decimal(25) / 10 || ratio > Decimal(72) / 100
            ? 0.7
            : magnitude >= 1 || ratio > Decimal(42) / 100 ? 0.4 : 0.2
        let color =
            value == nil || magnitude < Decimal(25) / 100
            ? theme.foreground.opacity(0.04)
            : (amount >= 0 ? theme.gain : theme.loss).opacity(opacity)
        // `rounded-control px-1 py-1.5 … font-mono` with a native `title` tooltip; an empty month
        // shows the shared missing-value dash (#34).
        return Text(text ?? "—")
            .font(.visionCaption.monospaced()).frame(minWidth: 48, maxWidth: .infinity).padding(.vertical, 6)
            .padding(.horizontal, 4)
            .background(color, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous))
            .padding(.vertical, 4)
            .help(text ?? shell.strings.t(.commonNoData2))
    }
    private func yearReturn(_ months: [Decimal?]) -> Decimal? {
        let known = months.compactMap { $0 }
        return known.isEmpty ? nil : (known.reduce(1) { $0 * (1 + $1 / 100) } - 1) * 100
    }
    private func monthLabel(_ month: Int) -> String {
        let date = PlannedDates.local.date(from: DateComponents(year: 2026, month: month, day: 1)) ?? Date()
        return date.formatted(
            Date.FormatStyle(locale: LanguageLocale.locale(shell.strings.language)).month(.abbreviated))
    }
    private func signedPercent(_ value: Decimal, digits: Int = 1) -> String {
        let shown = VisionFormat.displayValue(value, fractionDigits: digits)
        return (shown > 0 ? "+" : "") + VisionFormat.percent(shown, digits: digits, locale: shell.settings.numberFormat.locale)
    }
    private func money(_ value: Decimal, signed: Bool = false) -> String {
        MoneyText.text(value, currency: data.currency, settings: shell.settings, signed: signed)
    }
}
