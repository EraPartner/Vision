import SwiftUI
import VisionNativeCore

/// Associations are recorded execution or account IDs. A matching name alone
/// never establishes that a transaction paid a particular bill.
struct LinkedPlannedPayments: View {
    let shell: NativeShellModel
    let association: PlannedAssociation
    @State private var expanded = false
    @State private var payments: [PlannedPayment]?
    @State private var failed = false
    @State private var retry = 0

    init(shell: NativeShellModel, transactionID: TransactionID) {
        self.shell = shell
        self.association = .transaction(transactionID)
    }

    init(shell: NativeShellModel, accountID: AccountID) {
        self.shell = shell
        self.association = .account(accountID)
    }

    private var strings: any Localizing { shell.strings }

    var body: some View {
        DisclosureGroup(strings.t(.inspectionLinkedPayments), isExpanded: $expanded) {
            if expanded {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if let payments {
                        if payments.isEmpty { Text(strings.t(.inspectionNoLinkedPayments)) }
                        ForEach(payments) { payment in
                            Divider()
                            Text(payment.name).font(.visionCallout.weight(.medium))
                            MoneyText(amount: payment.amount, currency: payment.currency, settings: shell.settings)
                            Text(payment.recurrenceText(strings))
                            if !payment.isActive { Text(strings.t(.plannedPageStatusPaused)) }
                            if !payment.isExecuted || payment.isRecurring {
                                Text(strings.t(.plannedPageLinkDueOn, ["date": day(payment.dueDate)]))
                            }
                            ForEach(payment.executions, id: \.id) { execution in
                                executionLink(execution.executedTransactionId, date: execution.executionDate.description)
                            }
                            if payment.executions.isEmpty, let id = payment.executedTransactionId {
                                executionLink(id, date: payment.lastExecutedDate)
                            }
                        }
                    } else if failed {
                        Text(strings.t(.plannedPageHistoryLoadFailed))
                        Button(strings.t(.commonRetry)) { retry += 1 }
                    } else { ProgressView(strings.t(.plannedPageHistoryLoading)) }
                }
                .padding(.top, 6)
                .font(.visionFootnote)
                .task(id: retry) {
                    failed = false
                    do {
                        let rows = try await shell.planned.associatedPayments(
                            association, currency: LedgerCurrency.display(shell.settings))
                        if !Task.isCancelled { payments = rows }
                    } catch {
                        if !Task.isCancelled { failed = true }
                    }
                }
            }
        }
        .onChange(of: association) {
            expanded = false
            payments = nil
            failed = false
        }
    }

    private func day(_ date: String) -> String {
        VisionFormat.appDate(date, format: shell.settings.dateFormat)
    }

    @ViewBuilder private func executionLink(_ id: TransactionID, date: String?) -> some View {
        let label = (date.map { strings.t(.plannedPageLinkRecordedOn, ["date": day($0)]) }
            ?? strings.t(.plannedPageHistoryColTransaction)) + " · #\(id.rawValue)"
        if association == .transaction(id) {
            Text(label).fontWeight(.medium)
        } else {
            Button(label) {
                shell.navigate(to: .transactions(.init(selection: id)))
            }.buttonStyle(.visionLink)
        }
    }
}
