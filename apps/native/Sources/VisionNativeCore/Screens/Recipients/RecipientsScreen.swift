import Foundation

/// The Recipients screen's link path, sort keys, server-search gate and the filters of a
/// payee name's transactions link.
public enum RecipientsScreen: Sendable {
    public static let path = "/recipients"
    /// `RECIPIENT_SORT_KEYS`.
    public static let sortKeys = ["name", "primary_bank_account", "default_category_name", "notes", "is_active"]
    /// `SERVER_SEARCH_MIN_LENGTH`.
    public static let searchMinimumLength = 3

    /// `gateServerSearch`: the trimmed text from 3 characters, else `""`.
    public static func gate(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count >= searchMinimumLength ? trimmed : ""
    }

    /// The name link's filters: `recipient_id=<id>&filter_label=<name>`.
    public static func transactionsFilters(_ payee: OpenAPI.Recipient) -> TransactionFilters {
        var filters = TransactionFilters()
        filters.recipientId = payee.id
        filters.filterLabel = payee.name
        return filters
    }
}

/// The cells of the payees table as `VirtualDataTable` reads them for its column filters.
public enum PayeeColumns: Sendable {
    public static let name = "name"
    public static let account = "primary_bank_account"
    public static let category = "default_category_name"
    public static let notes = "notes"
    public static let status = "is_active"

    /// The raw value of a column, as the table row holds it: the usual account reads
    /// `recipientsPage.none` when empty and the notes `""`.
    public static func value(_ payee: OpenAPI.Recipient, key: String, none: String) -> TableRawValue {
        switch key {
        case name: return .text(payee.name)
        case account:
            let value = payee.primaryBankAccount ?? ""
            return .text(value.isEmpty ? none : value)
        case category: return payee.defaultCategoryName.map(TableRawValue.text) ?? .none
        case notes: return .text(payee.notes ?? "")
        case status: return .bool(payee.isActive)
        default: return .none
        }
    }

    /// The category badge: the detail of `GENERAL:DETAIL` (or the whole name), in sentence
    /// case; `nil` for none.
    public static func categoryLabel(_ name: String?) -> String? {
        guard let name, !name.isEmpty else { return nil }
        let parts = name.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let general = parts[0].trimmingCharacters(in: .whitespaces)
        let detail = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        let label = detail.isEmpty ? general : detail
        guard let first = label.first else { return label }
        return String(first) + label.dropFirst().lowercased()
    }
}

/// The payees table's rows are keyed by the payee id.
extension OpenAPI.Recipient: Identifiable {}
