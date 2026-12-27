import CoreGraphics
import Foundation

/// The parts a block is drawn with, each of which stays on one page.
struct NativeReportBlockLayout: Sendable {
    let writer: NativeReportWriter
    let measuring: any NativeReportTextMeasuring

    private static let label = NativeReportTextStyle(size: 9, weight: .bold, tracking: 0.1)
    private static let tableHead = NativeReportTextStyle(size: 9, weight: .bold, tracking: 0.08)

    func chapterHead(title: String, subtitle: String, width: Double) -> NativeReportPiece {
        var stack = NativeReportStack(measuring: measuring, width: width)
        stack.add(title, NativeReportTextStyle(size: 18, weight: .bold), .text, tag: .title)
        stack.space(4)
        stack.add(subtitle, NativeReportTextStyle(size: 12), .muted, tag: .paragraph)
        stack.space(24)
        stack.marks += rule(y: stack.height, width: width)
        return NativeReportPiece(marks: stack.marks, height: stack.height, after: 32, staysWithNext: false)
    }

    func pieces(of block: NativeReportBlock, width: Double) -> [NativeReportPiece] {
        switch block {
        case .missing(let heading, let message): return [missing(heading: heading, message: message, width: width)]
        case .paragraph(let paragraph): return [self.paragraph(paragraph, width: width)]
        case .remark(let text): return [remark(text, width: width)]
        case .heading(let title, let detail): return [heading(title, detail: detail, width: width)]
        case .caption(let text): return [caption(text, width: width)]
        case .cards(let cards, let columns): return self.cards(cards, columns: columns, areNamed: false, width: width)
        case .accounts(let cards): return self.cards(cards, columns: 2, areNamed: true, width: width)
        case .table(let table): return self.table(table, width: width)
        // A chart of nothing is left out; the table under it says so.
        case .bars(let bars) where bars.isEmpty: return []
        case .chart(let chart) where chart.labels.isEmpty: return []
        case .bars(let bars): return [canvas(drawing.bars(bars), describedAs: barsText(bars), width: width, after: 28)]
        case .comparison(let charts): return comparison(charts, width: width)
        case .chart(let chart): return [canvas(drawing.chart(chart), describedAs: chartText(chart), width: width, after: 28)]
        case .figures(let figures): return self.figures(figures, width: width)
        case .days(let days): return days.flatMap { day($0, width: width) }
        case .sideBySide(let columns): return [sideBySide(columns, width: width)]
        case .newPage: return []
        }
    }

    // MARK: - Texts

    private func missing(heading: NativeReportText?, message: NativeReportText, width: Double) -> NativeReportPiece {
        var stack = NativeReportStack(measuring: measuring, width: width)
        if let heading {
            stack.space(80)
            stack.add(writer.text(heading), NativeReportTextStyle(size: 15, weight: .bold), .text, side: .middle, tag: .heading)
            stack.space(8)
            stack.add(writer.text(message), NativeReportTextStyle(size: 13), .muted, side: .middle, tag: .paragraph)
            stack.space(80)
            return NativeReportPiece(marks: stack.marks, height: stack.height)
        }
        stack.space(40)
        stack.add(writer.text(message), NativeReportTextStyle(size: 12), .muted, side: .middle, tag: .paragraph)
        stack.space(40)
        return NativeReportPiece(marks: boxed(stack, opacity: 0.2, radius: 8), height: stack.height, after: 16)
    }

    private func remark(_ text: NativeReportText, width: Double) -> NativeReportPiece {
        var stack = NativeReportStack(measuring: measuring, width: width - 24)
        stack.space(8)
        stack.add(writer.text(text), NativeReportTextStyle(size: 10), .muted, tag: .paragraph)
        stack.space(8)
        let box = NativeReportMark.box(
            CGRect(x: 0, y: 0, width: width, height: stack.height), NativeReportShade(.border, opacity: 0.2), radius: 6)
        return NativeReportPiece(marks: [box] + stack.marks.map { $0.placed(x: 12, y: 0) }, height: stack.height, after: 16)
    }

