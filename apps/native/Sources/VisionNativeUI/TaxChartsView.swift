import AppKit
import SwiftUI
import VisionNativeCore

/// The tax engine supplies every chart amount, including historical and frozen-year
/// calculations. These views only format figures and provide chart interaction.
struct TaxMonthlyIncomeView: View {
    let model: TaxDashboardModel
    let overview: OpenAPI.BelgianTaxOverview
    let shell: NativeShellModel
    var openIncomeSources: (() -> Void)? = nil
    @State private var selection: String?
    @State private var rangeStart: String?
    @Environment(\.visionTheme) private var theme

    private var data: TaxDashboardData? {
        guard let data = model.data, data.year == overview.year,
            data.currency == TaxScreens.currency
        else { return nil }
        return data
    }

    var body: some View {
        TaxChartCard(
            title: shell.strings.t(.taxIncomeBreakdownTitle),
            description: shell.strings.t(.taxIncomeBreakdownDescription)
        ) {
            if let data {
                if !data.hasIncomeSources {
                    TaxIncomeSourcesEmptyView(strings: shell.strings, openIncomeSources: openIncomeSources)
                } else if data.monthlyIncomeTax.isEmpty {
                    TaxChartEmptyView(strings: shell.strings)
                } else {
                    InsightTimelineChart(
                        series: [
                            InsightChartSeries(
                                id: "income", label: shell.strings.t(.taxChartIncome),
                                points: data.monthlyIncomeTax.map {
                                    InsightChartPoint(key: $0.period, value: $0.income)
                                }),
                            InsightChartSeries(
                                id: "pitReserve", label: shell.strings.t(.taxChartPitReserve),
                                points: data.monthlyIncomeTax.map {
                                    InsightChartPoint(key: $0.period, value: $0.estimatedTax)
                                }),
                        ], currency: data.currency, settings: shell.settings,
                        title: shell.strings.t(.taxIncomeBreakdownTitle), bars: true, height: 280,
                        customColors: ["income": theme.primary, "pitReserve": Color(token: theme.palette.chart5)],
                        legend: .bottomLeading, yAxis: .full, selection: $selection, rangeStart: $rangeStart
                    )
                    .environment(\.locale, shell.settings.numberFormat.locale)
                }
            } else {
                TaxChartLoadView(model: model, strings: shell.strings)
            }
        }
        .onChange(of: context) { _, _ in
            selection = nil
            rangeStart = nil
        }
    }

    private var context: String { "\(overview.year):\(shell.settings.defaultCurrency)" }
}

struct TaxYearlyOverviewView: View {
    let model: TaxDashboardModel
    let overview: OpenAPI.BelgianTaxOverview
    let shell: NativeShellModel
    var openIncomeSources: (() -> Void)? = nil
    @State private var selection: String?
    @State private var rangeStart: String?
    @Environment(\.visionTheme) private var theme

    private var data: TaxDashboardData? {
        guard let data = model.data, data.year == overview.year,
            data.currency == TaxScreens.currency
        else { return nil }
        return data
    }

