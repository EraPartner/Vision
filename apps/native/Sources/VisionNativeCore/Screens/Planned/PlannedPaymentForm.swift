public import Foundation
import Observation

/// The limits a planned payment keeps, for the form and the backend.
package enum PlannedLimits {
    /// The longest custom interval: ten years.
    package static let longestIntervalDays = 3650
}

/// The Direction control: it owns the sign of the stored amount (money out is negative).
public enum PlannedDirection: String, CaseIterable, Sendable {
    case expense
    case income

    public var labelKey: String { "plannedForm.direction.\(rawValue)" }
}

/// The validated fields of the planned-payment sheet in `FIELD_ORDER`: a blocked submit
/// focuses the first invalid one.
public enum PlannedFormField: String, CaseIterable, Sendable {
    case name = "pp-name"
    case amount = "pp-amount"
    case dueDate = "pp-due-date"
    case bank = "pp-bank"
    case loanPrincipal = "pp-loan-principal"
    case loanRate = "pp-loan-rate"
    case loanTerm = "pp-loan-term"
    case loanPaymentDay = "pp-loan-payment-day"
    case customDays = "pp-custom-days"
    case maxOccurrences = "pp-max-occurrences"
    case notes = "pp-notes"
    case link = "pp-link"
}

/// What a valid submit sends: the create body for a new payment, the patch for an edit.
public struct PlannedFormSubmission: Equatable, Sendable {
    /// The trimmed name, for the success notice.
    public let name: String
    public let create: OpenAPI.PlannedTransactionCreate
    public let patch: PlannedPaymentPatch
}

/// `PlannedPaymentForm`: the New payment / Edit payment sheet's fields, validation, footer
/// hint, dirty state and the payload `handleSubmit` builds (then `mapToCreateAPI` or
/// `mapToUpdateAPI`).
@MainActor
@Observable
public final class PlannedPaymentFormModel: Identifiable, Sendable {
    /// The Currency select's options.
    public static let currencies: [CurrencyCode] = ["EUR", "USD", "GBP", "CHF", "CZK", "PLN"].compactMap {
        CurrencyCode(rawValue: $0)
    }
    /// The Frequency select's options in order.
    public static let frequencies: [PlannedFrequency] = [.daily, .weekly, .biweekly, .monthly, .quarterly, .yearly, .custom]

    /// Each Add payment opens a fresh form (the web remounts it); an edit is keyed by its row.
    /// A stored `let` of a Sendable type satisfies the nonisolated `Identifiable.id` requirement.
    public let id: Int
    /// The row being edited, or `nil` for a new payment.
    public let initial: PlannedPayment?
    public let numberFormat: NumberFormat

    public var name: String
    /// The unsigned magnitude as typed.
    public var amount: String
    public var direction: PlannedDirection
    public var currency: CurrencyCode
    public var dueDate: PlannedDay?
    public var isRecurring: Bool
    public var frequency: PlannedFrequency
    public var isLoan: Bool
    public var loanType: OpenAPI.PlannedLoanType
    public var loanPrincipal: String
    public var loanRate: String
    public var loanTermMonths: String
    public var loanPaymentDay: String
    public var customDays: String
    public var endDate: PlannedDay?
    public var maxOccurrences: String
    public var recipientId: RecipientID?
    public var categoryId: CategoryID?
    /// The account's name as the combobox shows it.
    public var bankAccount: String
    public var accountId: AccountID?
    public var tags: [String]
    public var notes: String
    public var url: String

    /// A submit was blocked: the field errors show until a successful submit or Cancel.
    public private(set) var errorsRevealed = false
    /// The field a blocked submit moves focus to, and a counter that changes on every block.
    public private(set) var focusField: PlannedFormField?
    public private(set) var focusToken = 0

    private let initialSnapshot: Snapshot
    /// Edit mode: the patch that writes the payment as it was when the sheet opened.
    @ObservationIgnored public private(set) var savedPatch: PlannedPaymentPatch?