    private func paragraph(_ paragraph: NativeReportParagraph, width: Double) -> NativeReportPiece {
        let style = NativeReportTextStyle(size: 11)
        let bold = NativeReportTextStyle(size: 11, weight: .bold)
        let shade = NativeReportShade(ink(paragraph.tone))
        let lead = paragraph.lead.map { writer.text($0) }
        let indent = lead.map { measuring.width($0 + " ", bold) } ?? 0
        let lines = measuring.lines(writer.text(paragraph.text), style, width: width, firstWidth: width - indent)
        let step = style.size * 1.5
        var marks: [NativeReportMark] = [.open(.paragraph, describedAs: nil)]
        let baseline = NativeReportStack.baseline(of: style)
        if let lead { marks.append(.text(NativeReportLine(text: lead, style: bold, shade: shade, x: 0, baseline: baseline, side: .left))) }
        for (index, line) in lines.enumerated() {
            marks.append(
                .text(
                    NativeReportLine(
                        text: line, style: style, shade: shade, x: index == 0 ? indent : 0,
                        baseline: baseline + Double(index) * step, side: .left)))
        }
        marks.append(.close)
        return NativeReportPiece(marks: marks, height: Double(max(lines.count, 1)) * step, after: 12)
    }

    private func heading(_ title: NativeReportText, detail: NativeReportText?, width: Double) -> NativeReportPiece {
        var stack = NativeReportStack(measuring: measuring, width: width)
        stack.add(writer.text(title), NativeReportTextStyle(size: 14, weight: .bold), .text, tag: .heading)
        if let detail {
            stack.space(4)
            stack.add(writer.text(detail), NativeReportTextStyle(size: 11), .muted, tag: .paragraph)
        }
        return NativeReportPiece(marks: stack.marks, height: stack.height, before: 24, after: 12, staysWithNext: true)
    }

    private func caption(_ text: NativeReportText, width: Double) -> NativeReportPiece {
        var stack = NativeReportStack(measuring: measuring, width: width)
        let style = NativeReportTextStyle(size: 11, weight: .semibold, tracking: 0.05)
        stack.add(writer.text(text).uppercased(), style, .muted, tag: .heading)
        return NativeReportPiece(marks: stack.marks, height: stack.height, before: 16, after: 6, staysWithNext: true)
    }

    // MARK: - Cards and figures

    private func cards(_ cards: [NativeReportCard], columns: Int, areNamed: Bool, width: Double) -> [NativeReportPiece] {
        let gap = 14.0
        let cardWidth = (width - gap * Double(columns - 1)) / Double(columns)
        return stride(from: 0, to: cards.count, by: columns).map { start in
            let row = cards[start..<min(start + columns, cards.count)].map { card($0, isNamed: areNamed, width: cardWidth - 32) }
            let height = (row.map(\.height).max() ?? 0) + 28
            var marks: [NativeReportMark] = []
            for (index, stack) in row.enumerated() {
                let x = Double(index) * (cardWidth + gap)
                marks.append(
                    .box(CGRect(x: x, y: 0, width: cardWidth, height: height), NativeReportShade(.border, opacity: 0.25), radius: 8))
                marks += [.open(.paragraph, describedAs: nil)] + stack.marks.map { $0.placed(x: x + 16, y: 14) } + [.close]
            }
            return NativeReportPiece(marks: marks, height: height, after: start + columns < cards.count ? gap : 28)
        }
    }

    private func card(_ card: NativeReportCard, isNamed: Bool, width: Double) -> NativeReportStack {
        var stack = NativeReportStack(measuring: measuring, width: width)
        let label = writer.text(card.label)
        if isNamed {
            stack.add(label, NativeReportTextStyle(size: 10, weight: .semibold, tracking: 0.04), .muted, limit: 2)
        } else {
            stack.add(label.uppercased(), Self.label, .muted, leading: 1.4)
        }
        stack.space(6)
        // A long amount is written smaller rather than cut.
        let value = writer.text(card.value.text)
        var style = NativeReportTextStyle(size: 20, weight: .bold, hasEvenDigits: true)
        // Step by step: small letters stand wider apart, so the width does not follow the size exactly.
        while style.size > 9, measuring.width(value, style) > width { style.size -= 0.5 }
        stack.add(value, style, ink(card.value.tone, plain: .text), leading: 1.2, limit: 1)
        if let detail = card.detail {
            stack.space(4)
            if detail.look == .badge {
                stack.marks += badge(writer.text(detail.text), detail.tone, x: 0, y: stack.height, side: .left)
                stack.space(17)
            } else {
                stack.add(writer.text(detail.text), NativeReportTextStyle(size: 10), ink(detail.tone, plain: .muted))
            }
        }
        return stack
    }