    var body: some View {
        TaxChartCard(
            title: shell.strings.t(.taxYearlyTitle),
            description: shell.strings.t(.taxYearlyDescription)
        ) {
            if let data {
                if !data.hasIncomeSources {
                    TaxIncomeSourcesEmptyView(strings: shell.strings, openIncomeSources: openIncomeSources)
                } else if data.yearlyIncome.isEmpty {
                    TaxChartEmptyView(strings: shell.strings)
                } else {
                    InsightTimelineChart(
                        series: [
                            InsightChartSeries(
                                id: "net", label: shell.strings.t(.taxChartNetAfterTax),
                                points: data.yearlyIncome.map { InsightChartPoint(key: $0.year, value: $0.netAfterTax) }
                            ),
                            InsightChartSeries(
                                id: "pit", label: shell.strings.t(.taxChartPit),
                                points: data.yearlyIncome.map {
                                    InsightChartPoint(key: $0.year, value: $0.estimatedTax)
                                }),
                        ], currency: data.currency, settings: shell.settings,
                        title: shell.strings.t(.taxYearlyTitle), bars: true, height: 300,
                        customColors: ["net": theme.primary, "pit": Color(token: theme.palette.chart5)],
                        legend: .bottomLeading, yAxis: .full, selection: $selection, rangeStart: $rangeStart
                    )
                    .environment(\.locale, shell.settings.numberFormat.locale)
                    ForEach(data.yearlyIncome) { row in
                        if let table = row.tableYear {
                            Label(
                                shell.strings.t(
                                    .taxYearlyApproximatedNote, ["year": row.year, "table": String(table)]),
                                systemImage: "info.circle"
                            )
                            .font(.visionFootnote).foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                TaxChartLoadView(model: model, strings: shell.strings)
            }
        }
        .onChange(of: context) { _, _ in
            selection = nil
            rangeStart = nil
        }
    }

    private var context: String { "\(overview.year):\(shell.settings.defaultCurrency)" }
}

struct TaxTrendStripView: View {
    let model: TaxDashboardModel
    let overview: OpenAPI.BelgianTaxOverview
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var data: TaxDashboardData? {
        guard let data = model.data, data.year == overview.year,
            data.currency == TaxScreens.currency
        else { return nil }
        return data
    }

    var body: some View {
        if let data, data.yearCalculations.count > 1 {
            let years = Array(data.yearCalculations.sorted { $0.year > $1.year }.prefix(8))
            let maxPIT = years.map(\.calculation.totalPIT).max() ?? 0
            TaxChartCard(
                title: shell.strings.t(.taxTrendStripTitle),
                description: shell.strings.t(.taxTrendStripDescription), small: true
            ) {
                // The web strip: one equal column per year (up to four per row), filling the card.
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 160), spacing: 8, alignment: .topLeading)],
                    spacing: 8
                ) {
                    ForEach(years, id: \.year) { year in
                        Button {
                            shell.replace(with: .tax(year: year.year))
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(String(year.year)).font(.visionCallout.weight(.medium)).monospacedDigit()
                                    if year.year == overview.year {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(theme.primary).accessibilityHidden(true)
                                    }
                                    Spacer(minLength: 0)
                                    TaxChartYearStatusView(
                                        isFiled: year.isFiled,
                                        hasFrozenCalculation: year.hasFrozenCalculation, strings: shell.strings)
                                }
                                Text(currency(year.calculation.totalPIT)).font(.headline).monospacedDigit()
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                Text(
                                    "\(year.calculation.effectiveRate.map { VisionFormat.percent($0, locale: shell.settings.numberFormat.locale) } ?? "—") \(shell.strings.t(.taxTrendStripEffective))"
                                )
                                .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                GeometryReader { geometry in
                                    Capsule().fill(theme.foreground.opacity(0.08))
                                    Capsule().fill(theme.primary.opacity(year.year == overview.year ? 1 : 0.4))
                                        .frame(
                                            width: geometry.size.width
                                                * widthRatio(year.calculation.totalPIT, max: maxPIT))
                                }.frame(height: 4).accessibilityHidden(true)
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                theme.primary.opacity(year.year == overview.year ? 0.08 : 0.02),
                                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.lg)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DesignTokens.Radius.lg)
                                    .strokeBorder(year.year == overview.year ? theme.primary.opacity(0.45) : .clear))
                        }
                        .buttonStyle(.plain)
                        // The exact total in full, even when the card scales it down.
                        .help(currency(year.calculation.totalPIT))
                        .accessibilityAddTraits(year.year == overview.year ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func currency(_ value: Decimal) -> String {
        VisionFormat.currency(
            value, code: TaxScreens.currency,
            locale: shell.settings.numberFormat.locale, fractionDigits: 0)
    }
    private func widthRatio(_ value: Decimal, max maximum: Decimal) -> CGFloat {
        guard maximum > 0 else { return 0 }
        return CGFloat(NSDecimalNumber(decimal: min(1, max(0, value / maximum))).doubleValue)
    }
}

struct TaxYearComparisonView: View {
    let model: TaxDashboardModel
    let overview: OpenAPI.BelgianTaxOverview
    let shell: NativeShellModel
    @State private var compareYear: Int?
    private let printLayout: Bool
    private let onComparisonChange: ((Int?) -> Void)?
    @Environment(\.visionTheme) private var theme