    public init(id: Int, initial: PlannedPayment?, settings: NativeAppSettings, today: PlannedDay, calendar: Calendar) {
        let wire = initial?.wire
        let format = settings.numberFormat
        var due: PlannedDay? = today
        if let initial { due = PlannedDay(ymd: initial.dueDate, calendar: calendar) }
        let storedEnd = wire?.recurrenceEndDate?.description
        let start = Snapshot(
            name: initial?.name ?? "",
            amount: initial.map { LocaleNumber.editable(Self.magnitude($0.amount), format: format) } ?? "",
            direction: (initial?.amount ?? 0) > 0 ? .income : .expense,
            currency: initial?.currency ?? LedgerCurrency.display(settings),
            // `initialFingerprint`: the stored string, or today for a new payment.
            dueDate: initial?.dueDate ?? today.ymd,
            isRecurring: initial?.isRecurring ?? false, frequency: initial?.frequency ?? .monthly,
            isLoan: initial?.isLoan ?? false, loanType: wire?.loanType ?? .amortizing,
            loanPrincipal: LocaleNumber.editable(wire?.loanPrincipal, format: format),
            loanRate: LocaleNumber.editable(wire?.loanAnnualInterestRate, format: format),
            loanTermMonths: wire?.loanTermMonths.map { String($0) } ?? "",
            loanPaymentDay: wire?.loanPaymentDay.map { String($0) } ?? "",
            customDays: initial?.customIntervalDays.map { String($0) } ?? "",
            endDate: storedEnd, maxOccurrences: wire?.maxOccurrences.map { String($0) } ?? "",
            recipientId: wire?.recipientId, categoryId: wire?.categoryId, bankAccount: wire?.bankAccount ?? "",
            tags: wire?.tags?.map { $0.slug } ?? [], notes: wire?.comment ?? "", url: wire?.url ?? "")
        self.id = id
        self.initial = initial
        numberFormat = format
        initialSnapshot = start
        name = start.name
        amount = start.amount
        direction = start.direction
        currency = start.currency
        dueDate = due
        isRecurring = start.isRecurring
        frequency = start.frequency
        isLoan = start.isLoan
        loanType = start.loanType
        loanPrincipal = start.loanPrincipal
        loanRate = start.loanRate
        loanTermMonths = start.loanTermMonths
        loanPaymentDay = start.loanPaymentDay
        customDays = start.customDays
        endDate = storedEnd.flatMap { PlannedDay(ymd: $0, calendar: calendar) }
        maxOccurrences = start.maxOccurrences
        recipientId = start.recipientId
        categoryId = start.categoryId
        bankAccount = start.bankAccount
        accountId = wire?.accountId
        tags = start.tags
        notes = start.notes
        url = start.url
        if initial != nil, firstInvalidField == nil { savedPatch = submit()?.patch }
    }

    private static func magnitude(_ value: Decimal) -> Decimal { value < 0 ? -value : value }

    /// `isEditing`: Edit payment rather than New payment.
    public var isEditing: Bool { initial != nil }

    public var titleKey: String { isEditing ? "plannedForm.editTitle" : "plannedForm.newTitle" }
    public var submitKey: String { isEditing ? "plannedForm.saveChanges" : "plannedForm.createPayment" }

    // MARK: Dirty state

    /// `formFingerprint`: every field as the web serialises it.
    struct Snapshot: Equatable {
        var name: String
        var amount: String
        var direction: PlannedDirection
        var currency: CurrencyCode
        var dueDate: String?
        var isRecurring: Bool
        var frequency: PlannedFrequency
        var isLoan: Bool
        var loanType: OpenAPI.PlannedLoanType
        var loanPrincipal: String
        var loanRate: String
        var loanTermMonths: String
        var loanPaymentDay: String
        var customDays: String
        var endDate: String?
        var maxOccurrences: String
        var recipientId: RecipientID?
        var categoryId: CategoryID?
        var bankAccount: String
        var tags: [String]
        var notes: String
        var url: String
    }

    private var snapshot: Snapshot {
        Snapshot(
            name: name, amount: amount, direction: direction, currency: currency, dueDate: dueDate?.ymd,
            isRecurring: isRecurring, frequency: frequency, isLoan: isLoan, loanType: loanType,
            loanPrincipal: loanPrincipal, loanRate: loanRate, loanTermMonths: loanTermMonths,
            loanPaymentDay: loanPaymentDay, customDays: customDays, endDate: endDate?.ymd,
            maxOccurrences: maxOccurrences, recipientId: recipientId, categoryId: categoryId,
            bankAccount: bankAccount, tags: tags, notes: notes, url: url)
    }

    /// The edits differ from the values the sheet opened with: navigation away asks first.
    public var isDirty: Bool { snapshot != initialSnapshot }

    // MARK: Fields that follow the Loan switch

    /// A loan is always money out: the Direction control shows Expense and is disabled.
    public var effectiveDirection: PlannedDirection { isLoan ? .expense : direction }

    /// The Recurring switch is on and disabled for a loan.
    public var effectiveRecurring: Bool { isLoan ? true : isRecurring }

