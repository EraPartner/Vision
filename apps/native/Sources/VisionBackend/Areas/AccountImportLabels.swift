import Foundation
import VisionNativeCore

/// What imports call an account besides its own name (ADR-288): the bank labels and broker
/// identities of the accounts merged into it, and the names it had before a rename. The
/// merged account's row is gone, so without these the next import of its file would create
/// the account again (`bankLabel`) or book its cash rows a second time (`importIdentity`).
enum AccountImportLabels {
    enum Kind: String {
        /// The account name in a bank file, compared as `accounts.name` is.
        case bankLabel = "bank_label"
        /// `accounts.import_identity`, part of the fingerprint of a broker row.
        case importIdentity = "import_identity"
    }

    private static let store = """
        ON CONFLICT (kind, lower(btrim(label))) DO UPDATE SET account_id = excluded.account_id, label = excluded.label
        """

    /// A merge, before the sources are deleted: the survivor takes over the sources' names,
    /// identities and stored labels. `sourceJson` is the JSON array of the source ids.
    static func adopt(_ session: BackendSession, target: AccountID, sourceJson: String) throws {
        let arguments: [SQLValue] = [.integer(Int64(target.rawValue)), .text(sourceJson)]
        try session.write(
            "UPDATE account_import_labels SET account_id = ?1 WHERE account_id IN (SELECT value FROM json_each(?2))",
            arguments)
        for (kind, column) in [(Kind.bankLabel, "name"), (Kind.importIdentity, "import_identity")] {
            try session.write(
                """
                INSERT INTO account_import_labels (account_id, kind, label)
                SELECT ?1, '\(kind.rawValue)', \(column) FROM accounts WHERE id IN (SELECT value FROM json_each(?2))
                \(store)
                """, arguments)
        }
    }

    /// A rename: files keep the old name.
    static func keepName(_ session: BackendSession, _ name: String, of account: AccountID) throws {
        try session.write(
            "INSERT INTO account_import_labels (account_id, kind, label) VALUES (?, '\(Kind.bankLabel.rawValue)', ?) \(store)",
            [.integer(Int64(account.rawValue)), .text(name)])
    }

    /// The name of the account that a file's label stands for, when no account has the label
    /// as its own name; nil when the label is unknown.
    static func accountName(_ session: BackendSession, forLabel label: String) throws -> String? {
        try session.row(
            """
            SELECT a.name AS name FROM account_import_labels l JOIN accounts a ON a.id = l.account_id
             WHERE l.kind = '\(Kind.bankLabel.rawValue)' AND lower(btrim(l.label)) = lower(btrim(?1))
               AND NOT EXISTS (SELECT 1 FROM accounts own WHERE lower(btrim(own.name)) = lower(btrim(?1)))
            """, [.text(label)])?.optionalText("name")
    }

    /// The broker identities an account took over from the accounts merged into it.
    static func mergedIdentities(_ session: BackendSession, of account: AccountID) throws -> [String] {
        try session.rows(
            "SELECT label FROM account_import_labels WHERE account_id = ? AND kind = '\(Kind.importIdentity.rawValue)' ORDER BY id",
            [.integer(Int64(account.rawValue))]
        ).map { try $0.text("label") }
    }

    /// The broker identities of the other accounts a portfolio import can go to. A trade that was
    /// moved to `account` after its import still has one of these in its fingerprint.
    static func otherImportIdentities(_ session: BackendSession, than account: AccountID) throws -> [String] {
        let types = PortfolioImportCommitArea.portfolioAccountTypes.sorted()
        return try session.rows(
            """
            SELECT import_identity FROM accounts
             WHERE id <> ? AND type IN (\(types.map { _ in "?" }.joined(separator: ", "))) ORDER BY id
            """,
            [.integer(Int64(account.rawValue))] + types.map { .text($0) }
        ).map { try $0.text("import_identity") }
    }
}
