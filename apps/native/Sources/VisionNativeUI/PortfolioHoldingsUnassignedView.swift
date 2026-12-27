import SwiftUI
import VisionNativeCore

/// A reviewed, complete-history batch. Its copied rows stay independent of detail selection.
struct PortfolioHoldingsUnassignedView: View {
    let holding: PortfolioHolding
    let model: PortfolioModel
    let editing: PortfolioEditingModel
    let shell: NativeShellModel
    @State private var history: [PortfolioTransaction]?
    @State private var loading = false
    @State private var loadFailed = false
    @State private var brokerId: AccountID?
    @State private var confirming = false
    @State private var loadRevision = UUID()
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var ids: [PortfolioTransactionID] {
        PortfolioEditingModel.unassignedLotIds(investmentId: holding.id, history: history ?? [])
    }
    private var effectiveBroker: AccountID? {
        brokerId ?? editing.preferredBrokerId(investmentId: holding.id) ?? editing.brokers.first?.id
    }
    var body: some View {
        Group {
            if !holding.fullyAssigned, holding.isActive {
                VStack(alignment: .leading, spacing: 8) {
                    if loading {
                        HStack {
                            ProgressView().controlSize(.small)
                            Text(strings.t(.portfolioUnassignedLotsLoading))
                        }
                    } else if loadFailed {
                        Text(strings.t(.portfolioUnassignedLotsLoadFailed)).foregroundStyle(theme.warning)
                        Button(strings.t(.commonRetry)) { EventTask.start { await load() } }
                            .buttonStyle(.visionOutline).controlSize(.small)
                    } else if history == nil {
                        Button(strings.t(.portfolioAssignLotsReviewTitle)) { EventTask.start { await load() } }
                            .buttonStyle(.visionOutline).controlSize(.small)
                    } else if !ids.isEmpty {
                        callout
                        if let error = editing.error { Text(error).foregroundStyle(theme.destructive) }
                        if let error = editing.brokersError ?? editing.brokerHistoryError {
                            Text(error).foregroundStyle(theme.warning)
                            Button(strings.t(.commonRetry)) { EventTask.start { await editing.loadOptions() } }
                                .buttonStyle(.visionOutline).controlSize(.small)
                        }
                    }
                }.font(.visionCaption)
                    .confirmationDialog(
                        strings.t(.portfolioAssignLotsReviewTitle), isPresented: $confirming,
                        titleVisibility: .visible
                    ) {
                        Button(strings.t(.portfolioAssignLotsConfirm)) {
                            guard let history, let broker = effectiveBroker, !editing.brokersLoading,
                                editing.brokersError == nil, !editing.brokerHistoryLoading,
                                editing.brokerHistoryError == nil
                            else { return }
                            EventTask.start {
                                if await editing.assignUnassignedLots(
                                    investmentId: holding.id, completeHistory: history, historyComplete: true,
                                    brokerId: broker)
                                {
                                    self.history = nil
                                }
                            }
                        }
                        Button(strings.t(.commonCancel), role: .cancel) {}
                    } message: {
                        Text(
                            strings.t(
                                ids.count == 1 ? "portfolio.assignLotReviewDescription" : "portfolio.assignLotsReviewDescription",
                                [
                                    "count": String(ids.count),
                                    "instrument": holding.name,
                                    "broker": editing.brokers.first { $0.id == effectiveBroker }?.name ?? "",
                                ]))
                    }
            }
        }.task(id: "\(holding.id)|\(model.historyVersion)") {
            if holding.isActive && !holding.fullyAssigned { await load(force: true) }
        }
    }
    private var callout: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(ids.count == 1 ? strings.t(.portfolioUnassignedLot)
                    : strings.t(.portfolioUnassignedLots, ["count": String(ids.count)]))
                    .font(.visionCallout.weight(.medium))
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(theme.warning)
            }
            if editing.brokers.isEmpty {
                Text(strings.t(.portfolioUnassignedLotsNoBroker)).fontWeight(.medium)
                    .foregroundStyle(theme.warning)
            } else {
                // The button follows its picker; a narrow row stacks them.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        brokerSelect
                        assignButton
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        brokerSelect
                        assignButton
                    }
                }
                if ids.count > 500 {
                    Text(strings.t(.portfolioAssignLotsOverLimit)).fontWeight(.medium)
                        .foregroundStyle(theme.warning)
                }
            }
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }
    private var assignButton: some View {
        Button(strings.t(.portfolioAssignLots)) { confirming = true }
            .buttonStyle(.visionOutline).controlSize(.small)
            .fixedSize()
            .disabled(
                effectiveBroker == nil || ids.count > 500 || editing.isMutating
                    || editing.isSaving || editing.brokersLoading || editing.brokersError != nil
                    || editing.brokerHistoryLoading || editing.brokerHistoryError != nil
            )
    }
    private var brokerSelect: some View {
        VisionSelect(
            selection: Binding(get: { effectiveBroker }, set: { brokerId = $0 }),
            entries: editing.brokers.map { broker in
                VisionSelectEntry.option(VisionSelectOption(value: broker.id, title: broker.name))
            }, accessibilityLabel: strings.t(.portfolioAssignLotsBroker), expands: true
        ).frame(minWidth: 150, maxWidth: 420)
    }
    private func load(force: Bool = false) async {
        guard force || !loading else { return }
        let revision = UUID()
        loadRevision = revision
        loading = true
        loadFailed = false
        history = nil
        confirming = false
        defer { if loadRevision == revision { loading = false } }
        do {
            let rows = try await model.independentHistory(investmentId: holding.id)
            guard loadRevision == revision, !Task.isCancelled else { return }
            history = rows
        } catch {
            guard loadRevision == revision, !Task.isCancelled else { return }
            loadFailed = true
            return
        }
        editing.bindTransactions(history ?? [], investmentId: holding.id)
        await editing.loadOptions()
        guard loadRevision == revision, !Task.isCancelled else { return }
    }
}
