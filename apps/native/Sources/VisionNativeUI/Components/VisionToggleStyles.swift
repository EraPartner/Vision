import SwiftUI
import VisionNativeCore

/// The Mac's own switch, in the theme's colour, before its label. A click on the label works it too.
/// Use as `.toggleStyle(.visionSwitch)`.
struct VisionSwitchToggleStyle: ToggleStyle {
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        VisionSwitchRow(configuration: configuration, showsLabel: showsLabel)
    }
}

private struct VisionSwitchRow: View {
    let configuration: ToggleStyleConfiguration
    let showsLabel: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 8) {
            // Without its visible label, the control still tells VoiceOver its name.
            Toggle(configuration).toggleStyle(.switch).labelsHidden()
            if showsLabel {
                configuration.label
                    .opacity(isEnabled ? 1 : VisionControlMetrics.disabledOpacity)
                    .contentShape(Rectangle())
                    .onTapGesture { configuration.isOn.toggle() }
                    .accessibilityHidden(true)
            }
        }
        .modifier(VisionToggleTint())
    }
}

/// The Mac's own checkbox, in the theme's colour. Use as `.toggleStyle(.visionCheckbox)`.
struct VisionCheckboxToggleStyle: ToggleStyle {
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if showsLabel {
                Toggle(configuration).toggleStyle(.checkbox)
            } else {
                Toggle(configuration).toggleStyle(.checkbox).labelsHidden()
            }
        }
        .modifier(VisionToggleTint())
    }
}

/// Sheets and popovers do not inherit the tint of the window, so every control sets it.
private struct VisionToggleTint: ViewModifier {
    @Environment(\.visionTheme) private var theme

    func body(content: Content) -> some View { content.tint(theme.primary) }
}

extension ToggleStyle where Self == VisionSwitchToggleStyle {
    static var visionSwitch: VisionSwitchToggleStyle { VisionSwitchToggleStyle() }
    /// A switch whose name sits beside it; VoiceOver still reads the label.
    static var visionSwitchLabelless: VisionSwitchToggleStyle { VisionSwitchToggleStyle(showsLabel: false) }
}

extension ToggleStyle where Self == VisionCheckboxToggleStyle {
    static var visionCheckbox: VisionCheckboxToggleStyle { VisionCheckboxToggleStyle() }
    /// A checkbox without the visible label; the label stays the VoiceOver name.
    static var visionCheckboxLabelless: VisionCheckboxToggleStyle { VisionCheckboxToggleStyle(showsLabel: false) }
}
