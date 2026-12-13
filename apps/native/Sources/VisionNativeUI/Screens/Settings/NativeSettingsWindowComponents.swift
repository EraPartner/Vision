import SwiftUI
import VisionNativeCore

struct NativeSettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 24, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

struct NativeSettingsGroup<Content: View>: View {
    var title: String? = nil
    var description: String? = nil
    @ViewBuilder var content: () -> Content
    @Environment(\.visionTheme) private var theme
    init(title: String? = nil, description: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.description = description
        self.content = content
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if title != nil || description != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let title {
                        // `type-headline` in full-strength text: a step above the `type-body` row titles.
                        Text(title).visionTextRole(DesignTokens.Typography.headline, relativeTo: .headline)
                            .foregroundStyle(theme.foreground)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if let description { Text(description).font(.footnote).foregroundStyle(theme.secondaryLabel) }
                }.padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 8)
            }
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
            .visionCardBackground()
    }
}

struct NativeSettingsRow<Content: View>: View {
    let title: String
    var description: String? = nil
    var stacked = false
    var destructive = false
    @ViewBuilder var content: () -> Content
    @Environment(\.visionTheme) private var theme
    init(
        title: String, description: String? = nil, stacked: Bool = false, destructive: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.description = description
        self.stacked = stacked
        self.destructive = destructive
        self.content = content
    }
    private var label: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).visionTextRole(DesignTokens.Typography.body, relativeTo: .body)
                .foregroundStyle(destructive ? theme.destructive : theme.foreground)
            if let description {
                Text(description).font(.footnote).foregroundStyle(theme.secondaryLabel).fixedSize(
                    horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .leading, spacing: 10) {
                    label
                    content()
                }
            } else {
                // `SettingRow`: title and footnote on the left, the control on the right; stacked
                // only when even that does not fit. The label's ideal width is pinned: left at its
                // one-line text width, any row with a description failed the fit and stacked.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 20) {
                        label.frame(minWidth: 145, idealWidth: 145)
                        content().frame(minWidth: 100, maxWidth: 230, alignment: .trailing)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        label
                        content()
                    }
                }
            }
        }.padding(.horizontal, 16).padding(.vertical, 13)
    }
}

struct NativeSettingsOption: Identifiable {
    let value: String
    let label: String
    var id: String { value }
    init(value: String, label: String) {
        self.value = value
        self.label = label
    }
}

struct NativeSettingsSelectRow: View {
    let title: String
    var description: String? = nil
    @Binding var value: String
    let options: [NativeSettingsOption]
    init(title: String, description: String? = nil, value: Binding<String>, options: [NativeSettingsOption]) {
        self.title = title
        self.description = description
        _value = value
        self.options = options
    }
    var body: some View {
        NativeSettingsRow(title: title, description: description) {
            VisionSelect(
                selection: $value,
                options: options.map { VisionSelectOption(value: $0.value, title: $0.label) },
                accessibilityLabel: title, expands: true
            )
            // The web select: a `w-48` field, value at the leading edge; wider when the chosen
            // value's name needs it, instead of cutting it.
            .frame(minWidth: 200)
        }
    }
}

/// One section of the settings rail: `ListRow` in a `rounded-control` button, `bg-primary/10` while
/// selected (`/15` on hover), a faint foreground fill on hover otherwise.
struct NativeSettingsRailRow: View {
    let title: String
    let symbol: String
    let isSelected: Bool
    @Environment(\.visionTheme) private var theme
    @State private var hovering = false

    private var fill: Color {
        if isSelected {
            return theme.primary.opacity(
                hovering ? NativeSettingsWindow.Layout.selectedHoverAlpha : NativeSettingsWindow.Layout.selectedAlpha)
        }
        return hovering ? theme.foreground.opacity(DesignTokens.Hover.ghostFillAlpha) : Color.clear
    }

    var body: some View {
        Label(title, systemImage: symbol).font(.body)
            .foregroundStyle(theme.foreground)
            .frame(maxWidth: .infinity, minHeight: NativeSettingsWindow.Layout.railRowHeight, alignment: .leading)
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .background(fill, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control, style: .continuous))
            .onHover { hovering = $0 }
    }
}

/// A 1 pt `border-border/60` rule: between the rail and the pane, and under the pane header.
struct NativeSettingsHairline: View {
    let vertical: Bool
    @Environment(\.visionTheme) private var theme

    var body: some View {
        Rectangle().fill(theme.border.opacity(NativeSettingsWindow.Layout.borderAlpha))
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
            .accessibilityHidden(true)
    }
}