    /// Frequency, End date and Max occurrences show for a recurring non-loan payment.
    public var showsRecurrenceFields: Bool { !isLoan && isRecurring }

    /// Repeat every N days shows for the Custom interval.
    public var showsCustomDays: Bool { showsRecurrenceFields && frequency == .custom }

    public var directionHelpKey: String { isLoan ? "plannedForm.directionLoanDesc" : "plannedForm.directionDesc" }

    /// The Payment day placeholder: the due date's day.
    public var loanPaymentDayPlaceholder: String { dueDate.map { String($0.day) } ?? "1" }

    /// The Amount placeholder in the app number format.
    public var amountPlaceholder: String { LocaleNumber.placeholder(format: numberFormat) }

    // MARK: Validation

    /// The message key a field fails with now (`fieldErrors`), shown or not.
    public func errorKey(_ field: PlannedFormField) -> String? {
        switch field {
        case .name:
            return name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "plannedForm.nameRequired" : nil
        case .amount:
            guard !isLoan else { return nil }
            if amount.isEmpty { return "plannedForm.amountRequired" }
            guard let value = LocaleNumber.parse(amount, format: numberFormat) else { return Self.numberInvalid }
            return value.isZero ? "addTxn.zeroAmount" : nil
        case .dueDate:
            return dueDate == nil ? "validation.required" : nil
        case .bank:
            return accountId == nil ? "portfolio.move.selectAccount" : nil
        case .loanPrincipal:
            guard isLoan else { return nil }
            if loanPrincipal.isEmpty { return "validation.required" }
            guard let principal = LocaleNumber.parse(loanPrincipal, format: numberFormat) else { return Self.numberInvalid }
            return principal > 0 ? nil : "owesPage.recordDialog.invalidAmount"
        case .loanRate:
            guard isLoan else { return nil }
            if loanRate.isEmpty { return "validation.required" }
            guard let rate = Self.rate(loanRate, format: numberFormat) else { return Self.numberInvalid }
            return rate >= 0 && rate <= 100 ? nil : "plannedForm.loanRateInvalid"
        case .loanTerm:
            guard isLoan else { return nil }
            if loanTermMonths.isEmpty { return "validation.required" }
            guard let term = JSInteger.parse(loanTermMonths), (1...600).contains(term) else {
                return "plannedForm.loanTermInvalid"
            }
            return nil
        case .loanPaymentDay:
            // Empty takes the due date's day.
            guard isLoan, !loanPaymentDay.isEmpty else { return nil }
            let day = JSInteger.parse(loanPaymentDay) ?? 0
            return (1...31).contains(day) ? nil : "plannedForm.loanPaymentDayInvalid"
        case .customDays:
            guard !isLoan, isRecurring, frequency == .custom else { return nil }
            guard let days = Int(customDays), days >= 1 else { return "plannedForm.customDaysInvalid" }
            return days > PlannedLimits.longestIntervalDays ? "plannedForm.customDaysTooLong" : nil
        case .maxOccurrences:
            guard showsRecurrenceFields, !maxOccurrences.isEmpty else { return nil }
            guard let count = Int(maxOccurrences), count > 0 else { return "plannedForm.maxInvalid" }
            return nil
        case .notes, .link:
            return nil
        }
    }

    /// The message a field shows: only after a blocked submit, and only while still wrong.
    public func visibleErrorKey(_ field: PlannedFormField) -> String? {
        errorsRevealed ? errorKey(field) : nil
    }

    public var firstInvalidField: PlannedFormField? {
        PlannedFormField.allCases.first { errorKey($0) != nil }
    }

