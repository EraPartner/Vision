import SwiftUI
import VisionNativeCore

/// One segment of a `VisionSegmentedControl` (`SegmentedControlItem`).
struct VisionSegmentOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    /// An SF Symbol shown before the title (`gap-1.5`); `title` stays the accessibility label.
    var systemImage: String?
    var isDisabled = false
    var id: Value { value }
}

/// `size` of `segmentedControlVariants`: `h-9` or `h-8`.
enum VisionSegmentedControlSize: Sendable {
    case `default`
    case sm

    var height: CGFloat {
        switch self {
        case .default: return VisionControlMetrics.heightDefault
        case .sm: return VisionControlMetrics.heightSm
        }
    }
}

extension VisionTheme {
    /// A fill that casts the drop layers of an elevation token (`DesignTokens.Elevation`, `shadow-elevation-N`);
    /// the inset highlight layer is skipped. CSS blur is twice a SwiftUI radius and the negative spread is not
    /// applied. Every token has one or two; `DesignTokensShadowTests` fails when one gets more than this draws.
    ///
    /// The shadow is a part of the fill. Two `.shadow`s on the view, or one over more than a shape, were worked out
    /// again by the window server each time anything in the window moved.
    func fill(_ color: Color, elevation: AppearanceValue<[ShadowLayer]>) -> some ShapeStyle {
        let drops = elevation.value(isDark: isDark).filter { !$0.inset }
        return color.shadow(shadow(drops.first)).shadow(shadow(drops.dropFirst().first))
    }

    private func shadow(_ layer: ShadowLayer?) -> ShadowStyle {
        guard let layer else { return .drop(color: .clear, radius: 0) }
        return .drop(
            color: Color(token: selection.color(layer.color), opacity: layer.alpha), radius: layer.blur / 2, x: layer.x, y: layer.y)
    }
}

extension View {
    /// Draws the view and what falls up to `margin` outside it as one picture, for a shadow of text or of several
    /// parts: the picture is made once, and the shadow was made each time anything in the window moved.
    func asOnePicture(margin: CGFloat) -> some View {
        padding(margin).drawingGroup().padding(-margin)
    }
}

