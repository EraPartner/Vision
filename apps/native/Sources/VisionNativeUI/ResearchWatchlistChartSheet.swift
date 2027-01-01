import Charts
import SwiftUI
import VisionNativeCore

struct ResearchWatchlistChartSheet: View {
    let model: ResearchWatchlistModel
    /// The item being charted. The dialog keeps it through its exit motion, after the model has
    /// already cleared `selectedItem`.
    let item: ResearchWatchlistItem
    let shell: NativeShellModel
    @FocusState private var targetFocused: Bool
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(item.name).font(.visionCardTitle).foregroundStyle(theme.foreground)
                    .accessibilityAddTraits(.isHeader)
                if let symbol = item.symbol {
                    Text(symbol).font(.visionCaption.monospaced()).foregroundStyle(theme.secondaryLabel)
                }
                Spacer()
                VisionDialogCloseButton(label: strings.t(.commonClose)) { model.closeChart() }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 14) {
                        target(item).frame(maxWidth: .infinity, alignment: .leading)
                        current(item).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if model.chartMetrics?.isAtOrBelowTarget == true {
                        Text(strings.t(.watchlistChartAtTarget)).font(.visionCallout.weight(.medium)).foregroundStyle(
                            theme.gain
                        )
                        .padding(12).frame(maxWidth: .infinity)
                        .background(
            theme.gain.opacity(0.08),
            in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous))
                    }
                    VisionSegmentedControl(
                        selection: Binding(
                            get: { model.range }, set: { range in EventTask.start { await model.selectRange(range) } }),
                        values: ResearchWatchlistRange.allCases,
                        title: { strings.t(.researchRange, of: $0.rawValue) }
                    ).accessibilityLabel(strings.t(.researchBuilderRange))
                    if model.isChartLoading {
                        ProgressView().frame(maxWidth: .infinity).frame(height: 320)
                    } else if model.chartPoints.contains(where: { $0.close != nil }) {
                        ResearchWatchlistPriceChart(
                            points: model.chartPoints, item: item, unit: model.chartUnit ?? item.currency.rawValue,
                            // Closes that stay in their own currency have no target to compare with.
                            metrics: model.chartUnit == nil ? model.chartMetrics : nil, shell: shell,
                            close: model.closeChart)
                    } else {
                        Text(strings.t(.watchlistChartNoData)).foregroundStyle(theme.secondaryLabel)
                            .frame(maxWidth: .infinity).frame(height: 200)
                    }
                    if let notes = item.notes, !notes.isEmpty {
                        ResearchCard(title: strings.t(.watchlistChartNotes)) {
                            Text(notes).font(.visionCallout).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }.padding(24).visionDialogFrame(width: 760, height: 640)
            .onChange(of: model.isEditingTarget) { _, editing in if editing { targetFocused = true } }
            .onChange(of: model.validationRevision) { _, _ in targetFocused = true }
    }
    private func target(_ item: ResearchWatchlistItem) -> some View {
        ResearchCard {
            Label(strings.t(.watchlistChartTargetPrice), systemImage: "scope").font(.visionCaption).foregroundStyle(
                theme.secondaryLabel)
            if model.isEditingTarget {
                targetEditor(item)
                if model.targetValidationFailed {
                    Text(strings.t(.watchlistChartInvalidTarget)).font(.visionCaption).foregroundStyle(theme.destructive)
                }
                if let error = model.actionError {
                    Text(strings.t(.watchlistUpdateFailed)).font(.visionCaption).foregroundStyle(theme.destructive)
                    Text(error).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                }
            } else {
                Button(ResearchWatchlistUI.money(item.targetPrice, currency: item.currency, shell: shell)) {
                    model.beginTargetEdit(numberFormat: shell.settings.numberFormat)
                }.buttonStyle(.visionLink).font(.title2.weight(.semibold)).monospacedDigit()
                    .help(editLabel(item)).accessibilityLabel(
                        editLabel(item) + ", "
                            + ResearchWatchlistUI.money(item.targetPrice, currency: item.currency, shell: shell)
                    )
                    .disabled(model.isMutating)
            }
        }
    }
    private func targetEditor(_ item: ResearchWatchlistItem) -> some View {
        HStack {
            targetField(item)
            Button(action: save) {
                if model.isMutating {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "checkmark")
                }
            }.buttonStyle(.visionPrimary).accessibilityLabel(strings.t(.commonSave)).disabled(model.isMutating)
            Button(strings.t(.watchlistChartCancelEdit)) { model.cancelTargetEdit() }.buttonStyle(.visionOutline)
                .disabled(model.isMutating)
        }
    }
    private func targetField(_ item: ResearchWatchlistItem) -> some View {
        let label = strings.t(.watchlistChartTargetPrice)
        let identity: String = "\(item.name) (\(item.symbol ?? ""))"
        return TextField("0", text: Binding<String>(get: { model.targetDraft }, set: { model.targetDraft = $0 }))
            .textFieldStyle(.vision).focused($targetFocused)
            .accessibilityLabel("\(label): \(identity)")
            .onSubmit { save() }.disabled(model.isMutating)
    }
    private func current(_ item: ResearchWatchlistItem) -> some View {
        ResearchCard {
            Text(strings.t(.watchlistChartCurrentPrice)).visionFigureLabel()
            if let quote = model.chartQuote, let price = quote.price {
                // In the target's currency, or in the quote's own one when no stored rate converts it.
                Text(
                    model.chartPrice.map { ResearchWatchlistUI.money($0, currency: item.currency, shell: shell) }
                        ?? ResearchMarketDisplay.money(price, currency: quote.currency, shell: shell)
                ).font(.title2.weight(.semibold)).monospacedDigit()
                if let metrics = model.chartMetrics, let percent = metrics.absoluteDistancePercent,
                    let signed = metrics.distancePercent
                {
                    Label(
                        ResearchWatchlistUI.percent(percent, digits: 2, shell: shell) + " "
                            + strings.t(signed > 0 ? "watchlistChart.aboveTarget" : "watchlistChart.belowTarget"),
                        systemImage: signed > 0 ? "arrow.up.right" : "arrow.down.right"
                    )
                    .font(.visionCaption).foregroundStyle(signed > 0 ? theme.loss : theme.gain)
                }
            } else if model.isChartQuoteLoading {
                ProgressView().frame(height: 30)
            } else {
                Text(strings.t(.researchUnavailable)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                    .frame(height: 30)
            }
        }
    }
    private func editLabel(_ item: ResearchWatchlistItem) -> String {
        strings.t(.commonEdit) + ": " + strings.t(.watchlistChartTargetPrice) + ", " + item.name + " ("
            + (item.symbol ?? "") + ")"
    }
    private func save() { EventTask.start { await model.saveTarget(numberFormat: shell.settings.numberFormat) } }
}

