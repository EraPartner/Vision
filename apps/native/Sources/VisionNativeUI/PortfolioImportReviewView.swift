public import SwiftUI
public import VisionNativeCore

/// Server-staged rows stay immutable: this review maps complete instrument groups.
public struct PortfolioImportReviewView: View, Sendable {
    let model: PortfolioImportReviewModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    public init(model: PortfolioImportReviewModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                VisionPageHeader(
                    title: strings.t(.portfolioImportReviewTitle),
                    subtitle: strings.t(.portfolioImportReviewSubtitle),
                    symbol: VisionPageSymbol.of("/portfolio/import", fallback: "briefcase")
                ) {
                    if model.preview != nil {
                        VisionBadge(
                            text: strings.t(.portfolioImportReviewMatched, ["n": String(model.matchedCount)]))
                        if model.unresolvedCount > 0 {
                            Text(strings.t(.portfolioImportReviewUnresolved, ["n": String(model.unresolvedCount)]))
                                .font(.visionCaption).foregroundStyle(theme.warning)
                        }
                    }
                }
                if model.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(60)
                } else if let error = model.error {
                    AdminCard {
                        Text(strings.t(.importPageFailed)).font(.headline)
                        Text(verbatim: strings.authored(error)).foregroundStyle(theme.destructive).textSelection(.enabled)
                        Button(strings.t(.commonRetry)) {
                            EventTask.start {
                                if let id = model.batchId {
                                    await model.load(batchId: id, force: true)
                                } else {
                                    await load()
                                }
                            }
                        }.buttonStyle(.visionOutline)
                    }
                } else if let preview = model.preview {
                    let accountID = model.selectedRepairBrokerId ?? preview.accountId
                    let institutions = model.accounts.filter { $0.id == accountID }.compactMap(\.institution)
                    AdminCard {
                        Text(routing).foregroundStyle(routingUnavailable ? theme.warning : theme.secondaryLabel)
                        ImportReviewFacts(
                            shell: shell, dates: model.groups.flatMap(\.rows).map(\.txDate),
                            institutions: institutions, duplicates: nil, needsReview: model.unresolvedCount)
                    }
                    ForEach(model.groups) { group in
                        PortfolioImportPreviewGroupView(group: group, model: model, shell: shell)
                    }
                    footer
                }
                if let notice = model.notice, notice != "portfolioImport.toast.importSuccess" {
                    Text(strings.t(notice)).foregroundStyle(theme.success).accessibilityAddTraits(.updatesFrequently)
                }
            }.visionPageContent(maxWidth: 1000)
        }.task(id: DestinationURL.path(of: shell.destination)) { await load() }
    }
    private func load() async {
        guard case .native(.portfolioImportReview(let batchId)) = shell.detail else { return }
        if let id = NativeNavigationIdentifier(batchId.rawValue).positiveInteger(upTo: 9_007_199_254_740_991) {
            await model.load(batchId: PortfolioImportBatchNumericID(id))
        } else {
            await model.load(rawBatchId: batchId.rawValue)
        }
    }
    private var routingUnavailable: Bool {
        model.requiresAccountRepair && !model.brokerAccounts.contains { $0.id == model.selectedRepairBrokerId }
    }
    private var routing: String {
        if routingUnavailable { return strings.t(.portfolioImportReviewRoutingUnavailable) }
        let isOne = model.tradeCount == 1
        if let broker = model.routingAccountName {
            return strings.t(
                isOne ? .portfolioImportReviewRoutingBrokerOne : .portfolioImportReviewRoutingBroker, ["count": String(model.tradeCount), "broker": broker])
        }
        return strings.t(
            isOne ? .portfolioImportReviewRoutingUnassignedOne : .portfolioImportReviewRoutingUnassigned,
            ["count": String(model.tradeCount)])
    }
    private var repairOptions: [VisionSelectOption<AccountID?>] {
        [VisionSelectOption<AccountID?>(value: nil, title: strings.t(.addPortTxnBrokerUnassigned))]
            + model.brokerAccounts.map { VisionSelectOption<AccountID?>(value: $0.id, title: $0.displayName ?? $0.name) }
    }
    private var footer: some View {
        AdminCard {
            HStack(alignment: .bottom) {
                if model.requiresAccountRepair {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(strings.t(.portfolioImportReviewCashAccount)).font(.visionCallout.weight(.medium))
                        VisionSelect(
                            selection: Binding(
                                get: { model.selectedRepairBrokerId }, set: { model.selectedRepairBrokerId = $0 }),
                            options: repairOptions, accessibilityLabel: strings.t(.portfolioImportReviewCashAccount),
                            expands: true
                        ).frame(maxWidth: 360).disabled(model.isBusy)
                    }
                }
                Spacer()
                Button(strings.t(.commonCancel)) { shell.navigate(to: .portfolio(period: .all, fxNeutral: false)) }.buttonStyle(.visionOutline)
                Button {
                    EventTask.start {
                        if await model.commit() {
                            shell.replace(with: .portfolio(period: .all, fxNeutral: false))
                        }
                    }
                } label: {
                    if model.isBusy { ProgressView().controlSize(.small) }
                    Text(strings.t(.portfolioImportReviewCommit))
                }.buttonStyle(.visionPrimary).disabled(!model.canCommit)
            }
        }
    }
}

