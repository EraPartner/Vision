import SwiftUI
import VisionNativeCore

extension SavedChartsModel {
    /// `max-w-4xl` form plus preview, padded and fitted by the sheet itself.
    static var builderMetrics: VisionDialogMetrics { VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0) }
}

struct SavedChartsView: View {
    let model: SavedChartsModel
    let snapshot: StatisticsSnapshot
    let settings: NativeAppSettings
    let strings: any Localizing
    /// `lg:grid-cols-2`: two chart cards per row on a wide window.
    var isLarge = true
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
            header
            if model.isLoading {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if model.charts.isEmpty {
                emptyState
            } else {
                chartGrid
            }
            if let error = model.error { Text(error).foregroundStyle(theme.destructive) }
        }
        .task(id: snapshot) {
            await model.appear(snapshot: snapshot, currency: LedgerCurrency.display(settings), strings: strings)
        }
        // The buttons decide: `confirmDelete()` reads `pendingDelete`, so a dismissal must not
        // clear it before the confirming task runs.
        .visionAlert(
            title: strings.t(.customChartDeleteTitle),
            message: { pending in strings.t(.customChartDeleteDesc, ["name": pending.chart.name]) },
            item: Binding(get: { model.pendingDelete.map(PendingChartDeletion.init) }, set: { _ in })
        ) { _ in
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.pendingDelete = nil }
            VisionDialogAction(strings.t(.commonDelete), role: .destructive) {
                EventTask.start { await model.confirmDelete() }
            }
        }
    }

    /// The section heading (`customChart.tab` over the saved count) and the "New chart" button.
    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 0) {
                Text(strings.t(.customChartTab)).font(Font.visionTitle3).accessibilityAddTraits(.isHeader)
                if !model.charts.isEmpty {
                    Text(strings.tc("customChart.savedCount", model.charts.count))
                        .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }
            }
            Spacer()
            if !model.charts.isEmpty {
                Button { model.begin() } label: {
                    Label(strings.t(.customChartNewChart), systemImage: "plus")
                }
                .buttonStyle(.visionPrimary).controlSize(.small)
            }
        }
    }
    /// The empty card: icon, title, description and a primary "create your first chart" button.
    private var emptyState: some View {
        AdminCard(padding: VisionPageLayout.padding) {
            VisionEmptyState(
                symbol: "chart.line.uptrend.xyaxis", title: strings.t(.customChartEmptyTitle),
                description: strings.t(.customChartEmptyDesc)
            ) {
                Button { model.begin() } label: {
                    Label(strings.t(.customChartCreateFirst), systemImage: "plus")
                }
                .buttonStyle(.visionPrimary)
            }
        }
    }
    private var chartGrid: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(), spacing: VisionPageLayout.spacing, alignment: .top),
                count: isLarge ? 2 : 1),
            alignment: .leading, spacing: VisionPageLayout.spacing
        ) {
            ForEach(model.charts, id: \.id) { chart in chartCard(chart) }
        }
    }
    /// The row's actions, in its ••• menu and on a right click.
    @ViewBuilder
    private func chartActions(_ chart: OpenAPI.SavedChart) -> some View {
        Button(strings.t(.commonEdit)) { model.begin(chart: chart) }
        Button(strings.t(.commonDelete), role: .destructive) { model.pendingDelete = chart }
    }

    private func chartCard(_ chart: OpenAPI.SavedChart) -> some View {
        AdminCard(padding: VisionPageLayout.padding) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(chart.name).font(Font.visionTitle3).lineLimit(1)
                    Spacer()
                    Menu {
                        chartActions(chart)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuIndicator(.hidden)
                    .accessibilityLabel(strings.t(.customChartMenu, ["name": chart.name]))
                }
                if let dataset = model.datasets[chart.id] {
                    let point = model.points[String(chart.id.rawValue)]
                    // The hovered point is read in a scope of its own: a hover keeps the other charts.
                    ObservationScope {
                        CustomChartPlot(
                            dataset: dataset, kind: CustomChartDraft(chart: chart).kind, settings: settings,
                            strings: strings,
                            selection: Binding(get: { point.selection }, set: { point.selection = $0 }),
                            range: Binding(get: { point.rangeStart }, set: { point.rangeStart = $0 }))
                    }
                } else if let error = model.errors[chart.id] {
                    Text(error).foregroundStyle(theme.destructive)
                } else {
                    ProgressView()
                }
            }
        }
        .contextMenu { chartActions(chart) }
    }
}

