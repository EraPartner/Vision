import SwiftUI
import VisionNativeCore

/// Geometry of the toggle primitives (switch.tsx, checkbox.tsx). The 38 x 22 /
/// 18 / 14 sizes are Tailwind `h-[22px] w-[38px]`, `h-[18px] w-[18px]` and `h-3.5` steps that have
/// no token.
private enum VisionToggleMetrics {
    static let switchWidth: CGFloat = 38
    static let switchHeight: CGFloat = 22
    static let switchThumb: CGFloat = 18
    /// `translate-x-[1px]` unchecked, `translate-x-[17px]` checked.
    static let switchThumbOff: CGFloat = 1
    static let switchThumbOn: CGFloat = 17
    static let boxSide: CGFloat = 18
    /// Check icon: `h-3.5 w-3.5`, stroke 3.
    static let checkIcon: CGFloat = 11
    /// Gap between a control and its label.
    static let labelGap: CGFloat = 8
}

/// `inset 0 1px 0 0 foreground/alpha`: a 1 pt top edge fading out over the first eighth of the shape.
private func visionInsetTopEdge<S: InsettableShape>(_ shape: S, color: Color) -> some View {
    shape.strokeBorder(
        LinearGradient(
            stops: [
                Gradient.Stop(color: color, location: 0),
                Gradient.Stop(color: color.opacity(0), location: 0.12),
            ],
            startPoint: .top, endPoint: .bottom),
        lineWidth: VisionControlMetrics.borderWidth
    )
    .allowsHitTesting(false)
}

/// The row every toggle style shares: the control and the label as one plain button, so the whole
/// row is the hit target, Space activates it, and VoiceOver reads it as a toggle.
private struct VisionToggleRow<Control: View>: View {
    let configuration: ToggleStyleConfiguration
    let control: Control
    /// `false` draws the control alone; the label stays the accessibility name. A custom style does
    /// not inherit `.labelsHidden()`, so hidden-label call sites use the `…Labelless` styles.
    var showsLabel = true
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: VisionToggleMetrics.labelGap) {
                control
                if showsLabel { configuration.label }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : VisionControlMetrics.disabledOpacity)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.automatic)
        }
    }
}

/// The `Switch` (components/ui/switch.tsx): `h-[22px] w-[38px] rounded-full`, off
/// `bg-foreground/[0.1]`, on `bg-primary` with `inset 0 0 0 1px primary/0.6` and the glow
/// `0 2px 10px -2px primary/0.4`, an 18 pt `bg-background` thumb with `0 1px 3px rgba(0,0,0,.3)`,
/// colour over `--duration-normal` and the thumb on the snappy spring (no animation under Reduce
/// Motion). Use as `.toggleStyle(.visionSwitch)`.
struct VisionSwitchToggleStyle: ToggleStyle {
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        VisionToggleRow(
            configuration: configuration, control: VisionSwitchControl(isOn: configuration.isOn),
            showsLabel: showsLabel)
    }
}

private struct VisionSwitchControl: View {
    let isOn: Bool
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let track = Capsule()
        ZStack(alignment: .leading) {
            track.fill(isOn ? theme.primary : theme.foreground.opacity(0.1))
                .shadow(color: theme.primary.opacity(isOn ? 0.4 : 0), radius: 5, y: 2)
            // `inset 0 1px 2px foreground/0.08`
            visionInsetTopEdge(track, color: theme.foreground.opacity(0.08))
            // The off track's edge at 3:1 on the card; the tint alone was about 1.2:1.
            track.strokeBorder(
                isOn ? theme.primary.opacity(0.6) : theme.controlBoundary, lineWidth: VisionControlMetrics.borderWidth)
            thumb
        }
        .frame(width: VisionToggleMetrics.switchWidth, height: VisionToggleMetrics.switchHeight)
        .animation(
            reduceMotion ? nil : .visionCurve(DesignTokens.Ease.glide, duration: DesignTokens.Duration.normal),
            value: isOn
        )
        .visionFocusRing(in: Capsule())
    }

    private var thumb: some View {
        Circle()
            .fill(theme.background)
            .overlay(visionInsetTopEdge(Circle(), color: theme.foreground.opacity(0.12)))
            .frame(width: VisionToggleMetrics.switchThumb, height: VisionToggleMetrics.switchThumb)
            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
            .offset(x: isOn ? VisionToggleMetrics.switchThumbOn : VisionToggleMetrics.switchThumbOff)
            .animation(VisionControlMetrics.snappySpring(reduceMotion: reduceMotion), value: isOn)
    }
}

