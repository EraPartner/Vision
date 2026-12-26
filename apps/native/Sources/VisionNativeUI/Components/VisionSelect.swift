import SwiftUI
import VisionNativeCore

/// One choosable item of a `VisionSelect`.
struct VisionSelectOption<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var isDisabled = false
    /// A 12 pt dot before the title, in the field and the menu.
    var swatch: Color?
    var id: Value { value }
}

/// What the menu of a `VisionSelect` holds: items, group headings and rules.
enum VisionSelectEntry<Value: Hashable> {
    case option(VisionSelectOption<Value>)
    case label(String)
    case separator
}

/// A pop-up button in Vision's field: the chrome of the text fields next to it, and the system's
/// pop-up menu, which opens with the current value over the field, takes typed letters and closes
/// on Escape. `selection` nil shows `placeholder`.
///
///     VisionSelect(selection: $currency, options: codes.map { .init(value: $0, title: $0) })
struct VisionSelect<Value: Hashable>: View {
    let selection: Binding<Value?>
    let entries: [VisionSelectEntry<Value>]
    var placeholder = ""
    /// The accessibility label of the button (the visible name lives in a `Label` next to it).
    var accessibilityLabel: String?
    /// The field fills the available width instead of fitting its title.
    var expands = false

    @Environment(\.visionTheme) private var theme
    @State private var isFocused = false
    @State private var isHovered = false

    init(
        selection: Binding<Value?>, entries: [VisionSelectEntry<Value>], placeholder: String = "",
        accessibilityLabel: String? = nil, expands: Bool = false
    ) {
        self.selection = selection
        self.entries = entries
        self.placeholder = placeholder
        self.accessibilityLabel = accessibilityLabel
        self.expands = expands
    }

    /// Picker-like: a non-optional selection over plain options.
    init(
        selection: Binding<Value>, options: [VisionSelectOption<Value>], placeholder: String = "",
        accessibilityLabel: String? = nil, expands: Bool = false
    ) {
        self.init(
            selection: Binding<Value?>(
                get: { selection.wrappedValue },
                set: { if let value = $0 { selection.wrappedValue = value } }),
            entries: options.map { .option($0) }, placeholder: placeholder,
            accessibilityLabel: accessibilityLabel, expands: expands)
    }

    /// The entry that holds the current value.
    private var selectedIndex: Int? {
        let value = selection.wrappedValue
        return entries.firstIndex { if case .option(let option) = $0 { option.value == value } else { false } }
    }

    var body: some View {
        let selectedIndex = selectedIndex
        field(selectedIndex.flatMap(option))
            .accessibilityHidden(true)
            .overlay {
                VisionPopUpButton(
                    source: VisionPopUpSource(
                        count: entries.count, selected: selectedIndex, placeholder: placeholder,
                        item: line, choose: { if let option = option($0) { selection.wrappedValue = option.value } }),
                    label: accessibilityLabel, isFocused: $isFocused, isHovered: $isHovered)
            }
    }

    private func option(_ index: Int) -> VisionSelectOption<Value>? {
        guard entries.indices.contains(index), case .option(let option) = entries[index] else { return nil }
        return option
    }

    private func line(_ index: Int) -> VisionPopUpItem {
        switch entries[index] {
        case .option(let option):
            .option(title: option.title, isDisabled: option.isDisabled, swatch: option.swatch)
        case .label(let title): .header(title)
        case .separator: .separator
        }
    }

    private func field(_ selected: VisionSelectOption<Value>?) -> some View {
        VisionFieldChrome(isFocused: isFocused, isHovered: isHovered) {
            HStack(spacing: 8) {
                if let swatch = selected?.swatch {
                    Circle().fill(swatch).frame(width: 12, height: 12)
                }
                (selected.map { Text(verbatim: $0.title).foregroundStyle(theme.foreground) }
                    ?? Text(verbatim: placeholder).visionPlaceholder(theme: theme))
                    .font(VisionControlMetrics.fieldFont)
                    .lineLimit(1)
                if expands { Spacer(minLength: 0) }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.visionCaption.weight(.medium))
                    .foregroundStyle(theme.secondaryLabel)
            }
            .frame(maxWidth: expands ? .infinity : nil, alignment: .leading)
        }
    }
}