/// A saved chart awaiting delete confirmation; `SavedChart` has no `Identifiable` conformance.
private struct PendingChartDeletion: Identifiable {
    let chart: OpenAPI.SavedChart
    var id: SavedChartID { chart.id }
}

struct CustomChartPlot: View {
    let dataset: CustomChartDataset
    let kind: CustomChartKind
    let settings: NativeAppSettings
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme
    private let externalSelection: Binding<String?>?
    private let externalRange: Binding<String?>?
    @State private var localSelection: String?
    @State private var localRange: String?
    private var selection: Binding<String?> { externalSelection ?? $localSelection }
    private var range: Binding<String?> { externalRange ?? $localRange }
    init(
        dataset: CustomChartDataset, kind: CustomChartKind, settings: NativeAppSettings, strings: any Localizing,
        selection: Binding<String?>? = nil, range: Binding<String?>? = nil
    ) {
        self.dataset = dataset
        self.kind = kind
        self.settings = settings
        self.strings = strings
        externalSelection = selection
        externalRange = range
    }
    private var entities: [CustomChartEntity] {
        dataset.entities.map { entity in
            entity.id == "other"  // lint:allow string-literal-compare the id the data gives the rest
                ? CustomChartEntity(id: entity.id, name: strings.t(.customChartOther), values: entity.values) : entity
        }
    }
    private var series: [InsightChartSeries] {
        entities.map { entity in
            InsightChartSeries(
                id: entity.id, label: entity.name,
                points: dataset.periods.map { InsightChartPoint(key: $0, value: entity.values[$0] ?? 0) })
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if dataset.usesHistoricalFallback {
                Text(
                    strings.t(
                        "customChart.historicalFxFallback",
                        ["currencies": dataset.fallbackCurrencies.isEmpty ? "—" : dataset.fallbackCurrencies.map(\.rawValue).joined(separator: ", ")]
                    )
                ).font(.visionCaption).foregroundStyle(theme.warning)
            }
            // No stored rate at all: left out, never added 1:1 (ADR-216).
            if dataset.unconvertedCount > 0 {
                Text(strings.tc("common.fxUnavailableTransactions", dataset.unconvertedCount))
                    .font(.visionFootnote).foregroundStyle(theme.warning)
            }
            if dataset.entities.isEmpty {
                // CustomChart's empty body: a compact EmptyState (TrendingUp) centred in `h-[300px]`
                // that says what to add for a preview.
                VisionEmptyState(
                    symbol: "chart.line.uptrend.xyaxis", title: strings.t(.customChartNoSeriesPrompt), compact: true
                ) {
                    EmptyView()
                }
                .frame(maxWidth: .infinity)
                .frame(height: 300)
            } else if kind == .rankedBar {
                InsightRankedChart(
                    rows: entities, settings: settings, currency: LedgerCurrency.display(settings), strings: strings,
                    initialSelection: selection.wrappedValue, onSelectionChange: { selection.wrappedValue = $0 })
            } else {
                InsightTimelineChart(
                    series: series, currency: LedgerCurrency.display(settings), settings: settings,
                    title: strings.t(.customChartBuilderPreview), bars: kind.chartType == .bar,
                    areas: kind.chartType == .area,
                    stackedBars: kind == .stackedBar, stackedAreas: kind == .stackedArea, legend: .bottomCenter,
                    selection: selection,
                    rangeStart: range)
            }
        }
    }
}

