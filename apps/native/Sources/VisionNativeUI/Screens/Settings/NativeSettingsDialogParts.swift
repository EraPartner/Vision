import SwiftUI
import VisionNativeCore

/// The web `variant="ghost"` button: no chrome at rest, a faint fill on hover.
struct NativeSettingsGhostButtonStyle: ButtonStyle {
    @Environment(\.visionTheme) private var theme
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        GhostBody(
            configuration: configuration, theme: theme, small: controlSize == .small || controlSize == .mini
        )
        .opacity(isEnabled ? 1 : 0.5)
    }

    private struct GhostBody: View {
        let configuration: ButtonStyleConfiguration
        let theme: VisionTheme
        let small: Bool
        @State private var hovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous)
            configuration.label
                .font(small ? .visionFootnote.weight(.medium) : .visionCallout.weight(.medium))
                .lineLimit(1)
                .foregroundStyle(configuration.role == .destructive ? theme.destructive : theme.foreground)
                .padding(.horizontal, small ? 10 : 14)
                .frame(minHeight: small ? 24 : 30)
                .background(shape.fill(theme.foreground.opacity(hovering || configuration.isPressed ? 0.06 : 0)))
                .contentShape(shape)
                .onHover { hovering = $0 }
        }
    }
}
