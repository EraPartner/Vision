public import SwiftUI
public import VisionNativeCore

/// `/accounts` (apps/frontend/src/pages/AccountsPage.tsx) in SwiftUI: the grouped account
/// list (Cash & savings, Portfolio accounts, Liabilities) with converted subtotals, the Net
/// cash card and the collapsed Archived group. A row opens the account; its ••• menu offers
/// View details, View transactions and Reconcile balance, and the drift chip opens Reconcile
/// in place. Add account opens the account sheet.
public struct AccountsView: View, Sendable {
    private let model: AccountsModel
    private let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: AccountsModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    static var symbol: String {
        NavigationRegistry.matchItem(path: AccountsHub.path)?.symbol ?? "building.columns"
    }

    public var body: some View {
        AdminPage {
            VisionPageHeader(title: strings.t(.accountsTitle), subtitle: strings.t(.accountsSubtitle), symbol: Self.symbol) {
                Button {
                    model.openCreate()
                } label: {
                    Label(strings.t(.accountsAddTitle), systemImage: "plus")
                }
                .buttonStyle(.visionPrimary)
            }
            content
        }
        .task { await model.appear(.hub) }
        .onDisappear { model.disappear(.hub) }
        .overlay(alignment: .bottom) {
            ActionNotice(
                notice: model.notice, strings: strings, actionTitle: nil, duration: AccountsModel.noticeDuration,
                action: {}, clear: { model.clearNotice($0) }, bindsUndoShortcut: false)
        }
        .modifier(AccountDialogs(model: model, shell: shell, theme: theme))
    }

    @ViewBuilder
    private var content: some View {
        if model.isLoading {
            AdminCard {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(0..<4, id: \.self) { _ in
                        SkeletonBar(width: nil, height: 56)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(strings.t(.commonLoading))
        } else if let error = model.accountsError {
            AccountsErrorCard(
                message: error.localizedDescription, strings: strings
            ) {
                EventTask.start { await model.retry() }
            }
        } else if (model.accounts ?? []).isEmpty {
            AdminCard {
                VisionEmptyState(
                    symbol: Self.symbol, title: strings.t(.accountsEmptyTitle),
                    description: strings.t(.accountsEmptyDescription)
                ) {
                    Button {
                        model.openCreate()
                    } label: {
                        Label(strings.t(.accountsAddTitle), systemImage: "plus")
                    }
                    .buttonStyle(.visionPrimary)
                }
            }
        } else {
            ForEach(model.visibleGroups) { group in
                groupSection(group)
            }
            netCashCard
            if let archived = model.archivedGroup {
                archivedSection(archived)
            }
        }
    }

    // Reserve the same trailing column as each balance row.
    private var actionInset: CGFloat { 8 + VisionControlMetrics.heightSm + 12 + 12 + 12 }

    private func groupSection(_ group: AccountGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(strings.t(group.id.labelKey))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                AccountSubtotalText(subtotal: model.subtotal(group), currency: model.displayCurrency, strings: strings, settings: settings)
            }
            .padding(.trailing, actionInset)
            accountList(group.accounts)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.t(group.id.labelKey))
    }

    private func accountList(_ accounts: [OpenAPI.Account]) -> some View {
        AdminCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(accounts.enumerated()), id: \.element.id) { index, account in
                    if index > 0 { Divider().opacity(0.5) }
                    AccountHubRow(model: model, account: account, shell: shell)
                }
            }
        }
    }

    private var netCashCard: some View {
        AdminCard(padding: VisionPageLayout.padding) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(strings.t(.accountsNetCash))
                        .font(.headline)
                    Text(strings.t(.accountsNetCashHint))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                    if case .amount(let total) = model.netCash, total.incomplete {
                        Label(strings.t(.accountsTotalIncomplete), systemImage: "exclamationmark.triangle")
                            .font(.visionFootnote)
                            .foregroundStyle(theme.warning)
                    }
                }
                Spacer(minLength: 12)
                switch model.netCash {
                case .amount(let total):
                    MoneyText(
                        amount: total.amount, currency: model.displayCurrency, settings: settings, signed: false,
                        colored: false, display: .title1)
                case .pending:
                    SkeletonBar(width: 128, height: 32)
                        .accessibilityLabel(strings.t(.commonLoading))
                case .unavailable:
                    Text(strings.t(.accountsGroupSubtotalUnavailable))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.warning)
                }
            }
            .padding(.trailing, max(0, actionInset - VisionPageLayout.padding))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.t(.accountsNetCash))
    }

    private func archivedSection(_ group: AccountGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy) { model.archivedOpen.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .imageScale(.small)
                            .rotationEffect(.degrees(model.archivedOpen ? 90 : 0))
                            .accessibilityHidden(true)
                        Text(verbatim: "\(strings.t(.accountsGroupArchived)) (\(group.accounts.count))")
                            .font(.headline)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                    Text(verbatim: "\(strings.t(.accountsGroupArchived)) (\(group.accounts.count))"))
                .accessibilityValue(
                    Text(verbatim: VisionDisclosureState.spoken(expanded: model.archivedOpen, strings: strings)))
                Spacer()
                AccountSubtotalText(subtotal: model.subtotal(group), currency: model.displayCurrency, strings: strings, settings: settings)
            }
            .padding(.trailing, actionInset)
            if model.archivedOpen {
                accountList(group.accounts)
            }
        }
    }
}