private struct ResearchWatchlistPriceChart: View {
    let points: [ResearchChartPoint]
    let item: ResearchWatchlistItem
    /// The currency of `points`.
    let unit: String
    let metrics: ResearchWatchlistChartMetrics?
    let shell: NativeShellModel
    let close: () -> Void
    @State private var selected: Int?
    /// Range compare (`scrubbable`) over the points with a close.
    @State private var scrub = ChartScrub()
    @FocusState private var focused: Bool
    @State private var plotCache = ChartLinePlotCache()
    @State private var labelMemo = ChartLabelMemo()
    @Environment(\.visionTheme) private var theme
    /// The points with a close, converted once per series (the hover re-renders per point).
    private var priceMarks: [ChartLinePlot.Mark] { plotCache.plot(for: points).closeMarks }
    var body: some View {
        let plot = plotCache.plot(for: points)
        VStack(alignment: .leading, spacing: 10) {
            SteadyChart(key: plotKey) { marks(plot) }
                .equatable()
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        let marks = plot.closeMarks
                        if scrub.range == nil, let selected, marks.indices.contains(selected),
                            let frame = proxy.plotFrame.map({ geometry[$0] }),
                            let x = proxy.position(forX: marks[selected].time)
                        {
                            ChartPlotRule(x: frame.minX + x, plot: frame, color: theme.secondaryLabel.opacity(0.5))
                        }
                        ChartRangeCompareLayer(
                            scrub: $scrub, plot: proxy.plotFrame.map { geometry[$0] } ?? .zero,
                            view: ChartScrubView(
                                scrub, count: marks.count,
                                series: [
                                    ChartScrubSeries(key: "close") { marks.indices.contains($0) ? marks[$0].close : nil }
                                ]),
                            indexAt: { x in proxy.value(atX: x, as: Date.self).flatMap { plot.nearestCloseIndex(to: $0) } },
                            xOf: { marks.indices.contains($0) ? proxy.position(forX: marks[$0].time) : nil },
                            yOf: { _, value in proxy.position(forY: value) },
                            colorOf: { _ in theme.primary },
                            titleOf: { index in
                                marks.indices.contains(index)
                                    ? VisionFormat.appDate(
                                        marks[index].time, format: shell.settings.dateFormat, timeZone: .current) : ""
                            },
                            deltaOf: { row in
                                ChartScrubDelta.text(
                                    start: row.start, end: row.end,
                                    formatValue: { money(Decimal($0)) },
                                    formatPercent: {
                                        VisionFormat.percent(
                                            Decimal($0), digits: 1, locale: shell.settings.numberFormat.locale)
                                    })
                            },
                            onHover: { index in
                                // A focused chart keeps its keyboard highlight when the pointer leaves.
                                if index == nil, focused { return }
                                if selected != index { selected = index }
                            },
                            onPress: { focused = true })
                        // The web AreaChart's active dot and floating `ChartTooltip`, so the sheet's
                        // layout never moves while the pointer explores the chart.
                        if scrub.range == nil, let selected, marks.indices.contains(selected),
                            let close = points[marks[selected].offset].close,
                            let frame = proxy.plotFrame.map({ geometry[$0] }),
                            let x = proxy.position(forX: marks[selected].time),
                            let y = proxy.position(forY: marks[selected].close)
                        {
                            let point = CGPoint(x: frame.minX + x, y: frame.minY + y)
                            ChartHoverRings(rings: [ChartHoverRing(id: "close", point: point, color: theme.primary)])
                            ChartHoverTooltip(
                                title: VisionFormat.appDate(
                                    marks[selected].time, format: shell.settings.dateFormat, timeZone: .current),
                                items: [
                                    ChartTooltipItem(
                                        id: "close", label: shell.strings.t(.watchlistChartPriceLabel),
                                        value: money(close),
                                        color: theme.primary)
                                ],
                                anchor: point, bounds: geometry.size)
                        }
                    }
                }
                .frame(height: 320).focusable().focused($focused).chartFocusRing(focused)
                .accessibilityLabel(shell.strings.t(.watchlistOpenChart) + ": " + item.name)
                .chartAccessibilitySummary { strings in
                    ChartAccessibility.series(
                        strings, kind: .area, categoryCount: points.count,
                        seriesLabels: [strings.t(.watchlistChartPriceLabel)])
                }
                .chartAudioGraph {
                    ChartAudioGraph(
                        title: item.name,
                        categories: plot.closeMarks.map {
                            VisionFormat.appDate($0.time, format: shell.settings.dateFormat, timeZone: .current)
                        },
                        series: [
                            ChartAudioGraph.Series(
                                name: shell.strings.t(.watchlistChartPriceLabel),
                                points: plot.closeMarks.enumerated().map { position, mark in
                                    ChartAudioGraph.Point(
                                        position: position, value: mark.close,
                                        text: points[mark.offset].close.map {
                                            ResearchWatchlistUI.money($0, currency: item.currency, shell: shell)
                                        } ?? "")
                                })
                        ])
                }
                .onKeyPress(phases: .down) { press in
                    // A range claims Escape ahead of the dialog, so the next Escape closes it.
                    if press.key == .escape, !scrub.scrubbing {
                        close()
                        return .handled
                    }
                    return ChartKeyboard.handle(press, scrub: &scrub, selected: &selected, count: priceMarks.count)
                }
                .onChange(of: points) { _, _ in selected = nil }
                .onChange(of: plot.scrubTimeline, initial: true) { _, timeline in scrub.sync(timeline: timeline) }
                .onChange(of: focused) { _, focused in
                    // `useChartKeyboardNav`'s blur clears the highlight with the range.
                    if !focused {
                        selected = nil
                        scrub.clear()
                    }
                }
        }
    }
    /// The web AreaChart's `yDomain={[minPrice, maxPrice]}`, niced; without metrics the closes and the
    /// target price, padded by 8 %.
    private func yDomain(_ plot: ChartLinePlot) -> ClosedRange<Double> {
        if let domain = metrics?.domain, domain.count == 2 {
            return ChartAxisTicks.niceDomain(coordinate(domain[0]), coordinate(domain[1]))
        }
        var values = plot.closes
        if metrics?.hasValidTarget == true { values.append(coordinate(item.targetPrice)) }
        return ChartAxisTicks.fittedDomain(values)
    }
    /// What the date and money strings of a point depend on besides the point.
    private var labelContext: String {
        let settings = shell.settings
        return "\(settings.dateFormat)|\(settings.numberFormat.locale.identifier)|\(unit)|\(settings.showDecimalPlaces)"
    }
    /// Everything the marks and axes show, for `SteadyChart`.
    private nonisolated struct PlotKey: Equatable, Sendable {
        let points: [ResearchChartPoint]
        let unit: String
        let currency: CurrencyCode
        let targetPrice: Decimal
        let metrics: ResearchWatchlistChartMetrics?
        let language: NativeLanguage
        let look: ChartLook
    }

    private var plotKey: PlotKey {
        PlotKey(
            points: points, unit: unit, currency: item.currency, targetPrice: item.targetPrice, metrics: metrics,
            language: shell.strings.language, look: ChartLook(theme, shell.settings))
    }

    /// The marks and axes. They read nothing the pointer changes: `plotKey` decides when they are
    /// built again.
    private func marks(_ plot: ChartLinePlot) -> some View {
        let domain = yDomain(plot)
        let baseline = domain.lowerBound
        let dateTitle = shell.strings.t(.networthDate)
        let priceTitle = shell.strings.t(.watchlistChartPriceLabel)
        let context = labelContext
        let fill = ChartFill.areaGradient(theme.primary)
        let stroke = StrokeStyle(lineWidth: 2)
        let span = ChartPlane.span(plot.marks.map(\.time))
        let plane = ChartPlane(dates: span, y: domain)
        let line = plot.marks.map { CGPoint(x: $0.time.timeIntervalSince1970, y: $0.close) }
        let drawings = [plane.area(line, fill: fill), plane.line(line, color: theme.primary, stroke: stroke)]
        return VisionLineChart(drawings: drawings, marksOnTop: true) { withLines in
            if withLines {
                ForEach(plot.marks, id: \.offset) { mark in
                    AreaMark(
                        x: .value(dateTitle, mark.time),
                        yStart: .value(priceTitle, baseline),
                        yEnd: .value(priceTitle, mark.close)
                    )
                    .foregroundStyle(fill).interpolationMethod(.monotone)
                    .accessibilityHidden(true)
                    LineMark(
                        x: .value(dateTitle, mark.time),
                        y: .value(priceTitle, mark.close)
                    )
                    .foregroundStyle(theme.primary).lineStyle(stroke)
                    .interpolationMethod(.monotone)
                    .accessibilityLabel(
                        labelMemo.label("d|\(mark.offset)", context: context) {
                            VisionFormat.appDate(mark.time, format: shell.settings.dateFormat, timeZone: .current)
                        }
                    )
                    .accessibilityValue(
                        labelMemo.label("v|\(mark.offset)", context: context) {
                            let value = points[mark.offset].close ?? 0
                            return money(value)
                        })
                }
            }
            if metrics?.hasValidTarget == true {
                RuleMark(y: .value(shell.strings.t(.watchlistChartTargetPrice), coordinate(item.targetPrice)))
                    .lineStyle(
                        StrokeStyle(lineWidth: 1, dash: [5, 4])
                    )
                    .foregroundStyle(theme.secondaryLabel)
                    .annotation(position: .top, alignment: .trailing) {
                        Text(
                            shell.strings.t(
                                .watchlistChartTargetLabel, [
                                    "currency": item.currency.rawValue,
                                    "price": ResearchWatchlistUI.money(
                                        item.targetPrice, currency: item.currency, shell: shell),
                                ])
                        ).font(.caption2)
                    }
            }
        }
        .chartXScale(domain: span)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { value in
                AxisTick()
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(VisionFormat.appDate(date, format: shell.settings.dateFormat, timeZone: .current))
                            .font(ChartTickText.font).foregroundStyle(theme.secondaryLabel)
                    }
                }
            }
        }
        .visionChartYAxis(domain: domain) { value in money(Decimal(value)) }
    }
    private func money(_ value: Decimal) -> String {
        ResearchMarketDisplay.money(value, currency: unit, shell: shell)
    }
    private func coordinate(_ value: Decimal) -> Double { NSDecimalNumber(decimal: value).doubleValue }
}
