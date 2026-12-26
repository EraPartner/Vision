import AppKit
import SwiftUI

/// The widths a person gave a table's columns. With a name they are kept between launches, as an
/// `NSTableView` does with its autosave name.
@Observable
final class ColumnWidths {
    /// The widest a double click on a divider makes a column; a drag can go further.
    static let widestFit: CGFloat = 480
    /// The rows a double click measures.
    static let measuredRows = 200

    @ObservationIgnored private let key: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private lazy var saved = key.flatMap { defaults.dictionary(forKey: $0) as? [String: Double] } ?? [:]
    /// The widths since a column was first resized; until then the kept ones stand.
    private var changed: [String: Double]?

    init(name: String?, defaults: UserDefaults = .standard) {
        key = name.map { "columnWidths." + $0 }
        self.defaults = defaults
    }

    var values: [String: Double] { changed ?? saved }

    subscript(_ column: String) -> CGFloat? {
        get { values[column].map { CGFloat($0) } }
        set {
            var next = values
            next[column] = newValue.map(Double.init)
            changed = next
        }
    }

    /// Writes the widths, once a drag has ended.
    func save() {
        guard let key else { return }
        if values.isEmpty { defaults.removeObject(forKey: key) } else { defaults.set(values, forKey: key) }
    }

    /// Back to the table's own widths.
    func reset() {
        changed = [:]
        save()
    }

    /// The width that shows every one of `cells` whole.
    static func fitting(_ cells: some View) -> CGFloat {
        let host = NSHostingView(rootView: VStack(alignment: .leading, spacing: 0) { cells }.fixedSize())
        return min(host.fittingSize.width.rounded(.up), widestFit)
    }
}
