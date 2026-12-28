import SwiftUI
import VisionNativeCore

struct ResearchMarketMappingSheet: View {
    @Bindable var model: ResearchMarketMappingModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: strings.t(.researchMappingTitle),
                description: strings.t(.researchMappingDesc, ["name": model.displayName]),
                closeLabel: strings.t(.commonClose), onClose: { model.close() })
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text(strings.t(.researchMappingProposals)).font(.headline)
                        Spacer()
                        Button(strings.t(.researchMappingReresolve), systemImage: "arrow.clockwise") {
                            EventTask.start { await model.resolve() }
                        }.buttonStyle(.vision(.ghost, size: .sm)).disabled(model.isResolving)
                    }
                    if model.isResolving {
                        ProgressView().frame(maxWidth: .infinity).frame(height: 90)
                    } else if model.resolveError != nil {
                        Text(strings.t(.researchMappingResolveError)).foregroundStyle(theme.destructive)
                    } else if model.proposals.isEmpty {
                        Text(strings.t(.researchMappingNoProposals)).foregroundStyle(theme.secondaryLabel)
                    } else {
                        ForEach(Array(model.proposals.enumerated()), id: \.offset) { _, proposal in
                            HStack(alignment: .top, spacing: 12) {
                                if proposal.isConfirmable {
                                    Toggle(
                                        "",
                                        isOn: Binding(
                                            get: { model.selected[proposal.provider] == true },
                                            set: { model.selected[proposal.provider] = $0 })
                                    ).labelsHidden().toggleStyle(.visionCheckboxLabelless).accessibilityLabel(proposal.provider)
                                } else if proposal.fromHolding == true {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.success)
                                        .accessibilityLabel(strings.t(.researchMappingFromHolding))
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(proposal.provider.uppercased()).font(.visionCallout.weight(.medium))
                                        Text(strings.t(.researchMappingStatus, of: status(proposal.status))).font(
                                            .visionCaption
                                        ).foregroundStyle(statusTone(proposal.status))
                                    }
                                    if let symbol = proposal.providerSymbol { Text(symbol).monospaced() }
                                    let details = [proposal.resolvedName, proposal.exchange, proposal.currency]
                                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                                    if !details.isEmpty {
                                        Text(details).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                    }
                                    if let reason = proposal.reason {
                                        Text(reason).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                    }
                                    if let error = proposal.error {
                                        Text(strings.authored(error)).font(.visionCaption).foregroundStyle(theme.destructive)
                                    }
                                    if proposal.fromHolding == true {
                                        Text(strings.t(.researchMappingFromHolding)).font(.visionCaption).foregroundStyle(
                                            theme.success)
                                    }
                                }
                                Spacer()
                            }.padding(.vertical, 6)
                        }
                    }
                    Divider()
                    HStack {
                        Text(strings.t(.researchMappingExisting)).font(.headline)
                        Spacer()
                        Button(strings.t(.researchMappingAudit)) { EventTask.start { await model.runAudit() } }
                            .buttonStyle(.visionOutline).controlSize(.small).disabled(
                                model.existing.isEmpty || model.isAuditing)
                    }
                    if model.isLoading {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if model.existing.isEmpty {
                        Text(strings.t(.researchMappingNoExisting)).foregroundStyle(theme.secondaryLabel)
                    } else {
                        ForEach(model.existing) { mapping in
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(mapping.provider.uppercased() + " · " + (mapping.providerSymbol ?? "—")).font(
                                        .visionCallout.weight(.medium))
                                    Text(
                                        [mapping.resolvedName, mapping.exchange, mapping.currency].compactMap { $0 }
                                            .joined(separator: " · ")
                                    ).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                    if let date = mapping.verifiedAt {
                                        Text(
                                            strings.t(
                                                .researchMappingVerified, ["date": VisionFormat.appDate(date, format: shell.settings.dateFormat)])
                                        ).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                                    }
                                }
                                Spacer()
                                Menu {
                                    Button(strings.t(.researchMappingRemove), role: .destructive) {
                                        model.pendingRemoval = mapping
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                }
                                .menuIndicator(.hidden).accessibilityLabel(
                                    strings.t(.researchMappingRowMenu, ["provider": mapping.provider]))
                            }.padding(.vertical, 5)
                        }
                    }
                    if model.isAuditing { ProgressView().frame(maxWidth: .infinity) }
                    if let audit = model.audit {
                        if audit.ok {
                            Label(strings.t(.researchMappingAuditClean), systemImage: "checkmark.circle")
                                .foregroundStyle(theme.success)
                        } else if audit.discrepancies.isEmpty {
                            Label(strings.t(.researchMappingAuditIncomplete), systemImage: "exclamationmark.triangle")
                                .foregroundStyle(theme.warning)
                        } else {
                            Text(strings.t(.researchMappingDiscrepancies)).font(.headline)
                            ForEach(Array(audit.discrepancies.enumerated()), id: \.offset) { _, issue in
                                Text(
                                    (issue["provider"]?.stringValue ?? "") + " · "
                                        + strings.t(
                                            // lint:allow string-literal-compare the kind of difference, as the check answers it
                                            issue["type"]?.stringValue == "currency_mismatch"
                                                ? "research.mapping.currencyMismatch" : "research.mapping.priceOutlier")
                                ).foregroundStyle(theme.warning)
                            }
                        }
                        ForEach(Array(audit.unanswered.enumerated()), id: \.offset) { _, quote in
                            Text((quote["provider"]?.stringValue ?? "").uppercased() + " · " + missingPrice(quote))
                                .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                        }
                    }
                    if let key = model.noticeKey {
                        Text(strings.t(key)).font(.visionCallout).foregroundStyle(
                            key.hasSuffix("Error") ? theme.destructive : theme.success)
                    }
                }
            }
            VisionDialogFooter {
                Button(strings.t(.commonCancel)) { model.close() }.buttonStyle(.visionOutline)
                Button(strings.t(.researchMappingConfirm, ["n": String(model.selectedCount)])) {
                    EventTask.start { await model.save() }
                }.buttonStyle(.visionPrimary).keyboardShortcut(.defaultAction).disabled(
                    model.selectedCount == 0 || model.isSaving || model.isResolving)
            }
        }.visionDialogPadding().frame(idealWidth: 672, maxWidth: 672).frame(maxHeight: 760)
    }
    /// Why a provider gave no price in the audit.
    private func missingPrice(_ quote: TaxValue) -> String {
        if let error = quote["error"]?.stringValue { return strings.authored(error) }
        return strings.t(
            quote["skipped"] == nil ? .researchMappingStatusUnavailable : .researchMappingStatusSkipped)
    }
    private enum MappingStatus: String {
        case auto, confirmed, skipped, unavailable, error, failed
    }

    private func status(_ value: String) -> String {
        switch MappingStatus(rawValue: value) {
        case .auto, .confirmed, .skipped, .unavailable: value
        case .error, .failed: "error"
        case nil: "none"
        }
    }
    private func statusTone(_ value: String) -> Color {
        switch MappingStatus(rawValue: value) {
        case .confirmed: theme.success
        case .error, .failed: theme.destructive
        case .auto, .skipped, .unavailable, nil: theme.secondaryLabel
        }
    }
}
