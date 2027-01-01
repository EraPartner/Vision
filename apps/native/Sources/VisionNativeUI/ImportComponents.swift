import SwiftUI
import UniformTypeIdentifiers
import VisionNativeCore

/// `CsvDropzone`: click, Return or Space opens the Open panel (CSV files), a dragged file
/// highlights it and a dropped one is taken; with a file it shows the name, the size in KB
/// and Remove.
struct ImportDropSurface: ViewModifier {
    let targeted: Bool
    var compact = false
    @State private var hovering = false
    @Environment(\.visionTheme) private var theme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
        content
            .frame(maxWidth: .infinity)
            .padding(compact ? VisionPageLayout.compactInset : VisionPageLayout.padding)
            .multilineTextAlignment(.center)
            .background(shape.fill(targeted ? theme.primary.opacity(0.08) : theme.foreground.opacity(hovering ? 0.04 : 0.015)))
            .overlay(shape.strokeBorder(
                targeted ? theme.primary : theme.controlBoundary,
                style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [6, 4])))
            .contentShape(shape)
            .onHover { hovering = $0 }
    }
}

struct CSVDropzone: View {
    let file: ImportFile?
    var label: String?
    var compact = false
    let strings: any Localizing
    let choose: @MainActor @Sendable (ImportFile) -> Void
    /// A dropped or picked file could not be read.
    let unreadable: @MainActor @Sendable (ImportFile.ReadFailure) -> Void
    let remove: () -> Void
    @State private var isTargeted = false
    @State private var isPickerPresented = false
    @Environment(\.visionTheme) var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let label {
                Text(label).font(.visionBody.weight(.medium))
            }
            zone
        }
    }

    private var zone: some View {
        VStack(spacing: 10) {
            if let file {
                Image(systemName: "doc")
                    .font(.system(size: compact ? 22 : 28))
                    .foregroundStyle(theme.primary)
                    .accessibilityHidden(true)
                VStack(spacing: 2) {
                    Text(verbatim: file.name)
                        .font(.visionBody.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: "\(file.sizeInKilobytes) \(strings.t(.commonKb))")
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
                Button(role: .destructive, action: remove) {
                    Label(strings.t(.importPageRemove), systemImage: "trash")
                }
                .buttonStyle(.vision(.ghost, size: .sm))
            } else {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: compact ? 22 : 28))
                    .foregroundStyle(theme.secondaryLabel)
                    .accessibilityHidden(true)
                if compact {
                    Text(strings.t(.importPageDropzoneSmall))
                        .font(.visionCallout)
                        .foregroundStyle(theme.secondaryLabel)
                } else {
                    VStack(spacing: 2) {
                        Text(strings.t(.importPageDropzone)).font(.visionBody.weight(.medium))
                        Text(strings.t(.importPageDropzoneOr))
                            .font(.visionCallout)
                            .foregroundStyle(theme.secondaryLabel)
                    }
                    .multilineTextAlignment(.center)
                }
            }
        }
        .modifier(ImportDropSurface(targeted: isTargeted, compact: compact))
        .onTapGesture { isPickerPresented = true }
        .focusable()
        .onKeyPress(keys: [.return, .space]) { _ in
            isPickerPresented = true
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.t(.importPageDropzoneAria))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { isPickerPresented = true }
        // `data-dropzone`: this drop is the dropzone's, not the screen's.
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.isFileURL else { return false }
            EventTask.start {
                switch await ImportFile.read(url) {
                case .success(let file): choose(file)
                case .failure(let failure): unreadable(failure)
                }
            }
            return true
        } isTargeted: { targeted in
            isTargeted = targeted
        }
        .fileImporter(isPresented: $isPickerPresented, allowedContentTypes: [.commaSeparatedText]) { result in
            guard case .success(let url) = result else { return }
            EventTask.start {
                switch await ImportFile.read(url) {
                case .success(let file): choose(file)
                case .failure(let failure): unreadable(failure)
                }
            }
        }
    }
}

/// A labelled field of the custom setup.
struct ImportField<Content: View>: View {
    let label: String
    var required = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: required ? "\(label) *" : label)
                .font(.visionCallout.weight(.medium))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The Custom CSV setup: a saved parser's read-only summary with Edit and Delete, or the
