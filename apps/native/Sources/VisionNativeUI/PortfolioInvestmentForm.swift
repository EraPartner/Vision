import SwiftUI
import VisionNativeCore

struct PortfolioInvestmentForm: View {
    /// The focus and scroll id of the free-text field, which issues can target.
    private static let notesField = "notes"
    /// `AddInvestmentDialog`'s panel: the form lays out its own header, scroll area and footer.
    static let metrics = VisionDialogMetrics(
        maxWidth: 512, height: .selfScrolling, padding: 0, spacing: 0)
    /// The asset-type step is `DialogContent className="sm:max-w-lg"` around a two-column grid: the
    /// default padded panel sized to its content, with no footer.
    static let typeStepMetrics = VisionDialogMetrics(maxWidth: 512)
    static func metrics(for draft: PortfolioInvestmentDraft?) -> VisionDialogMetrics {
        guard let draft, draft.isChoosingType || (!draft.isEditing && draft.assetClass == nil) else { return metrics }
        return typeStepMetrics
    }
    let model: PortfolioEditingModel
    let shell: NativeShellModel
    @FocusState private var focused: String?
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var strings: any Localizing { shell.strings }
    private var draft: PortfolioInvestmentDraft? { model.investmentDraft }
    private var isEditing: Bool { draft?.isEditing ?? false }
    private var typeSelection: Bool { !isEditing && (draft.map { $0.isChoosingType || $0.assetClass == nil } == true) }
    private var unitBased: Bool { draft?.assetClass.map(PortfolioAssetKinds.unitBased) ?? false }
    private var currencies: [CurrencyCode] {
        let choices = ["EUR", "USD", "GBP", "CHF", "SAR", "BTC"].map(PortfolioCurrency.code)
        guard let current = draft?.currency, !choices.contains(current) else { return choices }
        return choices + [current]
    }
    private var currencySelection: Binding<CurrencyCode> {
        Binding(
            get: { draft?.currency ?? .eur },
            set: {
                model.investmentDraft?.currency = $0
                model.clearIssue()
            })
    }
    private func text(_ path: WritableKeyPath<PortfolioInvestmentDraft, String>, field: String = "") -> Binding<
        String
    > {
        Binding(
            get: { draft?[keyPath: path] ?? "" },
            set: {
                model.investmentDraft?[keyPath: path] = PortfolioInvestmentDraft.input($0, field: field)
                model.clearIssue()
            })
    }
    var body: some View {
        Group {
            if typeSelection {
                typeStep
            } else {
                detailsStep
            }
        }
        .disabled(model.isSaving).visionInteractiveDismissDisabled(model.isSaving)
        .task { await model.loadOptions() }
    }
    private var header: some View {
        VisionDialogHeader(
            title: isEditing
                ? strings.t(.invEditTitle)
                : (typeSelection
                    ? strings.t(.addInvChooseType)
                    : strings.t(
                        "addInv.assetTitle",
                        ["assetClass": strings.t("portfolio.assetClass." + (draft?.assetClass?.rawValue ?? ""))])),
            description: typeSelection ? strings.t(.addInvChooseTypeDesc) : nil,
            closeLabel: strings.t(.commonClose), onClose: { model.dismissEditor() }
        )
        .keyboardShortcut(.cancelAction)
    }
    /// `AssetTypeSelector`: `grid grid-cols-2 gap-3` of outline tiles with an icon chip, the label
    /// and a wrapping description.
    private var typeStep: some View {
        VStack(alignment: .leading, spacing: CGFloat(DesignTokens.Overlay.dialogGap)) {
            header
            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12
            ) {
                ForEach(draft?.allowedAssetClasses ?? [], id: \.self) { value in
                    PortfolioAssetTypeTile(
                        title: strings.t("portfolio.assetClass." + value.rawValue),
                        detail: strings.t("addInv.desc." + value.rawValue),
                        symbol: value == .etf ? "chart.bar" : PortfolioOverviewAsset.symbol(value)
                    ) {
                        model.investmentDraft?.selectAssetClass(value)
                    }
                }
            }
            if let error = model.error {
                Text(error).foregroundStyle(theme.destructive).textSelection(.enabled)
            }
        }
    }
    private var detailsStep: some View {
        VStack(spacing: 0) {
            header
            .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 20)
            ScrollViewReader { proxy in
                VisionDialogScrollArea {
                    VStack(alignment: .leading, spacing: 16) {
                        fields
                        if let error = model.error {
                            Text(error).foregroundStyle(theme.destructive).textSelection(.enabled)
                        }
                    }.padding(.horizontal, 24).padding(.bottom, 24)
                }
                .onChange(of: model.issue) {
                    if let issue = model.issue {
                        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(issue.field, anchor: .center) }
                        focused = issue.field
                    }
                }
            }
            Divider()
            HStack(spacing: 8) {
                if !isEditing && !typeSelection && (draft?.allowedAssetClasses.count ?? 0) > 1 {
                    Button(strings.t(.addInvBack)) { model.investmentDraft?.isChoosingType = true }.buttonStyle(.visionOutline)
                }
                Spacer(minLength: 0)
                if model.isSaving { ProgressView().controlSize(.small) }
                Button(strings.t(.commonCancel)) { model.cancelEditor() }.buttonStyle(.visionOutline)
                if !typeSelection {
                    Button(strings.t(isEditing ? "common.save" : "addInv.create")) { save() }
                        .buttonStyle(.visionPrimary).keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
    }
    private var fixedIncome: Bool { draft?.assetClass.map(PortfolioAssetKinds.fixedIncome) ?? false }
    private var realEstate: Bool { draft?.assetClass == .realEstate }
    /// `InvestmentFormFields` order: identity, class fields, initial purchase, price source, notes.
    @ViewBuilder private var fields: some View {
        field("addInv.label.name", \.name, "name")
        if unitBased {
            field("addInv.label.ticker", \.symbol, "symbol", monospaced: true, placeholder: tickerExample)
        }
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel("addInv.label.currency")
            VisionSelect(
                selection: currencySelection,
                options: currencies.map { VisionSelectOption(value: $0, title: $0.rawValue) },
                accessibilityLabel: strings.t(.addInvLabelCurrency), expands: true)
        }
        if !isEditing {
            if fixedIncome {
                field("addInv.label.interestRate", \.interestRate, "interestRate")
                dateField("addInv.label.maturityDate", \.maturityDate, "maturityDate", allowClear: true)
            }
            if realEstate {
                field("addInv.label.location", \.location, "location")
                field("addInv.label.municipality", \.municipality, "municipality")
                field("addInv.label.cadastralIncome", \.cadastralIncome, "cadastralIncome")
                field("addInv.label.municipalityTaxRate", \.municipalityTaxRate, "municipalityTaxRate")
            }
            initialPurchase
        }
        if isEditing || unitBased {
            Divider()
            PortfolioProviderFields(model: model, shell: shell)
            if unitBased && draft?.provider.provider == .manual {
                field("addInv.label.currentPrice", \.currentPrice, "currentPrice")
            }
        }
        if !isEditing {
            VStack(alignment: .leading, spacing: 5) {
                fieldLabel("addInv.label.notes")
                TextEditor(text: text(\.notes, field: "notes")).focused($focused, equals: Self.notesField)
                    .visionTextEditor(isFocused: focused == Self.notesField)
                    .accessibilityLabel(strings.t(.addInvLabelNotes))
            }.id("notes")
        }
    }
    @ViewBuilder private var initialPurchase: some View {
        Toggle(
            strings.t(
                "addInv.initial.label",
                [
                    "txType": strings.t(
                        realEstate
                            ? "addInv.initial.purchase"
                            : (fixedIncome ? "addInv.initial.deposit" : "addInv.initial.buy"))
                ]),
            isOn: Binding(
                get: { draft?.addInitialPurchase ?? false }, set: { model.investmentDraft?.addInitialPurchase = $0 }
            )
        ).toggleStyle(.visionSwitch)
        Text(
            strings.t(
                "addInv.initial.desc",
                [
                    "txWord": strings.t(
                        realEstate
                            ? "addInv.initial.purchaseWord"
                            : (fixedIncome ? "addInv.initial.depositWord" : "addInv.initial.transactionWord"))
                ])
        ).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
        if draft?.addInitialPurchase == true {
            PortfolioBrokerField(
                model: model, shell: shell, selected: draft?.initialAccountId,
                wasChosen: draft?.brokerWasChosen ?? false,
                onChoose: {
                    model.investmentDraft?.initialAccountId = $0
                    model.investmentDraft?.brokerWasChosen = true
                }, initialPurchase: true)
                .visionInsetPanel(padding: 12)
            if unitBased {
                Text(strings.t(.addInvInitialUnitHelp)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            }
            dateField("addInv.label.date", \.initialDate, "initialDate", allowClear: false)
            field(
                realEstate
                    ? "addInv.label.purchasePrice"
                    : (fixedIncome ? "addInv.label.depositAmount" : "addInv.label.totalCost"), \.initialAmount,
                "initialAmount")
            if unitBased {
                field(unitLabel.rawValue, \.initialUnits, "initialUnits")
                if draft?.assetClass == .metals {
                    Text(strings.t(.addInvMetalUnitsHint)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Image(systemName: "function").foregroundStyle(theme.secondaryLabel).accessibilityHidden(true)
                        fieldLabel("addInv.label.pricePerUnit")
                    }
                    Text(computedPricePerUnit ?? "—")
                        .font(.visionBody.monospaced()).monospacedDigit().foregroundStyle(theme.secondaryLabel)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                        .frame(minHeight: 30)
                        .background(
                            theme.secondaryLabel.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous))
                        .accessibilityLabel(strings.t(.addInvLabelPricePerUnit))
                        .accessibilityValue(computedPricePerUnit ?? "—")
                        .textSelection(.enabled)
                }
            }
            field("addInv.label.fees", \.initialFees, "initialFees")
        }
    }
    private var computedPricePerUnit: String? {
        let format = shell.settings.numberFormat
        guard let amount = PortfolioTradeDraft.positive(draft?.initialAmount ?? "", format: format),
            let units = PortfolioTradeDraft.positive(draft?.initialUnits ?? "", format: format), units > 0
        else { return nil }
        return LocaleNumber.editable(amount / units, format: format)
    }
    private var unitLabel: NativeTextKey {
        switch draft?.assetClass {
        case .stock: .addInvShares
        case .etf: .addInvFundUnits
        case .crypto: .addInvTokens
        case .metals: .addInvMetalUnits
        case .savings, .realEstate, .bond, .unknown, nil: .addInvLabelUnits
        }
    }

    private var tickerExample: String {
        switch draft?.assetClass {
        case .stock: "AAPL"
        case .etf: "VWCE.DE"
        case .crypto: "BTC"
        case .metals: "XAU"
        case .bond, .realEstate, .savings, .unknown, nil: ""
        }
    }

    private func field(
        _ key: String, _ path: WritableKeyPath<PortfolioInvestmentDraft, String>, _ id: String,
        monospaced: Bool = false, placeholder: String = ""
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel(key)
            TextField(placeholder, text: text(path, field: id)).textFieldStyle(.vision)
                .font(monospaced ? .visionBody.monospaced() : .visionBody)
                .focused($focused, equals: id).onSubmit(save)
                .accessibilityLabel(strings.t(key))
            if let issue = model.issue, issue.field == id {
                Text(strings.t(issue.key)).font(.visionFootnote).foregroundStyle(theme.destructive)
            }
        }.id(id)
    }
    private func dateField(
        _ key: String, _ path: WritableKeyPath<PortfolioInvestmentDraft, String>, _ id: String, allowClear: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldLabel(key)
            VisionDateField(
                day: PlannedDay(ymd: draft?[keyPath: path], calendar: PlannedDates.local), placeholder: strings.t(key),
                allowClear: allowClear,
                invalid: model.issue?.field == id, settings: shell.settings, strings: strings, calendar: PlannedDates.local,
                onChange: {
                    model.investmentDraft?[keyPath: path] = $0?.ymd ?? ""
                    model.clearIssue()
                })
            if let issue = model.issue, issue.field == id {
                Text(strings.t(issue.key)).font(.visionFootnote).foregroundStyle(theme.destructive)
            }
        }.id(id)
    }
    /// The web `Label` above an input: subheadline, medium weight, foreground.
    private func fieldLabel(_ key: String) -> some View {
        Text(strings.t(key)).font(.subheadline.weight(.medium)).foregroundStyle(theme.foreground)
    }
    private func save() { Task { await model.saveEditor(strings: strings) } }
}


/// One `AssetTypeSelector` tile: an outline card (`rounded-card p-4 gap-2`, `hover:border-primary/60
/// hover:bg-primary/[0.06]`) with a 40 pt `bg-primary/12` icon chip, the label and a two-line
/// description.
private struct PortfolioAssetTypeTile: View {
    let title: String
    let detail: String
    let symbol: String
    let action: () -> Void
    @Environment(\.visionTheme) private var theme
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(DesignTokens.Radius.card), style: .continuous)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                VisionSymbol(symbol, size: 20).foregroundStyle(theme.primary).accessibilityHidden(true)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: VisionControlMetrics.radius, style: .continuous)
                            .fill(theme.primary.opacity(0.12)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.visionBody.weight(.medium)).foregroundStyle(theme.foreground)
                    Text(detail).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(16)
            .background(shape.fill(hovering ? theme.primary.opacity(0.06) : Color(token: theme.palette.background, opacity: 0.8)))
            .overlay(
                shape.strokeBorder(
                    hovering ? theme.primary.opacity(0.6) : Color(token: theme.palette.input, opacity: 0.7),
                    lineWidth: VisionControlMetrics.borderWidth)
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
    }
}
