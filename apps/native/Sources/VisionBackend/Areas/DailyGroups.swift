import VisionNativeCore

/// The daily sums the statistics convert: one lens entity's transactions (a recipient's, a tag's, a
/// category's) of one day in one currency, added up exactly before conversion.
///
/// The queries sort by entity, day and currency and Swift adds up the adjacent rows. `GROUP BY` with
/// `dec_sum` would parse, format and allocate per row and carry every name through the sorter.
extension AggregationsArea {
    /// The spending of an entity per day and currency, in that order. `tables` starts with
    /// `transactions t`; `id` is the entity's id and `labels` names it. The rows are the active
    /// ones below zero that are not internal transfers (ADR-083) and that `filter` keeps.
    static func dailySpending(
        _ session: BackendSession, id: String, labels: String, from tables: String, filter: String
    ) throws -> [ConvertibleRow] {
        var names: [Int: String] = [:]
        try session.scan(labels, []) { values in
            if case .integer(let id) = values[0], case .text(let name) = values[1] { names[Int(id)] = name }
            return true
        }
        var rows: [ConvertibleRow] = []
        var sum = ExactDecimal(coefficient: .zero, scale: 0)
        func closeGroup() {
            guard let last = rows.indices.last else { return }
            rows[last].amount = NumberText.fromDecimal(sum).magnitude
        }
        try session.scan(
            """
            SELECT \(id) AS entity_id, t.date, t.currency, t.amount
            FROM \(tables)
            WHERE \(LedgerScan.active) AND dec_sign(t.amount) < 0 AND t.is_transfer = 0
              \(filter)
            ORDER BY 1, 2, 3
            """, []
        ) { values in
            guard case .integer(let entity) = values[0], case .text(let day) = values[1],
                case .text(let currency) = values[2], let amount = try SQLArguments.decimal(values[3])
            else { return true }
            if let last = rows.indices.last, rows[last].entityId == Int(entity), rows[last].date == day,
                rows[last].currency == currency
            {
                sum = try ExactDecimal.add(sum, amount)
                rows[last].count += 1
            } else {
                closeGroup()
                sum = amount
                let key = Int(entity)
                rows.append(ConvertibleRow(amount: 0, currency: currency, date: day, entityId: key, label: names[key] ?? ""))
            }
            return true
        }
        closeGroup()
        return rows
    }

    /// `dailySpending` of the recipients, an alias counting as its primary.
    static func dailyRecipientSpending(_ session: BackendSession, filter: String) throws -> [ConvertibleRow] {
        try dailySpending(
            session, id: "COALESCE(pr.id, r.id)", labels: "SELECT id, name FROM recipients",
            from: """
                transactions t JOIN recipients r ON t.recipient_id = r.id \
                LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
                """,
            filter: filter)
    }

    /// A lens entity's rows of one period.
    struct PeriodRun {
        let entityId: Int  // lint:allow raw-id a pivot row's grouping key, not a stored entity id
        let period: Substring
        let rows: ArraySlice<ConvertibleRow>
    }

    /// The runs of `rows` with one entity and one period: the first `periodLength` characters of the
    /// day, so 4 for a year, 7 for a month and 0 for all time.
    static func periodRuns(_ rows: [ConvertibleRow], periodLength: Int) -> [PeriodRun] {
        var runs: [PeriodRun] = []
        var start = rows.startIndex
        while start < rows.endIndex {
            let entity = rows[start].entityId
            let period = rows[start].date.prefix(periodLength)
            let end = rows[start...].firstIndex { $0.entityId != entity || !$0.date.hasPrefix(period) } ?? rows.endIndex
            runs.append(PeriodRun(entityId: entity, period: period, rows: rows[start..<end]))
            start = end
        }
        return runs
    }
}
