public import SwiftUI
public import VisionNativeCore

public struct PortfolioTaxView: View, Sendable {
    let model: PortfolioTaxModel
    let tax: TaxScreens
    let shell: NativeShellModel
    let dataRevision: Int
    @State private var customize = false
    @State private var filing = false
    @State private var history = false
    @Environment(\.visionTheme) private var theme

    public init(model: PortfolioTaxModel, tax: TaxScreens, shell: NativeShellModel, dataRevision: Int = 0) {
        self.model = model
        self.tax = tax
        self.shell = shell
        self.dataRevision = dataRevision
    }
    private var strings: any Localizing { shell.strings }
    private var requestedYear: Int? {
        guard case .portfolioTax(let year) = shell.destination else { return nil }
        return year
    }
    private var currency: CurrencyCode { shell.settings.portfolioCurrency }
    private var overview: OpenAPI.BelgianTaxOverview? {
        guard let source = tax.overview.overview, source.year == (requestedYear ?? source.liveYear) else { return nil }
        return source
    }
    private var data: PortfolioTaxDashboard? {
        guard let data = model.dashboard, data.year == overview?.year, data.currency == currency else { return nil }
        return data
    }
    private var taxData: TaxDashboardData? {
        // The shared tax dashboard is always in euros (its inputs are euro amounts).
        guard let value = tax.dashboard.data, value.year == overview?.year, value.currency == TaxScreens.currency else {
            return nil
        }
        return value
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header
                if let error = tax.routeLoadError ?? tax.overview.error ?? model.error ?? tax.dashboard.error {
                    Text(strings.t(.taxPageLoadError, ["msg": error])).foregroundStyle(theme.destructive)
                    Button(strings.t(.commonRetry)) { EventTask.start { await reload(force: true) } }
                } else if let overview, let data {
                    content(data, overview: overview)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(60)
                }
                if let error = tax.actions.error ?? tax.exportError ?? tax.liveYearError ?? tax.profileOpenError ?? tax.profile.error {
                    Text(error).foregroundStyle(theme.destructive)
                }
                if !model.settingsLoaded, let error = model.adjustmentsError {
                    Text(error).foregroundStyle(theme.destructive)
                    Button(strings.t(.commonRetry)) { EventTask.start { await reload(force: true) } }
                }
            }.visionPageContent()
        }
        .task(id: DestinationURL.encode(shell.destination) + currency.rawValue + String(shell.settingsRevision) + "|" + String(dataRevision)) {
            await reload()
        }
        .onDisappear { model.closeAdjustments() }
        .onChange(of: tax.profile.isPresented) { _, presented in
            if !presented { EventTask.start { await reload(force: true) } }
        }
        .onChange(of: tax.overview.overview) { _, source in
            guard let source, source.year == (requestedYear ?? source.liveYear) else { return }
            let destination = shell.destination
            let requestedCurrency = currency
            EventTask.start {
                await tax.dashboard.load(year: source.year, currency: TaxScreens.currency, force: true)
                guard !Task.isCancelled, shell.destination == destination, currency == requestedCurrency,
                    overview?.year == source.year
                else { return }
                await model.load(year: source.year, liveYear: source.liveYear, currency: requestedCurrency, force: true)
            }
        }
        .visionDialog(isPresented: $customize, metrics: PortfolioWidgetsSheet.metrics) {
            PortfolioWidgetsSheet(
                definitions: PortfolioTaxWidgetsModel.definitions, visible: model.widgets.isVisible,
                setVisible: model.widgets.setVisible, setAll: model.widgets.setAll, reset: model.widgets.reset,
                reload: model.widgets.load, isLoaded: model.widgets.isLoaded, isSaving: model.widgets.isSaving,
                error: model.widgets.error, strings: strings, inDialog: true)
        }
        .visionDialog(isPresented: $filing, metrics: .init(maxWidth: nil, padding: 0, spacing: 0)) {
            if let overview { TaxMarkFiledSheet(overview: overview, actions: tax.actions, shell: shell) }
        }
        .visionDialog(isPresented: $history, metrics: .init(maxWidth: nil, padding: 0, spacing: 0)) {
            if let overview { TaxHistorySheet(overview: overview, shell: shell) }
        }
        // `SheetContent sm:max-w-lg`, `p-0`.
        .visionSideSheet(
            isPresented: Binding(
                get: { tax.profile.isPresented },
                set: { value in
                    if !value { EventTask.start { await tax.profile.close() } }
                }),
            metrics: .sideSheet(maxWidth: 512)
        ) {
            TaxProfileSheet(model: tax.profile, shell: shell, onUnfile: { await tax.unfileProfileYear() })
        }
        .visionDialog(
            isPresented: Binding(
                get: { model.isAdjustmentsPresented },
                set: { value in
                    if !value { model.closeAdjustments() }
                }),
            metrics: PortfolioTaxAdjustmentsSheet.metrics
        ) {
            PortfolioTaxAdjustmentsSheet(model: model, shell: shell)
        }
        .overlay(alignment: .bottom) {
            ActionNotice(
                notice: model.notice, strings: strings, actionTitle: nil, duration: .seconds(4),
                action: {}, clear: model.clearNotice)
        }
    }

    /// `PAGE_ICONS["/portfolio/tax"]` (Landmark).
    static var symbol: String {
        NavigationRegistry.matchItem(path: "/portfolio/tax")?.symbol ?? "building.columns"
    }

    private var header: some View {
        VisionPageHeader(
            title: strings.t(.taxPortfolioTitle), subtitle: strings.t(.taxPortfolioDesc), symbol: Self.symbol
        ) {
            if let overview, tax.overview.error == nil {
                TaxYearSwitcherView(
                    overview: overview, availableYears: taxData?.yearCalculations.map(\.year) ?? [],
                    actions: tax.actions, shell: shell)
                // YearActionsMenu: filing and CSV export are visible buttons beside the switcher.
                if TaxYearPresentation.metadata(overview)["filing"]?.objectValue == nil {
                    Button(strings.t(.taxYearActionsMarkFiled), systemImage: "lock") { filing = true }
                        .buttonStyle(.visionOutline).disabled(tax.actions.isSaving)
                }
                Button(strings.t(.taxYearActionsExportCsv), systemImage: "arrow.down.document") {
                    EventTask.start { await tax.exportYearCsv() }
                }.buttonStyle(.visionOutline).disabled(tax.actions.isSaving || tax.isExporting)
                actionsMenu(overview)
            }
            // PortfolioTaxPage always shows the button; the sheet needs loaded data, so it waits for it.
            Button(strings.t(.taxManualAdjustments), systemImage: "slider.horizontal.3") {
                model.beginAdjustments(numberFormat: shell.settings.numberFormat)
            }.buttonStyle(.visionPrimary)
                .disabled(
                    !model.settingsLoaded || model.isSavingAdjustments || tax.actions.isSaving || data == nil
                        || model.error != nil)
        }
    }

    private func actionsMenu(_ overview: OpenAPI.BelgianTaxOverview) -> some View {
        let filed = TaxYearPresentation.metadata(overview)["filing"]?.objectValue != nil
        let frozen = overview.calculationSource == .frozen
        return Menu {
            Button(strings.t(data?.hasProfile == true ? "tax.menu.editProfile" : "tax.menu.setupProfile")) {
                tax.profile.begin(overview: overview)
            }
            Button(strings.t(.taxMenuCustomize), systemImage: "square.grid.2x2") { customize = true }
            Divider()
            Text(strings.t(.taxYearActionsMenuLabel, ["year": String(overview.year)]))
            if !filed {
                Button(
                    strings.t(frozen ? "tax.yearActions.unfreeze" : "tax.yearActions.freeze"), systemImage: "snowflake"
                ) {
                    EventTask.start { await perform(frozen ? .unfreeze : .freeze) }
                }
            } else {
                Button(strings.t(.taxYearActionsUnmarkFiled), systemImage: "lock.open") {
                    EventTask.start { await perform(.unfile) }
                }
            }
            Divider()
            Button(strings.t(.taxYearActionsViewHistory), systemImage: "clock.arrow.circlepath") { history = true }
                .disabled(!overview.hasSnapshot && !filed && !frozen)
            Button(strings.t(.taxYearActionsExportCsv), systemImage: "arrow.down.document") {
                EventTask.start { await tax.exportYearCsv() }
            }.disabled(tax.isExporting)
        } label: {
            Image(systemName: "ellipsis")
        }
        .visionMoreActionsMenu()
        .accessibilityLabel(strings.t(.taxMenuLabel))
        .disabled(tax.actions.isSaving || model.isSavingAdjustments)
    }

    @ViewBuilder private func content(_ data: PortfolioTaxDashboard, overview: OpenAPI.BelgianTaxOverview) -> some View
    {
        if overview.isHistorical { historicalBanner(overview) }
        if !data.isEmpty {
            // TaxDisclaimerBanner: an info `Alert`, not a titled card.
            VisionCallout(title: strings.t(.taxPortfolioDisclaimerTitle)) {
                Text(strings.t(.taxPortfolioDisclaimerText))
            }
        }
        if !data.unconvertedCurrencies.isEmpty {
            Text(strings.t(.taxFxUnavailable, ["currencies": data.unconvertedCurrencies.map(\.rawValue).joined(separator: ", ")]))
                .font(.visionFootnote).foregroundStyle(theme.warning)
        }
        if data.isEmpty {
            TaxCard {
                VisionEmptyState(
                    symbol: Self.symbol, title: strings.t(.taxNoData), description: strings.t(.taxNoDataDesc)
                ) {
                    Button(strings.t(.taxNoDataCta)) { shell.navigate(to: .portfolio(period: .all, fxNeutral: false)) }.buttonStyle(.visionOutline)
                }
            }
        } else {
            sectionHeading("tax.costsSection", description: "tax.costsHelp")
            if model.widgets.isVisible("summaryCards") { PortfolioTaxSummaryView(data: data, shell: shell) }
            // `grid-cols-1 gap-6 lg:grid-cols-2`: tax by asset class beside the tax and fee types.
            VisionResponsiveColumns(weights: [1, 1], loneChildSpans: false, alignRowHeights: true) {
                if model.widgets.isVisible("taxByAssetClass"), !data.taxByAssetClass.isEmpty {
                    PortfolioTaxAssetClassChart(data: data, shell: shell)
                }
                if model.widgets.isVisible("taxTypes"), !data.taxBreakdown.isEmpty || !data.feeBreakdown.isEmpty {
                    PortfolioTaxCostTypesView(data: data, shell: shell)
                }
                PortfolioTaxRecordedManualView(data: data, shell: shell)
            }
            if model.widgets.isVisible("yearlyTaxFeeTrend"), !data.yearlyCostTrend.isEmpty {
                PortfolioTaxMonthlyCostChart(data: data, shell: shell)
            }
            if model.widgets.isVisible("investmentBreakdown"), !data.investmentBreakdown.isEmpty {
                PortfolioTaxInvestmentBreakdownView(data: data, shell: shell)
            }
            Divider().padding(.top, 6)
            HStack(alignment: .top) {
                sectionHeading("tax.estimatesSection", description: "tax.estimatesHelp")
                Spacer()
                Button(
                    strings.t(data.hasProfile ? "tax.profile.edit" : "tax.profile.setup"),
                    systemImage: "slider.horizontal.3"
                ) {
                    tax.profile.begin(overview: overview)
                }.buttonStyle(.visionOutline).disabled(tax.actions.isSaving || model.isSavingAdjustments)
            }
            VisionResponsiveGrid {
                PortfolioTaxBudgetView(data: data, shell: shell)
                if model.widgets.isVisible("profileInputs"), let taxData {
                    PortfolioTaxProfileInputsView(inputs: taxData.currentInputs, overview: overview, shell: shell)
                }
            }
            if data.hasInKindIncomeUnclassified {
                Text(strings.t(.taxInKindIncomeUnclassified)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            }
            if model.widgets.isVisible("belgianRules") { PortfolioTaxRulesView(data: data, shell: shell) }
        }
    }

    private func historicalBanner(_ overview: OpenAPI.BelgianTaxOverview) -> some View {
        let status = TaxYearPresentation.status(overview)
        return TaxCard(title: strings.t(.taxHistoricalBannerTitle, of: status, ["year": String(overview.year)])) {
            Text(strings.t(.taxHistoricalBannerDesc, of: status, ["year": String(overview.year)]))
                .foregroundStyle(theme.secondaryLabel)
            if let reference = TaxYearPresentation.metadata(overview)["filing"]?["reference"]?.stringValue {
                Text(strings.t(.taxHistoricalBannerFiledReferencePrefix) + " " + reference).font(.visionCaption)
            }
            HStack {
                if status == TaxYearPresentation.estimate {
                    Button(strings.t(.taxHistoricalBannerCreateCta, ["year": String(overview.year)])) {
                        EventTask.start { await perform(.createSnapshot) }
                    }.disabled(tax.actions.isSaving)
                }
                Button(strings.t(.taxHistoricalBannerReturnCta, ["year": String(overview.liveYear)])) {
                    shell.replace(with: .portfolioTax(year: overview.liveYear))
                }
            }
        }
    }
    private func sectionHeading(_ title: String, description: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(title)).font(.visionCardTitle).accessibilityAddTraits(.isHeader)
            Text(strings.t(description)).foregroundStyle(theme.secondaryLabel)
        }
    }
    private func perform(_ action: TaxYearAction) async {
        if await tax.actions.perform(action) { await reload(force: true) }
    }
    private func reload(force: Bool = false) async {
        let destination = shell.destination
        let requested = requestedYear
        let requestedCurrency = currency
        guard let selected = await tax.loadYear(requested: requested, currency: TaxScreens.currency, force: force),
            !Task.isCancelled, shell.destination == destination, currency == requestedCurrency
        else { return }
        if selected != requested {
            shell.replace(with: .portfolioTax(year: selected))
            return
        }
        guard tax.overview.error == nil, let overview else { return }
        await model.load(year: overview.year, liveYear: overview.liveYear, currency: requestedCurrency, force: force)
    }
}
