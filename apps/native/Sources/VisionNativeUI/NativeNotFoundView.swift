public import SwiftUI
public import VisionNativeCore

public struct NativeNotFoundView: View, Sendable {
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    public init(shell: NativeShellModel) { self.shell = shell }
    public var body: some View {
        VStack(spacing: 24) {
            VisionBrandMark().fill(theme.primary).frame(width: 40, height: 40).padding(20)
                .background(theme.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
                .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(shell.strings.t(.notFoundTitle)).font(.visionLargeTitle).monospacedDigit()
                    .accessibilityAddTraits(.isHeader)
                Text(shell.strings.t(.notFoundHeading)).font(Font.visionTitle3)
                    .foregroundStyle(theme.secondaryLabel)
            }
            Text(shell.strings.t(.notFoundDescription)).foregroundStyle(theme.secondaryLabel)
            Button {
                shell.navigate(to: .home(.init()))
            } label: {
                Label(shell.strings.t(.notFoundBackHome), systemImage: "arrow.left")
            }.buttonStyle(.visionPrimary)
            HStack(spacing: 12) {
                Button(shell.strings.t(.navTransactions)) { shell.navigate(to: .transactions(.init())) }
                Text("·").accessibilityHidden(true)
                Button(shell.strings.t(.navImportExport)) { shell.navigate(to: .importExport) }
            }.buttonStyle(.plain).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
                .accessibilityAddTraits(.isLink)
        }.multilineTextAlignment(.center).frame(maxWidth: 448).padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity).foregroundStyle(theme.foreground)
            .background(theme.background)
    }
}

/// Verbatim VisionMark.tsx geometry, in its 262 296 500 500 view box.
nonisolated struct VisionBrandMark: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - 262) / 500 * rect.width, y: rect.minY + (y - 296) / 500 * rect.height)
        }
        var path = Path()
        path.move(to: point(268, 300))
        for pair: (CGFloat, CGFloat) in [(512, 792), (756, 300), (656, 300), (512, 596), (368, 300)] {
            path.addLine(to: point(pair.0, pair.1))
        }
        path.closeSubpath()
        let center = point(512, 444)
        path.addEllipse(
            in: CGRect(
                x: center.x - rect.width * 0.08, y: center.y - rect.height * 0.08, width: rect.width * 0.16,
                height: rect.height * 0.16))
        return path
    }
}
