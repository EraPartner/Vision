import Foundation
import VisionNativeCore

/// The payments of the past that a plan stands for. "With planned" adds every plan to the
/// forecast, so the statistics behind it must not hold the same bill a second time. Swift only.
enum PlannedHistory {
    private struct Payment {
        let id: TransactionID
        let date: String
        let amount: Double
        let account: AccountID?
        /// The plan it was marked as paid for, if any.
        let plan: Int?
    }

    private struct Party: Hashable {
        let cluster: Int64
        let currency: String
    }

    /// The transactions since `from` that belong to a repeating plan which is still running: the
    /// ones marked as paid for it, and, for each of its earlier dates without one, the nearest
    /// payment to the same payee that the automatic matching would accept. The amount is followed
    /// back in time, so a rent that rose every year is still the same rent.
    static func transactions(_ session: BackendSession, from: String, through: String) throws -> Set<TransactionID> {
        let plans = try session.rows(
            """
            SELECT pt.id, pt.planned_date, pt.amount, pt.currency, pt.is_recurring, pt.recurrence_pattern, \
                   pt.recurrence_day, pt.recurrence_end_date, pt.max_occurrences, pt.account_id, \
                   (SELECT COUNT(*) FROM planned_transaction_executions AS "e" \
                    WHERE "e"."planned_transaction_id" = "pt"."id") AS "execution_count", \
                   COALESCE(r.primary_recipient_id, pt.recipient_id) AS recipient_cluster_id, \
                   \(PlannedArea.LoanTable.column) \
            FROM planned_transactions pt LEFT JOIN recipients r ON r.id = pt.recipient_id \
            WHERE pt.is_active = 1 AND pt.is_executed = 0 AND pt.is_recurring = 1 \
            ORDER BY pt.id
            """)
        guard !plans.isEmpty else { return [] }

        var byPlan: [Int: [Payment]] = [:]
        var byParty: [Party: [Payment]] = [:]
        for row in try session.rows(
            """
            SELECT t.id, t.date, t.amount, t.currency, t.account_id, \
                   COALESCE(r.primary_recipient_id, t.recipient_id) AS recipient_cluster_id, \
                   (SELECT e.planned_transaction_id FROM planned_transaction_executions e \
                    WHERE e.executed_transaction_id = t.id ORDER BY e.id LIMIT 1) AS plan_id \
            FROM transactions t LEFT JOIN recipients r ON r.id = t.recipient_id \
            WHERE t.is_active = 1 AND t.date >= ? AND t.date <= ? \
              AND (COALESCE(r.primary_recipient_id, t.recipient_id) IN ( \
                     SELECT COALESCE(pr.primary_recipient_id, pt.recipient_id) \
                     FROM planned_transactions pt JOIN recipients pr ON pr.id = pt.recipient_id \
                     WHERE pt.is_active = 1 AND pt.is_executed = 0 AND pt.is_recurring = 1) \
                   OR t.id IN (SELECT executed_transaction_id FROM planned_transaction_executions)) \
            ORDER BY t.date, t.id
            """, [.text(from), .text(through)])
        {
            let payment = Payment(
                id: TransactionID(rawValue: try row.integerId("id")), date: String(try row.text("date").prefix(10)),
                amount: try PrecisionDecimal.from(try row.text("amount")).toNumber,
                account: try row.optionalInt64("account_id").map { AccountID(rawValue: Int($0)) },
                plan: try row.optionalInt64("plan_id").map(Int.init))
            if let plan = payment.plan {
                byPlan[plan, default: []].append(payment)
            } else if let cluster = try row.optionalInt64("recipient_cluster_id") {
                let currency = AccountsArea.storedCurrencyCode(try row.text("currency"))
                byParty[Party(cluster: cluster, currency: currency), default: []].append(payment)
            }
        }

        var covered: Set<TransactionID> = []
        for row in plans {
            let plan = try PlannedArea.Commitment(row)
            var linked = byPlan[plan.id] ?? []
            covered.formUnion(linked.map(\.id))
            guard let cluster = try row.optionalInt64("recipient_cluster_id") else { continue }
            let party = Party(cluster: cluster, currency: AccountsArea.storedCurrencyCode(plan.currency))
            guard let candidates = byParty[party] else { continue }
            let account = try row.optionalInt64("account_id").map { AccountID(rawValue: Int($0)) }
            var amount = try PrecisionDecimal.from(plan.amount).toNumber
            for date in try earlierDates(plan, from: from) {
                if let index = nearest(linked, to: date, where: { _ in true }) {
                    amount = linked.remove(at: index).amount
                    continue
                }
                guard
                    let index = nearest(candidates, to: date, where: { payment in
                        !covered.contains(payment.id) && sameBill(payment.amount, amount)
                            && PlannedMatching.accountAllows(planned: account, transaction: payment.account)
                    })
                else { continue }
                covered.insert(candidates[index].id)
                amount = candidates[index].amount
            }
        }
        return covered
    }

    /// The plan's dates before the one it stands on, newest first.
    private static func earlierDates(_ plan: PlannedArea.Commitment, from: String) throws -> [String] {
        // A payment may come a few days before its date.
        let start = try CalendarDays.adding(-PlannedMatching.dateWindowDays, to: from)
        if let loan = plan.loan {
            return loan.installments.map(\.due).filter { $0 < plan.plannedDate && $0 >= start }.reversed()
        }
        guard let pattern = plan.recurrencePattern else { return [] }
        let day = try Recurrence.anchorDay(plan.plannedDate, stored: plan.recurrenceDay)
        var dates: [String] = []
        var current = plan.plannedDate
        while let previous = try Recurrence.previousOccurrenceYmd(current, pattern, anchorDay: day),
            previous < current, previous >= start
        {
            dates.append(previous)
            current = previous
        }
        return dates
    }

    /// The tolerance of the automatic matching: the larger of 1 and 5%.
    private static func sameBill(_ payment: Double, _ planned: Double) -> Bool {
        payment * planned > 0 && abs(payment - planned) <= max(1, abs(planned) * 0.05)
    }

    /// The index of the payment nearest to `date` within the matching window; `payments` are in
    /// date order.
    private static func nearest(_ payments: [Payment], to date: String, where accept: (Payment) -> Bool) -> Int? {
        guard let first = try? CalendarDays.adding(-PlannedMatching.dateWindowDays, to: date),
            let last = try? CalendarDays.adding(PlannedMatching.dateWindowDays, to: date)
        else { return nil }
        var low = 0
        var high = payments.count
        while low < high {
            let middle = (low + high) / 2
            if payments[middle].date < first { low = middle + 1 } else { high = middle }
        }
        var best: (index: Int, distance: Int)?
        for index in payments[low...].indices {
            guard payments[index].date <= last else { break }
            guard accept(payments[index]),
                let days = try? CalendarDays.difference(from: date, to: payments[index].date)
            else { continue }
            if abs(days) < best?.distance ?? .max { best = (index, abs(days)) }
        }
        return best?.index
    }
}