    init(
        model: TaxDashboardModel, overview: OpenAPI.BelgianTaxOverview, shell: NativeShellModel,
        initialComparisonYear: Int? = nil, printLayout: Bool = false, onComparisonChange: ((Int?) -> Void)? = nil
    ) {
        self.model = model
        self.overview = overview
        self.shell = shell
        self.printLayout = printLayout
        self._compareYear = State(initialValue: initialComparisonYear)
        self.onComparisonChange = onComparisonChange
    }
    private var data: TaxDashboardData? {
        guard let data = model.data, data.year == overview.year,
            data.currency == TaxScreens.currency
        else { return nil }
        return data
    }
    private var available: [TaxDashboardYearCalculation] {
        data?.yearCalculations.filter { $0.year != overview.year }.sorted { $0.year > $1.year } ?? []
    }
    /// The nearest earlier year, or the latest one: the year `defaultYear` compares with.
    private func fallback(_ available: [TaxDashboardYearCalculation]) -> TaxDashboardYearCalculation? {
        available.first(where: { $0.year < overview.year }) ?? available.first
    }
    private var defaultYear: Int? { fallback(available)?.year }
    private func selected(among available: [TaxDashboardYearCalculation]) -> TaxDashboardYearCalculation? {
        available.first(where: { $0.year == compareYear }) ?? fallback(available)
    }

    /// The year, with its filed or frozen status in words where the system picker showed an icon.
    private func yearTitle(_ year: TaxDashboardYearCalculation) -> String {
        if year.isFiled { return String(year.year) + " · " + shell.strings.t(.taxYearSwitcherFiledAria) }
        if year.hasFrozenCalculation { return String(year.year) + " · " + shell.strings.t(.taxYearSwitcherFrozenAria) }
        return String(year.year)
    }

    var body: some View {
        // Filtered and sorted once per update (consolidated-95 #76).
        let available = available
        if let data, data.yearCalculations.count > 1,
            let selected = selected(among: available)
        {
            TaxChartCard(
                title: shell.strings.t(.taxComparisonTitle, ["year": String(overview.year)]),
                description: shell.strings.t(.taxComparisonDescription), small: true
            ) {
                VisionSelect(
                    selection: Binding(
                        get: { selected.year },
                        set: { value in
                            compareYear = value
                            onComparisonChange?(value)
                        }),
                    options: available.map { year in
                        VisionSelectOption(value: year.year, title: yearTitle(year))
                    },
                    accessibilityLabel: shell.strings.t(.taxComparisonSelectYear), expands: true
                )
                .frame(maxWidth: 240, alignment: .leading)
                TaxTableViewport(isPrinting: printLayout) {
                    Grid(alignment: .leading, horizontalSpacing: printLayout ? 10 : 24, verticalSpacing: 12) {
                        GridRow {
                            // `<Table>` is `w-full`: the metric column takes the spare width.
                            Text(shell.strings.t(.taxComparisonHeaderMetric))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(String(overview.year)).gridColumnAlignment(.trailing)
                            HStack {
                                Text(String(selected.year))
                                TaxChartYearStatusView(
                                    isFiled: selected.isFiled,
                                    hasFrozenCalculation: selected.hasFrozenCalculation, strings: shell.strings)
                            }.gridColumnAlignment(.trailing)
                            Text(shell.strings.t(.taxComparisonHeaderDelta)).gridColumnAlignment(.trailing)
                        }.font(.visionCaption.weight(.medium)).foregroundStyle(theme.secondaryLabel)
                        comparisonRow(
                            "grossIncome", a: overview.calculation.grossIncome,
                            b: selected.calculation.grossIncome, higherIsBetter: true)
                        comparisonRow(
                            "totalPIT", a: overview.calculation.totalPIT,
                            b: selected.calculation.totalPIT, higherIsBetter: false)
                        comparisonRow(
                            "effectiveRate", a: overview.calculation.effectiveRate,
                            b: selected.calculation.effectiveRate, higherIsBetter: false, isPercent: true)
                        comparisonRow(
                            "netTakeHome", a: overview.calculation.netTakeHome,
                            b: selected.calculation.netTakeHome, higherIsBetter: true)
                    }.frame(minWidth: printLayout ? nil : 640, maxWidth: .infinity, alignment: .leading)
                }
            }
            .onAppear { onComparisonChange?(compareYear) }
            .onDisappear { onComparisonChange?(nil) }
            .onChange(of: overview.year) { _, _ in
                compareYear = defaultYear
                onComparisonChange?(defaultYear)
            }
            .onChange(of: available.map(\.year)) { _, years in
                if let compareYear, !years.contains(compareYear) {
                    self.compareYear = defaultYear
                    onComparisonChange?(defaultYear)
                }
            }
        }
    }

