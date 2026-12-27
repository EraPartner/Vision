public import Foundation

/// A piece of text on a receipt and where it stands, as Apple's text recognition or a PDF gives it.
public struct ReceiptLine: Equatable, Sendable {
    public let text: String
    /// How far its middle is from the top, in page heights; the second page runs from 1 to 2.
    public let middle: Double
    /// In page heights.
    public let height: Double
    /// How far it starts from the left edge, in page widths.
    public let left: Double

    public init(_ text: String, middle: Double, height: Double, left: Double) {
        self.text = text
        self.middle = middle
        self.height = height
        self.left = left
    }
}

/// What a receipt or an invoice says about its transaction. Each value is `nil` where the text
/// does not say it: the form then keeps that field empty.
public struct ReceiptReading: Equatable, Sendable {
    public let amount: Decimal?
    public let currency: CurrencyCode?
    public let day: PlannedDay?
    /// The shop's name as printed, from the top of the page.
    public let merchant: String?
    /// The top of the page, where a payee Vision knows is looked for.
    let heading: [String]

    /// - Parameters:
    ///   - today: a later date is a due date or a misread, so it is not used.
    ///   - monthFirst: `03/04/2026` is 4 March.
    public init(lines: [ReceiptLine], today: PlannedDay, monthFirst: Bool) {
        let rows = Self.rows(lines).map(Row.init)
        let total = Self.total(rows)
        amount = total?.amount
        currency = total?.row.currency ?? rows.lazy.compactMap(\.currency).first
        day = Self.day(rows, today: today, monthFirst: monthFirst)
        let heading = rows.prefix(Self.headingRows)
        merchant = heading.first(where: \.isName)?.text
        self.heading = heading.map(\.text)
    }

    private static let headingRows = 12

    /// The pieces that stand beside each other form a row, read from left to right.
    static func rows(_ lines: [ReceiptLine]) -> [String] {
        var rows: [[ReceiptLine]] = []
        for line in lines.sorted(by: { $0.middle < $1.middle }) {
            // Measured against the row's last piece, so a receipt photographed at an angle still works.
            if let last = rows.last?.last, line.middle - last.middle < min(line.height, last.height) / 2 {
                rows[rows.count - 1].append(line)
            } else {
                rows.append([line])
            }
        }
        return rows.map { row in row.sorted { $0.left < $1.left }.map(\.text).joined(separator: " ") }
    }

    // MARK: Amount

    /// The amount to pay: the one beside the strongest word for it, else the largest one that is
    /// not cash handed over, change, tax or a discount.
    private static func total(_ rows: [Row]) -> (amount: Decimal, row: Row)? {
        var best: (strength: Int, amount: Decimal, row: Row)?
        for (index, row) in rows.enumerated() {
            guard let strength = row.totalStrength else { continue }
            // A large total often stands below its word.
            let below = strength > 0 ? rows.dropFirst(index + 1).first : nil
            // The tax in it may stand on the same row.
            guard let amount = row.amounts.max() ?? below?.onlyAmount, amount > 0 else { continue }
            if let best, (best.strength, best.amount) >= (strength, amount) { continue }
            best = (strength, amount, row.amounts.isEmpty ? below ?? row : row)
        }
        return best.map { ($0.amount, $0.row) }
    }

    // MARK: Date

    private static func day(_ rows: [Row], today: PlannedDay, monthFirst: Bool) -> PlannedDay? {
        let earliest = PlannedDay(year: today.year - 10, month: today.month, day: today.day)
        for row in rows where !row.has(Words.notTheDate) {
            for day in ReceiptDates.days(in: row.text, monthFirst: monthFirst)
            where day.ymd <= today.ymd && day.ymd >= earliest.ymd {
                return day
            }
        }
        return nil
    }

    // MARK: Row

    private struct Row {
        let text: String
        /// The words without accents or capitals, each between spaces, so a phrase can be found.
        let words: String
        let amounts: [Decimal]

        init(_ text: String) {
            self.text = text
            words = ReceiptReading.words(text)
            amounts = ReceiptAmounts.all(in: text)
        }

        func has(_ phrases: [String]) -> Bool { phrases.contains { words.contains(" \($0) ") } }

        /// How surely this row holds the amount to pay; `nil` when it holds another one.
        var totalStrength: Int? {
            if has(Words.notTheTotal) || has(Words.tax) && !has(Words.taxIncluded) { return nil }
            if has(Words.toPay) { return 3 }
            if has(Words.total) { return 2 }
            return has(Words.cards) ? 1 : 0
        }

        /// The amount of a row that says nothing else.
        var onlyAmount: Decimal? {
            amounts.count == 1 && words.split(separator: " ").allSatisfy { Words.currencies[String($0)] != nil }
                ? amounts[0] : nil
        }

        var currency: CurrencyCode? {
            for character in text {
                if let code = Words.symbols[character] { return CurrencyCode(rawValue: code) }
            }
            for word in words.split(separator: " ") {
                if let code = Words.currencies[String(word)] { return CurrencyCode(rawValue: code) }
            }
            return nil
        }

