import SwiftUI
import VisionNativeCore

struct PortfolioTaxAdjustmentsSheet: View {
    /// `ManualAdjustmentsDialog`'s wide panel: the sheet lays out its own header, scroll area and footer.
    static let metrics = VisionDialogMetrics(
        maxWidth: 768, height: .fraction(DesignTokens.Overlay.dialogMaxHeightFraction), padding: 0, spacing: 0)
    let model: PortfolioTaxModel
    let shell: NativeShellModel
    @FocusState private var interestFocused: InvestmentID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 20) {
                VisionDialogHeader(
                    title: strings.t(
                        .taxManualAdjustmentsTitle, ["year": model.adjustmentYear.map(String.init) ?? "—"]),
                    description: strings.t(.taxManualAdjustmentsDesc),
                    closeLabel: strings.t(.commonClose), onClose: { model.closeAdjustments() }
                )
                .keyboardShortcut(.cancelAction)
                HStack(alignment: .top, spacing: 12) {
                    total("tax.totalTaxesPaid", value: model.draftTotals.taxes)
                    total("tax.totalFeesPaid", value: model.draftTotals.fees)
                }.padding(.horizontal, 16)
            }.padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 20)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(model.draftRows) { row in
                                investment(row).padding(.horizontal, 16).padding(.vertical, 12).id(row.id)
                                if row.id != model.draftRows.last?.id { Divider().padding(.leading, 16) }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                                .fill(theme.card))
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                                .strokeBorder(theme.border.opacity(0.6), lineWidth: 1))
                        if let error = model.adjustmentsError {
                            Text(error).foregroundStyle(theme.destructive).textSelection(.enabled)
                        }
                    }.padding(.horizontal, 24).padding(.bottom, 24)
                }
                .onChange(of: model.focusInvestmentID) { _, id in
                    guard let id else { return }
                    withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(id, anchor: .center) }
                    interestFocused = id
                }
            }
            Divider()
            VisionDialogFooter {
                if model.isSavingAdjustments { ProgressView().controlSize(.small) }
                Button(strings.t(.commonCancel)) { model.closeAdjustments() }.buttonStyle(.visionOutline)
                Button(strings.t(.taxManualAdjustmentsSave)) { save() }
                    .buttonStyle(.visionPrimary).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .disabled(model.isSavingAdjustments)
        .visionInteractiveDismissDisabled(model.isSavingAdjustments)
        .onSubmit { save() }
    }

    private func investment(_ row: PortfolioTaxAdjustmentDraft) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(row.name).fontWeight(.medium).foregroundStyle(theme.foreground)
                if let symbol = row.symbol {
                    Text(symbol).font(.visionFootnote.monospaced()).foregroundStyle(theme.secondaryLabel)
                }
                VisionBadge(text: strings.t(.portfolioAssetClass, of: row.assetClass.rawValue), small: true)
            }
            HStack(alignment: .top, spacing: 12) {
                amount("tax.taxes", row: row, path: \.taxes)
                amount("tax.fees", row: row, path: \.fees)
            }
            if row.showsETFStructure || row.showsReynders {
                DisclosureGroup(
                    strings.t(.taxTreatmentOptions), isExpanded: binding(row.id, \.treatmentExpanded, default: false)
                ) {
                    VStack(alignment: .leading, spacing: 14) {
                        if row.showsETFStructure {
                            fieldLabel("tax.etfStructure")
                            VisionSelect(
                                selection: Binding(
                                    get: { draft(row.id)?.etfStructure ?? .accumulating },
                                    set: { value in model.updateDraft(id: row.id) { $0.etfStructure = value } }),
                                options: PortfolioTaxETFStructure.allCases.map { value in
                                    VisionSelectOption(
                                        value: value, title: strings.t(.taxEtfStructure, of: value.rawValue))
                                }, accessibilityLabel: strings.t(.taxEtfStructure) + ": " + row.name,
                                expands: true
                            ).frame(maxWidth: 320, alignment: .leading)
                            Text(strings.t(.taxEtfStructureDesc)).font(.visionFootnote).foregroundStyle(
                                theme.secondaryLabel)
                        }
                        if row.showsReynders {
                            fieldLabel("tax.subjectToReynders")
                            VisionSelect(
                                selection: binding(row.id, \.reynders, default: .auto),
                                options: PortfolioTaxReyndersChoice.allCases.map { value in
                                    VisionSelectOption(
                                        value: value, title: strings.t(.taxSubjectToReynders, of: value.rawValue))
                                }, accessibilityLabel: strings.t(.taxSubjectToReynders) + ": " + row.name,
                                expands: true
                            ).frame(maxWidth: 320, alignment: .leading)
                            Text(strings.t(.taxSubjectToReyndersDesc)).font(.visionFootnote).foregroundStyle(
                                theme.secondaryLabel)
                            if row.reyndersResolved {
                                VStack(alignment: .leading, spacing: 6) {
                                    fieldLabel("tax.reyndersInterestPortion")
                                    TextField("100", text: binding(row.id, \.interestPortion, default: ""))
                                        .textFieldStyle(.vision).focused($interestFocused, equals: row.id)
                                        .accessibilityLabel(strings.t(.taxReyndersInterestPortion) + ": " + row.name)
                                    if row.hasInvalidInterestPortion {
                                        Text(strings.t(.addInvErrorNumberInvalid) + " (0–100)")
                                            .font(.visionFootnote).foregroundStyle(theme.destructive)
                                    }
                                    Text(strings.t(.taxReyndersInterestPortionDesc)).font(.visionFootnote).foregroundStyle(
                                        theme.secondaryLabel)
                                }
                            }
                        }
                    }.padding(.top, 12)
                }.accessibilityLabel(strings.t(.taxTreatmentOptions) + ": " + row.name)
            }
        }
        .accessibilityElement(children: .contain)
    }
    private func amount(
        _ title: String, row: PortfolioTaxAdjustmentDraft, path: WritableKeyPath<PortfolioTaxAdjustmentDraft, String>
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel(title)
            TextField(
                LocaleNumber.editable(0, format: shell.settings.numberFormat), text: binding(row.id, path, default: "")
            )
            .textFieldStyle(.vision).monospacedDigit().multilineTextAlignment(.trailing)
            .accessibilityLabel(strings.t(title) + ": " + row.name)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    /// The web `Label` above an input: subheadline, medium weight, foreground.
    private func fieldLabel(_ key: String) -> some View {
        Text(strings.t(key)).font(.subheadline.weight(.medium)).foregroundStyle(theme.foreground)
    }
    private func total(_ title: String, value: Decimal) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(strings.t(title)).visionFigureLabel()
            Text(MoneyText.text(value, currency: TaxScreens.currency, settings: shell.settings))
                .font(.visionCardTitle).monospacedDigit().foregroundStyle(theme.foreground)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, VisionControlMetrics.fieldHorizontalPadding)
        .accessibilityElement(children: .combine)
    }
    private func draft(_ id: InvestmentID) -> PortfolioTaxAdjustmentDraft? { model.draftRows.first { $0.id == id } }
    private func binding<Value>(
        _ id: InvestmentID, _ path: WritableKeyPath<PortfolioTaxAdjustmentDraft, Value>, default fallback: Value
    ) -> Binding<Value> {
        Binding(
            get: { draft(id)?[keyPath: path] ?? fallback },
            set: { value in
                model.updateDraft(id: id) { $0[keyPath: path] = value }
            })
    }
    private func save() { EventTask.start { await model.saveAdjustments() } }
}
