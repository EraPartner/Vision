import SwiftUI
import VisionNativeCore

struct ResearchMarketFundamentalsView: View {
    let snapshot: ResearchSnapshot<ResearchScorecardData?>?
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private typealias Metric = (key: String, label: String, format: String)
    private var groups: [(key: String, metrics: [Metric])] {
        [
            (
                "groupValuation",
                [
                    ("pe", "market.pe", "ratio"), ("forwardPE", "market.forwardPE", "ratio"),
                    ("pegRatio", "research.metric.pegRatio", "ratio"), ("priceToBook", "market.priceBook", "ratio"),
                ]
            ),
            (
                "groupProfitability",
                [
                    ("profitMargin", "research.fundamentals.profitMargin", "pct"),
                    ("grossMargin", "research.metric.grossMargin", "pct"),
                    ("operatingMargin", "research.metric.operatingMargin", "pct"),
                    ("returnOnEquity", "research.fundamentals.roe", "pct"),
                ]
            ),
            (
                "groupLeverage",
                [
                    ("debtToEquity", "research.metric.debtToEquity", "ratio"),
                    ("currentRatio", "research.metric.currentRatio", "ratio"),
                    ("quickRatio", "research.metric.quickRatio", "ratio"),
                    ("interestCoverage", "research.metric.interestCoverage", "ratio"),
                ]
            ),
            (
                "groupCashGrowth",
                [
                    ("freeCashFlow", "research.metric.freeCashFlow", "compact"),
                    ("fcfYield", "research.metric.fcfYield", "pct"),
                    ("revenueGrowth", "research.metric.revenueGrowth", "pct"),
                    ("earningsGrowth", "research.metric.earningsGrowth", "pct"),
                ]
            ),
            (
                "groupDividendSize",
                [
                    ("dividendYield", "market.divYield", "pct"), ("payoutRatio", "research.metric.payoutRatio", "pct"),
                    ("marketCap", "market.marketCap", "compact"),
                    ("revenue", "research.fundamentals.revenue", "compact"), ("eps", "market.eps", "price"),
                    ("beta", "market.beta", "ratio"),
                ]
            ),
        ]
    }
    var body: some View {
        if snapshot?.meta.isUnavailable == true || snapshot?.data == nil {
            ResearchUnavailableView(provider: snapshot?.meta.provider, shell: shell)
        } else if snapshot?.data?.fundamentals == .null {
            Text(strings.t(.researchFundamentalsNone)).foregroundStyle(theme.secondaryLabel).padding(.vertical, 20)
        } else if let data = snapshot?.data {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    if let sector = data.fundamentals["sector"]?.stringValue {
                        Text(sector).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                    Spacer()
                    ResearchProvenanceBadge(meta: snapshot?.meta, shell: shell)
                }
                Text(strings.t(.researchScorecardTitle)).font(.headline).accessibilityAddTraits(.isHeader)
                ResearchMarketScorecardView(
                    scorecard: data.scorecard, currency: data.currency(of: "freeCashFlow"), shell: shell)
                ForEach(groups, id: \.key) { group in
                    let metrics = group.metrics.filter { data.fundamentals[$0.key]?.decimalValue != nil }
                    if !metrics.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(strings.t(.researchFundamentals, of: group.key)).font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            VStack(spacing: 0) {
                                ForEach(Array(metrics.enumerated()), id: \.element.key) { index, metric in
                                    if let value = data.fundamentals[metric.key]?.decimalValue {
                                        if index > 0 { Divider().opacity(0.5) }
                                        HStack {
                                            Text(strings.t(metric.label)).foregroundStyle(theme.secondaryLabel)
                                            Spacer()
                                            Text(
                                                format(
                                                    value, as: metric.format,
                                                    currency: data.currency(of: metric.key) ?? "USD")
                                            ).monospacedDigit()
                                        }.padding(.horizontal, 16).padding(.vertical, 10).frame(minHeight: 40)
                                    }
                                }
                            }
                            .background(
                                theme.card.opacity(0.7),
                                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous).stroke(
                                    theme.border.opacity(0.6)))
                        }
                    }
                }
            }
        } else {
            Text(strings.t(.researchFundamentalsNone)).foregroundStyle(theme.secondaryLabel).padding(.vertical, 20)
        }
    }
    private enum MetricFormat: String {
        case percent = "pct"
        case price, compact
    }
    private func format(_ value: Decimal, as format: String, currency: String) -> String {
        switch MetricFormat(rawValue: format) {
        case .percent: VisionFormat.percent(value * 100, digits: 2, locale: shell.settings.numberFormat.locale)
        case .price: ResearchMarketDisplay.money(value, currency: currency, shell: shell, digits: 2)
        case .compact: ResearchMarketDisplay.compact(value, shell: shell)
        case nil: ResearchMarketDisplay.number(value, shell: shell)
        }
    }
}

