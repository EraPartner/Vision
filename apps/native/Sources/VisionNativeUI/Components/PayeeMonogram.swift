import SwiftUI

struct PayeeMonogram: View {
    let name: String
    @Environment(\.visionTheme) private var theme

    var body: some View {
        let words = name.split(whereSeparator: { $0.isWhitespace })
        let initials = words.prefix(2).compactMap(\.first)
        Text(verbatim: String(initials).uppercased())
            .font(.visionCaption.weight(.medium))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(theme.secondaryLabel)
            .frame(width: 26, height: 26)
            .background(theme.foreground.opacity(0.06), in: Circle())
            .accessibilityHidden(true)
    }
}