    private func figures(_ figures: [NativeReportFigure], width: Double) -> [NativeReportPiece] {
        let isSummary = !figures.contains(where: \.isTotal)
        let width = isSummary ? min(width, 400) : width
        return figures.map { figure in
            let label = NativeReportTextStyle(size: 12, weight: figure.isTotal ? .bold : .regular)
            let value = NativeReportTextStyle(size: figure.isTotal ? 18 : 13, weight: .semibold, hasEvenDigits: true)
            let height = figure.isTotal ? 45.0 : 37.0
            let baseline = height / 2 + 5
            let text = writer.text(figure.value.text)
            let room = width - measuring.width(text, value) - 16
            let name = measuring.lines(writer.text(figure.label), label, width: room, limit: 1).first ?? ""
            let marks: [NativeReportMark] =
                [
                    .open(.paragraph, describedAs: nil),
                    .text(
                        NativeReportLine(
                            text: name, style: label, shade: NativeReportShade(figure.isTotal ? .text : .muted), x: 0, baseline: baseline,
                            side: .left)),
                    .text(
                        NativeReportLine(
                            text: text, style: value, shade: NativeReportShade(ink(figure.value.tone, plain: .text)), x: width,
                            baseline: baseline, side: .right)),
                    .close,
                ] + rule(y: figure.isTotal ? 0 : height, width: width, opacity: figure.isTotal ? 1 : 0.4)
            return NativeReportPiece(marks: marks, height: height)
        }
    }

    private func day(_ group: NativeReportDayGroup, width: Double) -> [NativeReportPiece] {
        var head = NativeReportStack(measuring: measuring, width: width)
        head.add(writer.text(group.day).uppercased(), NativeReportTextStyle(size: 10, weight: .bold, tracking: 0.06), .muted, tag: .heading)
        head.space(4)
        head.marks += rule(y: head.height, width: width, opacity: 0.4)
        let rows = group.entries.enumerated().map { index, entry in
            NativeReportPiece(marks: dayEntry(entry, width: width), height: 24, after: index == group.entries.count - 1 ? 16 : 0)
        }
        return [NativeReportPiece(marks: head.marks, height: head.height, after: 6, staysWithNext: true)] + rows
    }

    private func dayEntry(_ entry: NativeReportDayGroup.Entry, width: Double) -> [NativeReportMark] {
        let style = NativeReportTextStyle(size: 11)
        let strong = NativeReportTextStyle(size: 11, weight: .semibold, hasEvenDigits: true)
        let small = NativeReportTextStyle(size: 10)
        let baseline = 16.0
        let amount = writer.text(entry.amount.text)
        let categoryEnd = width - measuring.width(amount, strong) - 12
        let category = measuring.lines(entry.category, small, width: width * 0.35, limit: 1).first ?? ""
        let recurring = entry.isRecurring ? writer.text(.words(.reportPlannedRecurring)) : nil
        let badgeWidth = recurring.map { measuring.width($0, Self.badgeText) + 20 } ?? 0
        let room = categoryEnd - measuring.width(category, small) - 12 - badgeWidth
        let name = measuring.lines(writer.text(entry.name), style, width: room, limit: 1).first ?? ""
        var marks: [NativeReportMark] = [
            .open(.paragraph, describedAs: nil),
            .text(NativeReportLine(text: name, style: style, shade: NativeReportShade(.text), x: 0, baseline: baseline, side: .left)),
        ]
        if let recurring { marks += badge(recurring, .muted, x: measuring.width(name, style) + 6, y: 4, side: .left) }
        marks += [
            .text(NativeReportLine(text: category, style: small, shade: NativeReportShade(.muted), x: categoryEnd, baseline: baseline, side: .right)),
            .text(
                NativeReportLine(
                    text: amount, style: strong, shade: NativeReportShade(ink(entry.amount.tone, plain: .text)), x: width, baseline: baseline,
                    side: .right)),
            .close,
        ]
        return marks
    }

    // MARK: - Tables

    private func table(_ table: NativeReportTable, width: Double) -> [NativeReportPiece] {
        let sheet = NativeReportTableLayout(table: table, blocks: self, width: width)
        let head = table.showsHead ? [sheet.head] : []
        // The headings alone, when a table has no rows.
        guard !table.rows.isEmpty || table.total != nil else { return head }
        var rows = table.rows.map { sheet.row($0) }
        if let total = table.total {
            // The total stays with the last row.
            if let last = rows.indices.last { rows[last].staysWithNext = true }
            rows.append(sheet.row(total, isTotal: true))
        }
        for index in rows.indices { rows[index].tableHead = head }
        rows[0].startsTable = true
        rows[rows.count - 1].after = 12
        return rows
    }