    /// Keep the preview in day space. Like the execution engine, every date counts from the first
    /// one, so a short month shortens only itself (ADR-284). A finished plan already paid the
    /// date it stands on: an edit that gives it room again continues on the next one.
    public var upcomingDates: [PlannedDay]? {
        guard showsRecurrenceFields, let dueDate, errorKey(.customDays) == nil,
            errorKey(.maxOccurrences) == nil else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let first = dueDate.date(calendar: calendar) else { return nil }
        // A plan that a short month moved keeps its own day until its date or its cadence changes.
        let ownDay = initial.flatMap { plan in
            dueDate.ymd == plan.dueDate && frequency == plan.frequency ? plan.wire.recurrenceDay : nil
        }
        let step: (Calendar.Component, Int)
        switch frequency {
        case .daily: step = (.day, 1)
        case .weekly: step = (.day, 7)
        case .biweekly: step = (.day, 14)
        case .monthly: step = (.month, 1)
        case .quarterly: step = (.month, 3)
        case .yearly: step = (.month, 12)
        case .custom:
            guard let days = Int(customDays) else { return nil }
            step = (.day, days)
        }
        let executed = max(0, initial?.wire.executionCount ?? 0)
        let remaining = Int(maxOccurrences).map { max(0, $0 - executed) } ?? 4
        var result: [PlannedDay] = []
        let paid = initial.map { $0.isExecuted && dueDate.ymd <= $0.dueDate } == true ? 1 : 0
        for index in paid..<(paid + min(4, remaining)) {
            guard let date = calendar.date(byAdding: step.0, value: step.1 * index, to: first) else { break }
            var day = PlannedDay(date, calendar: calendar)
            if step.0 == .month, let ownDay, let length = calendar.range(of: .day, in: .month, for: date)?.count {
                day = PlannedDay(year: day.year, month: day.month, day: min(ownDay, length))
            }
            guard day.calendarDay != nil, endDate.map({ day.ymd <= $0.ymd }) ?? true else { break }
            result.append(day)
        }
        return result
    }

