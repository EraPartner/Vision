public import SwiftUI
public import VisionNativeCore

public struct ResearchChartBuilderView: View, Sendable {
    @Bindable var model: ResearchChartBuilderModel
    let shell: NativeShellModel
    @State private var showsOptions = false
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor
    public init(model: ResearchChartBuilderModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var controlsEnabled: Bool { model.isStorageLoaded && !model.isStorageAction }
    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                header
                layoutControls
                if model.state.series.isEmpty {
                    ResearchChartBuilderSeriesView(model: model, shell: shell, shortcutsEnabled: controlsEnabled)
                } else {
                    ResearchCard {
                        Text(strings.t(.researchBuilderChartHelp)).font(.visionCallout).foregroundStyle(
                            theme.secondaryLabel)
                        if model.isLoading || model.isPreparing && model.presentation == nil {
                            ProgressView().frame(maxWidth: .infinity).frame(height: 400)
                        } else if let presentation = model.presentation, !presentation.rows.isEmpty {
                            ResearchChartBuilderChart(
                                rows: presentation.rows, marks: priceMarks, logLeft: model.state.logLeft,
                                rebased: model.state.rebase, oscillator: nil, shell: shell)
                        } else {
                            emptyChart(height: 400)
                        }
                    }
                }
                if !model.state.series.isEmpty {
                    ResearchChartBuilderSeriesView(model: model, shell: shell)
                    oscillator
                }
            }.visionPageContent()
        }
        .overlay(alignment: .bottom) { ResearchChartBuilderNoticeView(model: model, shell: shell) }
        .visionDialog(
            isPresented: $model.isSaveDialogPresented,
            metrics: VisionDialogMetrics(maxWidth: nil, padding: 0, spacing: 0),
            accessibilityTitle: strings.t(.researchBuilderSaveAsTitle)
        ) { ResearchChartBuilderSaveSheet(model: model, shell: shell) }
        .visionConfirmationDialog(
            title: strings.t(
                model.pendingConfirmation == .share ? "research.builder.shareReplaceTitle" : "research.builder.newTitle"
            ),
            message: strings.t(
                model.pendingConfirmation == .share
                    ? "research.builder.shareReplaceDescription" : "research.builder.newDescription"),
            isPresented: Binding(get: { model.pendingConfirmation != nil }, set: { if !$0 { model.cancelPending() } })
        ) {
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { model.cancelPending() }
            VisionDialogAction(
                strings.t(
                    model.pendingConfirmation == .share ? "research.builder.openShared" : "research.builder.newChart")
            ) { model.confirmPending() }
        }
    }
    private var header: some View {
        VisionPageHeader(
            title: strings.t(.researchBuilderTitle), subtitle: strings.t(.researchBuilderSubtitle),
            symbol: VisionPageSymbol.of("/research/charts", fallback: "chart.bar.xaxis")
        ) {
            Menu {
                Button(strings.t(.researchBuilderNewChart)) { model.requestNew() }
                Button(strings.t(.researchBuilderCopyLink)) { EventTask.start { await model.copyShareLink() } }
                Divider()
                Button(strings.t(.researchBuilderDeleteSavedLayout), role: .destructive) {
                    EventTask.start { await model.deleteLayout() }
                }.disabled(model.activeLayout == nil)
            } label: {
                Image(systemName: "ellipsis")
            }
            .visionMoreActionsMenu().accessibilityLabel(strings.t(.researchBuilderMenu)).disabled(!controlsEnabled)
            Button {
                model.isSaveDialogPresented = true
            } label: {
                Label(strings.t(.researchBuilderSaveAs), systemImage: "square.and.arrow.down")
            }.buttonStyle(.visionPrimary).disabled(!controlsEnabled)
        }
    }
    private var layoutControls: some View {
        ResearchCard {
            VisionResponsiveColumns(weights: [1, 1], spacing: 16, loneChildSpans: false) {
                layoutPicker
                rangePicker
            }.disabled(!controlsEnabled)
            Group {
                Text(strings.t(storageKey)).font(.visionCaption).foregroundStyle(
                    model.storageStatus == .failed ? theme.destructive : theme.secondaryLabel)
            }.disabled(!controlsEnabled)
            if !model.isStorageLoaded && model.storageStatus == .failed {
                Button(strings.t(.commonRetry)) { EventTask.start { await model.retryStorageLoad() } }
                    .buttonStyle(.visionOutline)
            }
            DisclosureGroup(isExpanded: $showsOptions) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(strings.t(.researchBuilderDisplay)).font(.visionCallout.weight(.medium))
                    Toggle(strings.t(.researchBuilderLogScale), isOn: state(\.logLeft)).toggleStyle(.visionSwitch)
                    Toggle(strings.t(.researchBuilderRebase), isOn: state(\.rebase)).toggleStyle(.visionSwitch)
                    Divider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(strings.t(.researchBuilderPresets)).font(.visionCallout.weight(.medium))
                        Text(strings.t(model.presetRequirement(.priceVolume) ?? .researchBuilderPresetHelp))
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { presets }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 125))], alignment: .leading, spacing: 8) {
                            presets
                        }
                    }
                }.padding(.top, 12).disabled(!controlsEnabled)
            } label: {
                HStack {
                    Text(strings.t(.researchBuilderOptions))
                    if model.state.logLeft || model.state.rebase {
                        Text(
                            [
                                model.state.logLeft ? strings.t(.researchBuilderLogScale) : nil,
                                model.state.rebase ? strings.t(.researchBuilderRebase) : nil,
                            ].compactMap { $0 }.joined(separator: " · ")
                        ).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                }
            }
        }
    }
    private var layoutPicker: some View {
        var options = [VisionSelectOption(value: "", title: strings.t(.researchBuilderUnnamedDraft))]
        options += model.library.layouts.map { VisionSelectOption(value: $0.id, title: $0.name) }
        return VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(.researchBuilderLayout)).font(.visionCallout.weight(.medium)).foregroundStyle(theme.foreground)
            VisionSelect(
                selection: Binding(
                    get: { model.library.activeLayoutId ?? "" },
                    set: { model.selectLayout(id: $0.isEmpty ? nil : $0) }),
                options: options, accessibilityLabel: strings.t(.researchBuilderLayout), expands: true)
        }.frame(maxWidth: 320)
    }
    private var rangePicker: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(strings.t(.researchBuilderRange)).font(.visionCallout.weight(.medium)).foregroundStyle(theme.foreground)
            VisionSegmentedControl(
                selection: Binding(
                    get: { model.state.range },
                    set: { range in
                        var candidate = model.state
                        candidate.range = range
                        model.state = candidate
                    }),
                values: ResearchRangeOption.research.map(\.range),
                title: { strings.t(.researchRange, of: $0) }, size: .sm, compact: true
            ).fixedSize().accessibilityLabel(strings.t(.researchBuilderRange))
        }
    }
    private var presets: some View {
        ForEach(ResearchChartBuilderPreset.allCases, id: \.self) { name in
            Button(strings.t(.researchBuilderPreset, of: name.rawValue)) { model.preset(name) }
                .buttonStyle(.vision(.outline, size: .sm))
                .disabled(!model.canApply(name))
        }
    }
    private var storageKey: String {
        switch model.storageStatus {
        case .saved: "research.builder.savedLocally"
        case .failed: "research.builder.storageFailed"
        case .loading, .saving: "research.builder.savingLocally"
        }
    }
    private var oscillator: some View {
        ResearchCard {
            HStack {
                Text(strings.t(.researchBuilderOscillator)).font(.researchCardTitle)
                Spacer()
                VisionSelect(
                    selection: state(\.oscillator),
                    options: [
                        VisionSelectOption(value: ResearchChartOscillator.off, title: strings.t(.researchBuilderOscNone)),
                        VisionSelectOption(value: ResearchChartOscillator.rsi, title: "RSI"),
                        VisionSelectOption(value: ResearchChartOscillator.macd, title: "MACD"),
                    ], accessibilityLabel: strings.t(.researchBuilderOscillator)
                ).frame(width: 135).disabled(!controlsEnabled)
            }
            if model.state.oscillator != .off {
                if model.isLoading || model.isPreparing && model.presentation == nil {
                    ProgressView().frame(maxWidth: .infinity).frame(height: 160)
                } else if let presentation = model.presentation, !presentation.oscillatorRows.isEmpty {
                    ResearchChartBuilderChart(
                        rows: presentation.oscillatorRows, marks: oscillatorMarks, logLeft: false, rebased: false,
                        oscillator: model.state.oscillator, shell: shell)
                } else {
                    emptyChart(height: 160)
                }
            }
        }
    }
    private func emptyChart(height: CGFloat) -> some View {
        Text(strings.t(.marketNoChartData)).foregroundStyle(theme.secondaryLabel).frame(maxWidth: .infinity).frame(
            height: height)
    }
    private func state<Value>(_ path: WritableKeyPath<ResearchChartBuilderState, Value>) -> Binding<Value> {
        .init(
            get: { model.state[keyPath: path] },
            set: { value in
                var candidate = model.state
                candidate[keyPath: path] = value
                model.state = candidate
            })
    }
    private var priceMarks: [ResearchChartBuilderMark] {
        // Overlaid securities are peers; one security has a main line, its price.
        let prices = model.state.series.filter { $0.field == .price }
        let primaryId = prices.count == 1 ? prices.first?.id : nil
        var marks = model.state.series.enumerated().map { index, series in
            ResearchChartBuilderMark(
                id: series.id,
                label: strings.authored(series.label) + (series.field == .volume ? " " + strings.t(.researchBuilderVolume) : ""),
                kind: series.type == .candlestick && series.field != .price ? .line : series.type, axis: series.axis,
                color: ResearchCompareStyle.color(index, palette: theme.palette), pattern: pattern(index),
                opacity: series.field == .volume ? 0.4 : series.type == .bar ? 0.5 : 0.18,
                primary: series.id == primaryId)
        }
        for (index, indicator) in model.state.indicators.enumerated() {
            let color = ResearchCompareStyle.color(model.state.series.count + index, palette: theme.palette)
            let label =
                indicator.type.label + "(" + String(indicator.period)
                + ")"
            // On the scale of the series it is computed from.
            let axis = model.state.series.first { $0.id == indicator.seriesId }?.axis ?? .left
            marks.append(
                .init(
                    id: indicator.id, label: label, kind: .line, axis: axis, color: color,
                    pattern: pattern(model.state.series.count + index)))
            if indicator.type == .bollinger {
                marks.append(
                    .init(
                        id: indicator.id + "_u", label: label + " ↑", kind: .line, axis: axis, color: color,
                        dashed: true, width: 1))
                marks.append(
                    .init(
                        id: indicator.id + "_l", label: label + " ↓", kind: .line, axis: axis, color: color,
                        dashed: true, width: 1))
            }
        }
        return marks
    }
    /// The dashes of a line, by its place among the series and the indicators.
    private func pattern(_ index: Int) -> ChartPattern? { withoutColor ? .line(index) : nil }
    private var oscillatorMarks: [ResearchChartBuilderMark] {
        model.state.oscillator == .rsi
            ? [.init(id: "rsi", label: "RSI(14)", kind: .line, axis: .left, color: theme.primary)]
            : [
                .init(id: "macd", label: "MACD", kind: .line, axis: .left, color: theme.primary),
                .init(
                    id: "signal", label: strings.t(.researchBuilderMacdSignal), kind: .line, axis: .left,
                    color: Color(token: theme.palette.accent), dashed: true),
            ]
    }
}
