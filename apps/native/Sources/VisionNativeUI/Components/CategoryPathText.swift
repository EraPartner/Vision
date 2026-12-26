import Foundation
import VisionNativeCore

/// A stored category path for display: an upper-case path ("FINANCE:TAX") reads "Finance › Tax",
/// as on Home and Transactions; a mixed-case name is the user's own spelling and stays as typed.
enum CategoryPathText {
    static func display(_ path: String) -> String {
        path.split(separator: ":").map { part in
            let name = part.trimmingCharacters(in: .whitespaces)
            return name == name.uppercased() ? name.capitalized : name
        }.joined(separator: " › ")
    }

    /// The title of a Statistics category or group; rows without a category carry no id.
    static func title(_ name: String, ids: [CategoryID], strings: any Localizing) -> String {
        ids.isEmpty ? strings.t(.statsPageSankeyUncategorised) : display(name)
    }
}