/// `renderGroupSubtotal`: "Subtotal" and the amount, or calculating… / unavailable, with
/// "(incomplete)".
struct AccountSubtotalText: View {
    let subtotal: AccountSubtotal
    let currency: CurrencyCode
    let strings: any Localizing
    let settings: NativeAppSettings
    @Environment(\.visionTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            Text(strings.t(.accountsGroupSubtotal))
                .foregroundStyle(theme.secondaryLabel)
            switch subtotal {
            case .pending:
                Text(strings.t(.accountsGroupSubtotalPending))
                    .foregroundStyle(theme.secondaryLabel)
            case .unavailable:
                Text(strings.t(.accountsGroupSubtotalUnavailable))
                    .foregroundStyle(theme.warning)
            case .amount(let total):
                if total.incomplete {
                    Text(strings.t(.accountsGroupSubtotalIncomplete))
                        .foregroundStyle(theme.warning)
                }
                MoneyText(amount: total.amount, currency: currency, settings: settings, signed: false, colored: false)
                    .fontWeight(.medium)
            }
        }
        .font(.visionFootnote)
    }
}

/// One account row of the hub: the type icon, the label with its badges, the meta line, the
/// drift chip, the provenance or cash line, the incomplete warning, the trailing value, the
/// chevron and the ••• menu.
struct AccountHubRow: View {
    let model: AccountsModel
    let account: OpenAPI.Account
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var label: String { AccountKinds.label(account) }
    private var isPortfolio: Bool { AccountKinds.isPortfolio(account) }
    private var holdingsOnly: Bool { AccountKinds.isHoldingsOnly(account) }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            // The whole row opens the account; the drift chip and the menu are their own
            // buttons, so the row is a tap target rather than a button around them.
            // The name and the balance share their first baseline whatever the subtitle lines
            // below either of them (#116, #117); the glyph and the chevron centre on that line.
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: AccountKinds.kind(account)?.symbol ?? "building.columns")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(theme.secondaryLabel)
                    .frame(width: 28, height: 28)
                    .background(theme.foreground.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    titleLine
                    subtitle
                }
                Spacer(minLength: 8)
                value
                    .frame(minWidth: 128, alignment: .trailing)
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .frame(width: 12)
                    .foregroundStyle(theme.tertiaryLabel)
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
            .onTapGesture { model.openDetail(account) }
            // A tab stop with the system focus ring: Return or Space opens the details, as a
            // click does (the drift chip inside stays its own button).
            .focusable(interactions: .activate)
            .onKeyPress(keys: [.return, .space]) { _ in
                model.openDetail(account)
                return .handled
            }
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(label)
            .accessibilityAction { model.openDetail(account) }
            rowMenu.frame(width: VisionControlMetrics.heightSm)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
        }
        // `ListRow`: `px-4 py-2.5`, the ••• menu in `pr-2` beside it.
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .opacity(account.isActive ? 1 : 0.6)
        .contentShape(Rectangle())
        .contextMenu { rowActions }
    }

    private var titleLine: some View {
        HStack(spacing: 6) {
            // ListRow's title: `type-body` (Inter 14, regular), not medium.
            Text(label)
                .font(VisionFonts.font(DesignTokens.Typography.body, relativeTo: .body))
                .lineLimit(1)
            if !account.isActive {
                VisionBadge(text: strings.t(.accountsArchived), tone: .outline, small: true)
            }
            if !AccountKinds.countsInNetWorth(account) {
                VisionBadge(text: strings.t(.accountsNotInNetWorth), tone: .outline, small: true)
            }
        }
    }

    /// ListRow's subtitle line: `type-footnote` (Inter 12).
    private static var footnote: Font { VisionFonts.font(DesignTokens.Typography.footnote, relativeTo: .footnote) }

    @ViewBuilder
    private var subtitle: some View {
        if let drift = model.drift(account) {
            let showsDate = drift.statementDate != nil && drift.statementDate == account.anchorDate?.description
                && account.computedBalance != nil && model.provenance(account) != nil && !holdingsOnly
            AccountDriftChip(drift: drift, strings: strings, showsDateElsewhere: showsDate) {
                model.openReconcile(account)
            }
        }
        // Wraps rather than truncating the institution at narrow widths and in Dutch.
        Text(model.meta(account))
            .font(Self.footnote)
            .foregroundStyle(theme.secondaryLabel)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
        if isPortfolio {
            if !holdingsOnly, let balance = account.computedBalance {
                let cash = HStack(spacing: 4) {
                    Text(strings.t(.accountsPortfolioCash))
                    MoneyText(amount: balance, currency: account.currency, settings: settings, signed: false, colored: false)
                }
                let provenance = model.provenance(account)
                // The cash amount and its provenance share a line when they fit; otherwise the
                // provenance moves to its own line instead of being cut off.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        cash
                        if let provenance { Text(verbatim: "· \(provenance)") }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        cash
                        if let provenance { Text(provenance) }
                    }
                }
                .font(Self.footnote)
                .foregroundStyle(theme.secondaryLabel)
                .lineLimit(1)
            }
        } else if account.computedBalance != nil, let provenance = model.provenance(account) {
            Text(provenance)
                .font(Self.footnote)
                .foregroundStyle(theme.secondaryLabel)
                .lineLimit(1)
        }
        if !isPortfolio && account.balanceIncomplete == true {
            Text(strings.t(.accountsBalanceIncomplete))
                .font(Self.footnote)
                .foregroundStyle(theme.warning)
            ForEach(model.excludedParts(account), id: \.currency) { part in
                HStack(spacing: 4) {
                    MoneyText(amount: part.balance, currency: part.currency, settings: settings, signed: false, colored: false)
                    Text(strings.t(.accountsBalanceExcluded))
                }
                .font(Self.footnote)
                .foregroundStyle(theme.warning)
            }
        }
    }

    @ViewBuilder
    private var value: some View {
        if isPortfolio {
            let metrics = model.metrics(account)
            if let metrics, metrics.hasPosition {
                VStack(alignment: .trailing, spacing: 1) {
                    MoneyText(
                        amount: metrics.holdingsValue, currency: model.displayCurrency, settings: settings, signed: false,
                        colored: false
                    )
                    .font(.visionBody.weight(.medium))
                    Text(strings.t(.accountsPortfolioHoldings))
                        .visionFigureLabel()
                    let visibleGain = VisionFormat.displayValue(metrics.gainLoss, fractionDigits: settings.showDecimalPlaces)
                    HStack(spacing: 4) {
                        Text(strings.t(.accountsPortfolioPnl))
                        MoneyText.styled(
                            MoneyText.text(
                                metrics.gainLoss, currency: model.displayCurrency, settings: settings, signed: true),
                            decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first,
                            color: Self.gainColor(visibleGain, theme: theme)
                        )
                        .monospacedDigit()
                    }
                    .font(.visionFootnote)
                    .foregroundStyle(Self.gainColor(visibleGain, theme: theme))
                }
            } else {
                Text(strings.t(metrics == nil ? "accounts.trackedInPortfolio" : "accounts.portfolio.noAssignedHoldings"))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
            }
        } else if let balance = account.computedBalance {
            MoneyText(amount: balance, currency: account.currency, settings: settings, signed: false, colored: false)
                .font(.visionBody.weight(.medium))
                .help(strings.t(.accountsBalanceTooltip))
        }
    }

    static func gainColor(_ amount: Decimal, theme: VisionTheme) -> Color {
        if amount > 0 { return theme.gain }
        if amount < 0 { return theme.loss }
        return theme.secondaryLabel
    }

    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private var rowActions: some View {
        Button {
            model.openDetail(account)
        } label: {
            Label(strings.t(.accountsViewDetails), systemImage: "sidebar.right")
        }
        if AccountKinds.canViewTransactions(account) {
            Button {
                model.openTransactions(account)
            } label: {
                Label(strings.t(.accountsOpenTransactions), systemImage: "list.bullet.rectangle")
            }
        }
        if model.canReconcile(account) {
            Button {
                model.openReconcile(account)
            } label: {
                Label(strings.t(.accountsReconcileOpen), systemImage: "scalemass")
            }
        }
    }

    private var rowMenu: some View {
        Menu {
            rowActions
        } label: {
            Image(systemName: "ellipsis")
        }
        // `RowMenu`: a ghost `icon-sm` square.
        .menuStyle(.button)
        .buttonStyle(.vision(.ghost, size: .iconSm))
        .menuIndicator(.hidden)
        .fixedSize()
        .help(strings.t(.accountsRowMenu, ["name": label]))
        .accessibilityLabel(strings.t(.accountsRowMenu, ["name": label]))
    }
}

/// The drift chip: "{amount} off your statement", destructive, or warning when stale. A
/// click opens Reconcile balance.
struct AccountDriftChip: View {
    let drift: AccountDrift
    let strings: any Localizing
    var showsDateElsewhere = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            // `badgeVariants({ variant })` without a size: the default `px-2.5`, as on the web.
            VisionBadge(text: showsDateElsewhere ? drift.amountLabel : drift.label, tone: drift.stale ? .warning : .destructive)
        }
        .buttonStyle(.plain)
        .help(strings.t(drift.tooltipKey))
        .accessibilityLabel(strings.t(.accountsReconcileOpen))
        .accessibilityValue(drift.label)
    }
}

/// `PageError` with the API message and, when given, Retry.
struct AccountsErrorCard: View {
    let message: String
    let strings: any Localizing
    var retry: (() -> Void)?
    @Environment(\.visionTheme) private var theme

    var body: some View {
        AdminCard {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(theme.destructive)
                    .accessibilityHidden(true)
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let retry {
                    Button(strings.t(.commonRetry), action: retry)
                        .buttonStyle(.visionOutline)
                        .controlSize(.small)
                }
            }
        }
    }
}