    /// The footer hint: the first missing required field, else how to submit.
    public var hintKey: String {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "plannedForm.hint.name" }
        if !isLoan && amount.isEmpty { return "plannedForm.hint.amount" }
        if accountId == nil { return "plannedForm.hint.bank" }
        if let field = firstInvalidField, let error = errorKey(field) { return error }
        return isEditing ? "plannedForm.hint.readyEdit" : "plannedForm.hint.readyAdd"
    }

    /// Cancel, or a successful submit, hides the errors again.
    public func resetErrors() {
        errorsRevealed = false
    }

    /// `checkValid()` then the payload: `nil` when a field blocks the submit, which reveals
    /// the errors and focuses the first invalid field.
    public func submit() -> PlannedFormSubmission? {
        if let first = firstInvalidField {
            errorsRevealed = true
            focusField = first
            focusToken += 1
            return nil
        }
        guard let dueDate, let dueDay = dueDate.calendarDay, let accountId else { return nil }
        return payload(dueDate: dueDate, dueDay: dueDay, accountId: accountId)
    }

    /// A number field that does not parse in the chosen format (it used to save as zero).
    static let numberInvalid = "addInv.error.numberInvalid"

    /// The interest rate: a trailing `%` is accepted, as a pasted `4.5%` means 4.5.
    static func rate(_ text: String, format: NumberFormat) -> Decimal? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasSuffix("%") { trimmed = String(trimmed.dropLast()) }
        return LocaleNumber.parse(trimmed, format: format)
    }

    /// The repayment schedule the current loan fields describe, computed here with the backend's
    /// own calculator so the form can preview it before saving; nil until every loan field is
    /// valid (UI audit #162). An existing loan keeps the start its schedule was built from.
    package var loanPreview: LoanRepaymentSchedule.Plan? {
        guard isLoan, let dueDate,
            let kind = LoanRepaymentSchedule.Kind(rawValue: loanType.rawValue),
            let principal = LocaleNumber.parse(loanPrincipal, format: numberFormat), principal > 0,
            let rate = Self.rate(loanRate, format: numberFormat), rate >= 0, rate <= 100,
            let term = JSInteger.parse(loanTermMonths), (1...600).contains(term)
        else { return nil }
        let day = loanPaymentDay.isEmpty ? dueDate.day : JSInteger.parse(loanPaymentDay)
        guard let day, (1...31).contains(day) else { return nil }
        let start = initial?.wire.loanStartDate?.description ?? dueDate.ymd
        return LoanRepaymentSchedule.plan(
            kind: kind, principal: NSDecimalNumber(decimal: principal).doubleValue,
            annualRate: NSDecimalNumber(decimal: rate).doubleValue, termMonths: term, startDate: start,
            paymentDay: day)
    }

    /// The loan terms differ from the ones the sheet opened with.
    private var loanTermsChanged: Bool {
        loanType != initialSnapshot.loanType || loanPrincipal != initialSnapshot.loanPrincipal
            || loanRate != initialSnapshot.loanRate || loanTermMonths != initialSnapshot.loanTermMonths
            || loanPaymentDay != initialSnapshot.loanPaymentDay
    }

    // MARK: Payload

    private func payload(dueDate: PlannedDay, dueDay: CalendarDay, accountId: AccountID) -> PlannedFormSubmission {
        let due = dueDate.ymd
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let magnitude = Self.magnitude(LocaleNumber.parseOrZero(amount, format: numberFormat))
        let signed = magnitude.isZero || effectiveDirection == .income ? magnitude : -magnitude
        let trimmedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = trimmedURL.isEmpty ? nil : trimmedURL
        let recipient = recipientId.flatMap { $0 == 0 ? nil : $0 }
        let tagList = tags.isEmpty ? nil : tags
        let comment = notes.isEmpty ? nil : notes
        let recurring = isLoan ? true : isRecurring

        // Loans: the server derives the schedule; recurrence fields are not sent.
        var loanType: OpenAPI.PlannedLoanType?
        var principal: Decimal?
        var rate: Decimal?
        var term: Int?
        var startDate: String?
        var loanStartDay: CalendarDay?
        var paymentDay: Int?
        if isLoan {
            loanType = self.loanType
            principal = LocaleNumber.parseOrZero(loanPrincipal, format: numberFormat)
            rate = Self.rate(loanRate, format: numberFormat) ?? 0
            term = JSInteger.parse(loanTermMonths)
            // An existing loan keeps the start its schedule was built from: the due date is
            // the next installment, not the loan's start (Astra report 1, finding 3).
            startDate = initial?.wire.loanStartDate?.description ?? due
            loanStartDay = dueDay
            paymentDay = loanPaymentDay.isEmpty ? dueDate.day : JSInteger.parse(loanPaymentDay)
        }

        var pattern: String?
        var endDate: String??
        var endDay: CalendarDay?
        var maximum: Int??
        if !isLoan && isRecurring {
            let days = frequency == .custom && !customDays.isEmpty ? JSInteger.parse(customDays) : nil
            if frequency == .custom, let days, days != 0 {
                pattern = "every \(days) days"
            } else {
                pattern = frequency.rawValue
            }
            // Sent as `null` when cleared, so an edit drops an old bound.
            endDate = .some(self.endDate?.ymd)
            endDay = self.endDate.flatMap(\.calendarDay)
            maximum = .some(maxOccurrences.isEmpty ? nil : JSInteger.parse(maxOccurrences))
        }

        let create = OpenAPI.PlannedTransactionCreate(
            plannedDate: dueDay, accountId: accountId, recipientId: recipient, memo: trimmedName, amount: signed,
            currency: currency, categoryId: categoryId, comment: comment, url: link, isRecurring: recurring,
            recurrencePattern: pattern, recurrenceEndDate: endDay, maxOccurrences: maximum ?? nil,
            isLoan: isLoan, loanType: loanType, loanPrincipal: principal, loanAnnualInterestRate: rate,
            loanTermMonths: term, loanStartDate: loanStartDay, loanPaymentDay: paymentDay, tags: tagList)

        var patch = PlannedPaymentPatch()
        patch.plannedDate = due
        patch.accountId = accountId
        // Cleared fields go as explicit nulls (and no tags as []), or the server keeps the
        // old values (Astra report 1, finding 11).
        patch.recipientId = .some(recipient)
        patch.memo = trimmedName
        patch.amount = signed
        patch.currency = currency
        patch.categoryId = .some(categoryId)
        patch.comment = .some(comment)
        patch.url = .some(link)
        patch.isRecurring = recurring
        patch.recurrencePattern = pattern
        patch.recurrenceEndDate = endDate
        patch.maxOccurrences = maximum
        patch.isActive = initial?.isActive ?? true
        patch.isLoan = isLoan
        patch.loanType = loanType
        patch.loanPrincipal = principal
        patch.loanAnnualInterestRate = rate
        patch.loanTermMonths = term
        patch.loanStartDate = startDate
        patch.loanPaymentDay = paymentDay
        patch.tags = tags
        // A loan whose terms did not change leaves them out: any loan field in the PATCH
        // regenerates the schedule (a rename used to rebuild it from the next due date).
        if isLoan, initial?.isLoan == true, !loanTermsChanged {
            patch.isLoan = nil
            patch.loanType = nil
            patch.loanPrincipal = nil
            patch.loanAnnualInterestRate = nil
            patch.loanTermMonths = nil
            patch.loanStartDate = nil
            patch.loanPaymentDay = nil
        }
        return PlannedFormSubmission(name: trimmedName, create: create, patch: patch)
    }

    // MARK: Pickers

    /// The Due date picker cleared or set.
    public func setDueDate(_ day: PlannedDay?) { dueDate = day }

    /// The account combobox picked an existing account.
    public func pickAccount(name: String, id: AccountID) {
        bankAccount = name
        accountId = id
    }
}
