/// One line of Spotlight (ADR-294): an account, payee or category by name, and the page it opens.
/// It never holds an amount, a balance, an account number or a transaction.
public struct SpotlightEntry: Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case account, payee, category }

    public let kind: Kind
    /// The link that opens it, as `DestinationURL` writes it; also its id in the index.
    public let link: String
    public let title: String

    public static func accounts(_ accounts: [OpenAPI.Account]) -> [SpotlightEntry] {
        accounts.map {
            SpotlightEntry(
                kind: .account, link: DestinationURL.encode(.init(.accountDetail($0.id, since: nil))),
                title: $0.displayName ?? $0.name)
        }
    }

    public static func payees(_ payees: [OpenAPI.Recipient]) -> [SpotlightEntry] {
        payees.map { payee in
            var filters = TransactionFilters()
            filters.recipientId = payee.id
            filters.filterLabel = payee.name
            return SpotlightEntry(
                kind: .payee, link: DestinationURL.encode(.init(.transactions(.init(filters: filters)))),
                title: payee.name)
        }
    }

    public static func categories(_ categories: [OpenAPI.CategoryNode]) -> [SpotlightEntry] {
        categories.map { category in
            var filters = TransactionFilters()
            filters.categoryId = category.id
            filters.filterLabel = category.name
            return SpotlightEntry(
                kind: .category, link: DestinationURL.encode(.init(.transactions(.init(filters: filters)))),
                title: category.path.isEmpty ? category.name : category.path.joined(separator: " › "))
        }
    }
}
