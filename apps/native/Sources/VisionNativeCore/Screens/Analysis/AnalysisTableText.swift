/// Rows of an analysis result as plain text for the pasteboard. Tab-separated text pastes into
/// Numbers, Excel and Mail as a table.
public enum AnalysisTableText: Sendable {
    /// A line with the column titles and one line per row. Numbers keep every digit and a point,
    /// so a spreadsheet reads them as numbers; while balances are hidden they stay hidden.
    public static func text(_ rows: [AnalysisRow], columns: [AnalysisColumn], titles: [String]) -> String {
        let lines = rows.map { row in columns.map { value(row[$0.id], column: $0) } }
        return ([titles.map(TransactionTable.cell)] + lines).map { $0.joined(separator: "\t") }
            .joined(separator: "\n")
    }

    /// One value as it is copied.
    public static func value(_ value: AnalysisValue?, column: AnalysisColumn) -> String {
        guard let value, value != .null else { return "" }
        guard AnalysisPresentation.isNumeric(column.type) else {
            return TransactionTable.cell(AnalysisPresentation.rawText(value))
        }
        return BalancePrivacy.isHidden ? BalancePrivacy.mask : AnalysisPresentation.rawText(value)
    }
}