/// editor (name, separator, date format, number format, encoding, skip rows and the column
/// mapping) with Save and, for a saved parser, Cancel.
struct ImportCustomSetup: View {
    let model: ImportsModel
    let strings: any Localizing
    @Environment(\.visionTheme) var theme

    private static let columns = [GridItem(.flexible(), spacing: 16, alignment: .top), GridItem(.flexible(), spacing: 16, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Text(strings.t(.importPageCustomConfig))
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if model.showsSavedSummary {
                    Button(strings.t(.importPageCustomParserEdit)) { model.startEditing() }
                        .buttonStyle(.vision(.outline, size: .sm))
                    Button(strings.t(.importPageCustomParserDelete), role: .destructive) {
                        model.requestParserDelete()
                    }
                    .buttonStyle(.vision(.ghost, size: .sm))
                    .disabled(model.isDeletingParser)
                }
            }
            if model.showsSavedSummary {
                summary
            }
            if model.showsEditor {
                editor
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).fill(theme.foreground.opacity(0.04)))
    }

    /// The Saved setup `dl`.
    private var summary: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 6) {
            ForEach(Array(model.summaryRows(strings).enumerated()), id: \.offset) { _, row in
                HStack(spacing: 12) {
                    Text(row.label).foregroundStyle(theme.secondaryLabel)
                    Spacer(minLength: 8)
                    Text(verbatim: row.value)
                        .fontWeight(.medium)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .font(.visionFootnote)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(strings.t(.importPageSavedParserSummary))
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 16) {
            ImportField(label: strings.t(.importPageCustomParserName)) {
                TextField(
                    strings.t(.importPageCustomBankName),
                    text: Binding(get: { model.parserName }, set: { model.parserName = $0 })
                )
                .textFieldStyle(.vision)
            }
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 16) {
                ImportField(label: strings.t(.importPageSeparator)) {
                    VisionSelect(
                        selection: binding(\.separator),
                        options: CSVSeparator.candidates.map { separator in
                            VisionSelectOption(
                                value: separator, title: CSVSeparator.labelKey(separator).map { strings.t($0) } ?? separator)
                        },
                        accessibilityLabel: strings.t(.importPageSeparator), expands: true)
                }
                ImportField(label: strings.t(.importPageDateFormat)) {
                    VisionSelect(
                        selection: binding(\.dateFormat),
                        options: CSVFormatOptions.dateFormats.map { option in
                            VisionSelectOption(value: option.value, title: option.label)
                        },
                        accessibilityLabel: strings.t(.importPageDateFormat), expands: true)
                }
                ImportField(label: strings.t(.importPageNumberFormatLabel)) {
                    VisionSelect(
                        selection: binding(\.numberFormat),
                        options: OpenAPI.CsvNumberFormat.allCases.map { format in
                            VisionSelectOption(value: format, title: strings.t(CSVFormatOptions.numberFormatKey(format)))
                        },
                        accessibilityLabel: strings.t(.importPageNumberFormatLabel), expands: true)
                    Text(strings.t(.importPageNumberFormatHint))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ImportField(label: strings.t(.importPageEncoding)) {
                    VisionSelect(
                        selection: Binding(
                            get: { CSVFormatOptions.selectedEncoding(model.config.encoding) },
                            set: { model.config.encoding = $0 }),
                        options: CSVFormatOptions.encodings.map { option in
                            VisionSelectOption(value: option.value, title: option.label)
                        },
                        accessibilityLabel: strings.t(.importPageEncoding), expands: true)
                }
                ImportField(label: strings.t(.importPageSkipRows)) {
                    HStack(spacing: 6) {
                        TextField(
                            "0",
                            text: Binding(
                                get: { String(model.config.skipRows) },
                                set: { model.config.skipRows = CSVParserConfig.skipRows(from: $0) })
                        )
                        .textFieldStyle(.vision)
                        .frame(maxWidth: 120)
                        .accessibilityLabel(strings.t(.importPageSkipRows))
                        Stepper(
                            strings.t(.importPageSkipRows),
                            value: Binding(get: { model.config.skipRows }, set: { model.config.skipRows = max(0, $0) }),
                            in: 0...10_000
                        )
                        .labelsHidden()
                    }
                }
            }
            columnMapper
            Text(strings.t(.importPageRequiredNote))
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
            HStack(spacing: 8) {
                Button(strings.t(model.isSaved ? "importPage.customParser.saveChanges" : "importPage.customParser.save")) {
                    EventTask.start { await model.saveParser() }
                }
                .buttonStyle(.vision(.default, size: .sm))
                .disabled(!model.canSaveParser)
                if model.isSaved {
                    Button(strings.t(.commonCancel)) { model.cancelEditing() }
                        .buttonStyle(.vision(.ghost, size: .sm))
                }
            }
        }
    }

    /// `CsvColumnMapper`: a select of the detected headers (with Not mapped), or a text field
    /// while the file has none.
    private var columnMapper: some View {
        let headers = model.mapperHeaders
        return LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 16) {
            ForEach(CSVColumnField.allCases) { field in
                ImportField(label: strings.t(field.labelKey), required: field.isRequired) {
                    if headers.isEmpty {
                        TextField(strings.t(field.placeholderKey), text: binding(field.keyPath))
                            .textFieldStyle(.vision)
                            .accessibilityLabel(strings.t(field.labelKey))
                    } else {
                        VisionSelect(
                            selection: binding(field.keyPath),
                            options: mappingOptions(headers, current: model.config[keyPath: field.keyPath]),
                            accessibilityLabel: strings.t(field.labelKey), expands: true)
                    }
                }
            }
        }
    }

    /// Not mapped, then the headers.
    private func mappingOptions(_ headers: [String], current: String) -> [VisionSelectOption<String>] {
        var list = [VisionSelectOption(value: "", title: strings.t(.importPageNoMapping))]
        for header in options(headers, current: current) {
            list.append(VisionSelectOption(value: header, title: header))
        }
        return list
    }

    /// The headers, plus a mapped column the file does not have (so the select can show it).
    private func options(_ headers: [String], current: String) -> [String] {
        var seen = Set<String>()
        var list = headers.filter { !$0.isEmpty && seen.insert($0).inserted }
        if !current.isEmpty, !seen.contains(current) { list.append(current) }
        return list
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<CSVParserConfig, Value>) -> Binding<Value> {
        Binding(get: { model.config[keyPath: keyPath] }, set: { model.config[keyPath: keyPath] = $0 })
    }
}