struct ResearchMarketScorecardView: View {
    let scorecard: ResearchScorecard
    /// The currency of the company totals (free cash flow).
    let currency: String?
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        // ScorecardPanel (ResearchScorecard.tsx): the grade badge, the evaluated count and the
        // severity count pills, then the worst-first concerns as an inset `List` of `ListRow`s.
        VStack(alignment: .leading, spacing: 12) {
            if scorecard.evaluated == 0 {
                Text(strings.t(.researchScorecardNoData)).font(Self.callout).foregroundStyle(theme.secondaryLabel)
                    .padding(.vertical, 8)
            } else {
                HStack(spacing: 12) {
                    VisionBadge(text: gradeText, tone: gradeTone)
                    Text(strings.t(.researchScorecardEvaluated, ["count": String(scorecard.evaluated)]))
                        .font(Self.footnote).foregroundStyle(theme.secondaryLabel)
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        ForEach([ResearchSeverity.risk, .warn, .caution], id: \.self) { severity in
                            if let count = scorecard.counts[severity.rawValue], count > 0 {
                                VisionBadge(
                                    text: String(count) + " " + strings.t(.researchScorecardSeverity, of: severity.rawValue),
                                    tone: severity == .risk ? .destructive : .warning, small: true)
                            }
                        }
                    }
                }
                let concerns = scorecard.flags.filter { $0.severity != "ok" }
                if concerns.isEmpty {
                    Label(strings.t(.researchScorecardAllClear), systemImage: "checkmark.circle")
                        .font(Self.callout).foregroundStyle(theme.success)
                } else {
                    InsightsInsetList {
                        ForEach(Array(concerns.enumerated()), id: \.element.id) { index, flag in
                            if index > 0 { InsightsInsetDivider() }
                            concernRow(flag)
                        }
                    }
                }
            }
        }
    }
    private static var footnote: Font { VisionFonts.font(DesignTokens.Typography.footnote, relativeTo: .footnote) }
    private static var callout: Font { VisionFonts.font(DesignTokens.Typography.callout, relativeTo: .callout) }
    /// `ScorecardGradeBadge`: the score, then the grade.
    private var gradeText: String {
        let grade = strings.t(.researchScorecardGrade, of: scorecard.grade)
        guard let score = scorecard.score else { return grade }
        return ResearchMarketDisplay.number(score, shell: shell, digits: 0) + " " + grade
    }
    private var gradeTone: BadgeTone {
        switch ResearchGrade(rawValue: scorecard.grade) {
        case .strong, .healthy: return .success
        case .mixed, .weak: return .warning
        case .poor: return .destructive
        case nil: return .muted
        }
    }

    /// A concern's `ListRow`: the severity glyph, the metric over its reason, and the value over
    /// its benchmark at the trailing edge.
    private func concernRow(_ flag: ResearchScorecardFlag) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: Self.icon(flag.severity))
                .font(.system(size: 15)).foregroundStyle(tone(flag.severity))
                .frame(width: 28, height: 28)
                .accessibilityLabel(strings.t(.researchScorecardSeverity, of: flag.severity))
            VStack(alignment: .leading, spacing: 0) {
                Text(strings.t(.researchMetric, of: flag.metric)).lineLimit(1).foregroundStyle(theme.foreground)
                Text(flag.reasonText(strings)).font(Self.footnote).lineLimit(1)
                    .foregroundStyle(theme.secondaryLabel)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 4) {
                Text(flagValue(flag)).monospacedDigit().foregroundStyle(theme.foreground)
                Text(strings.t(.researchScorecardBenchmark, ["value": localizedBenchmark(flag.benchmark)]))
                    .foregroundStyle(theme.secondaryLabel)
            }
            .font(Self.footnote)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
    /// lucide `CheckCircle2`, `TriangleAlert`, `AlertTriangle` and `ShieldAlert`.
    private static func icon(_ severity: String) -> String {
        switch ResearchSeverity(rawValue: severity) {
        case .ok: return "checkmark.circle"
        case .risk: return "exclamationmark.shield"
        case .caution, .warn, nil: return "exclamationmark.triangle"
        }
    }
    private func tone(_ severity: String) -> Color {
        switch ResearchSeverity(rawValue: severity) {
        case .ok: theme.success
        case .risk: theme.destructive
        case .caution, .warn, nil: theme.warning
        }
    }
    private func flagValue(_ flag: ResearchScorecardFlag) -> String {
        if flag.benchmark.contains("%") {
            return VisionFormat.percent(
                flag.value * 100, digits: shell.settings.showDecimalPlaces, locale: shell.settings.numberFormat.locale)
        }
        // lint:allow string-literal-compare a metric of the scorecard, as the answer names it
        if flag.metric == "freeCashFlow", let currency {
            return ResearchMarketDisplay.money(flag.value, currency: currency, shell: shell)
        }
        return ResearchMarketDisplay.number(flag.value, shell: shell)
    }
    private static let benchmarkNumber = try? NSRegularExpression(pattern: "-?[0-9]+(?:\\.[0-9]+)?")
    private func localizedBenchmark(_ text: String) -> String {
        guard let expression = Self.benchmarkNumber else { return text }
        var result = text
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: result),
                let value = Decimal(string: String(result[range]), locale: Locale(identifier: "en_US_POSIX"))
            else { continue }
            result.replaceSubrange(range, with: ResearchMarketDisplay.number(value, shell: shell, digits: 3))
        }
        return result
    }
}

