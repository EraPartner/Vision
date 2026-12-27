import Foundation

/// The return figures of the performance page, from the daily snapshots (ADR-300). The day's change
/// of `invested` is the money that came in or went out on that day.
enum PortfolioReturns {
    struct Day {
        let number: Int
        let value: Double
        /// The capital put in, less what was taken out and the income paid out, plus the costs paid.
        let invested: Double
        /// Prices on this day against the first day of the history, 1 at the start.
        let priceLevel: Double
    }

    private struct Flow {
        let number: Int
        let amount: Double
        let priceLevel: Double
    }

    private static func flows(_ days: [Day]) -> [Flow] {
        var invested = 0.0
        return days.compactMap { day in
            defer { invested = day.invested }
            let amount = day.invested - invested
            return abs(amount) < 0.005 ? nil : Flow(number: day.number, amount: amount, priceLevel: day.priceLevel)
        }
    }

    /// The money-weighted return per year (the internal rate of return): the one yearly rate at
    /// which every deposit and withdrawal, from its own day on, grows to today's value. In percent;
    /// nil when no rate does.
    static func moneyWeighted(_ days: [Day]) -> Double? {
        guard let last = days.last else { return nil }
        let flows = flows(days)
        guard flows.contains(where: { $0.amount > 0 }), last.value > 0 || flows.contains(where: { $0.amount < 0 })
        else { return nil }
        /// What the money would be worth today above its value, at a growth of `exp(rate)` a year.
        func surplus(_ rate: Double) -> Double {
            flows.reduce(-last.value) { sum, flow in
                sum + flow.amount * exp(rate * Double(last.number - flow.number) / 365.25)
            }
        }
        // The rate nearest to zero, searched outwards in steps and then halved.
        let atZero = surplus(0)
        if abs(atZero) < 0.005 { return 0 }
        let step = 0.05
        for index in 0..<400 {
            for sign in atZero < 0 ? [1.0, -1.0] : [-1.0, 1.0] {
                var near = sign * step * Double(index)
                var far = sign * step * Double(index + 1)
                guard (surplus(near) < 0) != (surplus(far) < 0) else { continue }
                for _ in 0..<60 {
                    let middle = (near + far) / 2
                    if (surplus(middle) < 0) == (surplus(near) < 0) { near = middle } else { far = middle }
                }
                let percent = (exp((near + far) / 2) - 1) * 100
                return percent.isFinite ? percent : nil
            }
        }
        return nil
    }

    /// The whole return after inflation, in percent of the money put in: every deposit and
    /// withdrawal is counted in today's money, with the inflation since its own day.
    static func afterInflation(_ days: [Day]) -> Double? {
        guard let last = days.last, last.priceLevel > 0 else { return nil }
        var paidIn = 0.0
        var gain = last.value
        for flow in flows(days) where flow.priceLevel > 0 {
            let today = flow.amount * last.priceLevel / flow.priceLevel
            gain -= today
            if today > 0 { paidIn += today }
        }
        return paidIn > 0 ? gain / paidIn * 100 : nil
    }

    /// The time-weighted return of the days after `previous`, in percent: the daily returns
    /// multiplied, so money that is added or taken out does not count as a return. Money that comes
    /// in works from its first day, money that goes out until its last.
    static func timeWeighted(_ days: [Day], after previous: Day) -> Double? {
        guard previous.value > 0 else { return nil }
        var growth = 1.0
        var before = previous
        for day in days {
            let flow = day.invested - before.invested
            let start = before.value + max(flow, 0)
            if start > 0 { growth *= max(0, day.value - min(flow, 0)) / start }
            before = day
        }
        return growth.isFinite ? (growth - 1) * 100 : nil
    }
}
