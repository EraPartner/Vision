import Foundation

/// The Transaction menu's items. They act on the checked rows, or else on the row the inspector
/// shows.
public enum TransactionMenuAction: String, CaseIterable, Hashable, Sendable {
    case details
    case quickLook
    case edit
    case category
    case payee
    case tags
    case split
    case duplicate
    case toggleActive
    case transfer
    case copy
    case export
    case delete

    /// The symbol of the same action in the row and bulk menus.
    public var symbol: String {
        switch self {
        case .details: return "info.circle"
        case .quickLook: return "eye"
        case .edit: return "pencil"
        case .category: return "folder"
        case .payee: return "person.crop.circle"
        case .tags: return "tag"
        case .split: return "person.2"
        case .duplicate: return "plus.square.on.square"
        case .toggleActive: return "eye.slash"
        case .transfer: return "arrow.left.arrow.right"
        case .copy: return "tablecells"
        case .export: return "square.and.arrow.up"
        case .delete: return "trash"
        }
    }
}

extension TransactionsModel {
    /// The one row a menu command means: the only checked row, or else the inspector's row.
    public var commandRow: TransactionRow? {
        if selection.ids.isEmpty { return selectedRow }
        guard selection.mode == .ids, selection.ids.count == 1, let id = selection.ids.first else { return nil }
        return row(id)
    }

    /// Several rows are checked, so a command runs on all of them.
    private var commandsAreBulk: Bool { selection.mode == .filter || selection.ids.count > 1 }

    /// The rows a copy or a drag takes, in list order.
    public var commandRows: [TransactionRow] {
        if selection.mode == .filter { return visibleRows }
        if !selection.ids.isEmpty { return visibleRows.filter { selection.contains($0.id) } }
        return selectedRow.map { [$0] } ?? []
    }

    /// The rows a drag that starts on `row` takes: every checked row when it is one of them.
    public func dragRows(from row: TransactionRow) -> [TransactionRow] {
        selection.contains(row.id) ? commandRows : [row]
    }

    /// What the current selection allows.
    public var menuActions: Set<TransactionMenuAction> {
        guard rowEditor == nil, !bulkBusy else { return [] }
        if commandsAreBulk {
            var actions: Set<TransactionMenuAction> = [.category, .payee, .toggleActive, .copy, .export, .delete]
            if !bulkIdsOnly { actions.formUnion([.tags, .split]) }
            if transferPair != nil { actions.insert(.transfer) }
            return actions
        }
        guard let row = commandRow else { return [] }
        var actions: Set<TransactionMenuAction> = [
            .quickLook, .edit, .category, .payee, .tags, .copy, .export, .delete,
        ]
        if inspector?.id != row.id { actions.insert(.details) }
        if updatesInFlight == 0 { actions.insert(.toggleActive) }
        if Self.splitIsNative { actions.insert(.split) }
        if row.canDuplicate { actions.insert(.duplicate) }
        return actions
    }

    /// Runs a menu command on the selection. A dialog that works on checked rows gets the
    /// inspector's row checked first, so one row and many take the same path.
    ///
    /// - Parameter copy: puts the rows' table on the pasteboard.
    public func perform(_ action: TransactionMenuAction, copy: @MainActor (String) -> Void) async {
        guard menuActions.contains(action) else { return }
        let row = commandRow
        switch action {
        case .details:
            if let row { select(row.id) }
        case .quickLook:
            if let row { toggleQuickLook(row.id) }
        case .edit:
            if let row { startEditing(row) }
        case .category: openCommandDialog(.recategorize)
        case .payee: openCommandDialog(.recipient)
        case .tags: openCommandDialog(.tag)
        case .export: openCommandDialog(.export)
        case .split:
            if commandsAreBulk { openBulkDialog(.split) } else if let row { requestSplit(row) }
        case .duplicate:
            if let row { await duplicate(row) }
        case .toggleActive:
            if commandsAreBulk {
                await requestBulkSetActive(commandSelectionIsExcluded)
            } else if let row {
                await toggleActive(row)
            }
        case .transfer: requestMarkTransfer()
        case .copy: copy(TransactionTable.text(commandRows, labels: labels, accountNames: accountNames))
        case .delete:
            if commandsAreBulk { requestBulkDelete() } else if let row { requestDelete(row) }
        }
    }

    /// Every selected row is already left out of totals, so the command includes them again.
    public var commandSelectionIsExcluded: Bool {
        let rows = commandRows
        return !rows.isEmpty && rows.allSatisfy { !$0.isActive }
    }

    private func openCommandDialog(_ dialog: TransactionBulkDialog) {
        if selection.ids.isEmpty, let row = selectedRow {
            toggleSelection(row.id)
            commandCheckedRow = row.id
        }
        openBulkDialog(dialog)
    }

    /// The dialog of a menu command closed: the row it checked is unchecked again.
    func releaseCommandSelection() {
        guard let id = commandCheckedRow else { return }
        commandCheckedRow = nil
        if selection.mode == .ids, selection.ids == [id] { selection.clear() }
    }
}

/// Transactions as plain text for the pasteboard and for drags. Tab-separated text pastes into
/// Numbers, Excel and Mail as a table.
public enum TransactionTable: Sendable {
    /// Date, payee, category, account, amount, currency and description, one row per line.
    /// Amounts are plain decimals with a point, so a spreadsheet reads them as numbers.
    public static func text(
        _ rows: [TransactionRow], labels: TransactionLabels, accountNames: [AccountID: String]
    ) -> String {
        rows.map { values($0, labels: labels, accountNames: accountNames).joined(separator: "\t") }
            .joined(separator: "\n")
    }

    /// The same table as a CSV file with a header line, for rows dragged into the Finder.
    public static func csv(
        _ rows: [TransactionRow], labels: TransactionLabels, accountNames: [AccountID: String],
        strings: any Localizing
    ) -> String {
        let header = [
            TransactionColumn.date.headerKey, TransactionColumn.recipient.headerKey, TransactionColumn.category.headerKey,
            TransactionColumn.bank.headerKey, TransactionColumn.amount.headerKey, TransactionColumn.currency.headerKey,
        ].map { strings.t($0) } + [strings.t(TransactionDetailField.memo.labelKey)]
        let lines = [header] + rows.map { values($0, labels: labels, accountNames: accountNames) }
        return lines.map { $0.map(quoted).joined(separator: ",") + "\r\n" }.joined()
    }

    private static func values(
        _ row: TransactionRow, labels: TransactionLabels, accountNames: [AccountID: String]
    ) -> [String] {
        let texts = [row.recipient(labels), row.category(labels), row.accountLabel(accountNames)].map(cell)
        return [row.day] + texts
            + [VisionFormat.plain(row.amount), row.displayCurrency.rawValue, cell(row.memo ?? "")]
    }

    private static func quoted(_ value: String) -> String {
        guard value.contains(where: { ",\";".contains($0) }) else { return value }
        return "\"" + value.replacing("\"", with: "\"\"") + "\""
    }

    /// One cell: a tab or line break inside a value would shift every later cell, and a
    /// spreadsheet would run a value that starts like a formula, so it gets an apostrophe.
    static func cell(_ value: String) -> String {
        let line = value.components(separatedBy: separators).joined(separator: " ")
        guard let first = line.first, "=+-@".contains(first) else { return line }
        return "'" + line
    }

    private static let separators = CharacterSet(charactersIn: "\t").union(.newlines)
}
