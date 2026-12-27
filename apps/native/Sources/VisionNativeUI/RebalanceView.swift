public import SwiftUI
public import VisionNativeCore

public struct RebalanceView: View, Sendable {
    @Bindable var model: RebalanceModel
    let shell: NativeShellModel
    @State private var methodology = false
    @FocusState var focus: String?
    @Environment(\.visionTheme) var theme
    var strings: any Localizing { shell.strings }
    var settings: NativeAppSettings { shell.settings }
    public init(model: RebalanceModel, shell: NativeShellModel) {
        _model = Bindable(wrappedValue: model)
        self.shell = shell
    }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                VisionPageHeader(
                    title: strings.t(.rebalanceTitle), subtitle: strings.t(.rebalanceSubtitle), symbol: "scalemass"
                ) { EmptyView() }
                inputsCard.frame(maxWidth: .infinity, alignment: .leading)
                if let projection = model.projection { projectionCard(projection) }
                if model.showEditor { editorCard }
                Text(strings.t(.rebalanceNoSellNote)).foregroundStyle(theme.secondaryLabel)
                if model.errorKey == NativeTextKey.rebalanceCommitmentInvalidFloor.rawValue {
                    Text(strings.t(.rebalanceCommitmentInvalidFloor)).foregroundStyle(theme.destructive)
                }
                if let error = model.computeError { Text(verbatim: error).foregroundStyle(theme.destructive) }
                if let result = model.result { resultCards(result) }
            }.visionPageContent(maxWidth: VisionPageLayout.dashboardWidth)
        }
        .task(id: DestinationURL.encode(shell.destination) + settings.defaultCurrency.rawValue + String(shell.settingsRevision)) {
            await model.load(draft: requestedDraft, settings: settings)
        }
        .onChange(of: model.draft) {
            if shell.destination != .rebalance(model.draft) { shell.replace(with: .rebalance(model.draft)) }
        }
        .onChange(of: model.noticeRevision) {
            if model.errorKey == NativeTextKey.rebalancePlanNameRequired.rawValue { focus = "name" }
        }
        .overlay(alignment: .bottom) {
            ActionNotice(
                notice: model.notice, strings: strings, actionTitle: nil, duration: .seconds(4), action: {},
                clear: model.clearNotice)
        }
        // The buttons decide: `deletePlan()` reads `deletingPlan`, so closing must not clear it first.
        .visionConfirmationDialog(
            title: strings.t(.rebalancePlanDeleteTitle),
            message: strings.t(.rebalancePlanDeleteConfirm, ["name": model.deletingPlan?.name ?? model.draft.name]),
            isPresented: Binding(get: { model.deletingPlan != nil }, set: { _ in })
        ) {
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.deletingPlan = nil }
            VisionDialogAction(strings.t(.rebalancePlanDelete), role: .destructive) {
                EventTask.start { await model.deletePlan() }
            }
        }
    }
    var inputsCard: some View {
        card(nil) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    sourcePicker
                    reserveInput
                    computeButton.padding(.top, 23)
                }
                VStack(alignment: .leading, spacing: 14) {
                    sourcePicker
                    reserveInput
                    computeButton
                }
            }
            if model.isLoadingInputs || model.isLoadingPlans { ProgressView().controlSize(.small) }
            if let error = model.inputsError {
                Text(verbatim: error).font(.visionFootnote).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { EventTask.start { await reload() } }.buttonStyle(.visionOutline)
            }
            if let error = model.plansError {
                Text(verbatim: error).font(.visionFootnote).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { EventTask.start { await reload() } }.buttonStyle(.visionOutline)
            }
            let weights = allocationWeights
            if !weights.isEmpty {
                Divider()
                Text(strings.t(.rebalanceTarget)).font(.visionCallout.weight(.medium)).foregroundStyle(theme.secondaryLabel)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    ForEach(weights, id: \.0) { sleeve, weight in
                        GridRow {
                            Text(label(sleeve))
                            ProgressView(value: NSDecimalNumber(decimal: weight).doubleValue)
                                .progressViewStyle(.vision(height: 6))
                                .frame(minWidth: 48)
                                .accessibilityHidden(true)
                            Text(percent(weight)).monospacedDigit().gridColumnAlignment(.trailing)
                        }.accessibilityElement(children: .combine)
                    }
                }.font(.visionCallout)
            }
        }
    }
    private var allocationWeights: [(String, Decimal)] {
        if let preset = model.draft.preset { return preset.weights }
        let weights = RebalanceForm.weights(model.draft.rows, format: model.numberFormat)
        let total = weights.values.reduce(Decimal.zero, +)
        guard total > 0 else { return [] }
        return weights.keys.sorted().map { ($0, (weights[$0] ?? 0) / total) }
    }

    var sourcePicker: some View {
        field("rebalance.targetModel") {
            VisionSelect(
                selection: Binding<String?>(
                    get: { model.draft.source }, set: { if let source = $0 { model.selectSource(source) } }),
                entries: sourceEntries, accessibilityLabel: strings.t(.rebalanceTargetModel), expands: true
            ).frame(width: 260)
        }
    }
    /// `Select` groups: the preset models, the saved plans, a new custom plan, and the current plan
    /// while the plan list does not hold it yet.
    var sourceEntries: [VisionSelectEntry<String>] {
        var entries: [VisionSelectEntry<String>] = [.label(strings.t(.rebalancePresets))]
        for preset in RebalancePreset.allCases {
            entries.append(
                .option(
                    VisionSelectOption(
                        value: "model:\(preset.rawValue)", title: strings.t(.rebalanceModel, of: preset.rawValue))))
        }
        if !model.plans.isEmpty {
            entries.append(.separator)
            entries.append(.label(strings.t(.rebalanceSavedPlans)))
            for plan in model.plans {
                entries.append(.option(VisionSelectOption(value: "plan:\(plan.id)", title: plan.name)))
            }
        }
        entries.append(.separator)
        entries.append(.option(VisionSelectOption(value: "custom", title: strings.t(.rebalanceCustomNew))))
        if let id = model.draft.planId, !model.plans.contains(where: { $0.id == id }) {
            entries.append(
                .option(
                    VisionSelectOption(
                        value: model.draft.source, title: model.draft.name.isEmpty ? id : model.draft.name)
                ))
        }
        return entries
    }
    var reserveInput: some View {
        field("rebalance.commitment.reserveFloor") {
            TextField("0", text: Binding(get: { model.reserveFloor }, set: { model.setReserveFloor($0) }))
                .textFieldStyle(.vision).multilineTextAlignment(.trailing).monospacedDigit()
                .frame(width: 160).focused($focus, equals: "reserve")
                .accessibilityLabel(strings.t(.rebalanceCommitmentReserveFloor))
            Text(strings.t(.rebalanceReserveHelp, ["currency": model.currency.rawValue])).font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel).frame(maxWidth: 260, alignment: .leading)
        }
    }
    var computeButton: some View {
        Button {
            EventTask.start { await model.compute() }
        } label: {
            HStack {
                if model.isComputing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "scalemass").accessibilityHidden(true)
                }
                Text(strings.t(.rebalanceCompute))
            }
        }.buttonStyle(.visionPrimary).disabled(!model.canCompute)
    }
    func projectionCard(_ value: RebalanceCashProjection) -> some View {
        card("rebalance.commitment.title") {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(strings.t(.rebalanceCommitmentCandidateLabel)).font(.visionCaption)
                        .foregroundStyle(theme.tertiaryLabel)
                    Text(money(value.candidateCashCap)).font(Font.visionTitle3)
                        .monospacedDigit()
                    Text(strings.t(.rebalanceCommitmentEstimateWarning)).font(.visionFootnote).foregroundStyle(
                        theme.secondaryLabel)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(
                    strings.t(
                        .rebalanceCommitmentMinimum, ["amount": money(value.minimumProjectedBalance), "date": value.minimumDate])
                )
                .foregroundStyle(theme.secondaryLabel).frame(maxWidth: .infinity, alignment: .leading)
            }
            DisclosureGroup(strings.t(.rebalanceCommitmentMethodology), isExpanded: $methodology) {
                VStack(alignment: .leading, spacing: 8) {
                    bullet(strings.t(.rebalanceCommitmentIncludes, ["date": value.horizonEnd]))
                    bullet(strings.t(.rebalanceCommitmentExchangeRates))
                    bullet(strings.t(.rebalanceCommitmentExclusions))
                }.font(.visionFootnote).foregroundStyle(theme.secondaryLabel).padding(.top, 8)
            }
            // `Disclosure variant="inset" px-3 py-2`: a bordered inset row.
            .visionInsetPanel(padding: 10, cornerRadius: DesignTokens.Radius.control, bordered: true)
        }
    }
    @ViewBuilder func resultCards(_ result: RebalanceResult) -> some View {
        HStack(alignment: .top, spacing: 16) {
            card("rebalance.availableCash", label: true) {
                Text(money(model.availableCash == 0 ? result.availableCash : model.availableCash))
                    .font(.visionCardTitle).monospacedDigit()
                Text(strings.t(.rebalanceAvailableCashHint)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                // `(inputs.data ?? result).unconvertedCurrencies`: cash without a stored rate is left out.
                if !((model.inputs ?? result).unconvertedCurrencies ?? []).isEmpty {
                    Text(strings.t(.accountsTotalIncomplete)).font(.visionFootnote).foregroundStyle(theme.warning)
                }
            }
            card("rebalance.totalDeployed", label: true) {
                Text(money(result.totalDeployed)).font(.visionCardTitle).monospacedDigit()
                Text(strings.t(.rebalanceTotalDeployedHint)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            }
        }
        card("rebalance.deploymentPlan") {
            HorizontalOverflowScroll {
                Grid(horizontalSpacing: 24, verticalSpacing: 12) {
                    GridRow {
                        Text(strings.t(.rebalanceSleeve)).frame(maxWidth: .infinity, alignment: .leading)
                        Text(strings.t(.rebalanceCurrent))
                        Text(strings.t(.rebalanceTarget))
                        Text(strings.t(.rebalanceDeploy))
                    }.font(.visionCallout.weight(.medium)).foregroundStyle(theme.secondaryLabel)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(result.sleeves, id: \.self) { sleeve in
                        GridRow {
                            Text(label(sleeve)).frame(maxWidth: .infinity, alignment: .leading)
                            Text(money(result.actualValues[sleeve] ?? 0)).monospacedDigit().gridColumnAlignment(.trailing)
                            Text(percent(result.targetWeights[sleeve] ?? 0)).monospacedDigit().gridColumnAlignment(
                                .trailing)
                            if let deploy = result.deployment[sleeve], deploy > 0 {
                                VisionBadge(text: money(deploy, signed: true)).monospacedDigit()
                                    .gridColumnAlignment(.trailing)
                            } else {
                                Text("—").foregroundStyle(theme.secondaryLabel).gridColumnAlignment(.trailing)
                            }
                        }
                    }
                }
            }
        }
    }
    func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").accessibilityHidden(true)
            Text(text)
        }
    }
    func label(_ sleeve: String) -> String {
        let key = "rebalance.sleeve.\(sleeve)"
        let value = strings.t(key)
        return value == key ? sleeve : value
    }
    func percent(_ fraction: Decimal) -> String {
        let number = (fraction * 100).formatted(
            Decimal.FormatStyle(locale: settings.numberFormat.locale).precision(.fractionLength(0...1)).rounded(
                rule: .toNearestOrAwayFromZero))
        return number + "%"
    }
    func money(_ value: Decimal, signed: Bool = false) -> String {
        VisionFormat.currency(
            value, code: model.currency, locale: settings.numberFormat.locale, fractionDigits: 0, signed: signed)
    }
    func card<Content: View>(_ title: String?, label: Bool = false, @ViewBuilder content: () -> Content)
        -> some View
    {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                if label {
                    Text(strings.t(title)).font(.visionBody.weight(.medium)).foregroundStyle(theme.secondaryLabel)
                } else {
                    Text(strings.t(title)).font(Font.visionTitle3)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            content()
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .visionCardBackground()
    }
    func field<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(key)).font(.visionCallout.weight(.medium))
            content()
        }
    }
    func reload() async { await model.load(draft: requestedDraft, settings: settings, force: true) }

    /// The draft the destination carries.
    private var requestedDraft: RebalanceDraft {
        guard case .rebalance(let draft) = shell.destination else { return .defaults }
        return draft
    }
}