        /// The row could be the shop's name: mostly letters, and no word a heading starts with.
        var isName: Bool {
            let letters = text.count(where: \.isLetter)
            let marks = text.count { !$0.isWhitespace }
            return letters >= 2 && letters * 10 >= marks * 6 && amounts.isEmpty && !has(Words.notAName)
                && !text.contains("@") && !words.contains(" www ") && text.count <= 60
        }
    }

    /// Lower-case words without accents, each between spaces: `" te betalen "`.
    static func words(_ text: String) -> String {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return " " + plain.split { !$0.isLetter }.joined(separator: " ") + " "
    }

    /// The words of receipts in English, Dutch, French, German and Finnish.
    private enum Words {
        static let toPay = [
            "te betalen", "amount due", "balance due", "total due", "to pay", "a payer", "net a payer", "zu zahlen",
            "zahlbetrag", "maksettava", "maksettavaa", "amount paid", "betaald bedrag", "montant paye",
        ]
        static let total = [
            "totaal", "eindtotaal", "totaalbedrag", "bedrag", "total", "totale", "montant", "summe", "gesamt",
            "gesamtbetrag", "betrag", "yhteensa", "loppusumma", "amount",
        ]
        static let cards = [
            "bancontact", "maestro", "mastercard", "visa", "amex", "debit", "kaart", "carte", "card", "karte",
            "kortti", "payconiq", "apple pay",
        ]
        static let notTheTotal = [
            "subtotaal", "subtotal", "sub totaal", "sub total", "sous total", "zwischensumme", "valisumma",
            "tussentotaal", "korting", "kortingen", "remise", "reduction", "discount", "rabatt", "alennus", "voordeel",
            "besparing", "bespaard", "savings", "saved", "economie", "punten", "points", "punkte", "pisteet",
            "contant", "cash", "especes", "bar", "gegeven", "ontvangen", "received", "tendered", "recu", "gegeben",
            "kateinen", "wisselgeld", "terug", "change", "rendu", "ruckgeld", "vaihtoraha", "saldo", "tip", "fooi",
        ]
        static let tax = [
            "btw", "tva", "vat", "mwst", "ust", "alv", "tax", "excl", "exclusief", "hors", "ht", "netto", "htva",
        ]
        static let taxIncluded = ["incl", "inclusief", "included", "including", "ttc", "tvac", "comprise", "inkl", "sis"]
        static let notTheDate = [
            "vervaldatum", "vervaldag", "verval", "due", "echeance", "fallig", "erapaiva", "geldig", "valid",
            "valable", "expires", "expiry", "exp", "tht", "retour", "return", "returns",
        ]
        static let notAName = [
            "kassabon", "kassaticket", "ticket", "receipt", "bon", "factuur", "invoice", "facture", "rechnung",
            "lasku", "kuitti", "beleg", "welkom", "welcome", "bienvenue", "willkommen", "tervetuloa", "datum", "date",
            "tel", "telefoon", "telephone", "phone", "btw", "tva", "vat", "kopie", "copy", "klant", "customer", "client",
            "bedankt", "merci", "thank", "http", "https",
        ]
        static let symbols: [Character: String] = ["€": "EUR", "£": "GBP", "$": "USD"]
        static let currencies = [
            "eur": "EUR", "euro": "EUR", "euros": "EUR", "gbp": "GBP", "usd": "USD", "chf": "CHF", "sek": "SEK",
            "nok": "NOK", "dkk": "DKK", "pln": "PLN", "czk": "CZK", "cad": "CAD", "aud": "AUD",
        ]
    }
}

/// The amounts with two decimals in a text, whatever separators it uses.
enum ReceiptAmounts {
    private static let percent: Set<Character> = ["%", "‰"]
    private static let decimalMarks: Set<Character> = [".", ","]
    /// Marks of a date, a time or a reference.
    private static let otherMarks: Set<Character> = ["/", "-", ":"]
    private static let groupMarks: Set<Character> = ["'", "’"]

    static func all(in text: String) -> [Decimal] {
        let characters = Array(text)
        var amounts: [Decimal] = []
        var index = 0
        while index < characters.count {
            guard characters[index].isASCIIDigit else {
                index += 1
                continue
            }
            let start = index
            while index < characters.count, continues(characters, at: index) { index += 1 }
            // A percentage is a tax rate.
            let isRate = characters[index...].first { !$0.isWhitespace }.map(percent.contains) ?? false
            if !isRate, let amount = amount(characters[start..<index]) { amounts.append(amount) }
        }
        return amounts
    }

    /// The number goes on: a digit, a separator before a digit, or a space before a group of
    /// three digits (`1 234,56`).
    private static func continues(_ text: [Character], at index: Int) -> Bool {
        if text[index].isASCIIDigit { return true }
        let rest = text[(index + 1)...]
        if decimalMarks.union(otherMarks).union(groupMarks).contains(text[index]) {
            return rest.first?.isASCIIDigit == true
        }
        guard text[index].isWhitespace, rest.prefix(3).count(where: \.isASCIIDigit) == 3 else { return false }
        let after = rest.dropFirst(3)
        guard let next = after.first else { return false }
        return decimalMarks.contains(next) || next.isWhitespace && after.dropFirst().first?.isASCIIDigit == true
    }