    private func comparisonRow(
        _ key: String, a: Decimal?, b: Decimal?, higherIsBetter: Bool,
        isPercent: Bool = false
    ) -> some View {
        GridRow {
            Text(shell.strings.t("tax.comparison.row.\(key)"))
            Text(format(a, percent: isPercent)).fontWeight(.medium).monospacedDigit()
            Text(format(b, percent: isPercent)).foregroundStyle(theme.secondaryLabel).monospacedDigit()
            if let a, let b {
                deltaCell(a: a, b: b, higherIsBetter: higherIsBetter, percent: isPercent)
            } else {
                Text("—").foregroundStyle(theme.secondaryLabel)
            }
        }
    }
    private func deltaCell(a: Decimal, b: Decimal, higherIsBetter: Bool, percent: Bool) -> some View {
        let delta = a - b
        let zero = abs(delta) < Decimal(5) / 1000
        return DeltaPill(
            zero ? 0 : delta, label: deltaLabel(delta, baseline: b, percent: percent, zero: zero),
            invert: !higherIsBetter)
    }
    private func format(_ value: Decimal?, percent: Bool = false, signed: Bool = false) -> String {
        guard let value else { return "—" }
        let locale = shell.settings.numberFormat.locale
        if percent { return VisionFormat.percent(value, locale: locale) }
        return VisionFormat.currency(
            value, code: TaxScreens.currency,
            locale: locale, fractionDigits: 0, signed: signed)
    }
    private func deltaLabel(_ delta: Decimal, baseline: Decimal, percent: Bool, zero: Bool) -> String {
        let amount = format(percent ? abs(delta) : delta, percent: percent, signed: !percent)
        guard baseline != 0, !zero else { return amount }
        let change = delta / abs(baseline) * 100
        let sign = change > 0 ? "+" : ""
        return "\(amount) (\(sign)\(VisionFormat.percent(change, locale: shell.settings.numberFormat.locale)))"
    }
}

struct TaxChartYearStatusView: View {
    let isFiled: Bool
    let hasFrozenCalculation: Bool
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme

    var body: some View {
        if isFiled {
            Image(systemName: "lock.fill").foregroundStyle(theme.warning)
                .accessibilityLabel(strings.t(.taxYearSwitcherFiledAria))
        } else if hasFrozenCalculation {
            Image(systemName: "snowflake").foregroundStyle(theme.info)
                .accessibilityLabel(strings.t(.taxYearSwitcherFrozenAria))
        }
    }
}

private struct TaxChartCard<Content: View>: View {
    let title: String
    let description: String
    var small = false
    @ViewBuilder let content: () -> Content
    @Environment(\.visionTheme) private var theme