/// `FileHeadersPanel`: the detected columns of the chosen file, as chips (mapped ones
/// highlighted), with up to five sample rows behind a disclosure.
struct ImportHeadersPanel: View {
    let model: ImportsModel
    let strings: any Localizing
    @Environment(\.visionTheme) var theme

    var body: some View {
        switch model.headersPanel {
        case .hidden:
            EmptyView()
        case .unreadable:
            Label(strings.t(.csvHeadersUnreadable), systemImage: "exclamationmark.circle")
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                        .strokeBorder(theme.border.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        case .loaded(let preview, let detected):
            loaded(preview, detected: detected)
        }
    }

    private func loaded(_ preview: CSVPreview, detected: String?) -> some View {
        let highlighted = model.highlightedHeaders
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Label(strings.t(.csvHeadersTitle), systemImage: "tablecells")
                    .font(.visionFootnote.weight(.medium))
                Text(strings.t(.csvHeadersColumns, ["n": String(preview.headers.count)]))
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                if let detected {
                    Text(strings.t(.csvHeadersDelimiterDetected, ["sep": CSVSeparator.symbol(detected)]))
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
                Spacer(minLength: 0)
            }
            FlowLayout(spacing: 6) {
                ForEach(Array(preview.headers.enumerated()), id: \.offset) { _, header in
                    VisionBadge(text: header.isEmpty ? "—" : header, tone: highlighted.contains(header) ? .primary : .secondary)
                }
            }
            if !preview.rows.isEmpty {
                DisclosureGroup(
                    isExpanded: Binding(get: { model.isSampleRowsExpanded }, set: { model.setSampleRowsExpanded($0) })
                ) {
                    sampleTable(preview, highlighted: highlighted)
                        .padding(.top, 6)
                } label: {
                    Text(strings.t(.csvHeadersSampleRows))
                        .font(.visionFootnote.weight(.medium))
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DesignTokens.Radius.card).fill(theme.card.opacity(0.7)))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card).strokeBorder(theme.border.opacity(0.6), lineWidth: 1))
    }

    private func sampleTable(_ preview: CSVPreview, highlighted: Set<String>) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    ForEach(Array(preview.headers.enumerated()), id: \.offset) { _, header in
                        Text(verbatim: header)
                            .fontWeight(.medium)
                            .foregroundStyle(highlighted.contains(header) ? theme.primary : theme.secondaryLabel)
                    }
                }
                Divider()
                ForEach(Array(preview.rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { index, cell in
                            let isMapped = index < preview.headers.count && highlighted.contains(preview.headers[index])
                            Text(verbatim: cell.isEmpty ? "—" : cell)
                                .lineLimit(1)
                                .frame(maxWidth: 140, alignment: .leading)
                                // A long cell is cut at 140 pt; the pointer reveals all of it.
                                .help(cell)
                                .foregroundStyle(isMapped ? theme.foreground : theme.secondaryLabel)
                        }
                    }
                }
            }
            .font(.visionFootnote)
            .padding(10)
        }
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card).strokeBorder(theme.border.opacity(0.6), lineWidth: 1))
    }
}