/// The `SegmentedControl` (components/ui/segmented-control.tsx): `inline-flex max-w-full
/// items-center rounded-control bg-foreground/[0.06] p-0.5 text-label-secondary` at `h-9` (`h-8`
/// small), with one `bg-background shadow-elevation-1 ring-1 ring-foreground/[0.06]` pill that
/// glides between segments on the snappy spring (`matchedGeometryEffect`; no animation under
/// Reduce Motion). Segments are `px-3 type-body font-medium rounded-[control-2px]`, `hover:text-foreground`,
/// `disabled:opacity-50`, with the focus ring. Like Radix ToggleGroup in single mode it is a picker,
/// never a toggle: clicking the chosen segment keeps it, Left/Up and Right/Down move the choice
/// (wrapping, skipping disabled segments) and VoiceOver reads a labelled group of selectable items.
/// `label` renders a `Label` above the control (the `label` prop).
///
///     VisionSegmentedControl(selection: $range, options: ranges.map { .init(value: $0, title: name($0)) })
struct VisionSegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [VisionSegmentOption<Value>]
    var size: VisionSegmentedControlSize = .default
    var label: String?
    /// The per-item `className="px-2.5 type-footnote"` the web passes for dense toolbars: 10pt
    /// side padding and `type-footnote` instead of `px-3 type-body`.
    var compact = false
    /// `className="w-full"`: the track fills the width and the segments share it equally.
    var fillsWidth = false
    /// `orientation="vertical"` with `grid h-auto w-full grid-cols-1`: the segments stack at the
    /// full width of the control and wrap their labels (`min-h-10 whitespace-normal py-2`).
    var vertical = false
    /// See `inOneRow()`.
    private var oneRow = false

    @Environment(\.visionTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillSpace
    @FocusState private var focus: Value?

    init(
        selection: Binding<Value>, options: [VisionSegmentOption<Value>],
        size: VisionSegmentedControlSize = .default, label: String? = nil, compact: Bool = false,
        vertical: Bool = false
    ) {
        _selection = selection
        self.options = options
        self.size = size
        self.label = label
        self.compact = compact
        self.vertical = vertical
    }

    /// Picker-like: `values` shown with `title(value)`.
    init(
        selection: Binding<Value>, values: [Value], title: (Value) -> String,
        size: VisionSegmentedControlSize = .default, label: String? = nil, compact: Bool = false,
        vertical: Bool = false
    ) {
        self.init(
            selection: selection,
            options: values.map { VisionSegmentOption(value: $0, title: title($0)) },
            size: size, label: label, compact: compact, vertical: vertical)
    }

    var body: some View {
        if let label {
            VStack(alignment: .leading, spacing: 8) {
                Text(label)
                    .font(VisionFonts.body(CGFloat(DesignTokens.Typography.callout.size), weight: 500, relativeTo: .callout))
                    .foregroundStyle(theme.foreground)
                track
            }
        } else {
            track
        }
    }

    /// `className="w-full"`.
    func fillingWidth() -> Self {
        var copy = self
        copy.fillsWidth = true
        return copy
    }

    /// The segments stand in one row at their own width, however narrow the place is. Such a control is built once.
    /// Without this it has a version for each width.
    func inOneRow() -> Self {
        var copy = self
        copy.oneRow = true
        return copy
    }

    @ViewBuilder private var track: some View {
        if vertical {
            track(vertical: true)
        } else if oneRow {
            track(vertical: false).fixedSize()
        } else {
            // Long translated tab names can need two rows even with compact padding.
            NarrowestWidth {
                ViewThatFits(in: .horizontal) {
                    track(vertical: false)
                    if !compact { track(vertical: false, dense: true) }
                    if options.count >= 4 { twoRows }
                    track(vertical: true)
                }
            }
        }
    }

    private var twoRows: some View {
        let split = (options.count + 1) / 2
        return Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<2, id: \.self) { row in
                GridRow {
                    ForEach(options.dropFirst(row * split).prefix(split)) { option in
                        segment(option, vertical: false, dense: true, inGrid: true)
                    }
                }
            }
        }
        .padding(trackPadding)
        .background(theme.foreground.opacity(0.06), in: RoundedRectangle(cornerRadius: VisionControlMetrics.radius))
        .accessibilityElement(children: .contain)
        .visionAccessibilityLabel(label)
    }

    private func track(vertical: Bool, dense: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: VisionControlMetrics.radius, style: .continuous)
        let axis = vertical ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return axis {
            ForEach(options) { option in
                segment(option, vertical: vertical, dense: dense)
            }
        }
        .padding(trackPadding)
        .frame(maxWidth: fillsWidth ? .infinity : nil)
        .frame(minHeight: vertical ? nil : size.height)
        .fixedSize(horizontal: false, vertical: true)
        .background(shape.fill(theme.foreground.opacity(0.06)))
        .animation(VisionControlMetrics.snappySpring(reduceMotion: reduceMotion), value: selection)
        .accessibilityElement(children: .contain)
        .visionAccessibilityLabel(label)
    }

    /// `p-0.5`.
    private let trackPadding: CGFloat = 2

    /// `rounded-[calc(var(--radius-control)-0.125rem)]`: concentric with the track.
    private var segmentRadius: CGFloat { VisionControlMetrics.radius - trackPadding }

    private func segment(
        _ option: VisionSegmentOption<Value>, vertical: Bool, dense: Bool = false, inGrid: Bool = false
    ) -> some View {
        let isSelected = option.value == selection
        return Button {
            selection = option.value
        } label: {
            HStack(spacing: 6) {
                if let symbol = option.systemImage {
                    Image(systemName: symbol).accessibilityHidden(true)
                }
                Text(option.title)
                    .lineLimit(vertical ? nil : 1)
                    .fixedSize(horizontal: !vertical, vertical: true)
            }
            .frame(
                maxWidth: (vertical || fillsWidth || inGrid) ? .infinity : nil,
                minHeight: vertical ? 40 : (inGrid ? size.height - 2 * trackPadding : nil))
            .padding(.vertical, vertical ? 2 : 0)
        }
        .buttonStyle(
            VisionSegmentButtonStyle(
                isSelected: isSelected, radius: segmentRadius, namespace: pillSpace,
                isDimmed: !isEnabled || option.isDisabled, compact: compact || dense,
                // The segment's own focus, not the inherited `isFocused`, which a focused page or
                // panel container makes true for every control in it (#61).
                isFocused: focus == option.value)
        )
        .disabled(option.isDisabled)
        .focused($focus, equals: option.value)
        .onMoveCommand { direction in move(direction, from: option.value) }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func move(_ direction: MoveCommandDirection, from value: Value) {
        let enabled = options.filter { !$0.isDisabled }
        guard let index = enabled.firstIndex(where: { $0.value == value }) else { return }
        let step: Int
        switch direction {
        case .up, .left: step = -1
        case .down, .right: step = 1
        @unknown default: return
        }
        let next = enabled[(index + step + enabled.count) % enabled.count].value
        selection = next
        focus = next
    }
}

