import Foundation

/// A stored category path for display: an upper-case path ("FINANCE:TAX") reads "Finance › Tax",
/// as on Home and Transactions; a mixed-case name is the user's own spelling and stays as typed.
enum CategoryPathText {
    static func display(_ path: String) -> String {
        path.split(separator: ":").map { part in
            let name = part.trimmingCharacters(in: .whitespaces)
            return name == name.uppercased() ? name.capitalized : name
        }.joined(separator: " › ")
    }
}