/// The chart editor dialog. `StatisticsView` presents it (`StatisticsView.presentsChartBuilder`),
/// because a presenter sizes its overlay to the view it modifies and this view is only as tall as
/// its content: attached here, the dialog was clipped to the height of the empty "Saved charts" tab.
struct CustomChartBuilderSheet: View {
    let model: SavedChartsModel
    let snapshot: StatisticsSnapshot
    let settings: NativeAppSettings
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme
    private var draft: CustomChartDraft { model.draft ?? CustomChartDraft() }
    private func binding<Value>(_ keyPath: WritableKeyPath<CustomChartDraft, Value>) -> Binding<Value> {
        Binding(
            get: { draft[keyPath: keyPath] },
            set: { value in
                guard var next = model.draft else { return }
                next[keyPath: keyPath] = value
                model.draft = next
            })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: strings.t(
                    model.editingId == nil ? "customChart.builder.createTitle" : "customChart.builder.editTitle"),
                description: strings.t(.customChartBuilderDesc), closeLabel: strings.t(.commonClose),
                onClose: { model.close() }
            ).disabled(model.isSaving)
            // `grid lg:grid-cols-2 gap-6`: the form on the left, the live preview on the right.
            HStack(alignment: .top, spacing: 24) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("customChart.builder.name")
                            TextField(strings.t(.customChartBuilderName), text: binding(\.name)).textFieldStyle(
                                .vision)
                            if draft.nameIsReserved {
                                Text(strings.t(.customChartBuilderNameReserved)).font(.visionFootnote)
                                    .foregroundStyle(theme.destructive)
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("customChart.chartType")
                            VisionSelect(
                                selection: binding(\.kind),
                                options: CustomChartKind.allCases.map {
                                    VisionSelectOption(value: $0, title: strings.t($0.labelKey))
                                }, accessibilityLabel: strings.t(.customChartChartType), expands: true)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            fieldLabel("customChart.timeBucket")
                            VisionSegmentedControl(
                                selection: binding(\.timeBucket),
                                options: [
                                    VisionSegmentOption(
                                        value: OpenAPI.SavedChart.TimeBucket.monthly,
                                        title: strings.t(.customChartMonthly)),
                                    VisionSegmentOption(
                                        value: OpenAPI.SavedChart.TimeBucket.yearly,
                                        title: strings.t(.customChartYearly)),
                                ]
                            ).accessibilityLabel(strings.t(.customChartTimeBucket))
                        }
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 6) {
                                fieldLabel("customChart.dateFrom")
                                dateField(\.dateRangeStart, key: "customChart.dateFrom")
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 6) {
                                fieldLabel("customChart.dateTo")
                                dateField(\.dateRangeEnd, key: "customChart.dateTo")
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                        entitySection(
                            title: "customChart.categoriesLabel", allKey: "customChart.allCategories",
                            addKey: "customChart.addCategory",
                            all: binding(\.allCategories), selected: binding(\.categoryIds), options: categoryOptions,
                            fallbackName: { model.seriesName("cat:\($0.rawValue)") })
                        entitySection(
                            title: "customChart.recipientsLabel", allKey: "customChart.allRecipients",
                            addKey: "customChart.addRecipient",
                            all: binding(\.allRecipients), selected: binding(\.recipientIds),
                            options: model.recipients.map { ChartPickerOption(id: $0.id, name: $0.name) },
                            fallbackName: { model.seriesName("rec:\($0.rawValue)") })
                        entitySection(
                            title: "customChart.tagsLabel", allKey: "customChart.allTags", addKey: "customChart.addTag",
                            all: binding(\.allTags), selected: binding(\.tagIds),
                            options: model.tags.map { ChartPickerOption(id: $0.id, name: "#" + $0.slug) },
                            fallbackName: { model.seriesName("tag:\($0.rawValue)") })
                    }.padding(.horizontal, 1).padding(.trailing, 8)
                }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 8) {
                    Text(strings.t(.customChartBuilderPreview)).font(.headline).foregroundStyle(theme.foreground)
                        .accessibilityAddTraits(.isHeader)
                    if model.isPreviewLoading {
                        ProgressView().frame(maxWidth: .infinity).frame(height: 240)
                    } else if let preview = model.preview {
                        CustomChartPlot(dataset: preview, kind: draft.kind, settings: settings, strings: strings)
                    } else if let error = model.previewError {
                        Text(error).foregroundStyle(theme.destructive)
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if let error = model.saveError { Text(error).foregroundStyle(theme.destructive) }
            VisionDialogFooter {
                Button(strings.t(.commonCancel)) { model.close() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(.visionOutline).disabled(model.isSaving)
                Button(strings.t(model.isSaving ? "customChart.saving" : "customChart.builder.save")) {
                    EventTask.start { await model.save() }
                }
                .buttonStyle(.visionPrimary).keyboardShortcut(.defaultAction).disabled(
                    !draft.canSave || model.isSaving)
            }
        }.visionDialogPadding().visionDialogFrame(width: 896, height: 740).visionInteractiveDismissDisabled(model.isSaving)
            .task(id: model.draft) { await model.refreshPreview() }
    }
    /// The web `Label`: `type-body font-medium text-label-primary` above its control.
    private func fieldLabel(_ key: String) -> some View {
        Text(strings.t(key)).font(.visionBody.weight(.medium)).foregroundStyle(theme.foreground)
    }
    private var categoryOptions: [ChartPickerOption<CategoryID>] {
        snapshot.categories(metric: .absolute).compactMap { row in
            row.categoryIds.first.map { ChartPickerOption(id: $0, name: row.name) }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private func dateField(_ keyPath: WritableKeyPath<CustomChartDraft, String?>, key: String) -> some View {
        VisionDateField(
            day: draft[keyPath: keyPath].flatMap(day), placeholder: strings.t(key), allowClear: true,
            settings: settings, strings: strings, calendar: PlannedDates.local
        ) { next in binding(keyPath).wrappedValue = next?.text(format: .isoDate) }
        .accessibilityLabel(strings.t(key))
    }
    private func day(_ value: String) -> PlannedDay? {
        guard AccountDates.isYmd(value) else { return nil }
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return PlannedDay(year: parts[0], month: parts[1], day: parts[2])
    }
    private func entitySection<ID: Hashable>(
        title: String, allKey: String, addKey: String, all: Binding<Bool>, selected: Binding<[ID]>,
        options: [ChartPickerOption<ID>], fallbackName: @escaping (ID) -> String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(strings.t(title)).font(.visionBody.weight(.medium)).foregroundStyle(theme.foreground)
                Spacer()
                Toggle(strings.t(allKey), isOn: all).toggleStyle(.visionSwitch)
                    .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            }
            if all.wrappedValue {
                Text(strings.t(.customChartAllHint)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            } else {
                ChartEntityPicker(title: strings.t(addKey), options: options, selection: selected, strings: strings)
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(selected.wrappedValue, id: \.self) { id in
                            let name = options.first { $0.id == id }?.name
                                ?? fallbackName(id) ?? strings.t(.txPageFieldUnknown)
                            Button {
                                selected.wrappedValue.removeAll { $0 == id }
                            } label: {
                                Label(name, systemImage: "xmark")
                            }
                            .buttonStyle(.visionOutline).controlSize(.small)
                            .accessibilityLabel(strings.t(.customChartRemoveSeries, ["name": name]))
                        }
                    }
                }
            }
        }
    }
}