private struct PortfolioImportPreviewGroupView: View {
    let group: PortfolioImportPreviewGroup
    let model: PortfolioImportReviewModel
    let shell: NativeShellModel
    @State private var choosing = false
    @State private var search = ""
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var unresolved: Bool { !group.isCash && group.investmentId == nil }
    private var title: String {
        if group.isCash { return strings.t(.portfolioImportReviewCashMovements) }
        if let name = group.investmentName {
            return group.investmentSymbol.map { "\(name) (\($0))" } ?? name
        }
        return group.rawSymbol ?? group.rawName ?? strings.t(.portfolioImportReviewUnknownInstrument)
    }
    private var holdings: [PortfolioInvestment] {
        model.investments.filter {
            $0.isActive
                && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
                    || ($0.symbol?.localizedCaseInsensitiveContains(search) ?? false))
        }
    }
    var body: some View {
        AdminCard {
            HStack {
                if unresolved {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.warning)
                        .accessibilityLabel(strings.t(.portfolioImportReviewUnresolved, ["n": String(group.rowCount)]))
                }
                Text(verbatim: title).font(.headline)
                Spacer()
                Text(verbatim: String(group.rowCount)).font(.visionCaption).monospacedDigit()
            }
            if !group.resolvableRowIds.isEmpty {
                HStack {
                    Text(strings.t(.portfolioImportReviewHolding)).font(.subheadline.weight(.medium))
                    Button {
                        search = ""
                        choosing = true
                    } label: {
                        Text(group.investmentName ?? strings.t(.comboboxInvestmentPlaceholder))
                        Image(systemName: "chevron.up.chevron.down")
                    }.buttonStyle(.visionOutline).popover(isPresented: $choosing) {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField(strings.t(.comboboxInvestmentSearch), text: $search).textFieldStyle(.vision)
                            if holdings.isEmpty {
                                Text(strings.t(.comboboxInvestmentEmpty)).foregroundStyle(theme.secondaryLabel)
                            }
                            ScrollView {
                                LazyVStack(alignment: .leading, spacing: 8) {
                                    ForEach(holdings) { investment in
                                        Button {
                                            choosing = false
                                            EventTask.start { await model.override(group: group, investmentId: investment.id) }
                                        } label: {
                                            HStack {
                                                Text(
                                                    verbatim: investment.symbol.map { "\(investment.name) (\($0))" }
                                                        ?? investment.name)
                                                Spacer()
                                                if investment.id == group.investmentId {
                                                    Image(systemName: "checkmark")
                                                }
                                            }.frame(maxWidth: .infinity, alignment: .leading)
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }.frame(maxHeight: 300)
                        }.padding(12).frame(width: 360)
                    }
                    if unresolved {
                        Button(strings.t(.portfolioImportReviewCreateNew), systemImage: "plus.circle") {
                            EventTask.start { await model.createNew(group: group) }
                        }.buttonStyle(.visionOutline)
                    }
                    if model.busyGroup == group.id { ProgressView().controlSize(.small) }
                }.disabled(model.isBusy || model.isLoading)
            }
            // Lazy rows retain the web's unformatted server decimal strings and window scrolling.
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(group.rows) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(verbatim: row.txDate ?? "").foregroundStyle(theme.secondaryLabel)
                        VisionBadge(text: row.type.map { strings.t(.portfolioTxnType, of: $0.rawValue) } ?? row.typeRaw ?? "", tone: .outline, small: true)
                        if let units = row.units { 
                            Text(verbatim: "\(units) @ \(row.pricePerUnit.map { BalancePrivacy.amount($0) } ?? "—")")
                        }
                        if let amount = row.amount {
                            Text(verbatim: "\(BalancePrivacy.amount(amount)) \(row.currency ?? "")")
                                .foregroundStyle(theme.secondaryLabel)
                        }
                        // lint:allow string-literal-compare the staged row's status, as the import writes it
                        if row.status == "error", let error = row.errorMessage {
                            Text(verbatim: error).foregroundStyle(theme.destructive)
                        }
                    }.font(.visionCaption).monospacedDigit().padding(.vertical, 8).textSelection(.enabled)
                    Divider()
                }
            }
        }
    }
}