/// Lays chips out in rows, wrapping at the available width.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    /// Pins the last subview to the trailing edge of its row (the web's `ml-auto`).
    var lastTrailing = false
    /// Aligns every row to the trailing edge (`justify-end`), as header actions do.
    var trailingRows = false
    /// The same widths added up in another order can differ in the last digit, which must not start a new row.
    private static let rounding: CGFloat = 0.01

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width + Self.rounding {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if trailingRows {
            placeTrailingRows(in: bounds, subviews: subviews)
            return
        }
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX + Self.rounding {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            if lastTrailing, index == subviews.count - 1 { x = max(x, bounds.maxX - size.width) }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }

    /// The same rows as above, each shifted so it ends at the trailing edge, items centred
    /// vertically within their row.
    private func placeTrailingRows(in bounds: CGRect, subviews: Subviews) {
        var rows: [[(LayoutSubview, CGSize)]] = [[]]
        var rowWidth: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].isEmpty, rowWidth + spacing + size.width > bounds.width + Self.rounding {
                rows.append([])
                rowWidth = 0
            }
            rowWidth += (rows[rows.count - 1].isEmpty ? 0 : spacing) + size.width
            rows[rows.count - 1].append((subview, size))
        }
        var y = bounds.minY
        for row in rows where !row.isEmpty {
            let width = row.map(\.1.width).reduce(0, +) + spacing * CGFloat(row.count - 1)
            let height = row.map(\.1.height).max() ?? 0
            var x = bounds.maxX - width
            for (subview, size) in row {
                subview.place(at: CGPoint(x: x, y: y + (height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += height + spacing
        }
    }
}

/// `ImportHistoryCard`: Refresh, the batches of the screen with their status, counts, Resume
/// review and Roll back, and Previous / Next.
struct ImportHistoryCard: View {
    let model: ImportsModel
    let strings: any Localizing
    let resumeReview: (ImportBatchNumericID) -> Void
    @State private var expanded = false
    @Environment(\.visionTheme) var theme

    var body: some View {
        AdminCard(padding: 24) {
            DisclosureGroup(strings.t(.importHistoryTitle), isExpanded: $expanded) {
                HStack(alignment: .top) {
                    Text(strings.t(.importHistoryDesc))
                        .font(.visionBody)
                        .foregroundStyle(theme.secondaryLabel)
                    Spacer()
                    Button {
                        EventTask.start { await model.refreshHistory() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .symbolEffect(.rotate, isActive: model.isHistoryFetching)
                    }
                    .buttonStyle(.vision(.ghost, size: .iconSm))
                    .disabled(model.isHistoryFetching)
                    .accessibilityLabel(strings.t(.commonRefresh))
                    .help(strings.t(.commonRefresh))
                }
                content
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if model.isHistoryLoading {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, minHeight: 80)
        } else if model.historyFailed {
            VisionEmptyState(
                symbol: "exclamationmark.triangle", title: strings.t(.importHistoryLoadFailed), compact: true
            ) {
                Button(strings.t(.commonRetry)) {
                    Task { await model.refreshHistory() }  // lint:allow fire-and-forget-task the model shows the result
                }
                    .buttonStyle(.visionOutline)
            }
        } else if model.historyBatches.isEmpty {
            VisionEmptyState(
                symbol: "clock.arrow.circlepath", title: strings.t(.importHistoryEmpty), compact: true
            ) { EmptyView() }
        } else {
            VStack(spacing: 0) {
                ForEach(Array(model.historyBatches.enumerated()), id: \.element.id) { index, batch in
                    if index > 0 { Divider() }
                    row(batch)
                }
            }
            if model.historyTotalPages > 1 {
                HStack {
                    Text(
                        strings.t(
                            "importHistory.page",
                            ["page": String(model.historyCurrentPage), "total": String(model.historyTotalPages)])
                    )
                    .font(.visionFootnote)
                    .foregroundStyle(theme.secondaryLabel)
                    Spacer()
                    Button(strings.t(.commonPrevious)) {
                        EventTask.start { await model.showPreviousPage() }
                    }
                    .disabled(!model.canShowPreviousPage)
                    Button(strings.t(.commonNext)) {
                        EventTask.start { await model.showNextPage() }
                    }
                    .disabled(!model.canShowNextPage)
                }
                .buttonStyle(.visionOutline)
                .controlSize(.small)
                .padding(.top, 8)
            }
        }
    }

    private func row(_ batch: OpenAPI.ImportBatch) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: batch.title(strings))
                        .font(.visionBody.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    VisionBadge(text: strings.t(ImportBatchStatus.labelKey(batch.status)), tone: tone(batch.status), small: true)
                }
                FlowLayout(spacing: 12) {
                    Text(verbatim: batch.adapterName)
                    Text(verbatim: batch.startedText())
                    Text(strings.t(.importPageImported, ["n": String(batch.rowsImported)]))
                        .foregroundStyle(theme.success)
                    if batch.rowsDuplicate > 0 {
                        Text(strings.t(.importPageDuplicates, ["n": String(batch.rowsDuplicate)]))
                            .foregroundStyle(theme.warning)
                    }
                    if batch.rowsError > 0 {
                        Text(strings.t(.importPageErrors, ["n": String(batch.rowsError)]))
                            .foregroundStyle(theme.destructive)
                    }
                    if batch.transactionsRemaining > 0 {
                        Text(strings.t(.importHistoryRemaining, ["n": String(batch.transactionsRemaining)]))
                    }
                }
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                if let summary = batch.errorSummary.map(strings.authored), !summary.isEmpty {
                    Text(verbatim: summary)
                        .font(.visionFootnote)
                        .foregroundStyle(theme.destructive)
                        // Up to three lines, then the pointer shows the rest.
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 420, alignment: .leading)
                        .help(summary)
                }
            }
            Spacer(minLength: 8)
            if batch.canResumeReview, let id = batch.numericId {
                Button {
                    resumeReview(id)
                } label: {
                    Label(strings.t(.importHistoryResumeReview), systemImage: "doc.text.magnifyingglass")
                }
                .buttonStyle(.vision(.ghost, size: .sm))
                .accessibilityLabel(Text(verbatim: "\(strings.t(.importHistoryResumeReview)): \(batch.title(strings))"))
            }
            if batch.canRollBack {
                let rolling = model.rollingBack.contains(batch.id)
                Button(role: .destructive) {
                    model.requestRollback(batch)
                } label: {
                    if rolling {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text(strings.t(.importHistoryRollback))
                        }
                    } else {
                        Label(strings.t(.importHistoryRollback), systemImage: "arrow.uturn.backward")
                    }
                }
                .buttonStyle(.vision(.ghost, size: .sm))
                .disabled(rolling)
                .accessibilityLabel(Text(verbatim: "\(strings.t(.importHistoryRollback)): \(batch.title(strings))"))
            }
        }
        .padding(.vertical, 10)
    }

    private func tone(_ status: OpenAPI.ImportBatch.Status) -> BadgeTone {
        switch ImportBatchStatus.tone(status) {
        case .primary: return .primary
        case .secondary: return .secondary
        case .destructive: return .destructive
        case .outline: return .outline
        }
    }
}
