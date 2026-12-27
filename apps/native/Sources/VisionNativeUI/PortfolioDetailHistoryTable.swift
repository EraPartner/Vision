import SwiftUI
import VisionNativeCore

/// Lazy rows keep large imported histories usable. Edits require the complete history.
struct PortfolioDetailHistoryTable: View {
    let model: PortfolioModel
    let editing: PortfolioEditingModel
    let holding: PortfolioHolding
    let shell: NativeShellModel
    let lotsOnly: Bool
    @State private var query = LocalTableQuery()
    @State private var showOpenLots = false
    @State private var lots: [PortfolioOpenLot]?
    @State private var loadingLots = true
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var history: [PortfolioTransaction] {
        guard lotsOnly else { return model.transactions }
        return model.transactions.filter {
            $0.investmentId == holding.id && PortfolioAssetKinds.lotTransactionTypes.contains($0.type)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.historyLoading { ProgressView().frame(maxWidth: .infinity).padding(16) }
            if let error = model.historyError {
                Text(error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { EventTask.start { await model.openDetail(id: holding.id) } }
                    .buttonStyle(.visionOutline)
            }
            let source = history
            if lotsOnly {
                if model.historyComplete {
                    DisclosureGroup(strings.t(.invDetailOpenLots), isExpanded: $showOpenLots) {
                        if showOpenLots {
                            remainingLots.task(id: model.historyVersion) {
                                loadingLots = true
                                let result = try? await model.openLots(for: holding)
                                guard !Task.isCancelled else { return }
                                lots = result
                                loadingLots = false
                            }
                        }
                    }
                }
                Text(strings.t(.invDetailLotHistoryHint)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.historyComplete && source.isEmpty {
                VisionEmptyState(symbol: "list.bullet.rectangle", title: strings.t(.invDetailNoTransactions)) {
                    if !lotsOnly, holding.isActive, let investment = model.investment(id: holding.id) {
                        Button(strings.t(.formAddTransactionTitle)) {
                            editing.bindTransactions(model.transactions)
                            editing.beginAddTransaction(investment: investment, bookingCurrency: holding.currency)
                        }.buttonStyle(.visionPrimary)
                    }
                }.padding(40)
            } else if !lotsOnly || model.historyComplete {
                let keys = lotsOnly ? ["type", "date", "broker", "units", "price", "currency"]
                    : ["type", "date", "note", "amount", "currency"]
                // The web history is a virtualised `max-h-[400px]` scroller: the table's header and
                // search stay put and only the rows scroll, drawn lazily.
                // `VirtualDataTable` is always a `Card` on the web.
                AdminCard(padding: 0) {
                    LocalDataTable(
                        title: "", subtitle: "", columns: lotsOnly ? lotColumns : columns,
                        rows: query.displayed(TableValueDisplay(shell.settings)).apply(source, keys: keys, value: rawValue), totalCount: source.count,
                        query: $query,
                        filterValues: { key in
                            LocalTableQuery.uniqueValues(
                                source, key: key, display: TableValueDisplay(shell.settings), value: rawValue)
                        }, strings: strings, savesWidthsAs: lotsOnly ? "holdingLots" : "holdingHistory"
                    ) {
                        Text(strings.t(.tableNoFilterResults))
                    }
                    .bodyMaxHeight(400)
                    .selectableRows(value: rawValue)
                }
            }
        }
    }
    @ViewBuilder private var remainingLots: some View {
        if loadingLots {
            ProgressView().controlSize(.small)
        } else if let lots {
            if lots.isEmpty {
                Text(strings.t(.commonNone))
            } else {
                VStack(alignment: .trailing) {
                    Text(strings.t(.invDetailRemainingUnits)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    ScrollView {
                        LazyVStack {
                            ForEach(Array(lots.enumerated()), id: \.offset) { _, lot in
                                HStack {
                                    Text(VisionFormat.appDate(lot.acquiredDate, format: shell.settings.dateFormat))
                                    if let id = lot.accountId { Text(brokerName(id)) }
                                    Spacer()
                                    Text(recordedValue(lot.units)).monospacedDigit()
                                }.accessibilityElement(children: .combine)
                            }
                        }
                    }.frame(height: min(140, CGFloat(lots.count) * 28))
                }
            }
        } else {
            Text(strings.t(.invDetailLotsUnavailable)).foregroundStyle(theme.secondaryLabel)
        }
    }

    private func broker(_ transaction: PortfolioTransaction) -> String {
        guard let id = transaction.accountId else { return strings.t(.portfolioBrokerFilterUnassigned) }
        return brokerName(id)
    }

    private func brokerName(_ id: AccountID) -> String {
        guard let account = model.accounts.first(where: { $0.id == id }) else { return "#\(id.rawValue)" }
        return account.displayName ?? account.name
    }

    private func recordedValue(_ value: Decimal) -> String {
        value.formatted(Decimal.FormatStyle(locale: shell.settings.numberFormat.locale).precision(.fractionLength(0...20)))
    }

    // Recorded movements are not open tax lots. Never infer a remaining balance or unit price.
    private var lotColumns: [LocalDataColumn<PortfolioTransaction>] {
        [
            typeColumn,
            LocalDataColumn(
                key: "broker", title: strings.t(.addPortTxnBroker), width: 145, minWidth: 105, flexible: true,
                cell: { transaction in Text(broker(transaction)).textSelection(.enabled) }),
            LocalDataColumn(
                key: "units", title: strings.t(.portfolioUnits), width: 135, minWidth: 110, alignment: .trailing,
                cell: { transaction in
                    Text(transaction.units.map(recordedValue) ?? "—")
                        .monospacedDigit().textSelection(.enabled)
                }),
            LocalDataColumn(
                key: "price", title: strings.t(.addPortTxnPricePerUnit), width: 155, minWidth: 130,
                alignment: .trailing,
                cell: { transaction in
                    Text(transaction.pricePerUnit.map {
                        recordedValue($0) + " " + transaction.currency.rawValue
                    } ?? "—").monospacedDigit().textSelection(.enabled)
                }),
        ]
    }

    private var typeColumn: LocalDataColumn<PortfolioTransaction> {
        LocalDataColumn(
            key: "type", title: strings.t(.addPortTxnType), width: 170, minWidth: 130,
            cell: { transaction in
                VStack(alignment: .leading, spacing: 5) {
                    VisionBadge(
                        text: label(transaction.type.rawValue),
                        tone: transaction.type == .fee || transaction.type == .tax ? .muted : .primary)
                    Text(VisionFormat.appDate(transaction.date, format: shell.settings.dateFormat))
                        .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                }
            })
    }

    private var columns: [LocalDataColumn<PortfolioTransaction>] {
        [
            typeColumn,
            LocalDataColumn(
                key: "note", title: strings.t(.invDetailUnitsPriceNotes), width: 260, minWidth: 180, flexible: true,
                cell: { transaction in
                    VStack(alignment: .leading, spacing: 5) {
                        if let units = transaction.units {
                            let price = transaction.pricePerUnit ?? (units != 0 ? transaction.amount / units : 0)
                            Text(
                                strings.t(
                                    "invDetail.unitsAt",
                                    [
                                        "units": holding.formattedUnits(units, locale: shell.settings.numberFormat.locale),
                                        "price": money(price, currency: transaction.currency),
                                    ])
                            ).font(.visionCaption).monospacedDigit()
                        }
                        if let note = transaction.note { Text(note).font(.visionCallout).textSelection(.enabled) }
                        if transaction.incomeRecognitionRole == .includedInUnits {
                            Text(strings.t(.portfolioInKindIncome)).font(.visionCaption).foregroundStyle(
                                theme.secondaryLabel)
                        }
                    }
                }),
            LocalDataColumn(
                key: "amount", title: strings.t(.formAddTransactionAmount), width: 180, minWidth: 150,
                alignment: .trailing,
                cell: { transaction in
                    let debit = [.buy, .fee, .tax].contains(transaction.type)
                    let amount = debit ? -abs(transaction.amount) : abs(transaction.amount)
                    VStack(alignment: .trailing, spacing: 5) {
                        Text(money(amount, currency: transaction.currency, signed: true)).monospacedDigit()
                            .foregroundStyle(
                                transaction.incomeRecognitionRole == .includedInUnits
                                    ? theme.secondaryLabel
                                    : MoneyTone(VisionFormat.displayValue(amount, fractionDigits: shell.settings.showDecimalPlaces))
                                        .color(theme, neutral: theme.foreground))
                        if let fees = transaction.fees, fees > 0 {
                            Text(
                                strings.t(.invDetailFee, ["amount": money(fees, currency: transaction.currency)])
                            ).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                        }
                        if let taxes = transaction.taxes, taxes > 0 {
                            Text(
                                strings.t(.invDetailTax, ["amount": money(taxes, currency: transaction.currency)])
                            ).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                        }
                    }
                }),
            LocalDataColumn(
                key: "actions", title: "", width: 76, minWidth: 76,
                cell: { transaction in
                    HStack {
                        if holding.isActive, let investment = model.investment(id: holding.id) {
                            Button {
                                editing.beginEditTransaction(investment: investment, transaction: transaction)
                            } label: {
                                Image(systemName: "pencil")
                            }.buttonStyle(.vision(.ghost, size: .iconSm))
                                .accessibilityLabel(
                                    strings.t(.ariaEditTransaction) + ": " + label(transaction.type.rawValue) + " · "
                                        + VisionFormat.appDate(transaction.date, format: shell.settings.dateFormat)
                                )
                                .disabled(!model.historyComplete || model.historyLoading)
                            Button(role: .destructive) {
                                editing.confirmDeleteTransaction(transaction: transaction)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.vision(.ghost, size: .iconSm)).accessibilityLabel(
                                strings.t(.ariaDeleteTransaction) + ": " + label(transaction.type.rawValue) + " · "
                                    + VisionFormat.appDate(transaction.date, format: shell.settings.dateFormat)
                            )
                            .disabled(!model.historyComplete || model.historyLoading)
                        }
                    }
                }),
        ]
    }
    private func label(_ type: String) -> String {
        let key = "portfolio.txnType." + type
        let text = strings.t(key)
        return text == key ? type : text
    }
    private func money(_ amount: Decimal, currency: CurrencyCode, signed: Bool = false) -> String {
        MoneyText.text(amount, currency: currency, settings: shell.settings, signed: signed)
    }
    private enum Column: String {
        case type, date, broker, units, price, note, amount, currency
    }

    private func rawValue(_ transaction: PortfolioTransaction, _ key: String) -> TableRawValue {
        switch Column(rawValue: key) {
        case .type: .text(transaction.type.rawValue)
        case .date: .text(transaction.date)
        case .broker: .text(broker(transaction))
        case .units: transaction.units.map(TableRawValue.number) ?? .none
        case .price: transaction.pricePerUnit.map(TableRawValue.number) ?? .none
        case .note: transaction.note.map(TableRawValue.text) ?? .none
        case .amount: .number(transaction.amount)
        case .currency: .text(transaction.currency.rawValue)
        case nil: .none
        }
    }
}
