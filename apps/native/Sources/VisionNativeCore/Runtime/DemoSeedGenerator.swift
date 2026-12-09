import CryptoKit
public import Foundation

/// Row counts the generator promises, checked against the database the seed is loaded into
/// (`demoSeedSummary` of `packaging/electron/demo-db/generate.mts`).
public struct DemoSeedSummary: Sendable, Equatable {
    public let accounts: Int
    public let transactions: Int
    public let recipients: Int
    public let investments: Int
    public let portfolioTransactions: Int
    public let assetPriceHistory: Int
    public let plannedTransactions: Int
    public let transactionSplits: Int

    /// The same counts keyed by table, as the database tool reports them.
    public var tableCounts: [String: Int] {
        [
            "accounts": accounts,
            "transactions": transactions,
            "recipients": recipients,
            "investments": investments,
            "portfolio_transactions": portfolioTransactions,
            "asset_price_history": assetPriceHistory,
            "planned_transactions": plannedTransactions,
            "transaction_splits": transactionSplits,
        ]
    }
}

/// The data-only seed SQL for one reference date.
public struct GeneratedDemoSeed: Sendable, Equatable {
    public let sql: String
    /// `YYYY-MM-DD`: the day the synthetic history ends on ("today" in the Demo).
    public let referenceDate: String
    public let summary: DemoSeedSummary
}

/// The synthetic Demo dataset, generated in-process (a Swift port of
/// `packaging/electron/demo-db/generate.mts`, byte for byte for the same reference date).
///
/// It emits data-only SQLite SQL (ADR-263) for a database already migrated to the packaged
/// schema. The SQL runs on a connection with Vision's SQL functions registered
/// (`vision_jsonb`), and every value is in the canonical text form the column CHECK
/// constraints require: decimals at the column's declared scale, dates as YYYY-MM-DD,
/// booleans as 0/1 and jsonb through `vision_jsonb`. Persona: a Belgian dual-income
/// household in Ghent, about 2.5 years of history ending on the reference date.
///
/// The random sequence is fixed (mulberry32, seed 20260618), so the same reference date
/// always gives the same SQL.
public enum DemoSeedGenerator: Sendable {
    /// Identifies the generated content. Bump it whenever the SQL for a given reference
    /// date changes, so installed Demos are reseeded once.
    public static let version = 1

    /// The UTC calendar day of `date` (`new Date().toISOString().slice(0, 10)`).
    public static func referenceDate(for date: Date) -> String {
        let days = Int((date.timeIntervalSince1970 / 86_400).rounded(.down))
        return DemoCalendar.format(days)
    }

    /// The seed for `referenceDate` (`YYYY-MM-DD`).
    public static func generate(referenceDate: String) throws -> GeneratedDemoSeed {
        guard let reference = DemoCalendar.parse(referenceDate) else {
            throw NativeRuntimeError("DEMO_REFERENCE_DATE_INVALID", "Demo referenceDate must be an ISO calendar date")
        }
        let builder = DemoSeedBuilder(referenceDay: reference)
        try builder.build()
        return GeneratedDemoSeed(
            sql: builder.output, referenceDate: DemoCalendar.format(reference), summary: builder.summary)
    }

    /// Declared scale of every DECIMAL_TEXT(p,s) column the generator writes
    /// (`DEMO_DECIMAL_COLUMNS`).
    static let decimalColumns: [String: Int] = [
        "account_statement_balances.balance": 4,
        "transactions.amount": 4,
        "transactions.balance": 4,
        "transaction_splits.amount": 4,
        "split_payments.amount": 4,
        "planned_transactions.amount": 4,
        "planned_transactions.loan_principal": 4,
        "planned_transactions.loan_annual_interest_rate": 4,
        "planned_transactions.loan_regular_payment_amount": 4,
        "planned_transaction_loan_schedule.payment_amount": 4,
        "planned_transaction_loan_schedule.principal_amount": 4,
        "planned_transaction_loan_schedule.interest_amount": 4,
        "planned_transaction_loan_schedule.remaining_principal": 4,
        "asset_price_history.close_price": 6,
        "exchange_rates.rate_to_eur": 10,
        "investments.current_price": 6,
        "investments.interest_rate": 4,
        "investments.cadastral_income": 2,
        "investments.municipality_tax_rate": 4,
        "portfolio_transactions.amount": 4,
        "portfolio_transactions.fees": 4,
        "portfolio_transactions.taxes": 4,
        "portfolio_transactions.units": 8,
        "portfolio_transactions.price_per_unit": 6,
        "portfolio_transactions.fx_rate_to_eur": 10,
        "watchlist.target_price": 6,
    ]

    /// Canonical decimal text for a DECIMAL_TEXT column (`decimalText`): the value rounded
    /// to `places` like JavaScript's `toFixed`, then written at the column's `scale` with no
    /// exponent and no negative zero.
    public static func decimalText(_ value: Double, places: Int, scale: Int) throws -> String {
        guard value.isFinite, places <= scale, abs(value) < 1e21 else {
            throw NativeRuntimeError(
                "DEMO_SEED_INVALID", "Synthetic Demo decimal \(value) does not fit scale \(scale)")
        }
        let rounded = toFixed(value, places)
        let negative = rounded.hasPrefix("-")
        let unsigned = negative ? String(rounded.dropFirst()) : rounded
        let parts = unsigned.split(separator: ".", omittingEmptySubsequences: false)
        let whole = parts.first.map(String.init) ?? "0"
        let fraction = parts.count > 1 ? String(parts[1]) : ""
        let text =
            scale > 0
            ? "\(whole).\(fraction)\(String(repeating: "0", count: max(0, scale - fraction.count)))" : whole
        return negative && text.contains(where: { $0 >= "1" && $0 <= "9" }) ? "-\(text)" : text
    }

    /// `Number.prototype.toFixed(places)` for |value| < 1e21: the exact binary value rounded
    /// half up (the larger candidate on an exact tie), sign written separately.
    static func toFixed(_ value: Double, _ places: Int) -> String {
        let negative = value < 0
        let magnitude = abs(value)
        // Enough digits that the expansion is exact, so the first dropped digit decides.
        let exactDigits = magnitude == 0 ? 0 : max(0, 52 - Int(magnitude.exponent))
        let precision = min(1_100, max(places + 1, exactDigits))
        let expanded = String(format: "%.\(precision)f", magnitude)
        guard let dot = expanded.firstIndex(of: ".") else { return expanded }
        var digits = Array(expanded[..<dot].utf8) + Array(expanded[expanded.index(after: dot)...].utf8)
        let integerCount = expanded.distance(from: expanded.startIndex, to: dot)
        let kept = integerCount + places
        let roundUp = digits[kept] >= UInt8(ascii: "5")
        digits.removeSubrange(kept...)
        if roundUp {
            var index = digits.count - 1
            while true {
                if index < 0 {
                    digits.insert(UInt8(ascii: "1"), at: 0)
                    break
                }
                if digits[index] == UInt8(ascii: "9") {
                    digits[index] = UInt8(ascii: "0")
                    index -= 1
                } else {
                    digits[index] += 1
                    break
                }
            }
        }
        let wholeCount = digits.count - places
        let whole = String(decoding: digits[..<wholeCount], as: UTF8.self)
        let text =
            places > 0 ? "\(whole).\(String(decoding: digits[wholeCount...], as: UTF8.self))" : whole
        return negative ? "-\(text)" : text
    }

    /// `Math.round`: the nearest integer, an exact half toward +infinity.
    static func jsRound(_ value: Double) -> Double {
        let rounded = value.rounded(.toNearestOrAwayFromZero)
        return value < 0 && rounded - value == -0.5 ? rounded + 1 : rounded
    }
}

/// UTC calendar days since 1970-01-01, as the generator's `Date.UTC` arithmetic uses them.
enum DemoCalendar {
    private static func floorDivide(_ value: Int, _ divisor: Int) -> Int {
        let quotient = value / divisor
        return value % divisor != 0 && (value < 0) != (divisor < 0) ? quotient - 1 : quotient
    }

    /// `Date.UTC(year, month - 1, day)` in days: the month and day may overflow.
    static func days(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let monthIndex = month - 1
        let normalizedYear = year + floorDivide(monthIndex, 12)
        let normalizedMonth = monthIndex - floorDivide(monthIndex, 12) * 12 + 1
        return civilDays(normalizedYear, normalizedMonth) + day - 1
    }

    /// Days from 1970-01-01 to the first of the month (Howard Hinnant's `days_from_civil`).
    private static func civilDays(_ year: Int, _ month: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = floorDivide(y, 400)
        let yearOfEra = y - era * 400
        let shiftedMonth = month > 2 ? month - 3 : month + 9
        let dayOfYear = (153 * shiftedMonth + 2) / 5
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// `civil_from_days`: the year, month (1-12) and day of a day number.
    static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719_468
        let era = floorDivide(z, 146_097)
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * shiftedMonth + 2) / 5 + 1
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    private static func pad(_ value: Int, _ width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }

