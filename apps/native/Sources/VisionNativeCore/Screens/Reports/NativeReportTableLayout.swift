import Foundation

/// A table's columns and the pieces of its rows.
struct NativeReportTableLayout {
    private static let gap = 8.0
    private static let smallestText = 70.0

    private let table: NativeReportTable
    private let blocks: NativeReportBlockLayout
    private let width: Double
    private let columnWidths: [Double]
    /// Below one when the figures would not fit side by side at their own size.
    private let scale: Double

    init(table: NativeReportTable, blocks: NativeReportBlockLayout, width: Double) {
        self.table = table
        self.blocks = blocks
        self.width = width
        let natural = table.columns.indices.map { column -> Double in
            let head = table.showsHead ? Self.headWidth(table.columns[column], blocks) : 0
            // A total's label may run on over its neighbours, so it does not widen its column.
            let total = table.total.map { $0[column] }.flatMap { table.columns[column].isNumber ? $0 : nil }
            let cells = table.rows.map { $0[column] } + (total.map { [$0] } ?? [])
            return max(head, cells.map { Self.cellWidth($0, blocks) }.max() ?? 0) + Self.gap(after: column, in: table)
        }
        let isNumber = table.columns.map(\.isNumber)
        let numbers = zip(natural, isNumber).reduce(0) { $0 + ($1.1 ? $1.0 : 0) }
        let texts = zip(natural, isNumber).reduce(0) { $0 + ($1.1 ? 0 : $1.0) }
        // Short text columns keep their width; only long ones give way.
        let smallest = zip(natural, isNumber).reduce(0) { $0 + ($1.1 ? 0 : min($1.0, Self.smallestText)) }
        let scale = min(1, width / max(numbers + smallest, 1))
        self.scale = scale
        let room = width / scale
        if numbers + texts <= room {
            let extra = room / max(numbers + texts, 1)
            columnWidths = natural.map { $0 * extra * scale }
        } else {
            let share = max(0, room - numbers - smallest) / max(texts - smallest, 1)
            columnWidths = zip(natural, isNumber).map { natural, isNumber in
                let floor = min(natural, Self.smallestText)
                return (isNumber ? natural : floor + (natural - floor) * share) * scale
            }
        }
    }

    // MARK: - Rows

    var head: NativeReportPiece {
        let style = Self.headStyle.scaled(scale)
        var marks: [NativeReportMark] = [.open(.row, describedAs: nil)]
        for (index, column) in table.columns.enumerated() {
            let title = blocks.writer.text(column.title).uppercased()
            marks += [
                .open(.headCell, describedAs: nil),
                line(title, style, NativeReportShade(.muted), column: index, span: 1, baseline: NativeReportStack.baseline(of: style)), .close,
            ]
        }
        marks.append(.close)
        let height = style.size * 1.5 + 8
        return NativeReportPiece(marks: marks + blocks.rule(y: height, width: width), height: height)
    }

    func row(_ cells: [NativeReportCell], isTotal: Bool = false) -> NativeReportPiece {
        var marks: [NativeReportMark] = [.open(.row, describedAs: nil)]
        var height = 0.0
        for index in cells.indices {
            marks.append(.open(.cell, describedAs: nil))
            let cell = cells[index]
            let text = blocks.writer.text(cell.text)
            let span = isTotal ? 1 + cells[(index + 1)...].prefix { $0.text == .empty }.count : 1
            if cell.look == .badge {
                let isNumber = table.columns[index].isNumber
                marks += blocks.badge(
                    text, cell.tone, x: isNumber ? right(of: index) : left(of: index), y: 5, side: isNumber ? .right : .left)
                height = max(height, 17)
            } else if !text.isEmpty {
                let style = Self.style(cell, isTotal: isTotal).scaled(scale)
                let ink = blocks.ink(cell.tone, plain: cell.look == .small ? .muted : .text)
                let isNumber = table.columns[index].isNumber
                let lines = isNumber ? [text] : blocks.measuring.lines(text, style, width: room(index, span: span), limit: 3)
                for (number, text) in lines.enumerated() {
                    let baseline = 5 + Double(number) * style.size * 1.5 + NativeReportStack.baseline(of: style)
                    marks.append(line(text, style, NativeReportShade(ink), column: index, span: span, baseline: baseline))
                }
                height = max(height, Double(lines.count) * style.size * 1.5)
            }
            marks.append(.close)
        }
        marks.append(.close)
        height += 10
        if isTotal { return NativeReportPiece(marks: blocks.rule(y: 0, width: width) + marks, height: height) }
        return NativeReportPiece(marks: marks + blocks.rule(y: height, width: width, opacity: 0.4), height: height)
    }

    private func line(
        _ text: String, _ style: NativeReportTextStyle, _ shade: NativeReportShade, column: Int, span: Int, baseline: Double
    ) -> NativeReportMark {
        let isNumber = table.columns[column].isNumber
        return .text(
            NativeReportLine(
                text: text, style: style, shade: shade, x: isNumber ? right(of: column) : left(of: column), baseline: baseline,
                side: isNumber ? .right : .left))
    }

    private func left(of column: Int) -> Double { columnWidths[..<column].reduce(0, +) }

    /// The last column ends at the edge of the table.
    private func right(of column: Int) -> Double {
        left(of: column) + columnWidths[column] - (column == columnWidths.count - 1 ? 0 : Self.gap(after: column, in: table))
    }

    private func room(_ column: Int, span: Int) -> Double {
        columnWidths[column..<min(column + span, columnWidths.count)].reduce(0, +) - Self.gap
    }

    /// A text beside a right-aligned figure needs more air than two columns that start apart.
    private static func gap(after column: Int, in table: NativeReportTable) -> Double {
        let next = column + 1
        return next < table.columns.count && table.columns[column].isNumber && !table.columns[next].isNumber ? 20 : gap
    }

    // MARK: - Styles

    private static let headStyle = NativeReportTextStyle(size: 9, weight: .bold, tracking: 0.08)

    private static func style(_ cell: NativeReportCell, isTotal: Bool) -> NativeReportTextStyle {
        NativeReportTextStyle(
            size: cell.look == .small ? 10 : 11, weight: isTotal || cell.look == .strong ? .semibold : .regular, hasEvenDigits: true)
    }

    private static func headWidth(_ column: NativeReportTable.Column, _ blocks: NativeReportBlockLayout) -> Double {
        blocks.measuring.width(blocks.writer.text(column.title).uppercased(), headStyle)
    }

    private static func cellWidth(_ cell: NativeReportCell, _ blocks: NativeReportBlockLayout) -> Double {
        let text = blocks.writer.text(cell.text)
        return cell.look == .badge ? blocks.badgeWidth(text) : blocks.measuring.width(text, style(cell, isTotal: false))
    }
}
