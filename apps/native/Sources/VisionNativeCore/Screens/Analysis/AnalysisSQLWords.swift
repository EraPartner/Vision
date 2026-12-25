/// The words the SQL editor offers for the one being typed: the chosen datasets' tables and
/// columns, then the words of the language.
public enum AnalysisSQLWords: Sendable {
    private static let language = [
        "SELECT", "FROM", "WHERE", "GROUP BY", "ORDER BY", "HAVING", "LIMIT", "OFFSET", "JOIN", "LEFT JOIN", "INNER JOIN",
        "ON", "AS", "AND", "OR", "NOT", "IN", "IS NULL", "IS NOT NULL", "LIKE", "BETWEEN", "EXISTS", "DISTINCT", "CASE",
        "WHEN", "THEN", "ELSE", "END", "WITH", "UNION ALL", "UNION", "ASC", "DESC", "OVER", "PARTITION BY",
        "SUM", "COUNT", "AVG", "MIN", "MAX", "ABS", "ROUND", "COALESCE", "SUBSTR", "LOWER", "UPPER", "STRFTIME", "DATE",
    ]

    /// Nothing is offered for an empty word. Words of the language follow the case of what was typed.
    public static func completions(of typed: String, datasets: [AnalysisDataset], chosen: [String]) -> [String] {
        guard !typed.isEmpty else { return [] }
        let sources = datasets.filter { chosen.contains($0.id) }
        let names = sources.map(\.relation) + sources.flatMap { $0.fields.map(\.id) }
        let start = typed.lowercased()
        let isLowercase = typed == start
        var offered: Set<String> = []
        return (names + language.map { isLowercase ? $0.lowercased() : $0 }).filter {
            $0.lowercased().hasPrefix(start) && $0.count > typed.count && offered.insert($0).inserted
        }
    }
}
