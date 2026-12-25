import SwiftUI

/// What a series of a chart has besides its colour while macOS asks for it (System Settings ›
/// Accessibility › Display › Differentiate without colour). The number is the place of the series
/// in its chart; the first one stays plain.
nonisolated enum ChartPattern: Equatable {
    /// A line, told apart by its dashes.
    case line(Int)
    /// A bar or a stacked area, told apart by its hatching.
    case fill(Int)

    /// The dashes of a line. None is the `[5, 4]` of a forecast.
    var dash: [CGFloat] {
        guard case .line(let place) = self else { return [] }
        let dashes: [[CGFloat]] = [
            [], [2, 4], [12, 4], [12, 4, 2, 4], [20, 5], [3, 2], [12, 3, 2, 3, 2, 3], [8, 8],
        ]
        return dashes[place % dashes.count]
    }

    /// `color`, hatched in `ink` for a bar or an area.
    func style(_ color: Color, ink: Color) -> AnyShapeStyle {
        guard case .fill(let place) = self, let marks = Self.hatching(place) else { return AnyShapeStyle(color) }
        let tile = Image(size: CGSize(width: Self.side, height: Self.side)) { context in
            context.fill(Path(CGRect(x: 0, y: 0, width: Self.side, height: Self.side)), with: .color(color))
            context.stroke(marks, with: .color(ink.opacity(0.7)), lineWidth: 1.5)
        }
        return AnyShapeStyle(ImagePaint(image: tile))
    }

    private static let side: CGFloat = 8

    /// The strokes of one tile. The slanted ones run past its corners, so tiles meet without gaps.
    private static func hatching(_ place: Int) -> Path? {
        let rising = [(-2, 2, 2, -2), (-2, 10, 10, -2), (6, 10, 10, 6)]
        let falling = [(6, -2, 10, 2), (-2, -2, 10, 10), (-2, 6, 2, 10)]
        let across = [(0, 4, 8, 4)]
        let down = [(4, 0, 4, 8)]
        let sets = [[], rising, across, falling, down, rising + falling, across + down, across + rising]
        let strokes = sets[place % sets.count]
        guard !strokes.isEmpty else { return nil }
        return Path { path in
            for (x0, y0, x1, y1) in strokes {
                path.move(to: CGPoint(x: x0, y: y0))
                path.addLine(to: CGPoint(x: x1, y: y1))
            }
        }
    }
}

/// The colour of a series beside its name: a dot, or with a `pattern` a piece of its line or bar.
struct ChartSeriesSwatch: View {
    let color: Color
    var pattern: ChartPattern?
    var diameter: CGFloat = 10
    @Environment(\.visionTheme) private var theme

    var body: some View {
        switch pattern {
        case .line:
            Path { path in
                path.move(to: CGPoint(x: 0, y: 1))
                path.addLine(to: CGPoint(x: 28, y: 1))
            }
            .stroke(color, style: StrokeStyle(lineWidth: 2, dash: pattern?.dash ?? []))
            .frame(width: 28, height: 2).accessibilityHidden(true)
        case .fill:
            RoundedRectangle(cornerRadius: 3)
                .fill(pattern?.style(color, ink: theme.background) ?? AnyShapeStyle(color))
                .frame(width: 16, height: 16).accessibilityHidden(true)
        case nil:
            Circle().fill(color).frame(width: diameter, height: diameter).accessibilityHidden(true)
        }
    }
}
