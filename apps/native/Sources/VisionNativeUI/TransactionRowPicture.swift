import SwiftUI
import VisionNativeCore

/// A ledger row at rest, drawn as one picture.
///
/// Every stack, frame and text of a row is a view, and a list that scrolls makes them anew for every row
/// that comes in: most of what a fast scroll cost. The texts, their fonts and their places here are those
/// of the row's cells in `TransactionRowView`, which stay for a row being edited, for assistive
/// technologies and for what `canShow` leaves out.
struct TransactionRowPicture: View {
    static let height: CGFloat = 57
    static let inactiveOpacity = 0.74
    static let dividerOpacity = 0.65

    let row: TransactionRow
    let columns: [TransactionColumn]
    let widths: [String: CGFloat]
    let labels: TransactionLabels
    let accountNames: [AccountID: String]
    let dateText: String
    let settings: NativeAppSettings
    let strings: any Localizing
    let checked: Bool
    /// The row has its real box and pencil also without the pointer, and they lie over the picture.
    let isHeld: Bool
    /// The row is nothing but this picture, which then has the line under the row too.
    let isAlone: Bool
    let pointer: LiveRow
    @Environment(\.visionTheme) private var theme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.font) private var font
    @Environment(\.fontResolutionContext) private var fontContext

    /// Not for tags and the status button, which are more than text, nor for an amount that its column
    /// would have to shrink.
    static func canShow(
        _ row: TransactionRow, columns: [TransactionColumn], widths: [String: CGFloat], settings: NativeAppSettings
    ) -> Bool {
        guard !columns.contains(.isActive), row.tags.isEmpty || !columns.contains(.tags) else { return false }
        func fits(_ amount: Decimal?, in column: TransactionColumn) -> Bool {
            guard let amount, columns.contains(column) else { return true }
            let text = MoneyText.text(amount, currency: row.displayCurrency, settings: settings)
            return greatestWidth(ofAmount: text) <= widths[column.rawValue] ?? CGFloat(column.width)
        }
        return fits(row.amount, in: .amount) && fits(row.runningBalance, in: .runningBalance)
    }

    /// Quick to tell and never too small: a digit takes 9 points at most, a letter of a currency 10.
    private static func greatestWidth(ofAmount text: String) -> CGFloat {
        let end = text.lastIndex(where: \.isNumber).map(text.index(after:)) ?? text.endIndex
        let figure = text[..<end].reduce(0) { $0 + ($1 == "." || $1 == "," || $1.isWhitespace ? 5 : 9) }
        let currency = text[end...].reduce(0) { $0 + ($1.isWhitespace ? 0 : 10) }
        return CGFloat(figure) + MoneyText.currencyGap + max(MoneyText.currencyWidth, CGFloat(currency)) + TransactionRowPen.gap
    }

    var body: some View {
        // Read here: the picture is drawn again when the pointer brings the controls.
        let showsControls = !isHeld && !pointer.isLive
        let amount = MoneyText(
            amount: row.amount, currency: row.displayCurrency, settings: settings, weight: .medium
        ).columns(theme: theme, small: MoneySmallFonts.fonts(beside: font, weight: .medium, in: fontContext))
        let balance = row.runningBalance.map { balance in
            MoneyText(amount: balance, currency: row.displayCurrency, settings: settings, signed: false, colored: false)
                .columns(theme: theme, small: MoneySmallFonts.fonts(beside: font, weight: nil, in: fontContext))
        }
        let drawRow = { (context: GraphicsContext, width: CGFloat) in
            let pen = TransactionRowPen(context: context, scale: displayScale)
            if showsControls { drawControls(with: pen, width: width) }
            drawCells(with: pen, width: width, amount: amount, balance: balance)
        }
        Canvas { context, size in
            if isAlone {
                context.fill(
                    Path(CGRect(x: 16, y: Self.height, width: size.width - 32, height: 1)),
                    with: .color(Color(nsColor: .separatorColor).opacity(Self.dividerOpacity)))
            }
            if isAlone, !row.isActive {
                context.opacity = Self.inactiveOpacity
                context.drawLayer { drawRow($0, size.width) }
            } else {
                drawRow(context, size.width)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .frame(height: isAlone ? Self.height + 1 : Self.height)
    }

    private func width(_ column: TransactionColumn) -> CGFloat {
        widths[column.rawValue] ?? CGFloat(column.width)
    }

    private func drawCells(
        with pen: TransactionRowPen, width fullWidth: CGFloat, amount: (figure: Text, currency: Text?), balance: (figure: Text, currency: Text?)?
    ) {
        let taken = columns.reduce(32 + TransactionsTableCard.selectWidth + TransactionsTableCard.editWidth) { $0 + width($1) }
        var left = 16 + TransactionsTableCard.selectWidth
        for column in columns {
            // The category takes what the others leave.
            let width = width(column) + (column == .category ? max(0, fullWidth - taken) : 0)
            let place = left...(left + width - TransactionRowPen.gap)
            switch column {
            case .amount:
                pen.draw(
                    amount.figure.strikethrough(!row.isActive), currency: amount.currency?.strikethrough(!row.isActive), in: place)
            case .runningBalance:
                if let balance {
                    pen.draw(balance.figure, currency: balance.currency, in: place)
                } else {
                    pen.draw(Text(verbatim: "—").foregroundStyle(theme.tertiaryLabel), currency: nil, in: place)
                }
            case .date, .recipient, .category, .bank, .tags, .currency, .isActive: draw(column, in: place, with: pen)
            }
            left += width
        }
    }

    private func drawControls(with pen: TransactionRowPen, width: CGFloat) {
        pen.draw(
            symbol: checked ? "checkmark.square.fill" : "square", color: checked ? theme.primary : theme.tertiaryLabel, at: 16)
        pen.draw(
            pencil: Text(Image(systemName: "pencil"))
                .font(VisionControlMetrics(size: .iconXs).font)
                .foregroundStyle(theme.foreground.opacity(0.8 * TransactionEditButton.restingOpacity)),
            around: width - 16 - TransactionsTableCard.editWidth / 2)
    }

    private func draw(_ column: TransactionColumn, in place: ClosedRange<CGFloat>, with pen: TransactionRowPen) {
        switch column {
        case .date:
            pen.draw(
                Text(dateText).monospacedDigit().strikethrough(!row.isActive).foregroundStyle(theme.secondaryLabel), in: place)
        case .recipient:
            let memo = row.memo.flatMap { $0.isEmpty ? nil : Text($0).font(.visionFootnote).foregroundStyle(theme.secondaryLabel) }
            pen.draw(
                Text(row.recipient(labels)).fontWeight(.medium).strikethrough(!row.isActive).foregroundStyle(theme.foreground),
                over: memo, in: place)
        case .category:
            let uncategorised = row.isUncategorised(labels)
            pen.drawDot(
                at: place.lowerBound,
                color: uncategorised ? nil : TransactionCategoryDot.color(row.category(labels), theme: theme), edge: theme.tertiaryLabel)
            pen.draw(
                Text(uncategorised ? strings.t(.txPageNeedsCategory) : CategoryPathText.display(row.category(labels)))
                    .foregroundStyle(uncategorised ? theme.secondaryLabel : theme.foreground),
                in: (place.lowerBound + 14)...place.upperBound)
        case .bank:
            pen.draw(
                Text(row.accountLabel(accountNames)).strikethrough(!row.isActive).foregroundStyle(theme.secondaryLabel), in: place)
        case .currency:
            pen.draw(Text(row.displayCurrency.rawValue).foregroundStyle(theme.secondaryLabel), in: place)
        case .tags, .amount, .runningBalance, .isActive: break
        }
    }
}

/// Puts the parts of a row where its stacks and frames would: centred over its height, on whole pixels.
private struct TransactionRowPen {
    /// The free space at the end of a cell.
    static let gap: CGFloat = 8
    private static let boundless = CGSize(width: CGFloat.infinity, height: .infinity)

    let context: GraphicsContext
    let scale: CGFloat

    /// A line at the start of its cell, with a second one under it if there is one. Too long a line is cut.
    func draw(_ line: Text, over second: Text? = nil, in place: ClosedRange<CGFloat>) {
        let first = context.resolve(line)
        let firstSize = first.measure(in: Self.boundless)
        guard let second = second.map({ context.resolve($0) }) else {
            return put(first, size: firstSize, in: place, y: centred(firstSize.height))
        }
        let secondSize = second.measure(in: Self.boundless)
        let top = centred(firstSize.height + 2 + secondSize.height)
        put(first, size: firstSize, in: place, y: top)
        put(second, size: secondSize, in: place, y: top + firstSize.height + 2)
    }

    /// A figure at the end of its cell, before the currency in a column of its own.
    func draw(_ figure: Text, currency: Text?, in place: ClosedRange<CGFloat>) {
        let figure = context.resolve(figure)
        let size = figure.measure(in: Self.boundless)
        let y = centred(size.height)
        var end = place.upperBound
        if let currency = currency.map({ context.resolve($0) }) {
            let currencySize = currency.measure(in: Self.boundless)
            put(
                currency, size: currencySize, x: end - currencySize.width,
                y: y + figure.firstBaseline(in: size) - currency.firstBaseline(in: currencySize))
            end -= max(MoneyText.currencyWidth, currencySize.width) + MoneyText.currencyGap
        }
        put(figure, size: size, x: end - size.width, y: y)
    }

    /// A symbol as an `Image` stands in a row: its line of text is higher than the picture.
    func draw(symbol: String, color: Color, at x: CGFloat) {
        let image = context.resolve(Image(systemName: symbol))
        let text = context.resolve(Text(Image(systemName: symbol)).foregroundStyle(color))
        let size = text.measure(in: Self.boundless)
        put(
            text, size: size, x: x, y: rounded(centred(image.size.height)) + image.baseline - text.firstBaseline(in: size),
            lower: 0.3)
    }

    func draw(pencil: Text, around x: CGFloat) {
        let pencil = context.resolve(pencil)
        let size = pencil.measure(in: Self.boundless)
        put(pencil, size: size, x: x - size.width / 2, y: centred(size.height), lower: 1.6)
    }

    /// The dot of a category, or without a colour the dashed ring of a row that needs one.
    func drawDot(at x: CGFloat, color: Color?, edge: Color) {
        let dot = CGRect(x: x, y: rounded(centred(8)), width: 8, height: 8)
        if let color {
            context.fill(Path(ellipseIn: dot), with: .color(color))
        } else {
            context.stroke(
                Path(ellipseIn: dot.insetBy(dx: 0.5, dy: 0.5)), with: .color(edge), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
        }
    }

    private func centred(_ height: CGFloat) -> CGFloat { (TransactionRowPicture.height - height) / 2 }

    private func rounded(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }

    private func put(_ text: GraphicsContext.ResolvedText, size: CGSize, in place: ClosedRange<CGFloat>, y: CGFloat) {
        put(text, size: CGSize(width: min(size.width, place.upperBound - place.lowerBound), height: size.height), x: place.lowerBound, y: y)
    }

    /// `lower`: how much lower an `Image` of the symbol stands on a screen without Retina pixels.
    private func put(_ text: GraphicsContext.ResolvedText, size: CGSize, x: CGFloat, y: CGFloat, lower: CGFloat = 0) {
        context.draw(
            text, in: CGRect(x: rounded(x), y: rounded(y) + (scale < 2 ? lower : 0), width: size.width, height: size.height))
    }
}