struct ResearchMarketAnalystView: View {
    let model: ResearchMarketLookupModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }

    private enum RatingChange: String { case up, upgrade, down, downgrade }

    /// The arrow of an analyst action; VoiceOver skips one that kept its rating.
    @ViewBuilder private func ratingChange(_ action: String?) -> some View {
        switch action.flatMap(RatingChange.init) {
        case .up, .upgrade:
            Image(systemName: "arrow.up.right").foregroundStyle(theme.success)
                .accessibilityLabel(strings.t(.marketRatingRaised))
        case .down, .downgrade:
            Image(systemName: "arrow.down.right").foregroundStyle(theme.destructive)
                .accessibilityLabel(strings.t(.marketRatingLowered))
        case nil:
            Image(systemName: "arrow.up.arrow.down").foregroundStyle(theme.secondaryLabel).accessibilityHidden(true)
        }
    }
    private let ratings = ["strongBuy", "buy", "hold", "sell", "strongSell"]
    var body: some View {
        if model.analyst?.meta.isUnavailable == true {
            ResearchUnavailableView(provider: model.analyst?.meta.provider, shell: shell)
        } else if let data = model.analyst?.data, model.analystPresentation != nil || hasTargetsOrActions(data) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    if let presentation = model.analystPresentation { verdict(presentation) }
                    Spacer()
                    ResearchProvenanceBadge(meta: model.analyst?.meta, shell: shell)
                }
                if let presentation = model.analystPresentation { ratingBars(presentation, data: data) }
                HStack {
                    target("targetLow", data.targetLow)
                    target("targetMean", data.targetMean)
                    target("targetHigh", data.targetHigh)
                }
                if !data.recentActions.isEmpty {
                    Text(strings.t(.marketRecentActions)).font(.headline)
                    ForEach(Array(data.recentActions.enumerated()), id: \.offset) { _, action in
                        HStack {
                            ratingChange(action.action)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(action.firm ?? "—")
                                if let raw = action.date {
                                    Text(
                                        VisionFormat.appDate(
                                            raw.stringValue ?? raw.decimalValue.map(VisionFormat.plain) ?? "",
                                            format: shell.settings.dateFormat)
                                    ).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                }
                            }
                            Spacer()
                            Text(
                                (action.toGrade ?? "—")
                                    + (action.fromGrade.flatMap { $0 != action.toGrade ? " ← " + $0 : nil } ?? "")
                            ).foregroundStyle(gradeTone(action.toGrade ?? ""))
                        }.padding(.vertical, 5)
                    }
                }
            }
        } else {
            Text(strings.t(.researchAnalystNone)).foregroundStyle(theme.secondaryLabel).padding(.vertical, 20)
        }
    }
    /// A provider can give targets or rating changes without the counts a verdict is made of.
    private func hasTargetsOrActions(_ data: ResearchAnalystData) -> Bool {
        data.targetLow != nil || data.targetMean != nil || data.targetHigh != nil || !data.recentActions.isEmpty
    }
    @ViewBuilder private func verdict(_ presentation: TaxValue) -> some View {
        Text(strings.t(presentation["verdictKey"]?.stringValue ?? "research.analyst.none")).font(
            .title3.weight(.semibold)
        ).foregroundStyle(verdictTone(presentation["tone"]?.stringValue))
        let total = presentation["total"]?.decimalValue ?? 0
        Text(
            strings.t(
                total == 1 ? "market.analystCount" : "market.analystCountPlural",
                ["n": ResearchMarketDisplay.number(total, shell: shell, digits: 0)])
        ).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
    }
    private func ratingBars(_ presentation: TaxValue, data: ResearchAnalystData) -> some View {
        ForEach(Array(ratings.enumerated()), id: \.element) { index, rating in
            HStack {
                Text(strings.t(.market, of: rating)).frame(width: 110, alignment: .leading)
                GeometryReader { geometry in
                    RoundedRectangle(cornerRadius: 3).fill(theme.foreground.opacity(0.04))
                    RoundedRectangle(cornerRadius: 3).fill(ratingTone(index)).frame(
                        width: geometry.size.width
                            * CGFloat(
                                NSDecimalNumber(decimal: presentation["fractions"]?[rating]?.decimalValue ?? 0)
                                    .doubleValue))
                }.frame(height: 12)
                Text(
                    ResearchMarketDisplay.number(
                        data.consensus?.raw[rating]?.decimalValue ?? 0, shell: shell, digits: 0)
                ).monospacedDigit().frame(width: 40, alignment: .trailing)
            }
        }
    }
    @ViewBuilder private func target(_ key: String, _ value: Decimal?) -> some View {
        if let value {
            VStack(alignment: .leading, spacing: 5) {
                Text(strings.t(.researchAnalyst, of: key)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                Text(
                    model.quote.map { ResearchMarketDisplay.money(value, currency: $0.currency, shell: shell) }
                        ?? ResearchMarketDisplay.number(value, shell: shell, digits: 3)
                ).monospacedDigit()
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    /// The tones `ResearchPresentation` gives a verdict beside a warning.
    private enum VerdictTone: String { case success, destructive }
    private func verdictTone(_ tone: String?) -> Color {
        switch tone.flatMap(VerdictTone.init) {
        case .success: theme.success
        case .destructive: theme.destructive
        case nil: theme.warning
        }
    }
    private func ratingTone(_ index: Int) -> Color {
        index < 2
            ? theme.success.opacity(index == 0 ? 1 : 0.6)
            : index == 2 ? theme.warning : theme.destructive.opacity(index == 4 ? 1 : 0.6)
    }
    private func gradeTone(_ text: String) -> Color {
        let text = text.lowercased()
        if ["buy", "outperform", "overweight", "accumulate"].contains(where: text.contains) { return theme.success }
        if ["sell", "underperform", "underweight", "reduce"].contains(where: text.contains) {
            return theme.destructive
        }
        return theme.warning
    }
}

struct ResearchMarketNewsView: View {
    @Environment(\.openURL) private var openURL
    let snapshot: ResearchSnapshot<ResearchNewsData>?
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    var body: some View {
        if snapshot?.meta.isUnavailable == true {
            ResearchUnavailableView(provider: snapshot?.meta.provider, shell: shell)
        } else if let data = snapshot?.data, !data.articles.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Spacer()
                    ResearchProvenanceBadge(meta: snapshot?.meta, shell: shell)
                }
                ForEach(Array(data.articles.enumerated()), id: \.offset) { _, article in
                    let url = article.link.flatMap(ResearchURLs.article)
                    Button {
                        if let url { openURL(url) }
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            if let image = article.thumbnail.flatMap(ResearchURLs.image) {
                                ResearchMarketNewsThumbnail(url: image)
                            } else {
                                Image(systemName: "newspaper").frame(width: 27, height: 27).foregroundStyle(
                                    theme.secondaryLabel
                                ).accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(article.title ?? "—").multilineTextAlignment(.leading).foregroundStyle(
                                    theme.foreground)
                                HStack {
                                    if let publisher = article.publisher { Text(publisher) }
                                    if let timestamp = article.publishedAt, timestamp != 0 {
                                        Text(
                                            VisionFormat.appDate(
                                                ResearchMarketDisplay.date(timestamp),
                                                format: shell.settings.dateFormat, timeZone: .current))
                                    }
                                }.font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if url != nil {
                                Image(systemName: "arrow.up.right.square").foregroundStyle(theme.secondaryLabel)
                                    .accessibilityHidden(true)
                            }
                        }
                    }.buttonStyle(.plain).disabled(url == nil)
                }
            }
        } else {
            Text(shell.strings.t(.marketNoNews)).foregroundStyle(theme.secondaryLabel).padding(.vertical, 20)
        }
    }
}

private struct ResearchMarketNewsThumbnail: View {
    let url: URL
    @Environment(\.visionTheme) private var theme
    var body: some View {
        PreparedAsyncImage(url: url, pixels: 96) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFill().frame(width: 28, height: 28).clipped().clipShape(
                    RoundedRectangle(cornerRadius: 5))
            case .empty: RoundedRectangle(cornerRadius: 5).fill(theme.muted).frame(width: 28, height: 28)
            case .failure: EmptyView()
            @unknown default: EmptyView()
            }
        }.accessibilityHidden(true)
    }
}
