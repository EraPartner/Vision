import SwiftUI
import VisionNativeCore

struct PortfolioImportStatementView: View {
    let statement: PortfolioImportStatement
    let model: PortfolioImportSessionModel
    let shell: NativeShellModel
    var isLocked = false
    @State private var changingBroker = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var readOnly: Bool { isLocked || model.locked || statement.file == nil || statement.status == .completed }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: statement.name).font(.headline).lineLimit(2)
                    Text(strings.t(sourceKey)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                }
                Spacer()
                Button(strings.t(.portfolioImportSessionRemove), systemImage: "xmark") {
                    model.remove(id: statement.id)
                }
                .buttonStyle(.vision(.ghost, size: .xs)).disabled(isLocked || model.locked)
                .accessibilityLabel(strings.t(.portfolioImportSessionRemoveFile, ["name": statement.name]))
            }
            if statement.detected != nil {
                broker
                if statement.accountId == nil {
                    Text(strings.t(.portfolioImportSessionAccountRequired)).foregroundStyle(theme.destructive)
                }
                // Funding rows carry no asset to scope.
                if statement.detected?.presetKey == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(strings.t(.portfolioImportSessionAssetScope)).font(.visionCallout.weight(.medium))
                        TextField(
                            strings.t(.portfolioImportSessionAssetScope),
                            text: Binding(
                                get: { statement.includedSymbols ?? "" },
                                set: { model.setSymbols(id: statement.id, symbols: $0) }),
                            prompt: Text(strings.t(.portfolioImportSessionAllAssets))
                        )
                        .disabled(readOnly)
                        Text(strings.t(.portfolioImportSessionAssetScopeHelp)).font(.visionCaption).foregroundStyle(
                            theme.secondaryLabel)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(strings.t(.portfolioImportSessionStatementPolicy)).font(.visionCallout.weight(.medium))
                VisionSelect(
                    selection: Binding(
                        get: { statement.adoptPolicy },
                        set: { model.setStatementPolicy(id: statement.id, policy: $0) }),
                    options: policyOptions,
                    accessibilityLabel: strings.t(.portfolioImportSessionPolicyForFile, ["name": statement.name]),
                    expands: true
                ).disabled(isLocked || model.locked || statement.status == .completed)
            }
            if let source = statement.detected?.source, [.nexo, .kinesis].contains(source) {
                VStack(alignment: .leading, spacing: 6) {
                    let label = strings.t(
                        source == .nexo
                            ? "portfolioImport.session.otherCustodyAccount"
                            : "portfolioImport.session.transferDestination")
                    Text(label).font(.visionCallout.weight(.medium))
                    VisionSelect(
                        selection: Binding(
                            get: {
                                source != .nexo
                                    || statement.transferOriginAccountId == statement.transferDestinationAccountId
                                    ? statement.transferDestinationAccountId : nil
                            }, set: { model.setTransferAccount(id: statement.id, accountId: $0) }),
                        options: accountOptions(
                            unassigned: strings.t(
                                source == .nexo
                                    ? "portfolioImport.session.custodyUnassigned"
                                    : "portfolioImport.session.transferUnassigned"),
                            excluding: statement.accountId),
                        accessibilityLabel: label, expands: true
                    ).disabled(readOnly)
                    Text(
                        strings.t(
                            source == .nexo
                                ? "portfolioImport.session.otherCustodyHint" : "portfolioImport.session.transferHint")
                    )
                    .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                }
            }
            if statement.status == .staging {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(strings.t(.portfolioImportSessionStaging))
                }
                if let progress = statement.progress {
                    PortfolioImportProgressView(progress: progress, strings: strings)
                }
            }
            if let batchId = statement.batchId {
                HStack(alignment: .firstTextBaseline) {
                    batchLink(batchId)
                    if let rows = statement.rows {
                        Text(
                            strings.t(
                                "portfolioImport.session.rows",
                                [
                                    "n": String(rows), "skipped": String(statement.skipped ?? 0),
                                    "errors": String(statement.sourceErrors ?? 0),
                                ])
                        ).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                }
            }
            ForEach(statement.previousBatchIds, id: \.self) { batchId in
                HStack {
                    Text(strings.t(.portfolioImportSessionPreviousPending)).font(.visionCaption).foregroundStyle(
                        theme.secondaryLabel)
                    batchLink(batchId)
                }
            }
            if let error = statement.error {
                Text(strings.t(error)).foregroundStyle(theme.destructive).textSelection(.enabled)
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.foreground.opacity(0.03), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card))
    }
    private var sourceKey: String {
        guard let detected = statement.detected else { return "portfolioImport.session.detecting" }
        if detected.presetKey == .ibkrFundingHistory { return "portfolioImport.ibkrFundingParser" }
        switch detected.source {
        case .ibkr: return "portfolioImport.ibkrParser"
        case .kinesis: return "portfolioImport.kinesisParser"
        case .nexo: return "portfolioImport.nexoParser"
        case .nexoPro: return "portfolioImport.nexoProParser"
        case .saxo: return "portfolioImport.saxoParser"
        }
    }
    @ViewBuilder private var broker: some View {
        if !changingBroker, let selected = model.brokerAccounts.first(where: { $0.id == statement.accountId }) {
            HStack {
                Text(strings.t(.addPortTxnBroker)).font(.visionCallout.weight(.medium))
                Text(verbatim: selected.name)
                Button(strings.t(.addPortTxnBrokerChange)) { changingBroker = true }
                    .buttonStyle(.visionLink).disabled(readOnly)
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text(strings.t(.addPortTxnBroker)).font(.visionCallout.weight(.medium))
                VisionSelect(
                    selection: Binding(
                        get: { statement.accountId }, set: { model.setAccount(id: statement.id, accountId: $0) }),
                    options: accountOptions(unassigned: strings.t(.addPortTxnBrokerUnassigned), excluding: nil),
                    accessibilityLabel: strings.t(.addPortTxnBroker), expands: true
                ).disabled(readOnly)
            }
        }
    }
    /// The unassigned choice followed by the broker accounts, without `excluding`.
    private func accountOptions(unassigned: String, excluding: AccountID?) -> [VisionSelectOption<AccountID?>] {
        let accounts = model.brokerAccounts.filter { $0.id != excluding }
        return [VisionSelectOption<AccountID?>(value: nil, title: unassigned)]
            + accounts.map { VisionSelectOption<AccountID?>(value: $0.id, title: $0.displayName ?? $0.name) }
    }
    private var policyOptions: [VisionSelectOption<PortfolioImportReconciliationPolicy?>] {
        [
            VisionSelectOption(value: nil, title: strings.t(.portfolioImportSessionUseSessionPolicy)),
            VisionSelectOption(
                value: PortfolioImportReconciliationPolicy.preserveExisting,
                title: strings.t(.portfolioImportSessionPreserve)),
            VisionSelectOption(
                value: PortfolioImportReconciliationPolicy.preferSource,
                title: strings.t(.portfolioImportSessionSource)),
        ]
    }
    private func batchLink(_ id: PortfolioImportBatchNumericID) -> some View {
        Button(strings.t(.portfolioImportSessionBatch, ["id": String(id.rawValue)])) {
            shell.navigate(to: .portfolioImportReview(PortfolioImportBatchID(String(id.rawValue))))
        }.buttonStyle(.visionLink)
    }
}