/// A segment: label colour, hover, press feedback, the sliding pill and the focus ring.
private struct VisionSegmentButtonStyle: ButtonStyle {
    let isSelected: Bool
    let radius: CGFloat
    let namespace: Namespace.ID
    let isDimmed: Bool
    let compact: Bool
    let isFocused: Bool

    func makeBody(configuration: Configuration) -> some View {
        SegmentBody(
            configuration: configuration, isSelected: isSelected, radius: radius, namespace: namespace,
            isDimmed: isDimmed, compact: compact, isFocused: isFocused)
    }

    private struct SegmentBody: View {
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool
        let radius: CGFloat
        let namespace: Namespace.ID
        let isDimmed: Bool
        let compact: Bool
        let isFocused: Bool
        @Environment(\.visionTheme) private var theme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
            configuration.label
                .font(
                    compact
                        ? VisionFonts.body(CGFloat(DesignTokens.Typography.footnote.size), weight: 500, relativeTo: .footnote)
                        : VisionFonts.body(CGFloat(DesignTokens.Typography.body.size), weight: 500, relativeTo: .body))
                .foregroundStyle(isSelected || hovering ? theme.foreground : theme.secondaryLabel)
                .padding(.horizontal, compact ? 10 : 12)
                .frame(maxHeight: .infinity)
                .background {
                    if isSelected {
                        shape
                            .fill(theme.fill(theme.background, elevation: DesignTokens.Elevation.level1))
                            .overlay(
                                shape.strokeBorder(
                                    theme.foreground.opacity(0.06), lineWidth: VisionControlMetrics.borderWidth)
                            )
                            .matchedGeometryEffect(id: "pill", in: namespace)
                    }
                }
                .contentShape(shape)
                .visionFocusRing(isFocused, cornerRadius: radius)
                .opacity(isDimmed ? VisionControlMetrics.disabledOpacity : 1)
                .scaleEffect(VisionControlMetrics.pressScale(configuration.isPressed, reduceMotion: reduceMotion))
                .animation(VisionControlMetrics.pressTransition(reduceMotion: reduceMotion), value: configuration.isPressed)
                .animation(VisionControlMetrics.fastTransition(reduceMotion: reduceMotion), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

extension View {
    /// `accessibilityLabel` when `label` is set, the view unchanged otherwise.
    @ViewBuilder
    func visionAccessibilityLabel(_ label: String?) -> some View {
        if let label { accessibilityLabel(label) } else { self }
    }
}

/// Tells a stack how narrow the control can get without building it. A stack asks every child for its size at no
/// width at all, and a `ViewThatFits` answers by building each of its versions: all the buttons, up to four times.
private struct NarrowestWidth: Layout {
    /// About one stacked segment.
    private static let narrowest: CGFloat = 48

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let control = subviews.first else { return .zero }
        guard proposal.width == 0 else { return control.sizeThatFits(proposal) }
        let ideal = control.sizeThatFits(ProposedViewSize(width: nil, height: proposal.height))
        return CGSize(width: min(ideal.width, Self.narrowest), height: ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: proposal)
    }
}