/// The `Checkbox` (components/ui/checkbox.tsx): 18 pt `rounded-chip`, `border-input/80
/// bg-background/40`, `hover:border-primary/60`, checked `border-primary bg-primary` with a 14 pt
/// check (stroke 3) and the glow `0 2px 8px -2px primary/0.35`. Use as `.toggleStyle(.visionCheckbox)`.
struct VisionCheckboxToggleStyle: ToggleStyle {
    var showsLabel = true
    func makeBody(configuration: Configuration) -> some View {
        VisionToggleRow(
            configuration: configuration, control: VisionCheckboxControl(isOn: configuration.isOn),
            showsLabel: showsLabel)
    }
}

private struct VisionCheckboxControl: View {
    let isOn: Bool
    @Environment(\.visionTheme) private var theme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(DesignTokens.Radius.chip), style: .continuous)
        ZStack {
            shape.fill(isOn ? theme.primary : Color(token: theme.palette.background, opacity: 0.4))
            visionInsetTopEdge(shape, color: theme.foreground.opacity(0.04))
            shape.strokeBorder(border, lineWidth: VisionControlMetrics.borderWidth)
            if isOn {
                Image(systemName: "checkmark")
                    .font(.system(size: VisionToggleMetrics.checkIcon, weight: .heavy))
                    .foregroundStyle(theme.primaryForeground)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: VisionToggleMetrics.boxSide, height: VisionToggleMetrics.boxSide)
        .shadow(color: theme.primary.opacity(isOn ? 0.35 : 0), radius: 4, y: 2)
        .contentShape(shape)
        .visionFocusRing(cornerRadius: CGFloat(DesignTokens.Radius.chip))
        .animation(VisionControlMetrics.fastTransition(reduceMotion: reduceMotion), value: isOn)
        .animation(VisionControlMetrics.fastTransition(reduceMotion: reduceMotion), value: hovering)
        .onHover { hovering = $0 }
    }

    private var border: Color {
        if isOn { return theme.primary }
        if hovering && isEnabled { return theme.primary.opacity(0.6) }
        return theme.controlBoundary
    }
}

extension ToggleStyle where Self == VisionSwitchToggleStyle {
    /// Replaces `.toggleStyle(.switch)`.
    static var visionSwitch: VisionSwitchToggleStyle { VisionSwitchToggleStyle() }
}

extension ToggleStyle where Self == VisionSwitchToggleStyle {
    /// `.visionSwitch` without the visible label, for a switch whose name sits beside it (the
    /// `.labelsHidden()` call sites); VoiceOver still reads the label.
    static var visionSwitchLabelless: VisionSwitchToggleStyle { VisionSwitchToggleStyle(showsLabel: false) }
}

extension ToggleStyle where Self == VisionCheckboxToggleStyle {
    /// Replaces `.toggleStyle(.checkbox)`.
    static var visionCheckbox: VisionCheckboxToggleStyle { VisionCheckboxToggleStyle() }
}

extension ToggleStyle where Self == VisionCheckboxToggleStyle {
    /// `.visionCheckbox` without the visible label; the label stays the VoiceOver name.
    static var visionCheckboxLabelless: VisionCheckboxToggleStyle { VisionCheckboxToggleStyle(showsLabel: false) }
}
