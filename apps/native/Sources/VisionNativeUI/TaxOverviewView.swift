public import SwiftUI
public import VisionNativeCore

public struct TaxOverviewView: View, Sendable {
    let screens: TaxScreens
    let shell: NativeShellModel
    @State private var customize = false
    @State private var filing = false
    @State private var history = false
    @Environment(\.visionTheme) private var theme

    public init(screens: TaxScreens, shell: NativeShellModel) {
        self.screens = screens
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var overview: OpenAPI.BelgianTaxOverview? {
        guard let value = screens.overview.overview, value.year == (requestedYear ?? value.liveYear) else { return nil }
        return value
    }
    private var data: TaxDashboardData? {
        guard let data = screens.dashboard.data, data.year == overview?.year,
            data.currency == TaxScreens.currency
        else { return nil }
        return data
    }
    private var requestedYear: Int? {
        guard case .tax(let year) = shell.destination else { return nil }
        return year
    }

    public var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                header
                if let error = screens.routeLoadError ?? screens.overview.error ?? screens.dashboard.error {
                    Text(strings.t(.taxPageLoadError, ["msg": error])).foregroundStyle(theme.destructive)
                    Button(strings.t(.commonRetry)) { EventTask.start { await reload(force: true) } }
                        .buttonStyle(.visionOutline)
                } else if screens.overview.isLoading || screens.dashboard.isLoading || overview == nil {
                    // The pages' shared cold-load skeleton, not a lone spinner (UI audit #305).
                    PageCardsSkeleton(loadingLabel: strings.t(.commonLoading))
                } else if let overview {
                    content(overview)
                }
                if let failure = screens.actions.computeFailure {
                    // YearActionsMenu's notice: the title, then the server's reason.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(strings.t(.taxYearActionsComputeFailed, ["year": String(failure.year)]))
                        Text(failure.detail).font(.visionFootnote)
                    }
                    .foregroundStyle(theme.destructive)
                } else if let error = screens.actions.error ?? screens.exportError ?? screens.liveYearError ?? screens.profileOpenError
                    ?? screens.profile.error
                {
                    Text(error).foregroundStyle(theme.destructive)
                }
            }.visionPageContent(maxWidth: VisionPageLayout.dashboardWidth)
        }
        .task(id: DestinationURL.encode(shell.destination) + shell.settings.defaultCurrency.rawValue + String(shell.settingsRevision)) {
            await reload()
        }
        .onDisappear { screens.printLocalState = .init() }
        .onChange(of: screens.profile.isPresented) { _, presented in
            if !presented { EventTask.start { await reload(force: true) } }
        }
        .onChange(of: screens.overview.overview) { _, value in
            screens.dashboard.invalidate()
            if let value {
                EventTask.start {
                    await screens.dashboard.load(
                        year: value.year, currency: TaxScreens.currency, force: true)
                }
            }
        }
        .modifier(TaxDeductionsConfirmation(host: overview.map { deductionsView($0) }))
        .visionDialog(isPresented: $customize, metrics: .init(maxWidth: nil, padding: 0, spacing: 0)) {
            TaxWidgetsSheet(model: screens.widgets, strings: strings)
        }
        .visionDialog(isPresented: $filing, metrics: .init(maxWidth: nil, padding: 0, spacing: 0)) {
            if let overview { TaxMarkFiledSheet(overview: overview, actions: screens.actions, shell: shell) }
        }
        .visionDialog(isPresented: $history, metrics: .init(maxWidth: nil, padding: 0, spacing: 0)) {
            if let overview { TaxHistorySheet(overview: overview, shell: shell) }
        }
        // `SheetContent sm:max-w-lg`, `p-0`.
        .visionSideSheet(
            isPresented: Binding(
                get: { screens.profile.isPresented },
                set: { value in if !value { EventTask.start { await screens.profile.close() } } }),
            metrics: .sideSheet(maxWidth: 512)
        ) {
            TaxProfileSheet(
                model: screens.profile, shell: shell,
                onUnfile: { await screens.unfileProfileYear() })
        }
    }
    private var header: some View {
        VisionPageHeader(
            title: strings.t(.taxPageTitle),
            subtitle: "",
            symbol: Self.symbol
        ) {
            if let overview, screens.overview.error == nil, screens.dashboard.error == nil {
                actionsMenu(overview)
                Button(
                    strings.t(overview.hasProfile ? "tax.profile.edit" : "tax.profile.setup"),
                    systemImage: "slider.horizontal.3"
                ) {
                    openProfile(overview)
                }.buttonStyle(.visionPrimary).disabled(screens.actions.isSaving)
            }
        }
    }
    /// `PAGE_ICONS["/tax"]` (Landmark).
    static var symbol: String {
        NavigationRegistry.matchItem(path: "/tax")?.symbol ?? "building.columns"
    }
    @ViewBuilder private func yearActionButtons(_ overview: OpenAPI.BelgianTaxOverview) -> some View {
        if TaxYearPresentation.metadata(overview)["filing"]?.objectValue == nil {
            Button(strings.t(.taxYearActionsMarkFiled), systemImage: "lock") { filing = true }
                .buttonStyle(.visionOutline).disabled(screens.actions.isSaving)
        }
        Button(strings.t(.taxYearActionsExportCsv), systemImage: "arrow.down.document") {
            EventTask.start { await screens.exportYearCsv() }
        }
        .buttonStyle(.visionOutline).disabled(screens.actions.isSaving || screens.isExporting)
    }
    private func actionsMenu(_ overview: OpenAPI.BelgianTaxOverview) -> some View {
        let meta = TaxYearPresentation.metadata(overview)
        let filed = meta["filing"]?.objectValue != nil
        let frozen = overview.calculationSource == .frozen
        return Menu {
            yearActionButtons(overview)
            Button(strings.t(.taxMenuExportPdf), systemImage: "arrow.down.document") { shell.openTaxReport() }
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
        } label: {
            Image(systemName: "ellipsis")
        }
        .visionMoreActionsMenu()
        .accessibilityLabel(strings.t(.taxMenuLabel)).disabled(screens.actions.isSaving)
    }
    @ViewBuilder private func content(_ overview: OpenAPI.BelgianTaxOverview) -> some View {
        TaxMastheadView(
            overview: overview, actions: screens.actions, shell: shell,
            availableYears: data?.yearCalculations.map(\.year) ?? [])
        if screens.widgets.isVisible("trendStrip") {
            TaxTrendStripView(model: screens.dashboard, overview: overview, shell: shell)
        }
        disclaimer(overview)
        // `tax.fxUnavailable`: amounts without a stored rate are left out, not converted 1:1 (#308).
        if let currencies = data?.unconvertedCurrencies, !currencies.isEmpty {
            Text(strings.t(.taxFxUnavailable, ["currencies": currencies.map(\.rawValue).joined(separator: ", ")]))
                .font(.visionFootnote)
                .foregroundStyle(theme.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
        // From 1 January until the new amounts are in the app, and for a year before the first table.
        if let data, let table = data.tableYear {
            Text(strings.t(.taxYearlyApproximatedNote, ["year": String(data.year), "table": String(table)]))
                .font(.visionFootnote)
                .foregroundStyle(theme.warning)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let data {
            if data.isEmpty {
                TaxCard {
                    VisionEmptyState(
                        symbol: "person.crop.circle.badge.plus", title: strings.t(.taxNoProfileTitle),
                        description: strings.t(.taxNoProfileDesc)
                    ) {
                        Button(strings.t(.taxProfileSetup)) { openLiveProfile(overview) }.buttonStyle(.visionPrimary)
                    }
                }
            } else {
                if screens.widgets.isVisible("summaryCards") {
                    TaxComputationFlowView(
                        overview: overview, shell: shell, portfolioTaxes: data.portfolioTaxesForYear,
                        totalIncludingPortfolio: data.totalTaxIncludingPortfolio,
                        totalIncludingProperty: data.totalTaxIncludingPropertyEstimate)
                }
                // `grid-cols-1 gap-6 lg:grid-cols-2`: the income tax breakdown beside the tax rules.
                VisionResponsiveGrid {
                    if screens.widgets.isVisible("pitBreakdown") {
                        TaxPITBreakdownView(
                            overview: overview, shell: shell, portfolioTaxes: data.portfolioTaxesForYear,
                            totalIncludingPortfolio: data.totalTaxIncludingPortfolio,
                            totalIncludingProperty: data.totalTaxIncludingPropertyEstimate,
                            onExpandedChange: { screens.printLocalState.pitExpanded = $0 })
                    }
                    if screens.widgets.isVisible("taxRules") {
                        TaxRulesView(
                            strings: strings, onExpandedChange: { screens.printLocalState.rulesExpanded = $0 })
                    }
                }
                if screens.widgets.isVisible("householdBreakdown") {
                    TaxHouseholdBreakdownView(
                        overview: overview, data: data, shell: shell,
                        onExpandedChange: { screens.printLocalState.householdExpanded = $0 })
                }
                VisionResponsiveGrid {
                    if screens.widgets.isVisible("incomeBreakdown") {
                        TaxMonthlyIncomeView(
                            model: screens.dashboard, overview: overview, shell: shell,
                            openIncomeSources: { openProfile(overview, step: .incomeSources) })
                    }
                    TaxCurrentInputsView(overview: overview, data: data, shell: shell)
                    SuggestedDeductionsView(
                        suggestions: data.suggestions, shell: shell,
                        // SuggestedDeductionsCard opens the live profile on its Deductions step.
                        onEditProfile: { openLiveProfile(overview, step: .exemptions) })
                    deductions(overview)
                }
                if screens.widgets.isVisible("yearComparison") {
                    TaxYearComparisonView(
                        model: screens.dashboard, overview: overview, shell: shell,
                        onComparisonChange: { screens.printLocalState.comparisonYear = $0 })
                }
                if screens.widgets.isVisible("yearlyOverview") {
                    TaxYearlyOverviewView(
                        model: screens.dashboard, overview: overview, shell: shell,
                        openIncomeSources: { openProfile(overview, step: .incomeSources) })
                }
                automation
            }
        }
    }
    private func disclaimer(_ overview: OpenAPI.BelgianTaxOverview) -> some View {
        let notes = householdNotes(overview)
        return VStack(alignment: .leading, spacing: 12) {
            if !notes.isEmpty {
                VisionCallout(title: strings.t(.taxReviewInputs)) {
                    VStack(alignment: .leading, spacing: 8) {
                        VisionBulletList(items: notes)
                        if !overview.isHistorical {
                            Button(strings.t(.taxProfileEdit)) { openProfile(overview) }
                                .buttonStyle(.vision(.outline, size: .sm))
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(strings.t(.taxDisclaimerTitle)).fontWeight(.medium)
                Text(strings.t(.taxDisclaimerText)).fixedSize(horizontal: false, vertical: true)
            }
            .font(.visionFootnote)
            .foregroundStyle(theme.secondaryLabel)
        }
    }
    /// `householdNotes`: the unreadable-household line, then one line per issue code.
    private func householdNotes(_ overview: OpenAPI.BelgianTaxOverview) -> [String] {
        var notes: [String] = []
        if overview.storedValueInvalid { notes.append(strings.t(.taxHouseholdStoredUnreadable)) }
        if !overview.isHistorical {
            notes += uniqueIssues(overview).map {
                strings.t(.taxHouseholdIssueSeverity, of: $0.severity.rawValue) + ": "
                    + strings.t(.taxHouseholdIssue, of: $0.code.rawValue)
            }
        }
        return notes
    }
    private func uniqueIssues(_ overview: OpenAPI.BelgianTaxOverview) -> [OpenAPI.BelgianTaxHouseholdTaxIssue] {
        var seen = Set<OpenAPI.BelgianTaxHouseholdTaxIssue.Code>()
        return overview.result.issues.filter { seen.insert($0.code).inserted }
    }
    @ViewBuilder private func deductions(_ overview: OpenAPI.BelgianTaxOverview) -> some View {
        deductionsView(overview)
    }
    /// The two deduction cards use the live household, including on historical views.
    private func deductionsView(_ overview: OpenAPI.BelgianTaxOverview) -> TaxDeductionsView {
        TaxDeductionsView(
            model: screens.deductions, shell: shell,
            household: try? TaxValue(encoding: overview.liveHousehold),
            canApply: !screens.actions.isSaving && !overview.storedValueInvalid && !screens.profile.isPresented,
            onApply: { try await screens.applyDeduction($0) })
    }
    private var automation: some View {
        TaxCard(title: strings.t(.taxAutomationTitle), small: true) {
            Text(strings.t(.taxAutomationAutomatic) + ": " + strings.t(.taxAutomationAutomaticDesc))
            Text(strings.t(.taxAutomationManualLabel) + ": " + strings.t(.taxAutomationManualDesc))
            Text(strings.t(.taxAutomationInvestmentLabel) + ": " + strings.t(.taxAutomationInvestmentDesc))
        }
    }
    private func openProfile(_ overview: OpenAPI.BelgianTaxOverview, step: TaxProfileStep = .household) {
        screens.profile.begin(overview: overview, initialStep: step)
    }
    private func openLiveProfile(_ overview: OpenAPI.BelgianTaxOverview, step: TaxProfileStep = .household) {
        EventTask.start { await screens.openLiveProfile(initialStep: step) }
    }
    private func perform(_ action: TaxYearAction) async {
        if await screens.actions.perform(action) { await reload(force: true) }
    }
    private func reload(force: Bool = false) async {
        let destination = shell.destination
        let requested = requestedYear
        let currency = TaxScreens.currency
        guard let selected = await screens.loadYear(requested: requested, currency: currency, force: force),
            !Task.isCancelled, shell.destination == destination, TaxScreens.currency == currency
        else { return }
        if selected != requested { shell.replace(with: .tax(year: selected)) }
    }
}
