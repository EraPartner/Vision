import SwiftUI
import VisionNativeCore

struct PortfolioProviderFields: View {
    let model: PortfolioEditingModel
    let shell: NativeShellModel
    private var strings: any Localizing { shell.strings }
    @Environment(\.visionTheme) private var theme
    private var draft: PortfolioProviderDraft { model.investmentDraft?.provider ?? .init() }
    private func text(_ path: WritableKeyPath<PortfolioProviderDraft, String>) -> Binding<String> {
        Binding(
            get: { draft[keyPath: path] },
            set: {
                model.investmentDraft?.provider[keyPath: path] = $0
                model.clearIssue()
            })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(strings.t(.addInvLabelPriceProvider)).font(.visionCallout)
                VisionSelect(
                    selection: Binding(get: { draft.provider }, set: { model.investmentDraft?.provider.select($0) }),
                    options: model.providers.map { provider in
                        VisionSelectOption(
                            value: provider.key,
                            title: provider.key == .manual ? strings.t(.addInvProviderManual) : strings.authored(provider.name))
                    }, accessibilityLabel: strings.t(.addInvLabelPriceProvider), expands: true)
            }
            // The hint describes the symbol, so it sits under the symbol field; without one
            // (manual, custom) it stays under the source picker.
            if draft.provider != .manual && draft.provider != .custom {
                VStack(alignment: .leading, spacing: 5) {
                    input("addInv.label.providerId", \.id)
                    providerHint
                }
            } else {
                providerHint
            }
            if draft.provider == .custom {
                input("addInv.label.latestJsonEndpoint", \.latestUrl)
                input("addInv.label.latestJsonPath", \.latestPath)
                input("addInv.label.historyJsonEndpoint", \.historyUrl)
                input("addInv.label.historyArrayPath", \.historyPath)
                input("addInv.label.historyTimestampPath", \.historyTimestampPath)
                input("addInv.label.historyPricePath", \.historyPricePath)
            }
        }
    }
    @ViewBuilder private var providerHint: some View {
        if let selected = model.providers.first(where: { $0.key == draft.provider }) {
            let known = [.manual, .binance, .yahoo, .custom, .kinesis].contains(selected.key)
            Text(known ? strings.t(.addInvProviderHint, of: selected.key.rawValue) : selected.description)
                .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func input(_ key: String, _ path: WritableKeyPath<PortfolioProviderDraft, String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(strings.t(key)).font(.visionCallout)
            TextField("", text: text(path)).textFieldStyle(.vision).font(.system(size: 14, design: .monospaced))
                .accessibilityLabel(strings.t(key))
        }
    }
}

struct PortfolioBrokerField: View {
    let model: PortfolioEditingModel
    let shell: NativeShellModel
    let selected: AccountID?
    let wasChosen: Bool
    let onChoose: (AccountID?) -> Void
    var compact = false
    var initialPurchase = false
    @State private var expanded = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var effective: AccountID? { wasChosen ? selected : model.defaultBrokerId }
    private var label: String {
        model.brokers.first { $0.id == effective }.map(AccountKinds.label)
            ?? strings.t(.addPortTxnBrokerUnassigned)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if compact && !expanded {
                HStack {
                    Image(systemName: "arrow.right").accessibilityHidden(true)
                    Text(label)
                    Text("·").accessibilityHidden(true)
                    Button(strings.t(.addPortTxnBrokerChange)) { expanded = true }.buttonStyle(.visionLink)
                }.font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            } else {
                Label(strings.t(initialPurchase ? .portfolioPurchaseAccount : .addPortTxnBroker), systemImage: "building.columns")
                    .font(.visionCallout.weight(.medium))
                VisionSelect(
                    selection: Binding(get: { effective }, set: { onChoose($0) }),
                    options: [VisionSelectOption<AccountID?>(value: nil, title: strings.t(.addPortTxnBrokerUnassigned))]
                        + model.brokers.map {
                            VisionSelectOption<AccountID?>(value: $0.id, title: AccountKinds.label($0))
                        },
                    accessibilityLabel: strings.t(initialPurchase ? .portfolioPurchaseAccount : .addPortTxnBroker), expands: true
                ).disabled(model.brokersLoading)
                if model.brokersLoading || (!wasChosen && model.brokerHistoryLoading) {
                    ProgressView(strings.t(.commonLoading)).controlSize(.small)
                } else if let broker = model.brokers.first(where: { $0.id == effective }) {
                    Text(verbatim: [broker.institution, broker.currency.rawValue].compactMap { $0 }.joined(separator: " · "))
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    if initialPurchase && !wasChosen {
                        Label(strings.t(.portfolioSuggestedAccount), systemImage: "info.circle")
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if let error = model.brokersError ?? model.brokerHistoryError {
                HStack {
                    Text(error).font(.visionFootnote).foregroundStyle(theme.destructive)
                    Button(strings.t(.commonRetry)) { EventTask.start { await model.loadOptions() } }
                }
            }
        }
    }
}
