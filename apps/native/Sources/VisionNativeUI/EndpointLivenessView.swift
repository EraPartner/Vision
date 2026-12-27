public import SwiftUI
public import VisionNativeCore

/// `/admin/endpoints`: the calls of the app's own operations, how many failed and how long they
/// took.
public struct EndpointLivenessView: View, Sendable {
    private let model: EndpointLivenessModel
    private let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme

    public init(model: EndpointLivenessModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }

    private var strings: any Localizing { shell.strings }

    public var body: some View {
        AdminPage {
            AdminPageHeader(title: strings.t(.adminEndpointsTitle), subtitle: strings.t(.adminEndpointsDescription))
            AdminCard(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Text(strings.t(.adminEndpointsTableTitle))
                            .font(Font.visionTitle3)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 12)
                        TextField(strings.t(.adminEndpointsFilterPlaceholder), text: filter)
                            .textFieldStyle(.vision)
                            .frame(maxWidth: 256)
                            .accessibilityLabel(strings.t(.adminEndpointsFilterPlaceholder))
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 16)
                    table
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }
        }
        .task { await model.appear() }
    }

    private var filter: Binding<String> {
        Binding(get: { model.filter }, set: { model.filter = $0 })
    }

    private var columns: [String] {
        let keys: [NativeTextKey] = [
            .adminEndpointsColArea, .adminEndpointsColOperation, .adminEndpointsColCalls, .adminEndpointsColErrors,
            .adminEndpointsColErrorRate, .adminEndpointsColP50, .adminEndpointsColP95,
        ]
        return keys.map { strings.t($0) }
    }

    private var locale: Locale { shell.settings.numberFormat.locale }

    @ViewBuilder
    private var table: some View {
        let rows = model.filteredRows
        // The area is as wide as its longest name; the rest share the card.
        let alignments: [HorizontalAlignment] = [
            .leading, .leading, .trailing, .trailing, .trailing, .trailing, .trailing,
        ]
        if !model.isLoading && LongList.isLong(rows.count) {
            VisionLongTable(
                columns: alignments, fixedColumns: [0], rows: rows, samples: widestRows(rows), header: { header },
                cells: { operationRow($0) })
        } else {
            VisionTable(columns: alignments, fixedColumns: [0]) {
                header
                if model.isLoading {
                    ForEach(0..<10, id: \.self) { _ in
                        VisionTableDivider()
                        ForEach(0..<7, id: \.self) { _ in SkeletonBar(width: 56, height: 14).padding(.vertical, 10) }
                    }
                } else if !rows.isEmpty {
                    ForEach(rows) { row in
                        VisionTableDivider()
                        operationRow(row)
                    }
                }
            }
        }
        if !model.isLoading && rows.isEmpty {
            VisionEmptyState(symbol: "dot.radiowaves.left.and.right", title: strings.t(.adminEndpointsNoMatches)) {
                EmptyView()
            }
            .padding(.vertical, 24)
        }
    }

    private var header: some View {
        ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
            Text(column)
                .font(.visionCaption.weight(.medium))
                .foregroundStyle(theme.secondaryLabel)
                .padding(.vertical, 8)
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// The rows that decide the column widths of the long table.
    private func widestRows(_ rows: [OperationMetric]) -> [OperationMetric] {
        let locale = locale
        return LongList.widest(
            rows,
            columns: [
                \.area, \.operation, { String($0.calls) }, { String($0.errors) }, { $0.errorRate(locale: locale) },
                { $0.p50(locale: locale) }, { $0.p95(locale: locale) },
            ])
    }

    private func rateColor(_ tone: OperationMetric.RateTone) -> Color {
        switch tone {
        case .secondary: return theme.secondaryLabel
        case .warning: return theme.warning
        case .destructive: return theme.destructive
        }
    }

    @ViewBuilder
    private func operationRow(_ row: OperationMetric) -> some View {
        Group {
            Text(row.area)
                .font(.visionCaption)
                .foregroundStyle(theme.secondaryLabel)
                .padding(.vertical, 10)
            Text(row.operation)
                .font(.visionFootnote.monospaced())
                .textSelection(.enabled)
            Text(row.calls, format: .number.locale(locale)).monospacedDigit()
            Text(row.errors, format: .number.locale(locale)).monospacedDigit()
            Text(row.errorRate(locale: locale))
                .monospacedDigit()
                .fontWeight(row.rateTone == .destructive ? .medium : .regular)
                .foregroundStyle(rateColor(row.rateTone))
            Text(row.p50(locale: locale))
                .monospacedDigit()
                .foregroundStyle(theme.secondaryLabel)
            Text(row.p95(locale: locale))
                .monospacedDigit()
                .foregroundStyle(theme.secondaryLabel)
        }
    }
}