    private static func amount(_ token: ArraySlice<Character>) -> Decimal? {
        guard token.count > 3, let point = token.dropLast(2).last, decimalMarks.contains(point),
            token.suffix(2).allSatisfy(\.isASCIIDigit)
        else { return nil }
        let whole = token.dropLast(3)
        let marks = Set(whole.filter { !$0.isASCIIDigit }.map { $0.isWhitespace ? " " : $0 })
        let groups = whole.split { !$0.isASCIIDigit }
        guard marks.count <= 1, !marks.contains(point), marks.isDisjoint(with: otherMarks),
            let first = groups.first, groups.count == 1 ? first.count <= 7 : first.count <= 3,
            groups.dropFirst().allSatisfy({ $0.count == 3 })
        else { return nil }
        return Decimal(string: String(groups.joined()) + "." + String(token.suffix(2)), locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// The dates in a text, written with figures or with the month's name.
enum ReceiptDates {
    private static let marks: Set<String> = ["/", "-", "."]

    static func days(in text: String, monthFirst: Bool) -> [PlannedDay] {
        let parts = parts(text)
        return parts.indices.compactMap { index in
            guard index + 2 < parts.count else { return nil }
            return day(parts[index], parts[index + 1], parts[index + 2], monthFirst: monthFirst)
        }
    }

    private struct Part {
        var text: String
        let isNumber: Bool
        /// What stands between the part before it and this one.
        let gap: String
    }

    /// The numbers and words of a text.
    private static func parts(_ text: String) -> [Part] {
        var parts: [Part] = []
        var gap = ""
        for character in text {
            guard character.isASCIIDigit || character.isLetter else {
                gap.append(character)
                continue
            }
            let isNumber = character.isASCIIDigit
            if gap.isEmpty, let last = parts.last, last.isNumber == isNumber {
                parts[parts.count - 1].text.append(character)
            } else {
                parts.append(Part(text: String(character), isNumber: isNumber, gap: gap))
                gap = ""
            }
        }
        return parts
    }

    private static func day(_ first: Part, _ second: Part, _ third: Part, monthFirst: Bool) -> PlannedDay? {
        switch (first.isNumber, second.isNumber, third.isNumber) {
        case (true, true, true):
            // 24/12/2026, 24-12-26, 24.12.2026 or 2026-12-24: the same mark twice.
            guard second.gap == third.gap, marks.contains(second.gap) else { return nil }
            if first.text.count == 4 { return valid(first.text, month: second.text, third.text) }
            let dayFirst = valid(third.text, month: second.text, first.text)
            let american = valid(third.text, month: first.text, second.text)
            return monthFirst ? american ?? dayFirst : dayFirst ?? american
        case (true, false, true):
            // 24 december 2026, 24-dec-26
            guard second.gap.count <= 2, third.gap.count <= 2, let month = month(second.text),
                // "2 Mars 24" is two chocolate bars.
                third.text.count == 4 || third.gap.contains(where: { !$0.isWhitespace })
            else { return nil }
            return valid(third.text, month: String(month), first.text)
        case (false, true, true):
            // December 24, 2026
            guard third.gap.contains(","), let month = month(first.text) else { return nil }
            return valid(third.text, month: String(month), second.text)
        default:  // lint:allow switch-default the other orders of three parts are no date
            return nil
        }
    }

    private static func valid(_ year: String, month: String, _ day: String) -> PlannedDay? {
        guard year.count == 4 || year.count == 2, month.count <= 2, day.count <= 2, let years = Int(year),
            let month = Int(month), let day = Int(day)
        else { return nil }
        // `CalendarDay` knows how long each month is.
        return CalendarDay(year: years < 100 ? 2000 + years : years, month: month, day: day).map(PlannedDay.init)
    }

    /// The month a name or its first letters stand for.
    private static func month(_ name: String) -> Int? {
        let plain = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        guard plain.count >= 3 else { return nil }
        return months.firstIndex { names in names.contains { $0.hasPrefix(plain) } }.map { $0 + 1 }
    }

    /// English, Dutch, French, German and Finnish.
    private static let months = [
        ["january", "januari", "janvier", "januar", "tammikuuta"],
        ["february", "februari", "fevrier", "februar", "helmikuuta"],
        ["march", "maart", "mrt", "mars", "marz", "maaliskuuta"],
        ["april", "avril", "huhtikuuta"],
        ["may", "mei", "mai", "toukokuuta"],
        ["june", "juni", "juin", "kesakuuta"],
        ["july", "juli", "juillet", "heinakuuta"],
        ["august", "augustus", "aout", "elokuuta"],
        ["september", "septembre", "sept", "syyskuuta"],
        ["october", "oktober", "octobre", "lokakuuta"],
        ["november", "novembre", "marraskuuta"],
        ["december", "decembre", "dezember", "joulukuuta"],
    ]
}

extension Character {
    fileprivate var isASCIIDigit: Bool { isASCII && isNumber }
}
