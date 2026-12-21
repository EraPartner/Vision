import Foundation

/// The installment table of a loan planned transaction (`generateLoanRepaymentSchedule` of
/// `services/calculations/loanSchedule.ts`), shared by the backend, which validates the request
/// and writes the answer, and the planned-payment form, which previews an unsaved schedule.
///
/// The arithmetic is JavaScript doubles (`Number()`, `Math.pow`). Every emitted figure and every
/// running balance is rounded half-even to two places, and due dates walk calendar months
/// clamped to their last day.
package enum LoanRepaymentSchedule {
    package enum Kind: String, Sendable, CaseIterable {
        case amortizing
        case fixedPrincipal = "fixed_principal"
        case interestOnly = "interest_only"
    }

    /// One `LoanInstallment`.
    package struct Installment: Sendable, Equatable {
        package let number: Int
        package let dueDate: String
        package let paymentAmount: Double
        package let principalAmount: Double
        package let interestAmount: Double
        package let remainingPrincipal: Double

        package init(
            number: Int, dueDate: String, paymentAmount: Double, principalAmount: Double,
            interestAmount: Double, remainingPrincipal: Double
        ) {
            self.number = number
            self.dueDate = dueDate
            self.paymentAmount = paymentAmount
            self.principalAmount = principalAmount
            self.interestAmount = interestAmount
            self.remainingPrincipal = remainingPrincipal
        }
    }

    package struct Plan: Sendable, Equatable {
        package let regularPaymentAmount: Double
        package let schedule: [Installment]
        package var firstDueDate: String? { schedule.first?.dueDate }
        /// Interest over the whole term.
        package var totalInterest: Double { money(schedule.reduce(0) { $0 + $1.interestAmount }) }
    }

    /// The schedule of a validated configuration: a positive principal, a rate from 0 to 100, a
    /// whole term of 1 to 600 months, a `YYYY-MM-DD` start date and a payment day from 1 to 31.
    package static func plan(
        kind: Kind, principal: Double, annualRate: Double, termMonths: Int, startDate: String,
        paymentDay: Int
    ) -> Plan {
        let monthlyRate = annualRate / 100 / 12
        let term = Double(termMonths)
        let regularPayment: Double
        switch kind {
        case .amortizing:
            regularPayment =
                abs(monthlyRate) < 0.0000001
                ? principal / term
                : (principal * monthlyRate) / (1 - Foundation.pow(1 + monthlyRate, -term))
        case .fixedPrincipal: regularPayment = principal / term
        case .interestOnly: regularPayment = principal * monthlyRate
        }

        // A first installment before the loan exists shifts the whole schedule a month.
        let startYmd = String(startDate.prefix(10))
        let monthOffset = addMonthsAtDay(startDate, 0, paymentDay) < startYmd ? 1 : 0

        var remaining = principal
        var schedule: [Installment] = []
        for installment in 1...max(termMonths, 1) {
            let dueDate = addMonthsAtDay(startDate, installment - 1 + monthOffset, paymentDay)
            let interestAmount = money(remaining * monthlyRate)
            var principalAmount: Double
            switch kind {
            case .amortizing:
                principalAmount = money(regularPayment - interestAmount)
                if installment == termMonths || principalAmount > remaining { principalAmount = money(remaining) }
            case .fixedPrincipal:
                principalAmount = money(principal / term)
                if installment == termMonths || principalAmount > remaining { principalAmount = money(remaining) }
            case .interestOnly:
                principalAmount = installment == termMonths ? money(remaining) : 0
            }
            let paymentAmount = money(principalAmount + interestAmount)
            remaining = money(max(0, remaining - principalAmount))
            schedule.append(
                Installment(
                    number: installment, dueDate: dueDate, paymentAmount: paymentAmount,
                    principalAmount: principalAmount, interestAmount: interestAmount,
                    remainingPrincipal: remaining))
        }
        return Plan(regularPaymentAmount: money(regularPayment), schedule: schedule)
    }

    /// `roundMoney(value, 2)`: half-even to two places, doubles in and out.
    package static func money(_ value: Double) -> Double {
        guard let decimal = try? PrecisionDecimal.from(JavaScriptNumberText.string(value)) else { return value }
        return decimal.toDecimalPlaces(2).toNumber
    }

    /// `addMonthsAtDay`: `monthOffset` months after the base date, on `preferredDay`, clamped to
    /// the target month's last day. The base's own day-of-month is ignored, and a year from 0 to
    /// 99 means 1900 to 1999, as `Date.UTC` reads it. `"Invalid Date"` when the text has no
    /// numeric year and month or the result leaves the range a JavaScript `Date` holds.
    package static func addMonthsAtDay(_ baseDate: String, _ monthOffset: Int, _ preferredDay: Int) -> String {
        let parts = baseDate.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count > 1, let year = Int(parts[0]), let month = Int(parts[1]),
            let first = civil(carriedDayNumber(year: year, monthIndex: month - 1 + monthOffset, day: 1))
        else { return "Invalid Date" }
        // The last day of the target month is the 0th of the next.
        let lastDay = civil(carriedDayNumber(year: first.year, monthIndex: first.month, day: 0))?.day ?? 1
        let day = max(1, min(preferredDay == 0 ? 1 : preferredDay, lastDay))
        guard let result = civil(carriedDayNumber(year: first.year, monthIndex: first.month - 1, day: day)) else {
            return "Invalid Date"
        }
        return String(format: "%04d-%02d-%02d", result.year, result.month, result.day)
    }

    /// The largest day number a JavaScript `Date` holds either side of the epoch.
    private static let dayLimit = 100_000_000

    /// `Date.UTC(year, monthIndex, day)` as a day number since 1970-01-01, months and days
    /// carrying into the next unit.
    private static func carriedDayNumber(year: Int, monthIndex: Int, day: Int) -> Int {
        let fullYear = (0...99).contains(year) ? 1900 + year : year
        let carriedYear = fullYear + floorDivide(monthIndex, 12)
        let month = monthIndex - floorDivide(monthIndex, 12) * 12 + 1
        return daysFromCivil(year: carriedYear, month: month, day: 1) + day - 1
    }

    private static func floorDivide(_ value: Int, _ divisor: Int) -> Int {
        let quotient = value / divisor
        return value % divisor < 0 ? quotient - 1 : quotient
    }

    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let adjustedYear = month <= 2 ? year - 1 : year
        let era = (adjustedYear >= 0 ? adjustedYear : adjustedYear - 399) / 400
        let yearOfEra = adjustedYear - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// A day number as a civil date, or nil outside the range a JavaScript `Date` holds.
    private static func civil(_ dayNumber: Int) -> (year: Int, month: Int, day: Int)? {
        guard dayNumber.magnitude <= dayLimit else { return nil }
        let shifted = dayNumber + 719_468
        let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let monthIndex = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * monthIndex + 2) / 5 + 1
        let month = monthIndex < 10 ? monthIndex + 3 : monthIndex - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }
}
