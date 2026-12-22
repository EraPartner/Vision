import SwiftUI
import VisionNativeCore

/// A `VisionTable` for many rows: it looks the same, and only the rows on screen are built
/// (list-74 #68). The column widths come from the header and from `samples`, rows that hold the
/// widest cell of every column, measured out of sight.
///
/// The rows are lazy while the table fits its card. A table wider than its card scrolls sideways
/// as `VisionTable` does; inside that second scroll view SwiftUI may build every row.
struct VisionLongTable<Row: Identifiable, Header: View, Cells: View>: View {
    let columns: [HorizontalAlignment]
    var columnSpacing: CGFloat = 16
    var fixedColumns: Set<Int> = []
    let rows: [Row]
    let samples: [Row]
    @ViewBuilder let header: () -> Header
    @ViewBuilder let cells: (Row) -> Cells

    @State private var availableWidth: CGFloat?
    @State private var widths: [Int: CGFloat] = [:]

    private var columnWidths: [CGFloat]? {
        let known = columns.indices.compactMap { widths[$0] }
        return known.count == columns.count ? known : nil
    }

    private var overflows: Bool {
        guard let columnWidths, let availableWidth else { return false }
        return columnWidths.reduce(0, +) + columnSpacing * CGFloat(columns.count - 1) > availableWidth + 0.5
    }

    var body: some View {
        Group {
            if overflows {
                ScrollView(.horizontal) { table }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            } else {
                table
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if availableWidth != width { availableWidth = width }
        }
    }

    private var table: some View {
        VStack(alignment: .leading, spacing: 0) {
            VisionTableLayout(
                columns: columns, columnSpacing: columnSpacing, fixedColumns: fixedColumns,
                availableWidth: availableWidth
            ) {
                header()
                ForEach(samples) { row in
                    Group { cells(row) }.frame(height: 0).hidden().accessibilityHidden(true)
                }
                ForEach(columns.indices, id: \.self) { column in
                    Color.clear.frame(height: 0)
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                            if widths[column] != width { widths[column] = width }
                        }
                        .accessibilityHidden(true)
                }
            }
            if let columnWidths {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        VisionTableDivider()
                        VisionLongTableRow(
                            columns: columns, columnSpacing: columnSpacing, widths: columnWidths
                        ) { cells(row) }
                    }
                }
            }
        }
    }
}

/// One row, with the hover band of `VisionTable` behind it.
private struct VisionLongTableRow<Cells: View>: View {
    let columns: [HorizontalAlignment]
    let columnSpacing: CGFloat
    let widths: [CGFloat]
    @ViewBuilder let cells: () -> Cells
    @State private var hovered = false
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VisionTableLayout(columns: columns, columnSpacing: columnSpacing, fixedColumns: [], givenWidths: widths) {
            cells()
        }
        .contentShape(Rectangle())
        .background {
            if hovered {
                Rectangle().fill(theme.foreground.opacity(0.03)).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onHover { hovered = $0 }
    }
}
