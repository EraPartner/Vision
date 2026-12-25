/// The rows chosen in a list, by the rules of a Mac list: a click takes one row, ⌘ adds or drops
/// one, ⇧ takes everything up to it, and the arrow keys move or, with ⇧, extend.
public struct RowSelection<ID: Hashable & Sendable>: Equatable, Sendable {
    public enum Step: Sendable { case up, down, first, last, pageUp, pageDown }

    /// The rows Page Up and Page Down pass over.
    public static var page: Int { 10 }

    public private(set) var ids: Set<ID> = []
    /// The row the keyboard moves from.
    public private(set) var lead: ID?
    /// The fixed end of a range.
    private var anchor: ID?

    public init() {}

    public var isEmpty: Bool { ids.isEmpty }

    /// The chosen rows that are still in the list, in its order.
    public func ordered(in rows: [ID]) -> [ID] { ids.isEmpty ? [] : rows.filter(ids.contains) }

    public mutating func click(_ id: ID, toggles: Bool = false, extends: Bool = false, in rows: [ID]) {
        if extends, let range = range(to: id, in: rows) {
            ids = Set(rows[range])
            lead = id
        } else if toggles, ids.contains(id) {
            ids.remove(id)
            lead = ids.isEmpty ? nil : id
            anchor = lead
        } else {
            ids = toggles ? ids.union([id]) : [id]
            lead = id
            anchor = id
        }
    }

    /// The row to scroll to; nil when there is nowhere to go. The first step into a list takes its
    /// first row, or its last one going up.
    public mutating func move(_ step: Step, extends: Bool = false, in rows: [ID]) -> ID? {
        guard !rows.isEmpty else { return nil }
        let last = rows.count - 1
        let target: Int
        if let index = lead.flatMap(rows.firstIndex(of:)) {
            target =
                switch step {
                case .up: index - 1
                case .down: index + 1
                case .pageUp: index - Self.page
                case .pageDown: index + Self.page
                case .first: 0
                case .last: last
                }
        } else {
            target =
                switch step {
                case .up, .pageUp, .last: last
                case .down, .pageDown, .first: 0
                }
        }
        let id = rows[min(max(target, 0), last)]
        click(id, extends: extends, in: rows)
        return id
    }

    public mutating func selectAll(in rows: [ID]) {
        ids = Set(rows)
        anchor = rows.first
        lead = rows.last
    }

    public mutating func clear() { self = RowSelection() }

    private func range(to id: ID, in rows: [ID]) -> ClosedRange<Int>? {
        guard let start = anchor.flatMap(rows.firstIndex(of:)), let end = rows.firstIndex(of: id) else { return nil }
        return min(start, end)...max(start, end)
    }
}

extension TransactionTable {
    /// Rows of any list as tab-separated text under their column titles, for a spreadsheet. While
    /// balances are hidden, numbers stay hidden.
    public static func text(titles: [String], rows: [[TableRawValue]]) -> String {
        let lines = rows.map { row in
            row.map { value in
                guard case .number(let number) = value else { return cell(value.string ?? "") }
                return BalancePrivacy.isHidden ? BalancePrivacy.mask : VisionFormat.plain(number)
            }
        }
        return ([titles.map(cell)] + lines).map { $0.joined(separator: "\t") }.joined(separator: "\n")
    }
}