    var body: some View {
        AdminCard(padding: 24) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(small ? Font.visionTitle3 : .visionCardTitle)
                        .accessibilityAddTraits(.isHeader)
                    Text(description).foregroundStyle(theme.secondaryLabel)
                }
                content()
            }
        }
    }
}

private struct TaxIncomeSourcesEmptyView: View {
    let strings: any Localizing
    let openIncomeSources: (() -> Void)?

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "checklist").font(.title).accessibilityHidden(true)
            Text(strings.t(.taxIncomeBreakdownEmptyTitle)).font(.headline)
            Text(strings.t(.taxIncomeBreakdownEmptyDesc)).foregroundStyle(.secondary)
            if let openIncomeSources {
                Button(strings.t(.taxIncomeBreakdownEmptyCta), action: openIncomeSources).buttonStyle(.visionOutline)
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 30).multilineTextAlignment(.center)
    }
}

private struct TaxChartEmptyView: View {
    let strings: any Localizing
    var body: some View {
        Label(strings.t(.taxIncomeBreakdownNoData), systemImage: "checklist")
            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 30)
    }
}

private struct TaxChartLoadView: View {
    let model: TaxDashboardModel
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme
    var body: some View {
        if let error = model.error {
            Text(strings.t(.taxPageLoadError, ["msg": error])).foregroundStyle(theme.destructive)
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
        }
    }
}

extension TaxYearComparisonView {
    @MainActor func printTable(width: CGFloat) -> NSView? {
        guard let data, data.yearCalculations.count > 1, let selected = selected(among: available) else { return nil }
        let selectedColumn = NativeTaxPrintCell(
            text: String(selected.year),
            symbol: selected.isFiled ? "lock.fill" : selected.hasFrozenCalculation ? "snowflake" : nil,
            symbolTone: selected.isFiled ? .warning : .info)
        let columns: [NativeTaxPrintCell] = [
            .init(text: shell.strings.t(.taxComparisonHeaderMetric)),
            .init(text: String(overview.year)), selectedColumn,
            .init(text: shell.strings.t(.taxComparisonHeaderDelta)),
        ]
        let rows: [[NativeTaxPrintCell]] = [
            printRow(
                "grossIncome", a: overview.calculation.grossIncome, b: selected.calculation.grossIncome,
                higherIsBetter: true),
            printRow(
                "totalPIT", a: overview.calculation.totalPIT, b: selected.calculation.totalPIT, higherIsBetter: false),
            printRow(
                "effectiveRate", a: overview.calculation.effectiveRate, b: selected.calculation.effectiveRate,
                higherIsBetter: false, isPercent: true),
            printRow(
                "netTakeHome", a: overview.calculation.netTakeHome, b: selected.calculation.netTakeHome,
                higherIsBetter: true),
        ]
        return NativeTaxPrintTable.make(
            id: "tax.comparison", title: shell.strings.t(.taxComparisonTitle, ["year": String(overview.year)]),
            description: shell.strings.t(.taxComparisonDescription),
            notes: [shell.strings.t(.taxComparisonVersus) + " " + String(selected.year)],
            columns: columns, rows: rows, shell: shell, width: width)
    }

    private func printRow(
        _ key: String, a: Decimal?, b: Decimal?, higherIsBetter: Bool, isPercent: Bool = false
    ) -> [NativeTaxPrintCell] {
        let delta: NativeTaxPrintCell
        if let a, let b {
            let difference = a - b
            let zero = abs(difference) < Decimal(5) / 1000
            let tone: NativeTaxPrintTone = zero ? .secondary : ((difference > 0) == higherIsBetter ? .gain : .loss)
            delta = .init(
                text: deltaLabel(difference, baseline: b, percent: isPercent, zero: zero), tone: tone, pill: true)
        } else {
            delta = .init(text: "—", tone: .secondary)
        }
        return [
            .init(text: shell.strings.t("tax.comparison.row." + key)),
            .init(text: format(a, percent: isPercent), strong: true),
            .init(text: format(b, percent: isPercent), tone: .secondary), delta,
        ]
    }
}
