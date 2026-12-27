import SwiftUI
import VisionNativeCore

/// Only offer review for a payment that can be opened in the current list.
struct PlannedMatchSuggestionsBanner: View {
    let model: PlannedPaymentsModel
    let strings: any Localizing
    @Environment(\.visionTheme) var theme
    @State private var expanded = false

    var body: some View {
        let suggested = Set(model.suggestions.compactMap { $0.planned?.id })
        let payments = model.payments.filter { suggested.contains($0.id) && $0.isActive && !$0.isExecuted }
        if !payments.isEmpty {
            // The same card padding and trailing Review / Hide toggle as the amount-change and
            // pattern cards below it (#150).
            AdminCard(padding: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    header(count: payments.count)
                    if expanded {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(strings.t(.plannedPageSuggestionsSubtitle))
                                .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(payments) { payment in
                                VisionListDivider()
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(payment.name).fontWeight(.medium)
                                        if !payment.dueDate.isEmpty {
                                            Text(VisionFormat.appDate(payment.dueDate, format: settings.dateFormat))
                                                .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                                        }
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                    MoneyText(amount: payment.amount, currency: payment.currency, settings: settings)
                                    Button(strings.t(.plannedPageSuggestionsReview)) {
                                        model.openLinkDialog(for: payment, numberFormat: settings.numberFormat)
                                    }
                                    .buttonStyle(.vision(.outline, size: .sm))
                                    .disabled(!model.canMarkAsPaid(payment))
                                    .accessibilityLabel(strings.t(.plannedPageSuggestionsReview) + " · " + payment.name)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func header(count: Int) -> some View {
        let title = strings.tc("plannedPage.suggestions.title", count)
        let action = strings.t(expanded ? "recurring.hide" : "recurring.review")
        return HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .foregroundStyle(theme.primary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.visionCallout.weight(.medium))
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text(action)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.vision(.ghost, size: .sm))
            .accessibilityLabel("\(action): \(title)")
        }
    }

    let settings: NativeAppSettings
}

/// `RecurringDetectionPanel` (apps/frontend/src/features/planned/RecurringDetectionPanel.tsx):
/// the amount-change card and the detected-pattern card, both collapsed until Review; Track
/// creates a planned payment from a pattern and Dismiss hides a payee's patterns for good.
struct PlannedRecurringPanel: View {
    let model: PlannedPaymentsModel
    let strings: any Localizing
    let settings: NativeAppSettings
    @Environment(\.visionTheme) var theme

    @Environment(\.adminCardIsSection) private var isSection

    private var recurring: PlannedRecurringModel { model.recurring }

    var body: some View {
        switch recurring.display {
        case .hidden:
            EmptyView()
        case .loading:
            AdminCard(padding: 20) {
                VStack(alignment: .leading, spacing: 12) {
                    Label {
                        Text(strings.t(.recurringLoading))
                            .font(.visionCallout.weight(.semibold))
                    } icon: {
                        Image(systemName: "sparkles")
                            .foregroundStyle(theme.primary)
                    }
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                }
            }
        case .caughtUp:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle")
                    .accessibilityHidden(true)
                Text(strings.t(.recurringAllCaughtUp))
                Text(strings.t(.recurringNoPatterns))
                    .font(.visionFootnote)
                Spacer(minLength: 0)
            }
            .foregroundStyle(theme.secondaryLabel)
            .padding(.horizontal, 20)
            .padding(.vertical, isSection ? 16 : 0)
            .accessibilityElement(children: .combine)
        case .cards:
            // Each card is its own section of the shared review card.
            let alerts = recurring.amountAlerts
            if !alerts.isEmpty { alertsCard(alerts) }
            let patterns = recurring.visiblePatterns
            if !patterns.isEmpty { patternsCard(patterns) }
        }
    }

    // MARK: Amount changes

    private func alertsCard(_ alerts: [PlannedRecurringPattern]) -> some View {
        AdminCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader(
                    titleKey: "recurring.amountChanges", symbol: "exclamationmark.triangle", tint: theme.warning,
                    titleColor: theme.warning, count: alerts.count, countTone: .warning, expanded: recurring.alertsExpanded
                ) {
                    recurring.alertsExpanded.toggle()
                }
                if recurring.alertsExpanded {
                    Text(strings.t(.recurringAmountChangesDesc))
                        .foregroundStyle(theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                    rows(Array(alerts.prefix(PlannedRecurringModel.maxAlertRows))) { pattern in
                        alertRow(pattern)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func alertRow(_ pattern: PlannedRecurringPattern) -> some View {
        if let change = pattern.lastChange {
            let increased = change.direction == .increased
            let tint = increased ? theme.loss : theme.gain
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(pattern.recipientName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    VisionResponsiveColumns(weights: [1, 1, 1], minimumPageWidth: 440, spacing: 12) {
                        changeValue(strings.t(.recurringBeforeAmount), money(change.previousAmount, pattern.currency),
                            theme.secondaryLabel)
                        changeValue(strings.t(.recurringAfterAmount), money(change.newAmount, pattern.currency), tint)
                        changeValue(strings.t(.recurringPercentDelta),
                            PlannedRecurringPanel.signedPercent(change.percentChange, settings: settings), tint)
                    }
                    Text(strings.t(.recurringChangedOn, ["date": dateLabel(change.date)]))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    recurring.dismiss(pattern.recipientId)
                } label: {
                    Image(systemName: "xmark")
                        .imageScale(.small)
                }
                .buttonStyle(.vision(.ghost, size: .iconSm))
                .foregroundStyle(theme.secondaryLabel)
                .accessibilityLabel(strings.t(.ariaDismiss))
                .visionTooltip(strings.t(.ariaDismiss))
            }
        }
    }

    private func changeValue(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(label).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            Text(value).font(.visionCallout.monospacedDigit().weight(.medium)).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }

    // MARK: Patterns

    private func patternsCard(_ patterns: [PlannedRecurringPattern]) -> some View {
        AdminCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                cardHeader(
                    titleKey: "recurring.patterns", symbol: "sparkles", tint: theme.primary, titleColor: theme.foreground,
                    count: patterns.count, countTone: .secondary, expanded: recurring.patternsExpanded
                ) {
                    recurring.patternsExpanded.toggle()
                }
                if recurring.patternsExpanded {
                    Text(strings.t(.recurringPatternsDesc))
                        .foregroundStyle(theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                    rows(patterns) { pattern in
                        patternRow(pattern)
                    }
                }
            }
        }
    }

    private func patternRow(_ pattern: PlannedRecurringPattern) -> some View {
        HStack(spacing: 12) {
            AdminIconBadge(symbol: "repeat")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(pattern.recipientName)
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    let confidence = VisionFormat.percent(pattern.confidence, digits: 1, locale: settings.numberFormat.locale)
                    VisionBadge(text: confidence, tone: confidenceTone(pattern.confidenceLevel), small: true)
                        .visionTooltip(strings.t(pattern.confidenceLevel.labelKey))
                        .accessibilityLabel(strings.t(pattern.confidenceLevel.labelKey) + " " + confidence)
                }
                HStack(spacing: 8) {
                    VisionBadge(text: pattern.patternLabel(strings), tone: .outline, small: true)
                    if let category = categoryName(pattern) {
                        Text(category)
                    }
                    Text(verbatim: "· \(pattern.occurrences) \(strings.t(.recurringSeen))")
                }
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                Label(
                    strings.t(.recurringNextExpected, ["date": dateLabel(pattern.predictedNext)]),
                    systemImage: "calendar"
                )
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                Text(money(pattern.latestAmount, pattern.currency))
                    .font(.headline)
                    .monospacedDigit()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { patternActions(pattern) }
                    VStack(alignment: .trailing, spacing: 6) { patternActions(pattern) }
                }
            }
        }
    }

    @ViewBuilder private func patternActions(_ pattern: PlannedRecurringPattern) -> some View {
                    Button {
                        Task { await model.track(pattern, strings: strings) }
                    } label: {
                        Label(strings.t(.recurringTrack), systemImage: "plus")
                    }
                    .buttonStyle(.vision(.default, size: .sm))
                    Button(strings.t(.recurringDismissBtn)) {
                        recurring.dismiss(pattern.recipientId)
                    }
                    .buttonStyle(.vision(.ghost, size: .sm))
                    .foregroundStyle(theme.secondaryLabel)
    }

    // MARK: Pieces

    /// The card title with its count badge and the Review / Hide toggle, labelled
    /// "{Review or Hide}: {title}".
    private func cardHeader(
        titleKey: String, symbol: String, tint: Color, titleColor: Color, count: Int, countTone: BadgeTone, expanded: Bool,
        toggle: @escaping () -> Void
    ) -> some View {
        let action = strings.t(expanded ? "recurring.hide" : "recurring.review")
        let title = strings.t(titleKey)
        return HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.visionCallout.weight(.medium))
                    .foregroundStyle(titleColor)
                    .accessibilityAddTraits(.isHeader)
                VisionBadge(text: String(count), tone: countTone)
            }
            Spacer(minLength: 0)
            Button(action: toggle) {
                HStack(spacing: 4) {
                    Text(action)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.vision(.ghost, size: .sm))
            .accessibilityLabel("\(action): \(title)")
        }
    }

    /// The separated rows of a card (`List`).
    private func rows<Row: View>(
        _ patterns: [PlannedRecurringPattern], @ViewBuilder row: @escaping (PlannedRecurringPattern) -> Row
    ) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(patterns.enumerated()), id: \.element.id) { index, pattern in
                if index > 0 { Divider() }
                row(pattern)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
            }
        }
        .visionCardBackground()
    }

    private func confidenceTone(_ level: PlannedRecurringPattern.ConfidenceLevel) -> BadgeTone {
        switch level {
        case .high: return .success
        case .medium: return .warning
        case .low: return .outline
        }
    }

    /// The category tree's name for the pattern's category, else the pattern's own name;
    /// nothing when the pattern has no category name.
    private func categoryName(_ pattern: PlannedRecurringPattern) -> String? {
        guard let own = pattern.categoryName, !own.isEmpty else { return nil }
        return model.pickers.categoryName(pattern.categoryId) ?? own
    }

    private func money(_ amount: Decimal, _ currency: CurrencyCode) -> String {
        MoneyText.text(amount, currency: currency, settings: settings, signed: false)
    }

    /// `safeDateLabel`: the app date, or `common.unknownDate` without one.
    private func dateLabel(_ text: String) -> String {
        text.isEmpty ? strings.t(.commonUnknownDate) : VisionFormat.appDate(text, format: settings.dateFormat)
    }

    /// `formatPercent(value, { digits: 1, signed: true })`: one decimal, a `+` before a
    /// positive change and no sign on zero.
    static func signedPercent(_ value: Decimal, settings: NativeAppSettings) -> String {
        let text = VisionFormat.percent(value, digits: 1, locale: settings.numberFormat.locale)
        return value > 0 ? "+\(text)" : text
    }
}
