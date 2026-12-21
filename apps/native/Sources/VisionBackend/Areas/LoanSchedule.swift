import Foundation
import VisionNativeCore

/// `generateLoanRepaymentSchedule` of `services/calculations/loanSchedule.ts`: the
/// installment table of a loan planned transaction. The arithmetic is JavaScript doubles
/// (`Number()`, `Math.pow`), every emitted figure and every running balance is rounded
/// half-even to two places, and the due dates walk calendar months clamped to their last
/// day. The generator validates its own config and answers the enumerated reasons as one
/// 400; an unsupported type answers its own 401-worded 400.
enum LoanSchedule {
    /// One `LoanInstallment`; the arithmetic lives in Core, shared with the planned-payment form.
    typealias Installment = LoanRepaymentSchedule.Installment

    /// The generator's return value.
    struct Answer: Sendable {
        let regularPaymentAmount: Double
        let firstDueDate: String?
        let schedule: [Installment]

        var json: JSONValue {
            var fields: [String: JSONValue] = [:]
            fields["regular_payment_amount"] =
                WireValue.number(LoanSchedule.money(regularPaymentAmount)).envelopeValue
            fields["first_due_date"] = firstDueDate.map(JSONValue.string) ?? .null
            fields["schedule"] = .array(schedule.map { installment in
                    .object([
                        "installment_number": .int(installment.number),
                        "due_date": .string(installment.dueDate),
                        "payment_amount": WireValue.number(LoanSchedule.money(installment.paymentAmount)).envelopeValue,
                        "principal_amount": WireValue.number(LoanSchedule.money(installment.principalAmount)).envelopeValue,
                        "interest_amount": WireValue.number(LoanSchedule.money(installment.interestAmount)).envelopeValue,
                        "remaining_principal": WireValue.number(LoanSchedule.money(installment.remainingPrincipal)).envelopeValue,
                    ])
                })
            return .object(fields)
        }
    }

    /// JavaScript truthiness of a config value.
    static func truthy(_ value: WireValue) -> Bool {
        switch value {
        case .null: return false
        case .bool(let flag): return flag
        case .number(let number): return number != 0 && !number.isNaN
        case .string(let text): return !text.isEmpty
        default: return true
        }
    }

    /// `roundMoney(value, 2)`: half-even to two places, doubles in and out.
    static func money(_ value: Double) -> Double { LoanRepaymentSchedule.money(value) }

    /// The raw loan config fields, as the request body holds them.
    struct Config: Sendable {
        var loanType: WireValue?
        var loanPrincipal: WireValue?
        var loanAnnualInterestRate: WireValue?
        var loanTermMonths: WireValue?
        var loanStartDate: WireValue?
        var loanPaymentDay: WireValue?
    }

    /// `nonZeroOr` of `lib/math.ts`.
    static func nonZeroOr(_ value: Double, _ fallback: Double) -> Double {
        value == 0 || value.isNaN ? fallback : value
    }

    /// `validateLoanConfig`: every field's reasons, in the module's order.
    static func validate(_ config: Config) -> (errors: [String], normalized: (
        loanType: String?, principal: Double, annualRate: Double, termMonths: Double,
        startDate: WireValue?, paymentDay: Double
    )) {
        var errors: [String] = []
        let principal = config.loanPrincipal?.wireNumber ?? .nan
        let annualRate: Double
        if let rate = config.loanAnnualInterestRate, rate != .null {
            annualRate = rate.wireNumber
        } else {
            annualRate = 0
        }
        let termMonths = config.loanTermMonths?.wireNumber ?? .nan
        let paymentDay = config.loanPaymentDay?.wireNumber ?? .nan
        let loanType = TextWhitespace.trim(truthy(config.loanType ?? .null)
            ? config.loanType?.wireString ?? ""
            : "")
        if loanType.isEmpty { errors.append("loan_type is required for loan planned transactions") }
        if !principal.isFinite || principal <= 0 {
            errors.append("loan_principal must be a positive number")
        }
        if !annualRate.isFinite || annualRate < 0 || annualRate > 100 {
            errors.append("loan_annual_interest_rate must be between 0 and 100")
        }
        if termMonths.rounded() != termMonths || !(1...600).contains(termMonths) {
            errors.append("loan_term_months must be an integer between 1 and 600")
        }
        var startShape: String?
        if let startDate = config.loanStartDate, truthy(startDate) {
            startShape = startDate.wireString
        }
        let shape = startShape ?? ""
        guard TransactionsArea.isYmdShape(shape) else {
            errors.append("loan_start_date must be in YYYY-MM-DD format")
            if paymentDay.rounded() != paymentDay || !(1...31).contains(paymentDay) {
                errors.append("loan_payment_day must be an integer between 1 and 31")
            }
            return (errors, (nil, principal, annualRate, termMonths, config.loanStartDate ?? nil, paymentDay))
        }
        if paymentDay.rounded() != paymentDay || !(1...31).contains(paymentDay) {
            errors.append("loan_payment_day must be an integer between 1 and 31")
        }
        return (
            errors,
            (
                loanType.isEmpty ? nil : loanType, principal, annualRate, termMonths, config.loanStartDate ?? nil,
                paymentDay
            )
        )
    }

    /// `generateLoanRepaymentSchedule`: the schedule, or the 400 of its enumerated
    /// reasons / unsupported type.
    static func generate(_ config: Config) throws -> Answer {
        let validated = validate(config)
        guard validated.errors.isEmpty else {
            throw BackendHTTPError.validation("Invalid loan configuration: \(validated.errors.joined(separator: ", "))")
        }
        let loanType = validated.normalized.loanType ?? ""
        let principal = validated.normalized.principal
        let annualRate = validated.normalized.annualRate
        let termMonths = validated.normalized.termMonths
        let paymentDay = validated.normalized.paymentDay
        let startDate = validated.normalized.startDate

        guard let kind = LoanRepaymentSchedule.Kind(rawValue: loanType) else {
            throw BackendHTTPError.validation(
                "Unsupported loan_type '\(loanType)'. Use amortizing, fixed_principal, or interest_only."
            )
        }
        let plan = LoanRepaymentSchedule.plan(
            kind: kind, principal: principal, annualRate: annualRate, termMonths: Int(termMonths),
            startDate: startDate?.wireString ?? "", paymentDay: Int(paymentDay))
        return Answer(
            regularPaymentAmount: plan.regularPaymentAmount, firstDueDate: plan.firstDueDate,
            schedule: plan.schedule)
    }
}

