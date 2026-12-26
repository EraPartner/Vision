import SwiftUI
import VisionNativeCore

/// One read-only presentation for financial records and the totals they feed.
/// Only open the additional source reads while the user is inspecting the total.
struct FinancialInspector: View {
    enum Source {
        case home(HomeModel)
        case account(OpenAPI.Account)
        case transaction(TransactionRow, String)
        case payment(PlannedPayment)
        case holding(PortfolioHolding, PortfolioModel)
        case worth(NetWorthModel)
        case schedule(PlannedPaymentsModel, monthly: Bool)
    }

    let shell: NativeShellModel
    let source: Source
    @State private var open = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }

    private var context: String {
        switch source {
        case .account(let account): account.displayName ?? account.name
        case .holding(let holding, _): holding.name
        case .payment(let payment): payment.name
        case .transaction(_, let name): name
        case .home: strings.t(.navPlannedPayments)
        case .worth: strings.t(.networthTitle)
        case .schedule(_, let monthly): strings.t(monthly ? .plannedPageEstMonthly : .inspectionWindow)
        }
    }

    var body: some View {
        Button {
            open = true
        } label: {
            Image(systemName: "info.circle").frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.secondaryLabel)
        .help(strings.t(.inspectionSources))
        .accessibilityLabel(strings.t(.inspectionSources) + ", " + context)
        .popover(isPresented: $open) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(strings.t(.inspectionSources)).font(.visionTitle3)
                    Spacer()
                    VisionDialogCloseButton(label: strings.t(.commonClose)) { open = false }
                }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        content
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(minHeight: 210, idealHeight: 340, maxHeight: 420)
            }
            .padding(16).frame(width: 394)
            .foregroundStyle(theme.foreground)
            .background(theme.card)
            .onExitCommand { open = false }
        }
    }

    private func link(_ title: String, _ destination: Destination) -> some View {
        Button {
            open = false
            if case .holding(_, let model) = source { model.closeDetail() }
            shell.navigate(to: destination)
        } label: {
            HStack {
                Text(title).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.visionCaption).accessibilityHidden(true)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(theme.primary)
    }

    private func accountLink(_ id: AccountID, name: String? = nil) -> some View {
        link(name ?? strings.t(.inspectionAccount) + " #\(id.rawValue)", .accountDetail(id, since: nil))
    }

    private func note(_ key: NativeTextKey) -> some View {
        Text(strings.t(key)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func amount(_ label: String, _ value: Decimal?, _ code: CurrencyCode) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label).fixedSize()
                Spacer()
                number(value, code).fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                number(value, code)
            }
        }
    }

    @ViewBuilder private func number(_ value: Decimal?, _ code: CurrencyCode) -> some View {
        if let value {
            Text(VisionFormat.currency(value, code: code, locale: shell.settings.numberFormat.locale,
                fractionDigits: max(2, shell.settings.showDecimalPlaces)))
                .monospacedDigit().textSelection(.enabled)
        } else { note(.inspectionMissing) }
    }

    private func day(_ date: String) -> String {
        VisionFormat.appDate(date, format: shell.settings.dateFormat)
    }

    @ViewBuilder private var content: some View {
        switch source {
        case .home(let model):
            if let calculation = model.plannedCalculation {
                let totals = calculation.totals
                let period = totals.restOfMonth
                Text(day(totals.today.description) + " – " + day(totals.monthEnd.description)).font(.headline)
                amount(strings.t(.homePlannedIn), period.incoming, totals.currency)
                amount(strings.t(.homePlannedOut), period.outgoing, totals.currency)
                note(.inspectionEstimate)
                if let lines = calculation.restOfMonth {
                    if lines.contains(where: { $0.amount == nil }) { note(.inspectionIncomplete) }
                    else { difference(lines.compactMap(\.amount), total: period.incoming + period.outgoing, code: totals.currency) }
                    ForEach(lines) { line in
                        Divider()
                        amount(line.label ?? "#\(line.id.rawValue)", line.amount, totals.currency)
                        if line.amount == nil { note(.inspectionNoRate) }
                        Text(line.dates.map(day).joined(separator: " · ")).font(.visionCaption)
                    }
                    exclusions(calculation.records, included: Set(lines.map(\.id)))
                }
                link(strings.t(.navPlannedPayments), .plannedPayments(showAll: false,
                    focus: .init(direction: nil, from: totals.today, through: totals.monthEnd)))
            }
        case .account(let account):
            Text(AccountKinds.label(account)).font(.headline)
            if AccountKinds.isHoldingsOnly(account) { note(.accountsTrackedInPortfolio) }
            else {
                amount(strings.t(.accountsDetailBalance), account.computedBalance, account.currency)
                if account.balanceIncomplete == true { note(.inspectionPartial) }
                note(.accountsBalanceTooltip)
            }
            if !AccountKinds.countsInNetWorth(account) { note(.inspectionExcludedCash) }
            if let readings = account.statementBalances, !readings.isEmpty {
                Text(strings.t(.inspectionStatement)).font(.headline)
                ForEach(readings, id: \.currency) { item in
                    amount(day(item.balanceDate.description), item.balance, item.currency)
                }
            }
            Divider()
            if AccountKinds.canViewTransactions(account) {
                link(strings.t(.navTransactions), .transactions(.init(filters: AccountsHub.transactionsFilters(account))))
            }
            LinkedPlannedPayments(shell: shell, accountID: account.id)
            if AccountKinds.isPortfolio(account) { portfolioLink }
            worthLink
        case .transaction(let row, let name):
            Text(name).font(.headline)
            amount(day(String(row.date.prefix(10))), row.amount, row.displayCurrency)
            if let balance = row.balance { amount(strings.t(.inspectionPosted), balance, row.displayCurrency) }
            if !row.isActive { note(.inspectionExcluded) }
            note(.inspectionRule)
            Divider()
            if let id = row.accountId { accountLink(id, name: row.bank) }
            if let peer = row.transferPeerId {
                link(strings.t(.inspectionPeer), TransactionsModel.destination(peer))
            }
            LinkedPlannedPayments(shell: shell, transactionID: row.id)
            worthLink
        case .payment(let payment):
            Text(payment.name).font(.headline)
            amount(day(payment.dueDate), payment.amount, payment.currency)
            if !payment.isActive || payment.isExecuted { note(.inspectionExcluded) }
            note(.inspectionScope)
            Divider()
            if let id = payment.wire.accountId { accountLink(id, name: payment.wire.bankAccount) }
            if let id = payment.executedTransactionId {
                link(strings.t(.inspectionExecution), TransactionsModel.destination(id, label: payment.name))
            } else if let id = payment.wire.accountId {
                link(strings.t(.navTransactions), .transactions(.init(filters: Self.filters(id))))
            }
            worthLink
        case .holding(let holding, let model):
            Text(holding.name).font(.headline)
            amount(strings.t(.invDetailCurrentValue), holding.valuationUnavailable ? nil : holding.currentValue, holding.currency)
            if !holding.isActive { note(.portfolioArchivedExcluded) }
            if let date = holding.priceUpdatedAt { LabeledContent(strings.t(.inspectionValuation), value: date) }
            note(.inspectionPortfolioRule)
            ForEach(Array(holding.byAccount.enumerated()), id: \.offset) { _, portion in
                Divider()
                if let id = portion.accountId {
                    accountLink(id, name: model.accounts.first(where: { $0.id == id }).map(AccountKinds.label))
                } else { Text(strings.t(.networthByAccountUnassigned)) }
                amount(strings.t(.invDetailCurrentValue), holding.valuationUnavailable ? nil : portion.currentValue, holding.currency)
            }
            if !holding.valuationUnavailable, !holding.byAccount.isEmpty {
                difference(holding.byAccount.map(\.currentValue), total: holding.currentValue, code: holding.currency)
            }
            worthLink
        case .worth(let model):
            if let data = model.data { worth(model, data) }
        case .schedule(let model, let monthly):
            if let calculation = model.calculation { schedule(calculation, model.payments, monthly) }
        }
    }

    static func filters(_ id: AccountID) -> TransactionFilters {
        var filters = TransactionFilters()
        filters.accountId = id
        return filters
    }

    private var portfolioLink: some View {
        link(strings.t(.navPortfolio), .portfolio(period: .all, fxNeutral: false))
    }
    private var worthLink: some View { link(strings.t(.networthTitle), .netWorth(period: .year)) }

    private func difference(_ parts: [Decimal], total: Decimal, code: CurrencyCode) -> some View {
        amount(strings.t(.inspectionDelta), NetWorthAccountRow.cents(parts.reduce(0, +) - total), code)
    }

    @ViewBuilder private func schedule(_ calculation: PlannedCalculation, _ payments: [PlannedPayment], _ monthly: Bool) -> some View {
        let totals = calculation.totals
        let code = totals.currency
        let total = monthly ? totals.monthlyEquivalent.total : totals.nextDaysTotal.net
        amount(strings.t(monthly ? .plannedPageEstMonthly : .inspectionWindow), total, code)
        Text(monthly ? day(totals.today.description)
            : day(totals.nextDaysTotal.from.description) + " – " + day(totals.nextDaysTotal.to.description))
        note(monthly ? .inspectionMonthly : .inspectionEstimate)
        if let lines = monthly ? calculation.monthly : calculation.window {
            let names = Dictionary(payments.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let ids = Set(lines.map(\.id))
            if lines.contains(where: { $0.amount == nil }) { note(.inspectionIncomplete) }
            else { difference(lines.compactMap(\.amount), total: total, code: code) }
            ForEach(lines) { line in
                Divider()
                let label = line.label ?? names[line.id] ?? "\(strings.t(.inspectionPayment)) #\(line.id.rawValue)"
                if let value = line.amount { amount(label, value, code) }
                else { Text(label); note(.inspectionNoRate) }
                if !line.dates.isEmpty { Text(line.dates.map(day).joined(separator: " · ")).font(.visionCaption) }
            }
            exclusions(calculation.records, included: ids)
        } else { note(.inspectionMissing) }
    }

    @ViewBuilder private func exclusions(_ records: [PlannedCalculation.Record], included: Set<PlannedTransactionID>) -> some View {
        let outside = records.filter { !included.contains($0.id) }
        if !outside.isEmpty {
            DisclosureGroup(strings.t(.inspectionOutside)) {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(outside) { record in
                        HStack {
                            Text(record.label ?? "#\(record.id.rawValue)")
                            Spacer()
                            if record.isExecuted { note(.plannedPageStatusPaid) }
                            else if !record.isActive { note(.plannedPageStatusPaused) }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func worth(_ model: NetWorthModel, _ data: OpenAPI.NetWorthResponse) -> some View {
        let code = data.current.currency
        amount(strings.t(.networthTitle), data.current.netWorth, code)
        amount(strings.t(.networthLiquid), data.current.liquid, code)
        amount(strings.t(.networthInvestments), data.current.investments, code)
        amount(strings.t(.networthLiabilities), data.current.liabilities, code)
        note(.inspectionNetRule)
        if !data.unconvertedCurrencies.isEmpty {
            LabeledContent(strings.t(.inspectionNoRate), value: data.unconvertedCurrencies.map(\.rawValue).joined(separator: ", "))
        }
        if let rows = model.accountRows, let total = model.accountsTotal {
            Text(strings.t(.inspectionReconcile)).font(.headline)
            Text(NetWorthAccountRow.comparison(difference: total - data.current.netWorth,
                currency: code, settings: shell.settings, strings: strings))
            ForEach(rows) { row in
                Divider()
                if let id = row.accountId { accountLink(id, name: row.label) }
                else { Text(strings.t(.networthByAccountUnassigned)) }
                amount(strings.t(.networthByAccountCash), row.cash, code)
                amount(strings.t(.networthByAccountHoldings), row.holdings, code)
            }
        } else { note(.networthByAccountUnavailable) }
        Divider()
        note(.inspectionContext)
        InspectionRecords(model: model, shell: shell, code: code)
        portfolioLink
        link(strings.t(.navAccounts), .accounts)
    }
}

private struct InspectionRecords: View {
    let model: NetWorthModel
    let shell: NativeShellModel
    let code: CurrencyCode
    @State private var records: NetWorthModel.Records?
    @State private var finished = false
    private var strings: any Localizing { shell.strings }

    var body: some View {
        Group {
            if let records {
                let excluded = records.accounts.filter { !AccountKinds.countsInNetWorth($0) || AccountKinds.isHoldingsOnly($0) }
                if !excluded.isEmpty {
                    DisclosureGroup(strings.t(.inspectionExcludedCash)) {
                        ForEach(excluded, id: \.id) { account in
                            Text(AccountKinds.label(account)).frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                if let summary = records.portfolio, summary.currency == code {
                    LabeledContent(strings.t(.inspectionAsOf), value: summary.computedAt).font(.visionFootnote)
                    ForEach([true, false], id: \.self) { active in
                        let holdings = summary.summaries.filter { $0.isActive == active }
                        if !holdings.isEmpty {
                            DisclosureGroup(strings.t(active ? .networthInvestments : .portfolioArchivedExcluded)) {
                                ForEach(holdings) { holding in
                                    VStack(alignment: .leading) {
                                        Text(holding.name)
                                        if !holding.valuationUnavailable {
                                            MoneyText(amount: holding.currentValue, currency: holding.currency, settings: shell.settings,
                                                signed: false, colored: false)
                                        } else { Text(strings.t(.inspectionMissing)) }
                                        Text(holding.priceUpdatedAt ?? strings.t(.inspectionMissing)).font(.visionCaption)
                                    }.frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                } else { Text(strings.t(.inspectionMissing)) }
            } else if finished { Text(strings.t(.inspectionMissing)) }
            else { ProgressView() }
        }
        .task(id: code) {
            records = nil
            finished = false
            let result = await model.inspectionRecords(currency: code)
            guard !Task.isCancelled else { return }
            records = result
            finished = true
        }
    }
}