    /// `toISOString().slice(0, 10)`.
    static func format(_ days: Int) -> String {
        let date = civil(days)
        return "\(pad(date.year, 4))-\(pad(date.month, 2))-\(pad(date.day, 2))"
    }

    /// A `YYYY-MM-DD` that names a real calendar day; `nil` otherwise.
    static func parse(_ text: String) -> Int? {
        let bytes = Array(text.utf8)
        guard bytes.count == 10, bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-") else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for byte in bytes[range] {
                guard byte >= UInt8(ascii: "0"), byte <= UInt8(ascii: "9") else { return nil }
                value = value * 10 + Int(byte - UInt8(ascii: "0"))
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10) else { return nil }
        let days = days(year, month, day)
        return format(days) == text ? days : nil
    }
}

/// An ordered JSON value, serialized like `JSON.stringify` (keys in insertion order).
private indirect enum DemoJSON {
    case int(Int)
    case number(Double)
    case string(String)
    case bool(Bool)
    case array([DemoJSON])
    case object([(String, DemoJSON)])

    var text: String {
        switch self {
        case .int(let value): return String(value)
        case .number(let value): return "\(value)"
        case .string(let value): return Self.quote(value)
        case .bool(let value): return value ? "true" : "false"
        case .array(let values): return "[" + values.map(\.text).joined(separator: ",") + "]"
        case .object(let members):
            return "{" + members.map { "\(Self.quote($0.0)):\($0.1.text)" }.joined(separator: ",") + "}"
        }
    }

    /// The escapes `JSON.stringify` writes for the characters it must escape.
    private static let escapes: [Unicode.Scalar: String] = [
        "\"": "\\\"", "\\": "\\\\", "\n": "\\n", "\r": "\\r", "\t": "\\t", "\u{08}": "\\b", "\u{0C}": "\\f",
    ]

    private static func quote(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            if let escape = escapes[scalar] {
                out += escape
            } else if scalar.value < 0x20 {
                let hex = String(scalar.value, radix: 16)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}

/// mulberry32 with the generator's fixed seed.
private struct Mulberry32 {
    private var state: UInt32

    init(seed: UInt32) { state = seed }

    mutating func next() -> Double {
        state = state &+ 0x6d2b_79f5
        var t = (state ^ (state >> 15)) &* (1 | state)
        t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
        return Double(t ^ (t >> 14)) / 4_294_967_296
    }
}

/// One run of the generator. The statement order and the order of every random draw
/// follow `generate.mts` exactly: the output is a pure function of the reference date.
private final class DemoSeedBuilder {
    private struct Transaction {
        let id: Int
        let date: Int
        let amount: Double
        let recipient: String
        let category: Int?
        let memo: String
        let account: String
        let isTransfer: Bool
        let transferSource: String?
        var balance: Double?
    }

    private struct SplitCandidate {
        let transaction: Int
        let amount: Double
        let date: Int
    }

    private struct Investment {
        let id: Int
        let currency: String
        let series: [(date: Int, price: Double)]
        let custody: Int?
    }

    private var random = Mulberry32(seed: 20_260_618)
    private var lines: [String] = []

    private let shiftDays: Int
    private let today: Int
    private let holidayTag: String

    // Accounts (ADR-088): synthetic account labels map to the stable account ids.
    private let checking = "BE76 7340 1234 5678"
    private let savings = "BE12 0688 1947 5532"
    private let mortgageAccount = "KBC Woonkrediet"
    private enum AccountId {
        static let checking = 1
        static let savings = 2
        static let degiro = 3
        static let ibkr = 4
        static let mortgage = 5
        static let bitvavo = 6
    }

    private let mortgagePrincipal = 220_000.0
    private let mortgageAnnual = 2.0
    private let mortgageTermMonths = 300
    private let mortgageStart: Int
    private let mortgageRate: Double
    private let mortgagePayment: Double

    private var categoryIds: [String: Int] = [:]
    private var recipientIds: [String: Int] = [:]
    private var transactions: [Transaction] = []
    private var tagLinks: [(transaction: Int, slug: String)] = []
    private var splitCandidates: [SplitCandidate] = []

    private var transactionCounter = 0
    private var splitCounter = 0
    private var plannedCounter = 0
    private var investmentCounter = 0
    private var portfolioTransactionCounter = 0
    private var priceHistoryCounter = 0
    private var fxSeries: [(date: Int, rate: Double)] = []

    private static let dutchMonths = [
        "januari", "februari", "maart", "april", "mei", "juni", "juli", "augustus", "september", "oktober",
        "november", "december",
    ]

    private static let categories: [(String, String)] = [
        ("INCOME", "SALARY"), ("INCOME", "BONUS"), ("INCOME", "REFUND"), ("INCOME", "INTEREST"), ("INCOME", "GIFT"),
        ("HOUSING", "RENT"), ("HOUSING", "MORTGAGE"), ("HOUSING", "UTILITIES"), ("HOUSING", "INTERNET"),
        ("HOUSING", "INSURANCE"), ("FOOD", "GROCERIES"), ("FOOD", "RESTAURANT"), ("FOOD", "TAKEAWAY"),
        ("FOOD", "COFFEE"), ("TRANSPORT", "FUEL"), ("TRANSPORT", "PUBLIC"), ("TRANSPORT", "CAR"),
        ("TRANSPORT", "PARKING"), ("HEALTH", "PHARMACY"), ("HEALTH", "DOCTOR"), ("HEALTH", "INSURANCE"),
        ("LEISURE", "STREAMING"), ("LEISURE", "SPORT"), ("LEISURE", "HOBBIES"), ("LEISURE", "TRAVEL"),
        ("SHOPPING", "CLOTHING"), ("SHOPPING", "ELECTRONICS"), ("SHOPPING", "HOME"), ("FINANCE", "SAVINGS"),
        ("FINANCE", "INVESTMENT"), ("FINANCE", "FEES"), ("FINANCE", "TAX"), ("TELECOM", "MOBILE"),
    ]

    private static let recipients: [(String, String)] = [
        ("Tech Solutions BVBA", "INCOME:SALARY"),
        ("Creatief Bureau BVBA", "INCOME:SALARY"),
        ("Freelance Klant Vander", "INCOME:BONUS"),
        ("Engie Electrabel", "HOUSING:UTILITIES"),
        ("Farys", "HOUSING:UTILITIES"),
        ("Telenet", "HOUSING:INTERNET"),
        ("Proximus", "TELECOM:MOBILE"),
        ("Netflix", "LEISURE:STREAMING"),
        ("Spotify", "LEISURE:STREAMING"),
        ("Disney Plus", "LEISURE:STREAMING"),
        ("Basic-Fit", "LEISURE:SPORT"),
        ("AG Insurance", "HOUSING:INSURANCE"),
        ("DKV Belgium", "HEALTH:INSURANCE"),
        ("De Lijn", "TRANSPORT:PUBLIC"),
        ("NMBS", "TRANSPORT:PUBLIC"),
        ("DEGIRO", "FINANCE:INVESTMENT"),
        ("KBC Bank", "INCOME:INTEREST"),
        ("FOD Financien", "FINANCE:TAX"),
        ("Eigen Spaarrekening", "FINANCE:SAVINGS"),
        ("Onbekende Begunstigde", ""),
        ("Colruyt", "FOOD:GROCERIES"),
        ("Delhaize", "FOOD:GROCERIES"),
        ("Carrefour", "FOOD:GROCERIES"),
        ("Albert Heijn", "FOOD:GROCERIES"),
        ("Aldi", "FOOD:GROCERIES"),
        ("Lidl", "FOOD:GROCERIES"),
        ("Q8", "TRANSPORT:FUEL"),
        ("Total", "TRANSPORT:FUEL"),
        ("Shell", "TRANSPORT:FUEL"),
        ("Restaurant De Vis", "FOOD:RESTAURANT"),
        ("Pizza Napoli", "FOOD:RESTAURANT"),
        ("Brasserie Central", "FOOD:RESTAURANT"),
        ("Starbucks", "FOOD:COFFEE"),
        ("Bar Mocca", "FOOD:COFFEE"),
        ("Bolt Food", "FOOD:TAKEAWAY"),
        ("Deliveroo", "FOOD:TAKEAWAY"),
        ("Apotheek Centrum", "HEALTH:PHARMACY"),
        ("Dr. Janssens", "HEALTH:DOCTOR"),
        ("Parking Gent", "TRANSPORT:PARKING"),
        ("Bol.com", "SHOPPING:ELECTRONICS"),
        ("Coolblue", "SHOPPING:ELECTRONICS"),
        ("MediaMarkt", "SHOPPING:ELECTRONICS"),
        ("Zalando", "SHOPPING:CLOTHING"),
        ("H&M", "SHOPPING:CLOTHING"),
        ("IKEA", "SHOPPING:HOME"),
        ("Booking.com", "LEISURE:TRAVEL"),
        ("Brussels Airlines", "LEISURE:TRAVEL"),
        ("Decathlon", "LEISURE:HOBBIES"),
        ("Standaard Boekhandel", "LEISURE:HOBBIES"),
        ("Thomas Peeters", "FOOD:RESTAURANT"),
        ("Sarah Maes", "FOOD:RESTAURANT"),
        ("Lukas De Smet", "LEISURE:TRAVEL"),
        ("KBC Woonkrediet", "HOUSING:MORTGAGE"),
    ]

    private static let groceries = ["Colruyt", "Delhaize", "Carrefour", "Albert Heijn", "Aldi", "Lidl"]
    private static let fuels = ["Q8", "Total", "Shell"]
    private static let restaurants = ["Restaurant De Vis", "Pizza Napoli", "Brasserie Central"]
    private static let coffees = ["Starbucks", "Bar Mocca"]
    private static let takeaways = ["Bolt Food", "Deliveroo"]
    private static let clothing = ["Zalando", "H&M"]
    private static let electronics = ["Bol.com", "Coolblue", "MediaMarkt"]
    private static let travel = ["Booking.com", "Brussels Airlines"]
    private static let hobbies = ["Decathlon", "Standaard Boekhandel"]
    private static let friends = ["Thomas Peeters", "Sarah Maes", "Lukas De Smet"]
    /// The one currency the FX series converts.
    private static let usd = "USD"

    /// Daily price history; vol/bias are calibrated for a weekly walk and rescaled to the
    /// step so total drift and spread over the window stay the same.
    private static let priceStepDays = 1
    private static let stepK = (7.0 / Double(priceStepDays)).squareRoot()

    init(referenceDay: Int) {
        shiftDays = referenceDay - DemoCalendar.days(2026, 6, 18)
        today = DemoCalendar.days(2026, 6, 18) + shiftDays
        holidayTag = "holiday-\(DemoCalendar.civil(DemoCalendar.days(2025, 7, 1) + shiftDays).year)"
        mortgageStart = DemoCalendar.days(2018, 5, 1) + shiftDays
        mortgageRate = mortgageAnnual / 12 / 100
        mortgagePayment =
            (mortgagePrincipal * mortgageRate) / (1 - Foundation.pow(1 + mortgageRate, -Double(mortgageTermMonths)))
    }

    var output: String { lines.joined(separator: "\n") + "\n" }

    var summary: DemoSeedSummary {
        DemoSeedSummary(
            accounts: 6, transactions: transactionCounter, recipients: Self.recipients.count,
            investments: investmentCounter, portfolioTransactions: portfolioTransactionCounter,
            assetPriceHistory: priceHistoryCounter, plannedTransactions: plannedCounter,
            transactionSplits: splitCounter)
    }

    // MARK: Randomness and helpers

    private func rand() -> Double { random.next() }
    private func ri(_ low: Int, _ high: Int) -> Int { Int((rand() * Double(high - low + 1)).rounded(.down)) + low }
    private func rf(_ low: Double, _ high: Double) -> Double { rand() * (high - low) + low }
    private func pick(_ values: [String]) -> String { values[Int((rand() * Double(values.count)).rounded(.down))] }
    private func chance(_ probability: Double) -> Bool { rand() < probability }

    private func ymd(_ year: Int, _ month: Int, _ day: Int) -> Int { DemoCalendar.days(year, month, day) + shiftDays }
    private func daysInMonth(_ year: Int, _ month: Int) -> Int {
        DemoCalendar.civil(DemoCalendar.days(year, month + 1, 0)).day
    }
    private func fmt(_ day: Int) -> String { DemoCalendar.format(day) }
    private func year(_ day: Int) -> Int { DemoCalendar.civil(day).year }

    private func emit(_ statement: String) { lines.append(statement) }
    private func q(_ value: String?) -> String {
        guard let value else { return "NULL" }
        return "'" + value.replacingOccurrences(of: "'", with: "''") + "'"
    }
    private func bool(_ value: Bool) -> String { value ? "1" : "0" }
    private func jsonb(_ value: DemoJSON) -> String { "vision_jsonb(\(q(value.text)))" }
    private func num(_ value: Double?, _ places: Int, _ column: String) throws -> String {
        guard let value else { return "NULL" }
        guard let scale = DemoSeedGenerator.decimalColumns[column] else {
            throw NativeRuntimeError("DEMO_SEED_INVALID", "Synthetic Demo column \(column) has no declared scale")
        }
        return q(try DemoSeedGenerator.decimalText(value, places: places, scale: scale))
    }
    private func category(_ key: String) -> Int? { categoryIds[key] }
    private func recipient(_ name: String) throws -> Int {
        guard let id = recipientIds[name] else {
            throw NativeRuntimeError("DEMO_SEED_INVALID", "Synthetic Demo recipient \(name) is unknown")
        }
        return id
    }
    private func sqlInt(_ value: Int?) -> String { value.map(String.init) ?? "NULL" }

    @discardableResult
    private func tx(
        _ date: Int, _ amount: Double, _ recipient: String, _ categoryKey: String?, _ memo: String,
        account: String? = nil, transferSource: String? = nil
    ) -> Int {
        transactionCounter += 1
        transactions.append(
            Transaction(
                id: transactionCounter, date: date, amount: amount, recipient: recipient,
                category: categoryKey.flatMap { categoryIds[$0] }, memo: memo, account: account ?? checking,
                isTransfer: transferSource != nil, transferSource: transferSource, balance: nil))
        return transactionCounter
    }

    /// `on(y, m, day, fn)`: the day is clamped to the month, and only days up to today run.
    private func on(_ year: Int, _ month: Int, _ day: Int, _ body: (Int) throws -> Void) rethrows {
        let date = ymd(year, month, min(day, daysInMonth(year, month)))
        if date <= today { try body(date) }
    }

    // MARK: Build

    func build() throws {
        emit("-- Vision demo data (synthetic). Generated deterministically.")
        try emitCategoriesAndRecipients()
        generateTransactions()
        try emitAccountsAndTransactions()
        try emitTags()
        try emitSplits()
        try emitPlanned()
        try emitLoan()
        try emitExchangeRates()
        try emitInvestments()
        try emitExposure()
        try emitWatchlist()
        try emitTaxSettings()
        if portfolioTransactionCounter > 0 {
            emit(
                "INSERT INTO vision_sequences (name,last_value) VALUES ('portfolio_transactions_id_seq',\(portfolioTransactionCounter)) ON CONFLICT (name) DO UPDATE SET last_value=max(last_value,excluded.last_value);"
            )
        }
    }

    private func emitCategoriesAndRecipients() throws {
        // A trigger creates a root row on each legacy leaf insert. Reserve the explicit
        // synthetic leaf ids in the AUTOINCREMENT sequence so its root rows land above them.
        emit(
            "INSERT INTO sqlite_sequence (name,seq) SELECT 'categories',0 WHERE NOT EXISTS (SELECT 1 FROM sqlite_sequence WHERE name='categories');"
        )
        emit("UPDATE sqlite_sequence SET seq=max(seq,\(Self.categories.count)) WHERE name='categories';")
        for (index, entry) in Self.categories.enumerated() {
            let id = index + 1
            categoryIds["\(entry.0):\(entry.1)"] = id
            emit(
                "INSERT INTO categories (id,general,detail,is_active) VALUES (\(id),\(q(entry.0)),\(q(entry.1)),1);")
        }
        for (index, entry) in Self.recipients.enumerated() {
            let id = index + 1
            recipientIds[entry.0] = id
            emit(
                "INSERT INTO recipients (id,name,normalized_name,default_category_id,is_active) VALUES (\(id),\(q(entry.0)),\(q(Self.normalized(entry.0))),\(sqlInt(category(entry.1))),1);"
            )
        }
        emit(
            "INSERT INTO recipient_bank_accounts (id,recipient_id,account_number,bank_name,is_primary,is_active) VALUES (1,\(try recipient("Creatief Bureau BVBA")),'BE68 5390 0754 7034','KBC',1,1);"
        )
        emit(
            "INSERT INTO recipient_bank_accounts (id,recipient_id,account_number,bank_name,is_primary,is_active) VALUES (2,\(try recipient("Tech Solutions BVBA")),'BE71 0961 2345 6769','BNP Paribas Fortis',1,1);"
        )
        emit(
            "INSERT INTO recipient_bank_accounts (id,recipient_id,account_number,bank_name,is_primary,is_active) VALUES (3,\(try recipient("KBC Woonkrediet")),'BE62 5100 0754 7061','KBC',1,1);"
        )
        emit(
            "INSERT INTO recipient_match_patterns (id,recipient_id,pattern,pattern_kind,priority) VALUES (1,\(try recipient("Colruyt")),'COLRUYT','literal_prefix',10);"
        )
        emit(
            "INSERT INTO recipient_match_patterns (id,recipient_id,pattern,pattern_kind,priority) VALUES (2,\(try recipient("Tech Solutions BVBA")),'SALARIS TECH SOLUTIONS','literal_prefix',10);"
        )
    }

    /// Upper case, every run of characters outside A-Z and 0-9 replaced by one space, trimmed.
    private static func normalized(_ name: String) -> String {
        var out = ""
        var pendingSpace = false
        for scalar in name.uppercased().unicodeScalars {
            if ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar) {
                // A leading or trailing run is trimmed away.
                if pendingSpace && !out.isEmpty { out += " " }
                pendingSpace = false
                out.unicodeScalars.append(scalar)
            } else {
                pendingSpace = true
            }
        }
        return out
    }

    // MARK: Transactions

    private func generateTransactions() {
        for y in 2024...2026 {
            for m in 1...12 {
                if y == 2026 && m > 6 { break }
                generateMonth(y, m)
            }
        }
        // Liability ledger (ADR-092, ADR-094): quarterly principal paydown on the mortgage
        // account as balance adjustments, which keeps them out of income and spending.
        for y in 2024...2026 {
            for m in stride(from: 1, through: 12, by: 3) {
                if y == 2026 && m > 6 { break }
                on(y, m, 1) { d in
                    tx(
                        d, 1975, "KBC Woonkrediet", "HOUSING:MORTGAGE", "Kapitaalaflossing hypotheek",
                        account: mortgageAccount, transferSource: "adjustment")
                }
            }
        }
    }

    private func generateMonth(_ y: Int, _ m: Int) {
        let md = y == 2026 && m == 6 ? 17 : daysInMonth(y, m)
        let mn = Self.dutchMonths[m - 1]
        // income
        let raise = Double(y - 2024) * 0.03
        let salary = 3400 * (1 + raise) + Double(ri(-20, 20))
        on(y, m, 25) { d in tx(d, salary, "Tech Solutions BVBA", "INCOME:SALARY", "Loon \(mn) \(y)") }
        let partnerSalary = 1400 * (1 + raise) + Double(ri(-15, 15))
        on(y, m, 5) { d in
            tx(d, partnerSalary, "Creatief Bureau BVBA", "INCOME:SALARY", "Loon partner \(mn) \(y)")
        }
        if m == 12 {
            on(y, m, 20) { d in tx(d, 1500, "Tech Solutions BVBA", "INCOME:BONUS", "Eindejaarsbonus \(y)") }
        }
        if chance(0.25) {
            on(y, m, ri(10, 20)) { d in
                let t = tx(d, rf(300, 900), "Freelance Klant Vander", "INCOME:BONUS", "Freelance opdracht")
                tagLinks.append((t, "work"))
            }
        }
        // savings interest (paid into the savings account, quarterly)
        if m % 3 == 1 {
            on(y, m, 2) { d in
                tx(d, rf(8, 30), "KBC Bank", "INCOME:INTEREST", "Rente spaarrekening", account: savings)
            }
        }
        // monthly transfer checking -> savings (a paired transfer)
        on(y, m, 28) { d in
            tx(d, -1100, "Eigen Spaarrekening", "FINANCE:SAVINGS", "Overschrijving naar spaarrekening")
            tx(d, 1100, "Eigen Spaarrekening", "FINANCE:SAVINGS", "Storting van zichtrekening", account: savings)
        }
        // housing / fixed
        on(y, m, 3) { d in
            tx(d, -mortgagePayment, "KBC Woonkrediet", "HOUSING:MORTGAGE", "Hypotheek aflossing \(mn)")
        }
        on(y, m, 8 + ri(0, 3)) { d in
            tx(d, -rf(85, 150), "Engie Electrabel", "HOUSING:UTILITIES", "Energievoorschot")
        }
        if m % 3 == 2 {
            on(y, m, 15) { d in tx(d, -rf(40, 75), "Farys", "HOUSING:UTILITIES", "Waterfactuur") }
        }
        on(y, m, 12) { d in
            tagLinks.append((tx(d, -54.0, "Telenet", "HOUSING:INTERNET", "Internet + TV"), "subscription"))
        }
        on(y, m, 12) { d in
            tagLinks.append((tx(d, -22.0, "Proximus", "TELECOM:MOBILE", "GSM abonnement"), "subscription"))
        }
        on(y, m, 6) { d in tx(d, -45.0, "AG Insurance", "HOUSING:INSURANCE", "Brand/familiale verzekering") }
        on(y, m, 6) { d in
            let t = tx(d, -38.0, "DKV Belgium", "HEALTH:INSURANCE", "Hospitalisatieverzekering")
            tagLinks.append((t, "tax-deductible"))
        }
        // subscriptions
        on(y, m, 18) { d in
            tagLinks.append((tx(d, -13.99, "Netflix", "LEISURE:STREAMING", "Netflix abonnement"), "subscription"))
        }
        on(y, m, 5) { d in
            tagLinks.append((tx(d, -10.99, "Spotify", "LEISURE:STREAMING", "Spotify Premium"), "subscription"))
        }
        if y >= 2025 {
            on(y, m, 5) { d in
                let t = tx(d, -8.99, "Disney Plus", "LEISURE:STREAMING", "Disney+ abonnement")
                tagLinks.append((t, "subscription"))
            }
        }
        on(y, m, 2) { d in
            tagLinks.append((tx(d, -29.99, "Basic-Fit", "LEISURE:SPORT", "Fitness abonnement"), "subscription"))
        }
        on(y, m, 3) { d in tx(d, -49.0, "De Lijn", "TRANSPORT:PUBLIC", "Buzzy Pazz abonnement") }
        if chance(0.3) {
            on(y, m, ri(1, md)) { d in tx(d, -rf(12, 45), "NMBS", "TRANSPORT:PUBLIC", "Treinticket") }
        }
        // investing transfer (mirrors the DCA), after payday
        on(y, m, 27) { d in tx(d, -750, "DEGIRO", "FINANCE:INVESTMENT", "Belegging storting") }
        // The loop bounds below are drawn again before every iteration, as in the original.
        var i = 0
        while i < ri(4, 5) {  // groceries 4-5x
            on(y, m, ri(1, md)) { d in
                let amount = -rf(32, 128)
                tx(d, amount, pick(Self.groceries), "FOOD:GROCERIES", "Boodschappen")
            }
            i += 1
        }
        i = 0
        while i < ri(1, 2) {  // fuel
            on(y, m, ri(1, md)) { d in
                let amount = -rf(48, 86)
                tx(d, amount, pick(Self.fuels), "TRANSPORT:FUEL", "Tankbeurt")
            }
            i += 1
        }
        i = 0
        while i < ri(2, 4) {  // restaurants (split candidates)
            on(y, m, ri(1, md)) { d in
                let amount = -rf(26, 95)
                let t = tx(d, amount, pick(Self.restaurants), "FOOD:RESTAURANT", "Restaurant")
                if abs(amount) > 45 {
                    splitCandidates.append(SplitCandidate(transaction: t, amount: abs(amount), date: d))
                }
            }
            i += 1
        }
        i = 0
        while i < ri(3, 6) {  // coffee
            on(y, m, ri(1, md)) { d in
                let amount = -rf(3.2, 7.5)
                tx(d, amount, pick(Self.coffees), "FOOD:COFFEE", "Koffie")
            }
            i += 1
        }
        i = 0
        while i < ri(1, 3) {  // takeaway
            on(y, m, ri(1, md)) { d in
                let amount = -rf(15, 42)
                tx(d, amount, pick(Self.takeaways), "FOOD:TAKEAWAY", "Afhaalmaaltijd")
            }
            i += 1
        }
        i = 0
        while i < ri(0, 2) {  // shopping
            on(y, m, ri(1, md)) { d in
                let r = rand()
                if r < 0.4 {
                    let amount = -rf(30, 180)
                    tx(d, amount, pick(Self.clothing), "SHOPPING:CLOTHING", "Kleding")
                } else if r < 0.75 {
                    let amount = -rf(40, 650)
                    let t = tx(d, amount, pick(Self.electronics), "SHOPPING:ELECTRONICS", "Electronica")
                    if chance(0.3) { tagLinks.append((t, "work")) }
                } else {
                    tx(d, -rf(35, 400), "IKEA", "SHOPPING:HOME", "Woninginrichting")
                }
            }
            i += 1
        }
        // health occasional
        if chance(0.6) {
            on(y, m, ri(1, md)) { d in
                let t = tx(d, -rf(8, 46), "Apotheek Centrum", "HEALTH:PHARMACY", "Apotheek")
                tagLinks.append((t, "tax-deductible"))
            }
        }
        if chance(0.25) {
            on(y, m, ri(1, md)) { d in
                let t = tx(d, -rf(30, 65), "Dr. Janssens", "HEALTH:DOCTOR", "Consultatie huisarts")
                tagLinks.append((t, "tax-deductible"))
            }
        }
        // parking / hobbies
        if chance(0.5) {
            on(y, m, ri(1, md)) { d in tx(d, -rf(2, 16), "Parking Gent", "TRANSPORT:PARKING", "Parking") }
        }
        if chance(0.35) {
            on(y, m, ri(1, md)) { d in
                let amount = -rf(15, 90)
                tx(d, amount, pick(Self.hobbies), "LEISURE:HOBBIES", "Hobby")
            }
        }
        // a few uncategorised payments (for the categorisation demo)
        if chance(0.4) {
            on(y, m, ri(1, md)) { d in
                tx(d, -rf(12, 90), "Onbekende Begunstigde", nil, "Onbekende betaling")
            }
        }
        // summer travel (the holiday tag)
        if m >= 6 && m <= 8 && chance(0.7) {
            on(y, m, ri(1, md)) { d in
                let amount = -rf(180, 900)
                let t = tx(d, amount, pick(Self.travel), "LEISURE:TRAVEL", "Reis / vakantie")
                if y == 2025 { tagLinks.append((t, holidayTag)) }
                splitCandidates.append(SplitCandidate(transaction: t, amount: abs(amount), date: d))
            }
        }
        // yearly tax in October
        if m == 10 {
            on(y, m, 15) { d in
                tx(d, -rf(900, 1400), "FOD Financien", "FINANCE:TAX", "Personenbelasting afrekening")
            }
        }
        if m == 6 && chance(0.5) {
            on(y, m, 30) { d in tx(d, rf(150, 600), "FOD Financien", "INCOME:REFUND", "Belastingteruggave") }
        }
    }

    private func emitAccountsAndTransactions() throws {
        // Running balance per account, in date then id order.
        let startBalances = [checking: 4200.0, savings: 8000.0, mortgageAccount: -205_000.0]
        var finalBalances: [String: Double] = [:]
        for account in [checking, savings, mortgageAccount] {
            let indices = transactions.indices.filter { transactions[$0].account == account }
                .sorted { (transactions[$0].date, transactions[$0].id) < (transactions[$1].date, transactions[$1].id) }
            var balance = startBalances[account] ?? 0
            for index in indices {
                balance += transactions[index].amount
                transactions[index].balance = balance
            }
            if !indices.isEmpty { finalBalances[account] = balance }
        }

        emit(
            "INSERT INTO accounts (id,name,display_name,institution,type,liquidity_class,owner,currency) VALUES (\(AccountId.checking),\(q(checking)),'KBC Zichtrekening','KBC','checking','liquid','joint','EUR');"
        )
        emit(
            "INSERT INTO accounts (id,name,display_name,institution,type,liquidity_class,owner,currency) VALUES (\(AccountId.savings),\(q(savings)),'KBC Spaarrekening','KBC','savings','semi_liquid','joint','EUR');"
        )
        emit(
            "INSERT INTO accounts (id,name,display_name,institution,type,liquidity_class,owner,currency,has_cash_sleeve) VALUES (\(AccountId.degiro),'DEGIRO Beleggingsrekening','DEGIRO','DEGIRO','brokerage','liquid','me','EUR',1);"
        )
        emit(
            "INSERT INTO accounts (id,name,display_name,institution,type,liquidity_class,owner,currency,has_cash_sleeve) VALUES (\(AccountId.ibkr),'Interactive Brokers','IBKR','Interactive Brokers','brokerage','liquid','partner','EUR',1);"
        )
        emit(
            "INSERT INTO accounts (id,name,display_name,institution,type,liquidity_class,owner,currency,spendable,has_cash_sleeve) VALUES (\(AccountId.mortgage),\(q(mortgageAccount)),'Hypotheek woning Gent','KBC','liability','illiquid','joint','EUR',0,0);"
        )
        emit(
            "INSERT INTO accounts (id,name,display_name,institution,type,liquidity_class,owner,currency,has_cash_sleeve) VALUES (\(AccountId.bitvavo),'Bitvavo','Bitvavo','Bitvavo','crypto_exchange','liquid','me','EUR',1);"
        )
        // The statement balance drives reconciliation drift: checking drifts +15.50.
        let checkingStatement = try num(
            (finalBalances[checking] ?? 0) + 15.5, 2, "account_statement_balances.balance")
        let savingsStatement = try num(finalBalances[savings] ?? 0, 2, "account_statement_balances.balance")
        emit(
            "INSERT INTO account_statement_balances (account_id,currency,balance,balance_date) VALUES (\(AccountId.checking),'EUR',\(checkingStatement),'\(fmt(today))'),(\(AccountId.savings),'EUR',\(savingsStatement),'\(fmt(today))');"
        )

        let accountIds = [checking: AccountId.checking, savings: AccountId.savings, mortgageAccount: AccountId.mortgage]
        for t in transactions {
            guard let accountId = accountIds[t.account] else {
                throw NativeRuntimeError("DEMO_SEED_INVALID", "Unknown synthetic account: \(t.account)")
            }
            emit(
                "INSERT INTO transactions (id,date,amount,currency,account_id,recipient_id,category_id,is_active,memo,comment,balance,is_transfer,transfer_source) VALUES (\(t.id),'\(fmt(t.date))',\(try num(t.amount, 4, "transactions.amount")),'EUR',\(accountId),\(try recipient(t.recipient)),\(sqlInt(t.category)),1,\(q(t.memo)),NULL,\(try num(t.balance, 2, "transactions.balance")),\(bool(t.isTransfer)),\(q(t.transferSource)));"
            )
        }
    }

    private func emitTags() throws {
        let tags = [
            ("subscription", "#6366f1"), ("tax-deductible", "#16a34a"), (holidayTag, "#f59e0b"), ("work", "#0ea5e9"),
        ]
        var tagIds: [String: Int] = [:]
        for (index, tag) in tags.enumerated() {
            tagIds[tag.0] = index + 1
            emit("INSERT INTO tags (id,slug,color,is_active) VALUES (\(index + 1),\(q(tag.0)),\(q(tag.1)),1);")
        }
        var seen = Set<String>()
        for link in tagLinks {
            guard seen.insert("\(link.transaction):\(link.slug)").inserted else { continue }
            guard let tagId = tagIds[link.slug] else {
                throw NativeRuntimeError("DEMO_SEED_INVALID", "Synthetic Demo tag \(link.slug) is unknown")
            }
            emit("INSERT INTO transaction_tags (transaction_id,tag_id) VALUES (\(link.transaction),\(tagId));")
        }
    }

    private func emitSplits() throws {
        var paymentId = 0
        var chosen: [SplitCandidate] = []
        let step = max(1, splitCandidates.count / 6)
        var index = 0
        while index < splitCandidates.count && chosen.count < 6 {
            chosen.append(splitCandidates[index])
            index += step
        }
        for (idx, candidate) in chosen.enumerated() {
            let friend = Self.friends[idx % Self.friends.count]
            let share = DemoSeedGenerator.jsRound((candidate.amount / 2) * 100) / 100
            splitCounter += 1
            let settled = idx % 3 == 0
            emit(
                "INSERT INTO transaction_splits (id,transaction_id,recipient_id,amount,note,is_settled) VALUES (\(splitCounter),\(candidate.transaction),\(try recipient(friend)),\(try num(share, 2, "transaction_splits.amount")),\(q("Gedeelde rekening met " + friend)),\(bool(settled)));"
            )
            if settled {
                paymentId += 1
                let amount = try num(share, 2, "split_payments.amount")
                emit(
                    "INSERT INTO split_payments (id,split_id,amount,paid_at,note) VALUES (\(paymentId),\(splitCounter),\(amount),'\(fmt(candidate.date + ri(2, 20)))','Terugbetaald');"
                )
            } else if idx % 3 == 1 {
                let part = DemoSeedGenerator.jsRound((share / 2) * 100) / 100
                paymentId += 1
                let amount = try num(part, 2, "split_payments.amount")
                emit(
                    "INSERT INTO split_payments (id,split_id,amount,paid_at,note) VALUES (\(paymentId),\(splitCounter),\(amount),'\(fmt(candidate.date + ri(2, 15)))','Deelbetaling');"
                )
            }
        }
    }

    // MARK: Planned and loan

    private func planned(
        _ date: Int, _ amount: Double, _ recipientName: String, _ categoryKey: String, _ memo: String,
        recurring: Bool, pattern: String?, reminder: Int? = nil
    ) throws {
        plannedCounter += 1
        emit(
            "INSERT INTO planned_transactions (id,planned_date,amount,currency,memo,recipient_id,category_id,is_recurring,recurrence_pattern,is_executed,is_active,reminder_days_before) VALUES (\(plannedCounter),'\(fmt(date))',\(try num(amount, 2, "planned_transactions.amount")),'EUR',\(q(memo)),\(try recipient(recipientName)),\(sqlInt(category(categoryKey))),\(bool(recurring)),\(q(pattern)),0,1,\(sqlInt(reminder)));"
        )
    }

    private func emitPlanned() throws {
        try planned(
            ymd(2026, 6, 25), 3502, "Tech Solutions BVBA", "INCOME:SALARY", "Loon (gepland)", recurring: true,
            pattern: "monthly")
        try planned(
            ymd(2026, 7, 5), 1442, "Creatief Bureau BVBA", "INCOME:SALARY", "Loon partner (gepland)", recurring: true,
            pattern: "monthly")
        try planned(
            ymd(2026, 6, 18), -13.99, "Netflix", "LEISURE:STREAMING", "Netflix (gepland)", recurring: true,
            pattern: "monthly")
        try planned(
            ymd(2026, 7, 2), -29.99, "Basic-Fit", "LEISURE:SPORT", "Fitness (gepland)", recurring: true,
            pattern: "monthly")
        try planned(
            ymd(2026, 6, 20), -500, "DEGIRO", "FINANCE:INVESTMENT", "Maandelijkse belegging", recurring: true,
            pattern: "monthly")
        try planned(
            ymd(2026, 8, 14), -612.4, "AG Insurance", "HOUSING:INSURANCE", "Autoverzekering jaarpremie",
            recurring: false, pattern: nil, reminder: 7)
        try planned(
            ymd(2026, 10, 15), -1180, "FOD Financien", "FINANCE:TAX", "Personenbelasting (verwacht)",
            recurring: false, pattern: nil, reminder: 14)
    }

    private func emitLoan() throws {
        let pay = mortgagePayment
        plannedCounter += 1
        let loanPlanId = plannedCounter
        let nextDue = ymd(2026, 7, 1)
        emit(
            "INSERT INTO planned_transactions (id,planned_date,amount,currency,memo,recipient_id,category_id,is_recurring,recurrence_pattern,is_executed,is_active,is_loan,loan_type,loan_principal,loan_annual_interest_rate,loan_term_months,loan_start_date,loan_payment_day,loan_regular_payment_amount,loan_first_payment_date) VALUES (\(loanPlanId),'\(fmt(nextDue))',\(try num(-pay, 2, "planned_transactions.amount")),'EUR','Hypotheek woning Gent',\(try recipient("KBC Woonkrediet")),\(sqlInt(category("HOUSING:MORTGAGE"))),1,'monthly',0,1,1,'amortizing',\(try num(mortgagePrincipal, 2, "planned_transactions.loan_principal")),\(try num(mortgageAnnual, 4, "planned_transactions.loan_annual_interest_rate")),\(mortgageTermMonths),'\(fmt(mortgageStart))',3,\(try num(pay, 2, "planned_transactions.loan_regular_payment_amount")),'\(fmt(mortgageStart))');"
        )
        var balance = mortgagePrincipal
        for installment in 1...mortgageTermMonths {
            let interest = balance * mortgageRate
            let principal = pay - interest
            balance = max(0, balance - principal)
            let due = ymd(2018, 5 + installment, 1)
            emit(
                "INSERT INTO planned_transaction_loan_schedule (id,planned_transaction_id,installment_number,due_date,payment_amount,principal_amount,interest_amount,remaining_principal) VALUES (\(installment),\(loanPlanId),\(installment),'\(fmt(due))',\(try num(pay, 2, "planned_transaction_loan_schedule.payment_amount")),\(try num(principal, 2, "planned_transaction_loan_schedule.principal_amount")),\(try num(interest, 2, "planned_transaction_loan_schedule.interest_amount")),\(try num(balance, 2, "planned_transaction_loan_schedule.remaining_principal")));"
            )
        }
    }

    // MARK: Investments

    private func priceSeries(_ start: Int, _ basePrice: Double, _ vol: Double, _ bias: Double)
        -> [(date: Int, price: Double)]
    {
        let stepVol = vol / Self.stepK
        let stepBias = 0.5 - (0.5 - bias) / Self.stepK
        var points: [(date: Int, price: Double)] = []
        var price = basePrice * (0.72 + rand() * 0.12)
        var current = start
        while current <= today {
            price = max(basePrice * 0.3, price * (1 + (rand() - stepBias) * stepVol))
            points.append((current, price))
            current += Self.priceStepDays
        }
        return points
    }

    private func priceAt(_ series: [(date: Int, price: Double)], _ date: Int) -> Double {
        var value = series[0].price
        for point in series {
            if point.date <= date { value = point.price } else { break }
        }
        return value
    }

    private func fxAt(_ date: Int) -> Double {
        var value = fxSeries[0].rate
        for point in fxSeries {
            if point.date <= date { value = point.rate } else { break }
        }
        return value
    }

    /// USD to EUR daily series (`rate_to_eur` = EUR per 1 USD); only the last row is latest.
    private func emitExchangeRates() throws {
        let fxVol = 0.02 / Self.stepK
        var current = ymd(2024, 1, 1)
        var rate = 0.92
        while current <= today {
            rate = max(0.84, min(0.98, rate * (1 + (rand() - 0.5) * fxVol)))
            fxSeries.append((current, rate))
            current += Self.priceStepDays
        }
        for (index, point) in fxSeries.enumerated() {
            emit(
                "INSERT INTO exchange_rates (id,currency_code,rate_to_eur,rate_date,is_latest) VALUES (\(index + 1),'USD',\(try num(point.rate, 10, "exchange_rates.rate_to_eur")),'\(fmt(point.date))',\(bool(index == fxSeries.count - 1)));"
            )
        }
    }

    private func unitInvestment(
        _ assetClass: String, _ name: String, _ symbol: String, _ currency: String, _ basePrice: Double,
        _ vol: Double, _ bias: Double, _ custody: Int?
    ) throws -> Investment {
        investmentCounter += 1
        let id = investmentCounter
        let series = priceSeries(ymd(2024, 1, 1), basePrice, vol, bias)
        let current = series[series.count - 1].price
        emit(
            "INSERT INTO investments (id,name,symbol,asset_class,currency,is_active,price_provider,current_price) VALUES (\(id),\(q(name)),\(q(symbol)),'\(assetClass)',\(q(currency)),1,'manual',\(try num(current, 6, "investments.current_price")));"
        )
        for point in series {
            priceHistoryCounter += 1
            emit(
                "INSERT INTO asset_price_history (id,investment_id,price_date,close_price,source) VALUES (\(priceHistoryCounter),\(id),'\(fmt(point.date))',\(try num(point.price, 6, "asset_price_history.close_price")),'manual');"
            )
        }
        return Investment(id: id, currency: currency, series: series, custody: custody)
    }

    private func buy(_ investment: Investment, _ date: Int, _ units: Double, custody: Int? = nil) throws {
        let pricePerUnit = priceAt(investment.series, date)
        let amount = units * pricePerUnit
        let fx = investment.currency == Self.usd ? fxAt(date) : 1
        portfolioTransactionCounter += 1
        let amountText = try num(amount, 4, "portfolio_transactions.amount")
        let fees = try num(rf(0, 4), 4, "portfolio_transactions.fees")
        emit(
            "INSERT INTO portfolio_transactions (id,investment_id,type,date,amount,fees,taxes,currency,units,price_per_unit,fx_rate_to_eur,account_id) VALUES (\(portfolioTransactionCounter),\(investment.id),'buy','\(fmt(date))',\(amountText),\(fees),\(try num(0, 4, "portfolio_transactions.taxes")),\(q(investment.currency)),\(try num(units, 8, "portfolio_transactions.units")),\(try num(pricePerUnit, 6, "portfolio_transactions.price_per_unit")),\(try num(fx, 10, "portfolio_transactions.fx_rate_to_eur")),\(sqlInt(custody ?? investment.custody)));"
        )
    }

    private func dividend(_ investment: Investment, _ date: Int, _ amount: Double) throws {
        portfolioTransactionCounter += 1
        let fx = investment.currency == Self.usd ? fxAt(date) : 1
        emit(
            "INSERT INTO portfolio_transactions (id,investment_id,type,date,amount,fees,taxes,currency,fx_rate_to_eur,account_id) VALUES (\(portfolioTransactionCounter),\(investment.id),'dividend','\(fmt(date))',\(try num(amount, 4, "portfolio_transactions.amount")),\(try num(0, 4, "portfolio_transactions.fees")),\(try num(amount * 0.3, 4, "portfolio_transactions.taxes")),\(q(investment.currency)),\(try num(fx, 10, "portfolio_transactions.fx_rate_to_eur")),\(sqlInt(investment.custody)));"
        )
    }

    private func dcaUnit(
        _ assetClass: String, _ name: String, _ symbol: String, _ currency: String, _ basePrice: Double,
        _ vol: Double, _ bias: Double, _ units: (Double, Double), _ custody: Int
    ) throws -> Investment {
        let investment = try unitInvestment(assetClass, name, symbol, currency, basePrice, vol, bias, custody)
        for y in 2024...2026 {
            for m in 1...12 {
                if y == 2024 && m == 1 { continue }
                if y == 2026 && m > 6 { break }
                let d = ymd(y, m, min(21, daysInMonth(y, m)))
                if d > today { continue }
                try buy(investment, d, rf(units.0, units.1))
            }
        }
        return investment
    }

    private func lumpUnit(
        _ assetClass: String, _ name: String, _ symbol: String, _ currency: String, _ basePrice: Double,
        _ vol: Double, _ bias: Double, _ units: (Double, Double), _ buys: Int, _ custody: Int
    ) throws -> Investment {
        let investment = try unitInvestment(assetClass, name, symbol, currency, basePrice, vol, bias, custody)
        for _ in 0..<buys {
            let y = ri(2024, 2025)
            let m = ri(1, 12)
            let d = ymd(y, m, ri(1, 28))
            if d > today { continue }
            try buy(investment, d, rf(units.0, units.1))
        }
        return investment
    }

    private var iwdaId = 0
    private var aaplId = 0

    private func emitInvestments() throws {
        let iwda = try dcaUnit(
            "etf", "iShares Core MSCI World UCITS ETF", "IWDA", "EUR", 96.5, 0.035, 0.46, (3, 6), AccountId.degiro)
        _ = try dcaUnit(
            "etf", "Vanguard FTSE All-World UCITS ETF", "VWCE", "EUR", 118.2, 0.035, 0.46, (1.5, 3.5),
            AccountId.degiro)
        let aapl = try lumpUnit("stock", "Apple Inc.", "AAPL", "USD", 212, 0.05, 0.47, (2, 6), 6, AccountId.ibkr)
        // A slice of AAPL custodied at Degiro: a split position (ADR-091).
        try buy(aapl, ymd(2024, 5, 10), 3, custody: AccountId.degiro)
        try buy(aapl, ymd(2025, 3, 12), 2.5, custody: AccountId.degiro)
        _ = try lumpUnit("stock", "ASML Holding NV", "ASML", "EUR", 905, 0.06, 0.46, (0.5, 1.5), 4, AccountId.ibkr)
        _ = try lumpUnit("crypto", "Bitcoin", "BTC", "EUR", 61_500, 0.1, 0.45, (0.01, 0.05), 6, AccountId.bitvavo)
        _ = try lumpUnit("crypto", "Ethereum", "ETH", "EUR", 3_050, 0.11, 0.45, (0.1, 0.7), 6, AccountId.bitvavo)
        _ = try lumpUnit("metals", "Physical Gold (XAU)", "XAU", "EUR", 2_280, 0.03, 0.46, (1, 4), 3, AccountId.ibkr)
        try dividend(aapl, ymd(2025, 2, 13), 22.5)
        try dividend(aapl, ymd(2025, 8, 14), 24.1)
        try dividend(iwda, ymd(2025, 6, 20), 68.0)
        iwdaId = iwda.id
        aaplId = aapl.id

        // Cash-like and illiquid holdings: the term deposit at the savings account, the state
        // bond at Degiro, and the home unassigned (the "unassigned" net-worth row).
        investmentCounter += 1
        let deposit = investmentCounter
        emit(
            "INSERT INTO investments (id,name,asset_class,currency,is_active,price_provider,current_price,interest_rate) VALUES (\(deposit),'KBC Termijnrekening','savings','EUR',1,'manual',\(try num(15_250, 2, "investments.current_price")),\(try num(2.5, 4, "investments.interest_rate")));"
        )
        try cashLike(deposit, "buy", ymd(2024, 1, 15), 12_000, AccountId.savings)
        try cashLike(deposit, "interest", ymd(2025, 1, 2), 180, AccountId.savings)
        try cashLike(deposit, "buy", ymd(2025, 6, 10), 3_000, AccountId.savings)

        investmentCounter += 1
        let bond = investmentCounter
        let maturity = ymd(2027, 9, 4)
        emit(
            "INSERT INTO investments (id,name,asset_class,currency,is_active,price_provider,current_price,interest_rate,maturity_date) VALUES (\(bond),'Belgische Staatsbon \(year(maturity))','bond','EUR',1,'manual',\(try num(5_000, 6, "investments.current_price")),\(try num(2.85, 4, "investments.interest_rate")),'\(fmt(maturity))');"
        )
        try cashLike(bond, "buy", ymd(2024, 9, 4), 5_000, AccountId.degiro)
        try cashLike(bond, "interest", ymd(2025, 9, 4), 142.5, AccountId.degiro)

        investmentCounter += 1
        let home = investmentCounter
        emit(
            "INSERT INTO investments (id,name,asset_class,currency,is_active,price_provider,current_price,location,municipality,cadastral_income,municipality_tax_rate) VALUES (\(home),'Appartement Gent','real_estate','EUR',1,'manual',\(try num(325_000, 6, "investments.current_price")),'Korenmarkt, Gent','Gent',\(try num(1_450, 2, "investments.cadastral_income")),\(try num(7.5, 4, "investments.municipality_tax_rate")));"
        )
        try cashLike(home, "buy", ymd(2018, 5, 1), 298_000, nil)
        try cashLike(home, "appreciation", ymd(2025, 12, 31), 27_000, nil)
    }

    private func cashLike(_ investment: Int, _ type: String, _ date: Int, _ amount: Double, _ custody: Int?)
        throws
    {
        portfolioTransactionCounter += 1
        let amountText = try num(amount, 4, "portfolio_transactions.amount")
        if let custody {
            emit(
                "INSERT INTO portfolio_transactions (id,investment_id,type,date,amount,currency,account_id) VALUES (\(portfolioTransactionCounter),\(investment),'\(type)','\(fmt(date))',\(amountText),'EUR',\(custody));"
            )
        } else {
            emit(
                "INSERT INTO portfolio_transactions (id,investment_id,type,date,amount,currency) VALUES (\(portfolioTransactionCounter),\(investment),'\(type)','\(fmt(date))',\(amountText),'EUR');"
            )
        }
    }

    // MARK: Exposure, watchlist and settings

    /// Explicit portfolio exposure sources (ADR-150): direct and fund overlap without name,
    /// ticker, country or currency inference. VWCE has no document on purpose.
    private func emitExposure() throws {
        emit(
            "INSERT INTO portfolio_exposure_classifications\n    (investment_id,issuer_id,issuer_name,sector,issuer_country_code,source_label)\n   VALUES (\(aaplId),'issuer:apple','Apple Inc.','Technology','US','Synthetic Demo classification');"
        )
        emit(
            "INSERT INTO portfolio_exposure_classifications\n    (identifier_type,identifier_value,issuer_id,issuer_name,sector,issuer_country_code,source_label)\n   VALUES ('isin','US0378331005','issuer:apple','Apple Inc.','Technology','US','Synthetic Demo classification');"
        )
        let asOf = today - 13
        func identifier(_ type: String, _ value: String) -> DemoJSON {
            .object([("type", .string(type)), ("value", .string(value))])
        }
        let document = DemoJSON.object([
            ("contractVersion", .int(1)),
            (
                "fund",
                .object([
                    ("name", .string("iShares Core MSCI World UCITS ETF")),
                    ("identifiers", .array([identifier("proprietary", "demo:iwda")])),
                ])
            ),
            (
                "shareClass",
                .object([
                    ("name", .string("IWDA EUR")),
                    ("identifiers", .array([identifier("isin", "IE00B4L5Y983")])),
                    ("currency", .string("EUR")),
                ])
            ),
            (
                "source",
                .object([
                    ("kind", .string("user-supplied-file")),
                    ("providerName", .string("Vision Demo")),
                    ("fileName", .string("synthetic-iwda-holdings.csv")),
                    ("asOfDate", .string(fmt(asOf))),
                    ("retrievedAt", .string("\(fmt(asOf + 1))T09:00:00Z")),
                    (
                        "license",
                        .object([("status", .string("user-provided")), ("redistribution", .string("forbidden"))])
                    ),
                ])
            ),
            (
                "holdings",
                .array([
                    .object([
                        ("provenance", .object([("rowNumber", .int(2))])),
                        ("name", .string("Apple Inc.")),
                        ("identifiers", .array([identifier("isin", "US0378331005")])),
                        ("instrumentType", .string("equity")),
                        ("exposureKind", .string("direct")),
                        ("exposureStatus", .string("supported")),
                        ("weightPercent", .string("4")),
                        ("currency", .string("USD")),
                        ("countryCode", .string("US")),
                    ]),
                    .object([
                        ("provenance", .object([("rowNumber", .int(3))])),
                        ("name", .string("Cash")),
                        ("identifiers", .array([])),
                        ("instrumentType", .string("cash")),
                        ("exposureKind", .string("cash")),
                        ("exposureStatus", .string("supported")),
                        ("weightPercent", .string("2")),
                        ("currency", .string("EUR")),
                    ]),
                    .object([
                        ("provenance", .object([("rowNumber", .int(4))])),
                        ("name", .string("Nested synthetic demo fund")),
                        ("identifiers", .array([identifier("proprietary", "demo:nested-fund")])),
                        ("instrumentType", .string("fund")),
                        ("exposureKind", .string("nested-fund")),
                        ("exposureStatus", .string("unsupported")),
                        ("unsupportedReason", .string("Recursive fund look-through is outside version 1")),
                        ("weightPercent", .string("1")),
                        ("currency", .string("EUR")),
                    ]),
                ])
            ),
            (
                "coverage",
                .object([
                    ("status", .string("partial")),
                    ("reportedWeightPercent", .string("7")),
                    ("supportedWeightPercent", .string("6")),
                    ("unsupportedWeightPercent", .string("1")),
                    ("missingWeightPercent", .string("93")),
                ])
            ),
            (
                "staleness",
                .object([
                    ("evaluatedAt", .string(fmt(today))),
                    ("maximumAgeDays", .int(30)),
                    ("ageDays", .int(13)),
                    ("status", .string("current")),
                ])
            ),
        ])
        let serialized = document.text
        let digest = SHA256.hash(data: Data(serialized.utf8)).map { String(format: "%02x", $0) }.joined()
        emit(
            "INSERT INTO portfolio_fund_holdings_documents\n      (investment_id,share_class_identifier_json,document_json,source_as_of_date,source_sha256)\n     VALUES (\(iwdaId),\(jsonb(identifier("isin", "IE00B4L5Y983"))),\(jsonb(document)),'\(fmt(asOf))','\(digest)');"
        )
    }

    private func emitWatchlist() throws {
        let entries: [(String, String, String, String, Double)] = [
            ("Tesla Inc.", "TSLA", "stock", "USD", 180),
            ("Microsoft Corp.", "MSFT", "stock", "USD", 380),
            ("VanEck Semiconductor ETF", "SMH", "etf", "USD", 250),
            ("Solana", "SOL", "crypto", "EUR", 120),
        ]
        for (index, entry) in entries.enumerated() {
            emit(
                "INSERT INTO watchlist (id,name,symbol,asset_class,target_price,currency) VALUES (\(index + 1),\(q(entry.0)),\(q(entry.1)),'\(entry.2)',\(try num(entry.4, 6, "watchlist.target_price")),\(q(entry.3)));"
            )
        }
    }

    /// The Belgian tax profile: a married dual-income household in Ghent (Flanders), one
    /// child, a pre-2020 mortgage (woonbonus) and pension savings.
    private func emitTaxSettings() throws {
        guard let salary = category("INCOME:SALARY"), let bonus = category("INCOME:BONUS") else {
            throw NativeRuntimeError("DEMO_SEED_INVALID", "Synthetic Demo income categories are missing")
        }
        let taxYear = year(ymd(2025, 12, 31))
        let mortgageStartYear = year(mortgageStart)
        let incomeCategories = DemoJSON.array([.int(salary), .int(bonus)])
        let profile = DemoJSON.object([
            ("profileConfigured", .bool(true)),
            ("employmentType", .string("employee")),
            ("grossAnnualIncome", .int(58_000)),
            ("professionalExpenseMethod", .string("lump_sum")),
            ("actualProfessionalExpenses", .int(0)),
            ("communalSurchargePercent", .number(6.9)),
            ("region", .string("flanders")),
            ("dependentChildren", .int(1)),
            ("dependentChildrenUnder3", .int(0)),
            ("dependentOtherPersons", .int(0)),
            ("isDisabled", .bool(false)),
            ("isSpouseDisabled", .bool(false)),
            ("isIsolatedParent", .bool(false)),
            ("cadastralIncome", .int(1_450)),
            ("otherTaxableIncome", .int(0)),
            ("alimonyPaid", .int(0)),
            ("personalPensionContributions", .int(990)),
            ("pensionScheme", .string("1050")),
            ("pensionEligible", .bool(true)),
            ("lifeInsurancePremiums", .int(0)),
            ("mortgageInterestPaid", .int(3_300)),
            ("mortgageCapitalRepaid", .int(7_900)),
            ("mortgageStartYear", .int(mortgageStartYear)),
            ("mortgageRegion", .string("flanders")),
            ("mortgageIsPrimaryResidence", .bool(true)),
            ("charitableDonations", .int(120)),
            ("charitableDonationsEligible", .bool(true)),
            ("childcareCosts", .int(0)),
            ("employeeGroupInsuranceContributions", .int(0)),
            ("unionDues", .int(145)),
            ("medicalExpenses", .int(0)),
            ("filingStatus", .string("married_joint")),
            ("spouseProfessionalIncome", .int(22_000)),
            ("annualDividendIncome", .int(115)),
            ("annualSavingsInterest", .int(60)),
            ("taxIncomeCategoryIds", incomeCategories),
            ("taxYear", .int(taxYear)),
        ])
        emit("INSERT INTO user_settings (key,value) VALUES ('belgian_tax_profile', \(jsonb(profile)));")
        // Household v2 (ADR-200): partner A carries the figures above; partner B has an
        // employee job of 22,000 gross. The marriage predates the income year (joint).
        let household = DemoJSON.object([
            ("version", .int(2)),
            ("taxYear", .int(taxYear)),
            ("profileConfigured", .bool(true)),
            ("region", .string("flanders")),
            ("communalSurchargePercent", .number(6.9)),
            (
                "partners",
                .array([
                    .object([
                        ("id", .string("A")),
                        ("isDisabled", .bool(false)),
                        ("isIsolatedParent", .bool(false)),
                        (
                            "activities",
                            .array([
                                .object([
                                    ("id", .string("act_A_1")), ("kind", .string("employee")),
                                    ("grossIncome", .int(58_000)),
                                ])
                            ])
                        ),
                        (
                            "professionalExpenses",
                            .object([
                                (
                                    "remuneration",
                                    .object([("method", .string("lump_sum")), ("actualAmount", .int(0))])
                                )
                            ])
                        ),
                        ("unionDues", .int(145)),
                        ("otherTaxableIncome", .int(0)),
                        ("alimonyPaid", .int(0)),
                        (
                            "reductions",
                            .object([
                                ("personalPensionContributions", .int(990)),
                                ("pensionScheme", .string("1050")),
                                ("pensionEligible", .bool(true)),
                                ("lifeInsurancePremiums", .int(0)),
                                ("employeeGroupInsuranceContributions", .int(0)),
                                ("charitableDonations", .int(120)),
                                ("charitableDonationsEligible", .bool(true)),
                                ("childcareCosts", .int(0)),
                                ("medicalExpenses", .int(0)),
                            ])
                        ),
                        ("annualDividendIncome", .int(115)),
                        ("annualSavingsInterest", .int(60)),
                    ]),
                    .object([
                        ("id", .string("B")),
                        ("isDisabled", .bool(false)),
                        (
                            "activities",
                            .array([
                                .object([
                                    ("id", .string("act_B_1")), ("kind", .string("employee")),
                                    ("grossIncome", .int(22_000)),
                                ])
                            ])
                        ),
                        ("professionalExpenses", .object([])),
                        ("unionDues", .int(0)),
                        ("otherTaxableIncome", .int(0)),
                        ("alimonyPaid", .int(0)),
                        (
                            "reductions",
                            .object([
                                ("personalPensionContributions", .int(0)),
                                ("lifeInsurancePremiums", .int(0)),
                                ("charitableDonations", .int(0)),
                                ("childcareCosts", .int(0)),
                                ("medicalExpenses", .int(0)),
                            ])
                        ),
                    ]),
                ])
            ),
            (
                "relationship",
                .object([
                    (
                        "events",
                        .array([
                            .object([
                                ("id", .string("evt_marriage")), ("kind", .string("marriage")),
                                ("date", .string("\(taxYear - 11)-06-21")),
                            ])
                        ])
                    )
                ])
            ),
            (
                "dependents",
                .object([
                    ("children", .int(1)), ("childrenUnder3", .int(0)), ("otherPersons", .int(0)),
                    ("claimantPartnerId", .string("A")),
                ])
            ),
            (
                "home",
                .object([
                    ("cadastralIncome", .int(1_450)),
                    ("mortgageInterestPaid", .int(3_300)),
                    ("mortgageCapitalRepaid", .int(7_900)),
                    ("mortgageStartYear", .int(mortgageStartYear)),
                    ("mortgageRegion", .string("flanders")),
                    ("mortgageIsPrimaryResidence", .bool(true)),
                ])
            ),
            ("taxIncomeCategoryIds", incomeCategories),
        ])
        emit("INSERT INTO user_settings (key,value) VALUES ('belgian_tax_household_v2', \(jsonb(household)));")
        emit(
            "INSERT INTO user_settings (key,value) VALUES ('onboarding_complete', vision_jsonb('true')) ON CONFLICT (key) DO UPDATE SET value = excluded.value;"
        )
    }
}
