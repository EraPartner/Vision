import SwiftUI
import VisionNativeCore

/// `MonthlyRhythm` (apps/frontend/src/features/statistics/MonthlyRhythm.tsx): the scrubbed
/// month's net beside a strip of one net bar per month, then best month, worst month and
/// months in the black. Hovering or arrowing through the strip picks the month.
struct StatisticsRhythmCard: View {
    let snapshot: StatisticsSnapshot
    let currentPeriod: String
    let currency: CurrencyCode
    let settings: NativeAppSettings
    let strings: any Localizing
    let isPrinting: Bool
    @Binding var selection: String?
    let periodLabel: (String) -> String
    let openMonth: (InsightMonth) -> Void
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.visionTheme) private var theme

    private func net(_ month: InsightMonth) -> Decimal { month.total_income - abs(month.total_spending) }
    private func label(_ period: String) -> String {
        periodLabel(period) + (period == currentPeriod ? " " + strings.t(.statsPageRhythmSoFar) : "")
    }

    var body: some View {
        let months = snapshot.monthly.orderedMonths
        if let latest = months.last, let extremes = snapshot.extremes(currentPeriod: currentPeriod) {
            let scrubIndex = selection.flatMap { id in months.firstIndex { $0.id == id } }
            let shownIndex = scrubIndex ?? months.count - 1
            let shown = months[shownIndex]
            let previous = shownIndex > 0 ? months[shownIndex - 1] : nil
            AdminCard(padding: VisionPageLayout.padding) {
                HStack(alignment: .top, spacing: 24) {
                    headline(shown: shown, previous: previous)
                        .frame(minWidth: 240, maxWidth: 304, alignment: .leading)
                    strip(months: months, scrubIndex: scrubIndex, first: months[0], latest: latest)
                        .frame(maxWidth: .infinity)
                }
                Divider().opacity(0.5)
                HStack(alignment: .top, spacing: 16) {
                    fact(
                        strings.t(.statsPageRhythmStrongest), value: signedMoney(net(extremes.best)),
                        color: MoneyTone(net(extremes.best)).color(theme, neutral: theme.foreground), hint: label(extremes.best.id))
                    fact(
                        strings.t(.statsPageRhythmToughest), value: signedMoney(net(extremes.worst)),
                        color: MoneyTone(net(extremes.worst)).color(theme, neutral: theme.foreground), hint: label(extremes.worst.id))
                    fact(
                        strings.t(.statsPageRhythmInTheBlack), value: "\(extremes.positive)/\(extremes.count)",
                        color: theme.primary, hint: strings.t(.statsPageRhythmInTheBlackHint))
                }
            }
        }
    }

    private func headline(shown: InsightMonth, previous: InsightMonth?) -> some View {
        let value = net(shown)
        let typical = snapshot.typicalMonth(currentPeriod: currentPeriod)
        return VStack(alignment: .leading, spacing: 0) {
            Text(strings.t(.statsPageRhythmTitle))
                .font(.visionCallout.weight(.semibold))
                .foregroundStyle(theme.secondaryLabel)
                .accessibilityAddTraits(.isHeader)
            // The change pill sits beside the value when both fit and moves below it otherwise,
            // instead of running into the month strip at narrow widths.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    heroValue(value)
                    deltaPill(value: value, previous: previous)
                }
                VStack(alignment: .leading, spacing: 6) {
                    heroValue(value)
                    deltaPill(value: value, previous: previous)
                }
            }
            .padding(.top, 12)
            Text(
                "\(Text(strings.t(.statsPageRhythmNetIn, ["month": label(shown.id)])))\(Text(previous == nil ? "" : " · " + strings.t(.statsPageRhythmVsPrevious)).foregroundStyle(theme.tertiaryLabel))"
            )
                .font(.visionCallout)
                .foregroundStyle(theme.secondaryLabel)
                .padding(.top, 6)
            Divider().opacity(0.5).padding(.top, 20)
            HStack(alignment: .firstTextBaseline, spacing: 32) {
                figure(strings.t(.statsPageRhythmTypicalIn), value: money(typical.income), color: theme.gain)
                figure(strings.t(.statsPageRhythmTypicalOut), value: money(typical.spending), color: theme.loss)
            }
            .padding(.top, 16)
        }
    }

    @ViewBuilder private func deltaPill(value: Decimal, previous: InsightMonth?) -> some View {
        if let previous {
            let delta = value - net(previous)
            DeltaPill(delta, label: MoneyText.text(delta, currency: currency, settings: settings))
        }
    }

    private func strip(months: [InsightMonth], scrubIndex: Int?, first: InsightMonth, latest: InsightMonth)
        -> some View
    {
        let amounts = months.map { CGFloat(NSDecimalNumber(decimal: net($0)).doubleValue) }
        let gain = max(0, amounts.max() ?? 0)
        let loss = max(0, -(amounts.min() ?? 0))
        let shown = scrubIndex.map { months[$0] } ?? latest
        let scrubbing = scrubIndex != nil
        return VStack(spacing: 4) {
            GeometryReader { geometry in
                // Reserve only the space needed per sign, keeping the same scale on both sides.
                let scale = gain + loss > 0 ? geometry.size.height / (gain + loss) : 0
                let baseline = loss == 0 ? geometry.size.height : gain * scale
                ZStack(alignment: .topLeading) {
                    Rectangle().fill(theme.foreground.opacity(0.15)).frame(height: 1).offset(y: baseline)
                    HStack(spacing: min(3, geometry.size.width / CGFloat(months.count * 3))) {
                        ForEach(Array(months.enumerated()), id: \.element.id) { index, month in
                            let amount = amounts[index]
                            let height = abs(amount) * scale
                            let active = scrubIndex == index
                            let opacity = active || (!scrubbing && index == months.count - 1) ? 1 : scrubbing ? 0.35 : 0.7
                            ZStack(alignment: .top) {
                                Color.clear
                                UnevenRoundedRectangle(
                                    topLeadingRadius: amount > 0 ? 3 : 0, bottomLeadingRadius: amount < 0 ? 3 : 0,
                                    bottomTrailingRadius: amount < 0 ? 3 : 0, topTrailingRadius: amount > 0 ? 3 : 0)
                                    .fill(amount < 0 ? theme.loss : theme.gain)
                                    .frame(height: height)
                                    .offset(y: amount > 0 ? baseline - height : baseline)
                            }
                            .opacity(opacity)
                            .overlay {
                                if active {
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(theme.primary.opacity(0.45), lineWidth: 1)
                                        .padding(.horizontal, -1)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                if !isPrinting { openMonth(month) }
                            }
                            .help(strings.t(.statsPagePivotDrillAria, ["label": label(month.id)]))
                            .onHover { inside in
                                if inside, !isPrinting { selection = month.id }
                            }
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: opacity)
                        }
                    }
                }
            }
            .frame(height: 128)
            .onHover { inside in
                if !inside, !focused { selection = nil }
            }
            HStack {
                Text(label(first.id))
                Spacer()
                if let scrubIndex, scrubbing {
                    Text(label(months[scrubIndex].id)).fontWeight(.medium).foregroundStyle(theme.foreground)
                } else if focused {
                    Text(strings.t(.statsPageRhythmScrubHint)).foregroundStyle(theme.secondaryLabel)
                }
                Spacer()
                Text(label(latest.id))
            }
            .font(.visionCaption)
            .monospacedDigit()
            .foregroundStyle(theme.tertiaryLabel)
        }
        .focusable(!isPrinting)
        .focused($focused)
        .chartFocusRing(focused)
        .onKeyPress(phases: .down) { press in step(press, months: months) }
        .onChange(of: focused) { _, isFocused in
            if !isFocused { selection = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(strings.t(.statsPageRhythmStripAria, ["n": String(months.count)]))
        .accessibilityValue(label(shown.id) + ", " + signedMoney(net(shown)))
        .accessibilityAction(named: Text(strings.t(.accountsOpenTransactions))) {
            if !isPrinting { openMonth(shown) }
        }
        .accessibilityHint(strings.t(.statsPageRhythmScrubHint))
        .help(strings.t(.statsPageRhythmScrubHint))
    }

    private func step(_ press: KeyPress, months: [InsightMonth]) -> KeyPress.Result {
        guard !months.isEmpty else { return .ignored }
        let current = selection.flatMap { id in months.firstIndex { $0.id == id } }
        switch press.key {
        case .leftArrow, .rightArrow:
            let index = ChartKeyboard.step(from: current, forward: press.key == .rightArrow, count: months.count)
            selection = months[index].id
        case .home: selection = months[0].id
        case .end: selection = months[months.count - 1].id
        case .return:
            if !isPrinting { openMonth(months[current ?? months.count - 1]) }
        case .escape: selection = nil
        default: return .ignored  // lint:allow switch-default KeyEquivalent is a struct: any key can come
        }
        return .handled
    }

    @ViewBuilder private func heroValue(_ value: Decimal) -> some View {
        let text = MoneyText.text(value, currency: currency, settings: settings, signed: false)
        let separator = settings.numberFormat.locale.decimalSeparator?.first
        let visible = VisionFormat.displayValue(value, fractionDigits: settings.showDecimalPlaces)
        let color = MoneyTone(visible).color(theme, neutral: theme.foreground)
        Group {
            if isPrinting {
                MoneyText.styled(text, decimalSeparator: separator, color: color).monospacedDigit()
            } else {
                RollingNumber(value: text, decimalSeparator: separator)
            }
        }
        .font(.visionLargeTitle)
        .foregroundStyle(color)
        .lineLimit(1)
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text)
            .font(.visionCallout.weight(.medium))
            .foregroundStyle(theme.secondaryLabel)
    }

    private func figure(_ title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            eyebrow(title)
            MoneyText.styled(value, decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first, color: color)
                .font(.headline)
                .monospacedDigit()
        }
    }

    private func fact(_ title: String, value: String, color: Color, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            eyebrow(title)
            MoneyText.styled(value, decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first, color: color)
                .font(.visionTitle3)
                .monospacedDigit()
            Text(hint)
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func money(_ value: Decimal) -> String {
        MoneyText.text(value, currency: currency, settings: settings, signed: false)
    }
    private func signedMoney(_ value: Decimal) -> String {
        MoneyText.text(value, currency: currency, settings: settings, signed: true)
    }
}
