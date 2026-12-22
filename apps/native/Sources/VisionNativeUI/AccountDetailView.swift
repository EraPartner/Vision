public import SwiftUI
public import VisionNativeCore

/// `/accounts/:id` (apps/frontend/src/pages/AccountDetailPage.tsx) in SwiftUI: the header with
/// All accounts and the Account actions menu, the Balance card with its drift chip and
/// sparkline, the Holdings card of a portfolio account, the upcoming planned rows, the
/// running-balance ledger (with the `?since=` banner and Load more) and the Details card.
public struct AccountDetailView: View {
    private let model: AccountsModel
    private let shell: NativeShellModel
    private let accountId: AccountID
    @Environment(\.visionTheme) private var theme

    public init(model: AccountsModel, shell: NativeShellModel, accountId: AccountID) {
        self.model = model
        self.shell = shell
        self.accountId = accountId
    }

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }

    public var body: some View {
        AdminPage {
            backButton
            switch model.detailState(accountId) {
            case .loading:
                VisionPageHeader(title: strings.t(.accountsTitle), subtitle: "", symbol: AccountsView.symbol)
                AdminCard {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(0..<4, id: \.self) { _ in
                            SkeletonBar(width: nil, height: 48)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(strings.t(.commonLoading))
            case .failed(let error):
                AccountsErrorCard(message: APIErrorMessage.text(error, strings: strings), strings: strings) {
                    Task { await model.retry() }
                }
            case .notFound:
                AdminCard {
                    VisionEmptyState(
                        symbol: "questionmark.folder", title: strings.t(.accountsDetailNotFoundTitle),
                        description: strings.t(.accountsDetailNotFoundDescription)
                    ) {
                        Button(strings.t(.accountsDetailBack)) { model.backToHub() }
                            .buttonStyle(.visionOutline)
                    }
                }
            case .loaded(let account):
                AccountDetailContent(model: model, account: account, shell: shell)
            }
        }
        .task(id: accountId) { await model.appear(.detail(accountId)) }
        .onDisappear { model.disappear(.detail(accountId)) }
        .overlay(alignment: .bottom) {
            ActionNotice(
                notice: model.notice, strings: strings, actionTitle: nil, duration: AccountsModel.noticeDuration,
                action: {}, clear: { model.clearNotice($0) }, bindsUndoShortcut: false)
        }
        .modifier(AccountDialogs(model: model, shell: shell, theme: theme))
    }

    private var backButton: some View {
        Button {
            model.backToHub()
        } label: {
            Label(strings.t(.accountsDetailBack), systemImage: "chevron.left")
        }
        .buttonStyle(.vision(.ghost, size: .sm))
    }
}

/// The loaded detail.
struct AccountDetailContent: View {
    let model: AccountsModel
    let account: OpenAPI.Account
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var holdingsOnly: Bool { AccountKinds.isHoldingsOnly(account) }

    var body: some View {
        VisionPageHeader(title: AccountKinds.label(account), subtitle: model.detailSubtitle(account), symbol: AccountKinds.kind(account)?.symbol ?? AccountsView.symbol) {
            HStack(spacing: 8) {
                if !account.isActive {
                    VisionBadge(text: strings.t(.accountsArchived), tone: .outline)
                }
                FinancialInspector(shell: shell, source: .account(account))
                actionsMenu
            }
        }
        balanceCard
        if AccountKinds.isPortfolio(account) {
            holdingsCard
        }
        if !holdingsOnly && model.showsPlannedCard {
            plannedCard
        }
        if !holdingsOnly {
            AccountLedgerCard(model: model, account: account, shell: shell)
        }
        detailsCard
    }

    // MARK: Header menu

    private var actionsMenu: some View {
        VisionMenu {
            ForEach(Array(model.menuItems(account).enumerated()), id: \.offset) { _, item in
                menuRow(item)
            }
        } label: {
            Label(strings.t(.accountsActionsMenu), systemImage: "ellipsis")
                .labelStyle(.iconOnly)
        }
        .visionMoreActionsMenu()
        .visionTooltip(strings.t(.accountsActionsMenu))
        .accessibilityLabel(strings.t(.accountsActionsMenu))
    }

    @ViewBuilder
    private func menuRow(_ item: AccountMenuItem) -> some View {
        switch item {
        case .edit:
            Button {
                model.openEdit(account)
            } label: {
                Label(strings.t(.commonEdit), systemImage: "pencil")
            }
        case .openingBalance:
            Button {
                model.openOpeningBalance(account)
            } label: {
                Label(strings.t(.accountsOpeningBalanceAction), systemImage: "flag")
            }
        case .viewTransactions:
            Button {
                model.openTransactions(account)
            } label: {
                Label(strings.t(.accountsOpenTransactions), systemImage: "list.bullet.rectangle")
            }
        case .separator:
            Divider()
        case .merge:
            Button {
                model.openMerge(account)
            } label: {
                Label(strings.t(.accountsMerge), systemImage: "arrow.triangle.merge")
            }
        case .transferLots:
            Button {
                Task { await model.openTransfer(account) }
            } label: {
                Label(strings.t(.portfolioBrokerTransferAction), systemImage: "arrow.left.arrow.right")
            }
        case .close:
            Button {
                Task { await model.openClose(account) }
            } label: {
                Label(strings.t(.accountsCloseAction), systemImage: "archivebox")
            }
        case .reopen:
            Button {
                Task { await model.reopen(account) }
            } label: {
                Label(strings.t(.accountsRestore), systemImage: "arrow.uturn.backward")
            }
            .disabled(model.isReopening)
        case .delete:
            Button(role: .destructive) {
                model.requestDelete(account)
            } label: {
                Label(strings.t(.commonDelete), systemImage: "trash")
            }
        case .deleteDisabled:
            Button {
            } label: {
                Label {
                    Text(strings.t(.commonDelete))
                    Text(strings.t(.accountsDeleteHasTransactions))
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                } icon: {
                    Image(systemName: "trash")
                }
            }
            .disabled(true)
        }
    }

    // MARK: Balance

    private var balanceCard: some View {
        AdminCard(padding: VisionPageLayout.padding) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(strings.t(.accountsDetailBalance))
                            .font(.visionFootnote)
                            .foregroundStyle(theme.secondaryLabel)
                            .accessibilityAddTraits(.isHeader)
                        if holdingsOnly {
                            Text(strings.t(.accountsTrackedInPortfolio))
                                .font(Font.visionTitle3)
                                .foregroundStyle(theme.secondaryLabel)
                        } else if let balance = account.computedBalance {
                            MoneyText(
                                amount: balance, currency: account.currency, settings: settings, signed: false,
                                colored: false, display: .largeTitle
                            )
                            .visionTooltip(strings.t(.accountsBalanceTooltip))
                            if let provenance = model.provenance(account) {
                                Text(provenance)
                                    .font(.visionFootnote)
                                    .foregroundStyle(theme.secondaryLabel)
                            }
                        } else {
                            Text(strings.t(.accountsDetailNoBalance))
                                .foregroundStyle(theme.secondaryLabel)
                        }
                        if model.showsReconcileButton(account) {
                            Button {
                                model.openReconcile(account)
                            } label: {
                                Label(strings.t(.accountsReconcileOpen), systemImage: "scalemass")
                            }
                            .buttonStyle(.visionOutline)
                            .controlSize(.small)
                        }
                    }
                    Spacer(minLength: 16)
                    let samples = model.datedSparkPoints(account)
                    if samples.count >= 2, let start = samples.first, let end = samples.last {
                        let points = samples.map(\.amount)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(strings.t(.accountsDetailSparklineAria)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                            let startDate = VisionFormat.appDate(start.date, format: settings.dateFormat)
                            let endDate = VisionFormat.appDate(end.date, format: settings.dateFormat)
                            Text(startDate == endDate ? startDate : "\(startDate) – \(endDate)")
                                .font(.visionCaption.monospacedDigit()).foregroundStyle(theme.secondaryLabel)
                                .fixedSize(horizontal: false, vertical: true)
                            AccountSparkline(points: points, trend: AccountsModel.trend(points))
                                .frame(height: 64)
                                .accessibilityHidden(true)
                            if let first = points.first, let last = points.last {
                                HStack {
                                    MoneyText(amount: first, currency: account.currency, settings: settings, signed: false, colored: false)
                                    Spacer()
                                    MoneyText(amount: last, currency: account.currency, settings: settings, signed: false, colored: false)
                                }.font(.visionCaption)
                            }
                        }
                        .frame(minWidth: 160, maxWidth: 300)
                        .accessibilityElement(children: .combine)
                    }
                }
                if let drift = model.drift(account) {
                    Divider()
                    let dated = drift.statementDate != nil && drift.statementDate == account.anchorDate?.description
                        && account.computedBalance != nil && model.provenance(account) != nil
                    AccountDriftChip(drift: drift, strings: strings, showsDateElsewhere: dated) {
                        model.openReconcile(account)
                    }
                }
            }
        }
    }

    // MARK: Holdings

    private var holdingsCard: some View {
        let metrics = model.metrics(account)
        return AdminCard(padding: VisionPageLayout.padding) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(strings.t(.accountsDetailHoldings))
                        .font(Font.visionTitle3)
                        .accessibilityAddTraits(.isHeader)
                    if metrics?.oversold == true {
                        VisionBadge(text: strings.t(.portfolioOversoldLabel), tone: .warning, small: true)
                            .visionTooltip(strings.t(.portfolioOversoldDescription))
                            .accessibilityLabel(
                                "\(strings.t(.portfolioOversoldLabel)). \(strings.t(.portfolioOversoldDescription))")
                    }
                }
                if let error = model.portfolioError {
                    HStack(spacing: 10) {
                        Text(APIErrorMessage.text(error, strings: strings))
                            .foregroundStyle(theme.destructive)
                        Spacer()
                        Button(strings.t(.commonRetry)) { Task { await model.retryPortfolio() } }
                            .buttonStyle(.visionOutline)
                            .controlSize(.small)
                    }
                } else if model.isPortfolioLoading {
                    SkeletonBar(width: nil, height: 40)
                        .accessibilityLabel(strings.t(.commonLoading))
                } else if let metrics, metrics.hasPosition {
                    HStack(alignment: .top, spacing: 32) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(strings.t(.accountsPortfolioHoldings))
                                .visionFigureLabel()
                            MoneyText(
                                amount: metrics.holdingsValue, currency: model.displayCurrency, settings: settings,
                                signed: false, colored: false, display: .title1
                            )
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(strings.t(.accountsPortfolioPnl))
                                .visionFigureLabel()
                            MoneyText.styled(
                                MoneyText.text(
                                    metrics.gainLoss, currency: model.displayCurrency, settings: settings, signed: true),
                                decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first,
                                color: AccountHubRow.gainColor(
                                    VisionFormat.displayValue(metrics.gainLoss, fractionDigits: settings.showDecimalPlaces),
                                    theme: theme), display: .title1
                            )
                                .monospacedDigit()
                                .font(Font.visionTitle1)
                                .foregroundStyle(AccountHubRow.gainColor(
                                    VisionFormat.displayValue(metrics.gainLoss, fractionDigits: settings.showDecimalPlaces),
                                    theme: theme))
                        }
                    }
                } else {
                    Text(strings.t(.accountsPortfolioNoAssignedHoldings))
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
        }
    }

    // MARK: Planned

    private var plannedCard: some View {
        AdminCard(padding: VisionPageLayout.padding) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(strings.t(.accountsDetailUpcomingPlanned))
                        .font(Font.visionTitle3)
                        .accessibilityAddTraits(.isHeader)
                    Text(strings.t(.accountsDetailUpcomingPlannedHint))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
                if let error = model.plannedError {
                    HStack(spacing: 10) {
                        Text(APIErrorMessage.text(error, strings: strings))
                            .foregroundStyle(theme.destructive)
                        Spacer()
                        Button(strings.t(.commonRetry)) { Task { await model.retryPlanned() } }
                            .buttonStyle(.visionOutline)
                            .controlSize(.small)
                    }
                } else if model.isPlannedLoading {
                    SkeletonBar(width: nil, height: 40)
                        .accessibilityLabel(strings.t(.commonLoading))
                } else {
                    HorizontalOverflowScroll {
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                            GridRow {
                                Text(strings.t(.txPageColDate))
                                Text(strings.t(.txPageFieldDescription))
                                    .gridColumnAlignment(.leading)
                                Text(strings.t(.txPageColAmount))
                                    .gridColumnAlignment(.trailing)
                            }
                            .font(.visionFootnote.weight(.medium))
                            .foregroundStyle(theme.secondaryLabel)
                            ForEach(model.plannedRows) { row in
                                Divider()
                                GridRow {
                                    Text(VisionFormat.appDate(row.date, format: settings.dateFormat))
                                        .monospacedDigit()
                                    Text(row.title ?? strings.t(.accountsDetailUnlabelled))
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    MoneyText(
                                        amount: row.amount, currency: (row.currency ?? account.currency), settings: settings,
                                        signed: true)
                                }
                            }
                        }
                    }
                    if let note = model.plannedTruncatedText {
                        Text(note)
                            .font(.visionFootnote)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                }
            }
        }
    }

    // MARK: Details

    private var detailsCard: some View {
        AdminCard(padding: VisionPageLayout.padding) {
            VStack(alignment: .leading, spacing: 10) {
                Text(strings.t(.accountsDetailDetails))
                    .font(Font.visionTitle3)
                    .accessibilityAddTraits(.isHeader)
                // `<dl className="grid grid-cols-2 gap-x-4 gap-y-3 sm:grid-cols-4">`: each entry is
                // a footnote label over its body value.
                VisionBreakpointReader(breakpoint: VisionBreakpoint.sm) { wide in
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(), spacing: 16, alignment: .topLeading), count: wide ? 4 : 2),
                        alignment: .leading, spacing: 12
                    ) {
                        ForEach(model.details(account)) { entry in
                            VStack(alignment: .leading, spacing: 0) {
                                Text(strings.t(entry.labelKey))
                                    .font(.visionFootnote)
                                    .foregroundStyle(theme.secondaryLabel)
                                Text(entry.value)
                                    .monospacedDigit()
                                    .foregroundStyle(theme.foreground)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }
}

/// The ledger card: Ledger with its count, the since banner, the running-balance table and
/// Load more.
struct AccountLedgerCard: View {
    let model: AccountsModel
    let account: OpenAPI.Account
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    private var strings: any Localizing { shell.strings }
    private var settings: NativeAppSettings { shell.settings }
    private var canView: Bool { AccountKinds.canViewTransactions(account) }

    var body: some View {
        AdminCard(padding: VisionPageLayout.padding) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(strings.t(.accountsDetailLedgerTitle))
                        .font(Font.visionTitle3)
                        .accessibilityAddTraits(.isHeader)
                    // `justify-between`: the count sits at the trailing edge of the card header.
                    Spacer()
                    if canView && model.ledgerTotal > 0 {
                        Text(strings.tc("accounts.detail.ledgerCount", model.ledgerTotal))
                            .font(.visionFootnote)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                }
                if let since = model.since {
                    HStack(spacing: 8) {
                        Text(strings.t(.accountsDetailSinceBanner, ["date": VisionFormat.appDate(since, format: settings.dateFormat)]))
                            .font(.visionCallout)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            model.clearSince()
                        } label: {
                            Image(systemName: "xmark")
                                .imageScale(.small)
                        }
                        .buttonStyle(.vision(.ghost, size: .iconXs))
                        .visionTooltip(strings.t(.ariaClearFilter))
                        .accessibilityLabel(strings.t(.ariaClearFilter))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                            .fill(theme.primary.opacity(0.12)))
                }
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !canView {
            Text(strings.t(.accountsDetailNoLedger))
                .foregroundStyle(theme.secondaryLabel)
        } else if model.isLedgerLoading {
            VStack(spacing: 8) {
                ForEach(0..<5, id: \.self) { _ in
                    SkeletonBar(width: nil, height: 28)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(strings.t(.commonLoading))
        } else if let error = model.ledgerError {
            Text(APIErrorMessage.text(error, strings: strings))
                .foregroundStyle(theme.destructive)
        } else if model.visibleLedger.isEmpty {
            VisionEmptyState(
                symbol: "list.bullet.rectangle.portrait", title: strings.t(.accountsDetailNoTransactions),
                compact: true
            ) {
                EmptyView()
            }
        } else {
            table
            if model.ledgerHasMore {
                HStack {
                    Spacer()
                    Button(strings.t(.accountsDetailLoadMore)) {
                        Task { await model.loadMoreLedger() }
                    }
                    .buttonStyle(.visionOutline)
                    .disabled(model.isFetchingMoreLedger)
                    Spacer()
                }
            }
        }
    }

    private var table: some View {
        HorizontalOverflowScroll {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text(strings.t(.txPageColDate))
                    Text(strings.t(.txPageFieldDescription))
                    Text(strings.t(.txPageColCategory))
                    Text(strings.t(.txPageColAmount))
                        .gridColumnAlignment(.trailing)
                    Text(strings.t(.txPageFieldBalance))
                        .gridColumnAlignment(.trailing)
                }
                .font(.visionFootnote.weight(.medium))
                .foregroundStyle(theme.secondaryLabel)
                ForEach(model.visibleLedger) { row in
                    Divider()
                    GridRow {
                        Text(VisionFormat.appDate(row.date, format: settings.dateFormat))
                            .monospacedDigit()
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.title ?? strings.t(.accountsDetailUnlabelled))
                                .lineLimit(1)
                            if let memo = row.subtitle {
                                Text(memo)
                                    .font(.visionFootnote)
                                    .foregroundStyle(theme.secondaryLabel)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(row.categoryName.map(CategoryPathText.display) ?? "—")
                            .foregroundStyle(theme.secondaryLabel)
                            .lineLimit(1)
                        // The same micro-typography as the balance beside it (smaller symbol and cents).
                        MoneyText.styled(
                            MoneyText.text(row.amount, currency: row.currency, settings: settings, signed: true),
                            decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first,
                            color: MoneyTone(VisionFormat.displayValue(row.amount, fractionDigits: settings.showDecimalPlaces))
                                .color(theme, neutral: theme.secondaryLabel)
                        )
                        .monospacedDigit()
                        .lineLimit(1)
                        if let balance = row.runningBalance {
                            MoneyText(amount: balance, currency: row.currency, settings: settings, signed: false, colored: false)
                                .foregroundStyle(theme.secondaryLabel)
                        } else {
                            Text(verbatim: "—")
                                .foregroundStyle(theme.secondaryLabel)
                        }
                    }
                }
            }
        }
        .opacity(model.isFetchingMoreLedger ? 0.6 : 1)
    }
}

/// The balance sparkline (`Sparkline`): green rising, red falling, blue flat.
struct AccountSparkline: View {
    let points: [Decimal]
    let trend: AccountTrend
    @Environment(\.visionTheme) private var theme

    private var color: Color {
        switch trend {
        case .up: return theme.gain
        case .down: return theme.loss
        case .flat: return theme.secondaryLabel
        }
    }

    /// `Sparkline`'s coordinates: the value range padded by 10 % (1 when flat) mapped onto
    /// `height - 2 ... 2`, spread evenly over the width.
    private func plotted(_ size: CGSize) -> [CGPoint] {
        let values = points.map { NSDecimalNumber(decimal: $0).doubleValue }
        let low = values.min() ?? 0
        let high = values.max() ?? 0
        let pad = high != low ? (high - low) * 0.1 : 1
        let bottom = low - pad
        let span = (high + pad) - bottom
        return values.enumerated().map { index, value in
            let x = values.count > 1 ? size.width * CGFloat(index) / CGFloat(values.count - 1) : 0
            let ratio = span > 0 ? (value - bottom) / span : 0.5
            return CGPoint(x: x, y: (size.height - 2) - CGFloat(ratio) * (size.height - 4))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let plot = plotted(proxy.size)
            ZStack {
                // `fillArea`: the series colour at 15 % under the smoothed line.
                ChartCurve.area(plot, baseline: proxy.size.height).fill(color.opacity(0.15))
                ChartCurve.line(plot)
                    .stroke(color, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