private struct ChartPickerOption<ID: Hashable>: Identifiable {
    let id: ID
    let name: String
}
private struct ChartEntityPicker<ID: Hashable>: View {
    let title: String
    let options: [ChartPickerOption<ID>]
    @Binding var selection: [ID]
    let strings: any Localizing
    @State private var isOpen = false
    @State private var search = ""
    @Environment(\.visionTheme) private var theme
    var body: some View {
        // `Button variant="outline" role="combobox" className="w-full justify-between"`.
        Button {
            isOpen.toggle()
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.visionCaption)
                    Text(title).fixedSize()
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down").font(.visionCaption).opacity(0.5)
                }
                Text(title).font(.visionFootnote).frame(maxWidth: .infinity, alignment: .leading)
            }.font(.visionBody).foregroundStyle(theme.secondaryLabel).frame(maxWidth: .infinity)
        }.buttonStyle(.visionOutline).accessibilityLabel(title)
            .popover(isPresented: $isOpen) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField(strings.t(.tableSearchAllColumns), text: $search).textFieldStyle(.vision)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(options.filter { search.isEmpty || $0.name.localizedStandardContains(search) }) {
                                option in
                                Button {
                                    if selection.contains(option.id) {
                                        selection.removeAll { $0 == option.id }
                                    } else {
                                        selection.append(option.id)
                                    }
                                } label: {
                                    HStack {
                                        Text(option.name)
                                        Spacer()
                                        if selection.contains(option.id) { Image(systemName: "checkmark") }
                                    }
                                    .padding(5).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }.frame(height: 240)
                }.padding(12).frame(width: 340)
            }
    }
}