    private func sideBySide(_ columns: [[NativeReportBlock]], width: Double) -> NativeReportPiece {
        let gap = 16.0
        let columnWidth = (width - gap * Double(columns.count - 1)) / Double(max(columns.count, 1))
        var marks: [NativeReportMark] = []
        var height = 0.0
        for (index, blocks) in columns.enumerated() {
            var y = 0.0
            func place(_ piece: NativeReportPiece) {
                if y > 0 { y += piece.before }
                marks += piece.marks.map { $0.placed(x: Double(index) * (columnWidth + gap), y: y) }
                y += piece.height + piece.after
            }
            for block in blocks {
                let pieces = pieces(of: block, width: columnWidth)
                let head = pieces.first?.tableHead
                if let head {
                    marks.append(.open(.table, describedAs: nil))
                    head.forEach(place)
                }
                pieces.forEach(place)
                if head != nil { marks.append(.close) }
            }
            height = max(height, y)
        }
        return NativeReportPiece(marks: marks, height: height, after: 16)
    }

    // MARK: - Charts

    private var drawing: NativeReportChartDrawing { NativeReportChartDrawing(writer: writer, measuring: measuring) }

    private func canvas(
        _ drawing: (marks: [NativeReportMark], height: Double), describedAs text: String, width: Double, after: Double
    ) -> NativeReportPiece {
        let scale = width / NativeReportChartDrawing.width
        let marks = [.open(.figure, describedAs: text)] + drawing.marks.map { $0.placed(x: 0, y: 0, scale: scale) } + [.close]
        return NativeReportPiece(marks: marks, height: drawing.height * scale, after: after)
    }

    private func comparison(_ charts: [NativeReportComparison], width: Double) -> [NativeReportPiece] {
        charts.enumerated().flatMap { index, chart in
            var stack = NativeReportStack(measuring: measuring, width: width)
            stack.add(writer.text(chart.label).uppercased(), Self.tableHead, .muted, tag: .paragraph)
            return [
                NativeReportPiece(marks: stack.marks, height: stack.height, after: 6, staysWithNext: true),
                canvas(
                    drawing.bars(chart.bars), describedAs: barsText(chart.bars), width: width,
                    after: index == charts.count - 1 ? 28 : 24),
            ]
        }
    }

    private func barsText(_ bars: [NativeReportBar]) -> String {
        bars.map { "\(writer.text($0.label)): \(writer.text($0.amount))" }.joined(separator: "; ")
    }

    private func chartText(_ chart: NativeReportChart) -> String {
        chart.series.map { series in
            let values = zip(chart.labels, series.values).map { "\(writer.text($0)): \(writer.text(.count($1)))" }
            return "\(writer.text(series.label)). \(values.joined(separator: "; "))"
        }.joined(separator: ". ")
    }

    // MARK: - Shared

    private static let badgeText = NativeReportTextStyle(size: 9, weight: .bold)

    /// A pill 17 high around a word.
    func badge(_ text: String, _ tone: NativeReportTone, x: Double, y: Double, side: NativeReportLine.Side) -> [NativeReportMark] {
        let width = measuring.width(text, Self.badgeText) + 14
        let left = side == .right ? x - width : x
        let isColored = tone == .positive || tone == .negative || tone == .warning
        let ink = ink(tone, plain: .muted)
        return [
            .box(
                CGRect(x: left, y: y, width: width, height: 17),
                NativeReportShade(isColored ? ink : .border, opacity: isColored ? 0.15 : 0.5), radius: 8.5),
            .text(
                NativeReportLine(
                    text: text, style: Self.badgeText, shade: NativeReportShade(ink), x: left + 7, baseline: y + 11.7, side: .left)),
        ]
    }

    func badgeWidth(_ text: String) -> Double { measuring.width(text, Self.badgeText) + 14 }

    func ink(_ tone: NativeReportTone, plain: NativeReportInk = .text) -> NativeReportInk {
        switch tone {
        case .plain: return plain
        case .positive: return .success
        case .negative: return .expense
        case .muted: return .muted
        case .warning: return .warning
        }
    }

    func rule(y: Double, width: Double, opacity: Double = 1) -> [NativeReportMark] {
        [
            .open(.decoration, describedAs: nil),
            .path([CGPoint(x: 0, y: y), CGPoint(x: width, y: y)], NativeReportShade(.border, opacity: opacity), width: 1),
            .close,
        ]
    }

    private func boxed(_ stack: NativeReportStack, opacity: Double, radius: Double) -> [NativeReportMark] {
        [.box(CGRect(x: 0, y: 0, width: stack.width, height: stack.height), NativeReportShade(.border, opacity: opacity), radius: radius)]
            + stack.marks
    }
}
