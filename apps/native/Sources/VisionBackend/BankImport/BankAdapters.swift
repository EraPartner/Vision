import Foundation
import VisionNativeCore

/// The settings of a custom statement parser (`CustomTransactionParserConfig` of
/// `importPipeline/adapters/generic.ts`).
struct CustomBankParserConfig: Equatable, Sendable {
    struct Columns: Equatable, Sendable {
        var date: String
        var recipient: String
        var amount: String
        var memo: String?
        var currency: String?
        var balance: String?
        var sourceReference: String?

        /// The same columns under the names the file writes, spaces around them included.
        func found(in names: [String?]) -> Columns {
            func written(_ name: String) -> String {
                let all = names.compactMap(\.self)
                if all.contains(where: { BankImportText.same($0, name) }) { return name }
                let wanted = BankImportText.trim(name)
                return all.first { BankImportText.same(BankImportText.trim($0), wanted) } ?? name
            }
            return Columns(
                date: written(date), recipient: written(recipient), amount: written(amount), memo: memo.map(written),
                currency: currency.map(written), balance: balance.map(written),
                sourceReference: sourceReference.map(written))
        }
    }

    var bankName: String?
    var accountType: String?
    var dateFormat: String?
    var separator: String?
    /// Leading lines to drop before the header.
    var skipRows = 0
    var encoding: String?
    /// The stored `number_format` value, checked when the file is read.
    var numberFormat: WireValue?
    var columns: Columns
}

/// The bank statement adapters (`importPipeline/adapters`): each reads the bytes of one
/// bank's CSV export into `ParsedBankTransactions`. Rows an adapter cannot read are counted
/// in `skipped`, never guessed at.
enum BankAdapters {
    /// The built-in adapters, in registry order, which is the order detection tries them in.
    enum Bank: String, CaseIterable, Sendable {
        case belfius, revolut, ing, bnp, kbc, vision, sabb, wise

        var displayName: String {
            switch self {
            case .belfius: "Belfius"
            case .revolut: "Revolut"
            case .ing: "ING"
            case .bnp: "BNP Paribas Fortis"
            case .kbc: "KBC"
            case .vision: "Vision"
            case .sabb: "SABB"
            case .wise: "Wise"
            }
        }

        /// Whether imported accounts keep one cash partition per currency.
        var multiCurrencyCash: Bool { self == .revolut }
    }

    private typealias Text = BankImportText

    // MARK: Registry

    /// `getAdapter(name)`: by internal name, whatever its case and spacing. `generic` is not a
    /// `Bank`; it is `parse(custom:)`.
    static func bank(named name: String?) -> Bank? {
        guard let name, !name.isEmpty else { return nil }
        var key = String.UnicodeScalarView()
        var inRun = false
        for scalar in UnicodeCase.lowercased(name).unicodeScalars {
            if TextWhitespace.contains(scalar) {
                if !inRun { key.append("_") }
                inRun = true
            } else {
                inRun = false
                key.append(scalar)
            }
        }
        return Bank(rawValue: String(key))
    }

    /// `detectBank(sample)`: the first adapter whose signature the head of a file carries.
    static func detect(_ sample: String?) -> Bank? { Bank.allCases.first { matches($0, sample) } }

    /// `detectBankImportFormats(sample)`.
    static func detectAll(_ sample: String?) -> [Bank] { Bank.allCases.filter { matches($0, sample) } }

    /// `matchesBankImportFormat(format, sample)`.
    static func matches(_ bank: Bank, _ sample: String?) -> Bool {
        guard let sample, !sample.isEmpty else { return false }
        let text = Text.withoutByteOrderMark(sample)
        func lines(_ limit: Int) -> [String] { Array(Text.lines(keepingByteOrderMark: text).prefix(limit)) }
        let firstLine = Text.split(text, "\n").first ?? ""
        let lower = UnicodeCase.lowercased(firstLine)
        switch bank {
        case .belfius:
            let head = lines(15)
            // A KBC or ING row opens with a Belgian account number too, so the rows alone name
            // Belfius only without their header (Astra report 12 #1). Swift only.
            return head.contains { Text.contains($0, "Laatste saldo;") }
                || !matches(.kbc, sample) && head.contains { line in
                    let start = Text.units(Text.trim(line))
                    return start.count >= 4 && start[0] == 0x42 && start[1] == 0x45 && Text.isDigit(start[2])
                        && Text.isDigit(start[3]) && Text.split(line, ";").count >= 12
                }
        case .revolut:
            return Text.hasPrefix(lower, "type,") && Text.contains(lower, "completed date") && Text.contains(lower, "state")
        case .ing:
            return lines(3).contains { Text.contains($0, "Omzetnummer") && Text.contains($0, "Detail van de omzet") }
        case .bnp:
            return lines(3).contains {
                Text.contains($0, "Volgnummer") && Text.contains($0, "Uitvoeringsdatum")
                    && Text.contains($0, "Valuta rekening")
            }
        case .kbc:
            let head = lines(5)
            return head.contains { Text.hasPrefix($0, "Rekeningnummer") }
                || head.contains { Text.contains($0, "Vrije Mededeling") }
        case .vision:
            let columns = Text.split(UnicodeCase.lowercased(Text.trim(firstLine)), ",").map(Text.trim)
            let wanted = ["date", "bank account", "recipient", "memo", "amount", "currency"]
            return columns.count >= wanted.count && zip(columns, wanted).allSatisfy { Text.same($0, $1) }
        case .sabb:
            return Text.contains(lower, "transaction date") && Text.contains(lower, "amount(sar)")
        case .wise:
            return Text.contains(lower, "direction") && Text.contains(lower, "target amount")
                && Text.contains(lower, "source amount")
        }
    }

    /// One built-in adapter over the bytes of a statement, with its output held to the row
    /// contract.
    static func parse(_ bank: Bank, _ bytes: [UInt8]) throws -> ParsedBankTransactions {
        let parsed: ParsedBankTransactions
        switch bank {
        case .belfius: parsed = try belfius(bytes)
        case .revolut: parsed = try revolut(bytes)
        case .ing: parsed = try ing(bytes)
        case .bnp: parsed = try bnp(bytes)
        case .kbc: parsed = try kbc(bytes)
        case .vision: parsed = try vision(bytes)
        case .sabb: parsed = try sabb(bytes)
        case .wise: parsed = try wise(bytes)
        }
        return try checked(parsed, adapter: bank.rawValue)
    }

    /// The generic adapter: a statement read with the user's own column mapping.
    static func parse(custom config: CustomBankParserConfig, _ bytes: [UInt8]) throws -> ParsedBankTransactions {
        try checked(try generic(bytes, config), adapter: "generic")
    }

    /// `parsedBankTransactionsSchema`: a row breaking it is an adapter bug, and fails the import.
    private static func checked(_ parsed: ParsedBankTransactions, adapter: String) throws -> ParsedBankTransactions {
        func digits(_ text: String) -> Bool {
            let all = Text.units(text)
            return (1...18).contains(all.count) && all.allSatisfy(Text.isDigit)
        }
        for row in parsed.rows {
            let currencyFits = row.currency.map { Text.isoCurrency($0) != nil && Text.same(Text.isoCurrency($0) ?? "", $0) } ?? true
            let sequenceFits = (row.bankSequence ?? nil).map(digits) ?? true
            let sourceFits = (row.sourceReference ?? nil).map { !$0.isEmpty } ?? true
            guard !row.bankAccount.isEmpty, row.amount.isFinite, row.balance?.isFinite ?? true, currencyFits, sequenceFits,
                sourceFits
            else { throw StatementImportError.contract(adapter: adapter) }
        }
        return parsed
    }

    // MARK: Shared pieces

    private static let semicolonOptions: CSVParse.Options = {
        var options = CSVParse.Options()
        options.delimiter = ";"
        options.skipEmptyLines = true
        options.relaxColumnCount = true
        options.relaxQuotes = true
        options.skipRecordsWithError = true
        return options
    }()

    private static let namedColumnOptions: CSVParse.Options = {
        var options = CSVParse.Options()
        options.columns = .firstRecord
        options.skipEmptyLines = true
        options.relaxColumnCount = true
        options.trim = true
        return options
    }()

    /// `parts[index] ? parts[index].trim() : ""`.
    private static func cell(_ parts: [String], _ index: Int) -> String {
        index < parts.count ? Text.trim(parts[index]) : ""
    }

    /// `(row[name] || "").trim()`.
    private static func field(_ row: CSVParse.Record, _ name: String) -> String { Text.trim(row[name] ?? "") }

    private static func orNil(_ text: String) -> String? { text.isEmpty ? nil : text }

    /// A case-insensitive search for any of `stems`, as a JavaScript `/a|b/i` does it: only the
    /// ASCII letters fold.
    private static func mentions(_ text: String, anyOf stems: [String]) -> Bool {
        let folded = Text.text(Text.units(text).map { $0 >= 0x41 && $0 <= 0x5A ? $0 + 0x20 : $0 })
        return stems.contains { Text.contains(folded, $0) }
    }

    private static func upper(_ text: String) -> String { UnicodeCase.uppercased(text) }

    /// The refusal of a file in which the bank's own column names are missing: another bank's file,
    /// or an export in another language. Without it such a file passed as an import of nothing
    /// (A03-16). A file with the column names and no rows is an empty statement. Swift only.
    private static func unrecognised(_ bank: Bank, dutch: Bool = false) -> StatementImportError {
        let missing = "\(bank.displayName) export: the row with its column names was not found. Check the chosen bank."
        return .validation(
            dutch
                ? "This is not a Dutch \(missing) For an export in another language, export it again in Dutch"
                    + " or use a custom CSV setup."
                : "This is not a \(missing)")
    }

    // MARK: Row order

    /// Which way the rows of one account and currency run: above zero oldest first, below zero
    /// newest first, zero when nothing tells. The balances decide, because each one is the balance
    /// before it plus the row's own amount; then the days.
    private static func direction(_ rows: [ParsedBankTransaction]) throws -> (sign: Int, eitherWay: Bool) {
        func follows(_ balance: Double, _ amount: Double, _ before: Double) throws -> Bool {
            guard balance.isFinite, amount.isFinite, before.isFinite else { return false }
            return try PrecisionDecimal(before).plus(try PrecisionDecimal(amount)).eq(try PrecisionDecimal(balance))
        }
        var chain = 0
        var days = 0
        var eitherWay = rows.count > 1
        for (upper, lower) in zip(rows, rows.dropFirst()) {
            days += (lower.day - upper.day).signum()
            guard let first = upper.balance, let second = lower.balance else {
                eitherWay = false
                continue
            }
            let down = try follows(second, lower.amount, first)
            let up = try follows(first, upper.amount, second)
            if !(down && up) { eitherWay = false }
            chain += (down ? 1 : 0) - (up ? 1 : 0)
        }
        return (chain != 0 ? chain.signum() : days.signum(), eitherWay)
    }

    /// The rows oldest first, for the banks that write a balance on each row. The ledger puts the
    /// rows of one day in the order they were booked in, so a newest-first file ended each day on
    /// the balance after its first transaction. Equal rows are also counted in this order: the one
    /// a later file adds is then the newest of them, with the newest balance.
    ///
    /// Each account and currency has its own balance and its own direction. One whose rows do not
    /// tell follows the rest of the file, then `newestFirst` (how the bank writes its files) when
    /// its balances fit both ways, and else keeps the file's order. `times` orders the rows
    /// further where the bank writes more than a day. Swift only.
    private static func oldestFirst(
        _ rows: [ParsedBankTransaction], times: [String]? = nil, newestFirst: Bool = false
    ) throws -> [ParsedBankTransaction] {
        struct Partition: Hashable {
            let account: String
            let currency: String?
        }
        var places: [Partition: [Int]] = [:]
        for (index, row) in rows.enumerated() where row.bankSequence == nil {
            places[Partition(account: row.bankAccount, currency: row.currency), default: []].append(index)
        }
        let partitions = places.values.filter { places in places.contains { rows[$0].balance != nil } }
        let directions = try partitions.map { places in try direction(places.map { rows[$0] }) }
        let file = directions.reduce(0) { $0 + $1.sign }
        var ordered = rows
        for (places, own) in zip(partitions, directions) {
            let sign = own.sign != 0 ? own.sign : file != 0 ? file : newestFirst && own.eitherWay ? -1 : 1
            var order = sign < 0 ? Array(places.reversed()) : places
            if let times {
                order = order.enumerated()
                    .sorted { a, b in (times[a.element], a.offset) < (times[b.element], b.offset) }
                    .map(\.element)
            }
            for (place, source) in zip(places, order) { ordered[place] = rows[source] }
        }
        return ordered
    }

    // MARK: Belfius

    private struct Sequenced {
        var row: ParsedBankTransaction
        let statement: Double
        let transaction: Double
    }

    private static func belfiusLastBalance(_ line: String) -> Double? {
        guard Text.contains(line, "Laatste saldo;") else { return nil }
        let parts = Text.split(line, ";")
        guard parts.count >= 2 else { return nil }
        let value = Text.commaDecimal(Text.trim(Text.replacingFirst(parts[1], " EUR", "")))
        return value.isNaN ? nil : value
    }

    private static func belfiusRow(_ record: CSVParse.Record) -> Sequenced? {
        let parts = record.cells
        guard parts.count >= 12 else { return nil }
        let statementNumber = cell(parts, 2)
        let transactionNumber = cell(parts, 3)
        let recipientAccount = cell(parts, 4)
        let recipientName = cell(parts, 5)
        let description = cell(parts, 8)
        guard let day = Text.dayMonthYear(cell(parts, 1)) else { return nil }
        let amount = Text.commaDecimal(cell(parts, 10))
        if amount.isNaN { return nil }
        let address = [cell(parts, 6), cell(parts, 7)].filter { !$0.isEmpty }
        var comment: [String] = []
        if !statementNumber.isEmpty { comment.append("Statement: \(statementNumber)") }
        if !transactionNumber.isEmpty { comment.append("Transaction: \(transactionNumber)") }
        if !cell(parts, 12).isEmpty { comment.append("BIC: \(cell(parts, 12))") }
        if !cell(parts, 13).isEmpty { comment.append("Country: \(cell(parts, 13))") }
        if !cell(parts, 14).isEmpty { comment.append(cell(parts, 14)) }
        func counter(_ text: String) -> Int64? {
            let all = Text.units(text)
            return (1...9).contains(all.count) && all.allSatisfy(Text.isDigit) ? Int64(text) : nil
        }
        var sequence: String?
        if let statement = counter(statementNumber), let transaction = counter(transactionNumber) {
            sequence = String(statement * 1_000_000_000 + transaction)
        }
        let account = Text.canonicalIBAN(cell(parts, 0))
        let row = ParsedBankTransaction(
            day: day, bankAccount: account.isEmpty ? "BELFIUS" : account,
            recipient: Text.uppercase(Text.cleanRecipient(recipientName.isEmpty ? description : recipientName)),
            memo: description.isEmpty ? "" : Text.uppercase(description), amount: amount,
            currency: Text.isoCurrency(parts[11]), balance: nil, recipientAccount: orNil(recipientAccount),
            recipientAddress: address.isEmpty ? nil : address.joined(separator: ", "),
            recipientBankName: recipientAccount.isEmpty ? nil : "BELFIUS", comment: Text.comment(comment),
            rawData: Text.rawData(record), sourceReference: .some(nil), bankSequence: .some(sequence))
        return Sequenced(
            row: row, statement: Text.parseInt(statementNumber), transaction: Text.parseInt(transactionNumber))
    }

    /// The numbering round of each row: Belfius restarts its statement numbers every year, so 1 of
    /// 2026 comes after 99 of 2025 (Astra report 12 #4). Numbers that carry on over the new year
    /// stay in one round. Swift only.
    private static func statementRounds(_ rows: [Sequenced]) -> [Int] {
        let dates = rows.map { SQLTimestamps.civilOfWall(Int64($0.row.day) * 86_400_000) }
        let byYear = Dictionary(grouping: rows.indices) { dates[$0].year }
        let years = byYear.sorted { $0.key < $1.key }.map(\.value)
        var rounds = Array(repeating: 0, count: rows.count)
        var round = 0
        for (older, newer) in zip(years, years.dropFirst()) {
            let highest = older.map { rows[$0].statement }.max() ?? 0
            let lowest = newer.map { rows[$0].statement }.min() ?? 0
            guard lowest < highest else {
                for index in newer { rounds[index] = round }
                continue
            }
            round += 1
            for index in newer { rounds[index] = round }
            // A statement can straddle the new year: the last one of the old round holds the first
            // days of January, or the first one of the new round the last days of December.
            for index in newer where dates[index].month == 1 && rows[index].statement == highest {
                if newer.contains(where: { rows[$0].statement < highest && rows[$0].row.day >= rows[index].row.day }) {
                    rounds[index] = round - 1
                }
            }
            for index in older where dates[index].month == 12 && rows[index].statement == lowest {
                if older.contains(where: { rows[$0].statement > lowest && rows[$0].row.day <= rows[index].row.day }) {
                    rounds[index] = round
                }
            }
        }
        return rounds
    }

    /// The places of the rows, newest first.
    private static func newestFirst(_ rows: [Sequenced]) -> [Int] {
        var order = Array(rows.indices)
        if rows.allSatisfy({ $0.statement.isFinite && $0.transaction.isFinite }) {
            let rounds = statementRounds(rows)
            order.sort { a, b in
                if rounds[a] != rounds[b] { return rounds[a] > rounds[b] }
                if rows[a].statement != rows[b].statement { return rows[a].statement > rows[b].statement }
                if rows[a].transaction != rows[b].transaction { return rows[a].transaction > rows[b].transaction }
                return a < b
            }
        } else if let first = rows.first, let last = rows.last, first.row.day < last.row.day {
            order.reverse()
        }
        return order
    }

    /// The statement's closing balance walked back over the rows, newest first.
    private static func applyRunningBalances(_ rows: inout [Sequenced], order: [Int], lastBalance: Double?) throws {
        guard let lastBalance, !rows.isEmpty else { return }
        // A balance or amount that is not finite breaks the row contract whatever is stamped.
        guard lastBalance.isFinite, rows.allSatisfy({ $0.row.amount.isFinite }) else {
            throw StatementImportError.contract(adapter: Bank.belfius.rawValue)
        }
        var balance = try PrecisionDecimal(lastBalance)
        for index in order {
            rows[index].row.balance = DecimalMoney.roundMoney(balance)
            balance = balance.minus(try PrecisionDecimal(rows[index].row.amount))
        }
    }

    /// The row with the Dutch column names.
    private static func isBelfiusHeader(_ line: String) -> Bool {
        let names = Text.split(line, ";").prefix(2).map { Text.trim($0.filter { $0 != "\"" }) }
        return names == ["Rekening", "Boekingsdatum"]
    }

    /// A row that opens with a Belgian account number and has the columns of a transaction.
    private static func isBelfiusRow(_ line: String) -> Bool {
        let start = Text.units(Text.canonicalIBAN(String(line.drop { $0 == "\"" }.prefix(8))))  // lint:allow string-literal-compare a quote mark in the line, not a kind
        return start.count >= 4 && start[0] == 0x42 && start[1] == 0x45 && Text.isDigit(start[2])
            && Text.isDigit(start[3]) && Text.split(line, ";").count >= 12
    }

    /// The export's own filters, by name, as its first lines write them: a name and its value on
    /// one line, or all names on one line and the values below them.
    private static func belfiusFilters(_ preamble: [String]) -> [String: String] {
        let names = [
            "Boekingsdatum vanaf", "Boekingsdatum tot en met", "Bedrag vanaf", "Bedrag tot en met",
            "Rekeninguittrekselnummer vanaf", "Rekeninguittrekselnummer tot en met", "Mededeling",
            "Naam tegenpartij bevat", "Rekening tegenpartij",
        ]
        var filters: [String: String] = [:]
        var columns: [String] = []
        for line in preamble.prefix(while: { !Text.contains($0, "Laatste saldo;") }) {
            let cells = Text.split(line, ";").map { Text.trim($0.filter { $0 != "\"" }) }
            if cells.filter(names.contains).count > 1 {
                columns = cells
            } else if let name = cells.first, names.contains(name) {
                if cells.count > 1, !cells[1].isEmpty { filters[name] = cells[1] }
            } else {
                for (name, value) in zip(columns, cells) where names.contains(name) && !value.isEmpty {
                    filters[name] = value
                }
            }
        }
        return filters
    }

    /// Whether the rows run without a gap up to the statement's balance, which is the one of the
    /// moment of the export. An end date before that moment, or a filter on amount, text or
    /// counterparty, leaves movements out, and the walk back would give every row a wrong balance
    /// (A03-3); such rows are booked without one.
    private static func rowsReachBalance(_ preamble: [String]) -> Bool {
        var filters = belfiusFilters(preamble)
        filters["Boekingsdatum vanaf"] = nil
        let end = filters.removeValue(forKey: "Boekingsdatum tot en met")
        guard filters.isEmpty else { return false }
        guard let end else { return true }
        let moment = preamble.first { Text.contains($0, "Datum/uur van het laatste saldo;") }
        guard let last = Text.dayMonthYear(end), let moment, Text.split(moment, ";").count > 1,
            let balanceDay = Text.dayMonthYear(Text.splitOnSpaces(Text.trim(Text.split(moment, ";")[1]))[0])
        else { return false }
        return last >= balanceDay
    }

    private static func belfius(_ bytes: [UInt8]) throws -> ParsedBankTransactions {
        let content = Text.decode(bytes)
        let lines = Text.lines(content)
        // 13 lines come before the first transaction, unless the file was saved again without them.
        let head = lines.prefix(13)
        let header = lines.firstIndex(where: isBelfiusHeader)
        let start = header.map { $0 + 1 } ?? head.firstIndex(where: isBelfiusRow) ?? 13
        var options = semicolonOptions
        options.fromLine = start + 1
        let output = try Text.records(content, options)
        if header == nil, output.records.isEmpty, output.skipped == 0, lines.contains(where: { !Text.trim($0).isEmpty }) {
            throw unrecognised(.belfius, dutch: true)
        }
        var rows: [Sequenced] = []
        var skipped = output.skipped
        for record in output.records {
            if let row = belfiusRow(record) { rows.append(row) } else { skipped += 1 }
        }
        let order = newestFirst(rows)
        let preamble = Array(lines.prefix(start))
        if rowsReachBalance(preamble) {
            try applyRunningBalances(
                &rows, order: order, lastBalance: preamble.lazy.compactMap { belfiusLastBalance(Text.trim($0)) }.first)
        }
        // Oldest first, as `oldestFirst` does for the other banks: the bank's own numbers tell here.
        return ParsedBankTransactions(rows: order.reversed().map { rows[$0].row }, skipped: skipped)
    }

    // MARK: BNP Paribas Fortis

    private static let bnpNotExecuted = ["geweiger", "geannuleer", "annulering", "refus", "annul", "reject", "cancel"]

    private static func bnpNotExecuted(_ parts: [String]) -> Bool {
        !cell(parts, 12).isEmpty || mentions(cell(parts, 11), anyOf: bnpNotExecuted)
    }

    private static func bnpRow(_ record: CSVParse.Record) -> ParsedBankTransaction? {
        let parts = record.cells
        guard parts.count >= 9, !bnpNotExecuted(parts) else { return nil }
        let sequenceNumber = cell(parts, 0)
        let transactionType = cell(parts, 6)
        let counterpartyAccount = cell(parts, 7)
        let counterpartyName = cell(parts, 8)
        let message = cell(parts, 9)
        let details = cell(parts, 10)
        let status = cell(parts, 11)
        guard let day = Text.dayMonthYear(cell(parts, 1)) else { return nil }
        let amount = Text.amount(cell(parts, 3))
        if amount.isNaN { return nil }
        let typeOrDetails = transactionType.isEmpty ? details : transactionType
        var comment: [String] = []
        if !sequenceNumber.isEmpty { comment.append("Sequence: \(sequenceNumber)") }
        if !message.isEmpty { comment.append("Message: \(message)") }
        if !details.isEmpty, !Text.same(details, transactionType) { comment.append("Details: \(details)") }
        if !status.isEmpty { comment.append("Status: \(status)") }
        let account = Text.canonicalIBAN(cell(parts, 5))
        return ParsedBankTransaction(
            day: day, bankAccount: account.isEmpty ? "BNP" : account,
            recipient: Text.uppercase(Text.cleanRecipient(counterpartyName.isEmpty ? typeOrDetails : counterpartyName)),
            memo: Text.uppercase(typeOrDetails), amount: amount, currency: Text.isoCurrency(parts[4]), balance: nil,
            recipientAccount: orNil(counterpartyAccount), recipientAddress: nil,
            recipientBankName: counterpartyAccount.isEmpty ? nil : "BNP Paribas Fortis", comment: Text.comment(comment),
            rawData: Text.rawData(record), sourceReference: .some(nil))
    }

    private static func bnp(_ bytes: [UInt8]) throws -> ParsedBankTransactions {
        let output = try Text.records(Text.decode(bytes), semicolonOptions)
        var parsed = ParsedBankTransactions(skipped: output.skipped, excluded: 0)
        var headerSeen = false
        for record in output.records {
            let line = Text.trim(Text.rawData(record))
            if Text.contains(line, "Volgnummer"), Text.contains(line, "Uitvoeringsdatum") {
                headerSeen = true
                continue
            }
            if !headerSeen { continue }
            if record.cells.count >= 9, bnpNotExecuted(record.cells) {
                parsed.skipped = (parsed.skipped ?? 0) + 1
                parsed.excluded = (parsed.excluded ?? 0) + 1
            } else if let row = bnpRow(record) {
                parsed.rows.append(row)
            } else {
                parsed.skipped = (parsed.skipped ?? 0) + 1
            }
        }
        if !headerSeen, !output.records.isEmpty { throw unrecognised(.bnp, dutch: true) }
        return parsed
    }

    // MARK: ING

    private static func ingRow(_ record: CSVParse.Record) -> ParsedBankTransaction? {
        let parts = record.cells
        guard parts.count >= 9 else { return nil }
        let counterpartyAccount = cell(parts, 2)
        let transactionNumber = cell(parts, 3)
        let description = cell(parts, 8)
        let detail = cell(parts, 9)
        let message = cell(parts, 10)
        guard let day = Text.dayMonthYear(cell(parts, 4)) else { return nil }
        let amount = Text.commaDecimal(cell(parts, 6))
        if amount.isNaN { return nil }
        var comment: [String] = []
        if !transactionNumber.isEmpty { comment.append("Transaction: \(transactionNumber)") }
        if !message.isEmpty { comment.append("Message: \(message)") }
        let account = Text.canonicalIBAN(cell(parts, 0))
        return ParsedBankTransaction(
            day: day, bankAccount: account.isEmpty ? "ING" : account,
            recipient: Text.uppercase(detail.isEmpty ? description : detail), memo: Text.uppercase(description),
            amount: amount, currency: Text.isoCurrency(parts[7]), balance: nil,
            recipientAccount: orNil(counterpartyAccount), recipientAddress: nil,
            recipientBankName: counterpartyAccount.isEmpty ? nil : "ING", comment: Text.comment(comment),
            rawData: Text.rawData(record), sourceReference: .some(nil))
    }

    private static func ing(_ bytes: [UInt8]) throws -> ParsedBankTransactions {
        let output = try Text.records(Text.decode(bytes), semicolonOptions)
        var parsed = ParsedBankTransactions(skipped: output.skipped)
        var headerSeen = false
        for record in output.records {
            let line = Text.trim(Text.rawData(record))
            if Text.contains(line, "Omzetnummer"), Text.contains(line, "Boekingsdatum") {
                headerSeen = true
                continue
            }
            if !headerSeen { continue }
            if let row = ingRow(record) { parsed.rows.append(row) } else { parsed.skipped = (parsed.skipped ?? 0) + 1 }
        }
        if !headerSeen, !output.records.isEmpty { throw unrecognised(.ing, dutch: true) }
        return parsed
    }

    // MARK: KBC

    private static func kbcType(credit: String, debit: String) -> String? {
        func moves(_ text: String) -> Bool {
            guard !text.isEmpty else { return false }
            let value = Text.commaDecimal(text)
            return !value.isNaN && abs(value) > 0
        }
        if moves(credit) { return "CREDIT" }
        return moves(debit) ? "DEBIT" : nil
    }

    private static func kbcRow(_ record: CSVParse.Record) -> ParsedBankTransaction? {
        let parts = record.cells
        guard parts.count >= 15 else { return nil }
        let statementNumber = cell(parts, 4)
        let description = cell(parts, 6)
        let balanceText = cell(parts, 9)
        let counterpartyAccount = cell(parts, 12)
        let counterpartyBIC = cell(parts, 13)
        let counterpartyName = cell(parts, 14)
        guard let day = Text.dayMonthYear(cell(parts, 5)) else { return nil }
        let amount = Text.commaDecimal(cell(parts, 8))
        if amount.isNaN { return nil }
        let balance = balanceText.isEmpty ? Double.nan : Text.commaDecimal(balanceText)
        var comment: [String] = []
        if !statementNumber.isEmpty { comment.append("Statement: \(statementNumber)") }
        if let type = kbcType(credit: cell(parts, 10), debit: cell(parts, 11)) { comment.append("Type: \(type)") }
        if !counterpartyBIC.isEmpty { comment.append("BIC: \(counterpartyBIC)") }
        if !cell(parts, 16).isEmpty { comment.append("Structured: \(cell(parts, 16))") }
        if !cell(parts, 17).isEmpty { comment.append("Free: \(cell(parts, 17))") }
        let account = Text.canonicalIBAN(cell(parts, 0))
        return ParsedBankTransaction(
            day: day, bankAccount: account.isEmpty ? "KBC" : account,
            recipient: Text.uppercase(counterpartyName.isEmpty ? Text.cleanKbcRecipient(description) : counterpartyName),
            memo: description.isEmpty ? "" : Text.uppercase(description), amount: amount,
            currency: Text.isoCurrency(parts[3]), balance: balance.isNaN ? nil : balance,
            recipientAccount: orNil(counterpartyAccount), recipientAddress: orNil(cell(parts, 15)),
            recipientBankName: counterpartyAccount.isEmpty ? nil : "KBC", comment: Text.comment(comment),
            rawData: Text.rawData(record))
    }

    /// The column header or a filler line. A row that merely mentions a column name in its text is
    /// no header: it is read, or counted as skipped (Astra report 12 #2). Swift only.
    private static func isKbcHeader(_ record: CSVParse.Record) -> Bool {
        let line = Text.trim(Text.rawData(record))
        return Text.hasPrefix(line, "Rekeningnummer") || Text.hasPrefix(line, String(repeating: ",", count: 35))
            || (record.cells.contains { Text.same(Text.trim($0), "Vrije Mededeling") }
                && !Text.units(cell(record.cells, 5)).contains(where: Text.isDigit))
    }

    private static func kbc(_ bytes: [UInt8]) throws -> ParsedBankTransactions {
        let output = try Text.records(Text.decode(bytes), semicolonOptions)
        var parsed = ParsedBankTransactions(skipped: output.skipped)
        for record in output.records {
            if isKbcHeader(record) { continue }
            if let row = kbcRow(record) { parsed.rows.append(row) } else { parsed.skipped = (parsed.skipped ?? 0) + 1 }
        }
        parsed.rows = try oldestFirst(parsed.rows, newestFirst: true)
        return parsed
    }

    // MARK: Revolut

    /// The fee to four places, without the zeros past the cents: `1.5000` is `1.50`.
    private static func revolutFee(_ fee: Double) -> String {
        var all = Text.units(NumberText.toFixed(fee, 4))
        let count = all.count
        guard count >= 5, all[count - 5] == 0x2E, all[(count - 4)...].allSatisfy(Text.isDigit), all[count - 1] == 0x30
        else { return Text.text(all) }
        if all[count - 2] != 0x30 {
            all.removeLast()
        } else {
            all.removeLast(2)
        }
        return Text.text(all)
    }

    private static func revolutRow(_ record: CSVParse.Record) throws -> ParsedBankTransaction? {
        let parts = record.cells
        guard parts.count >= 10 else { return nil }
        let transactionType = cell(parts, 0)
        let product = cell(parts, 1)
        let completed = cell(parts, 3)
        let currencyCell = cell(parts, 7)
        let state = cell(parts, 8)
        let balanceText = cell(parts, 9)
        guard Text.same(upper(state), "COMPLETED"), !completed.isEmpty, let day = Text.flexibleDay(completed) else {
            return nil
        }
        let gross = Text.decimal(cell(parts, 5))
        if gross.isNaN { return nil }
        let feeValue = Text.decimal(cell(parts, 6))
        let fee = feeValue.isNaN ? 0 : feeValue
        var amount = gross
        if fee != 0 {
            // Past the finite numbers the difference is no amount at all: the row contract fails.
            guard gross.isFinite, fee.isFinite else { throw StatementImportError.contract(adapter: Bank.revolut.rawValue) }
            amount = DecimalMoney.roundMoney(try PrecisionDecimal(gross).minus(try PrecisionDecimal(fee)))
        }
        let balance = balanceText.isEmpty ? Double.nan : Text.decimal(balanceText)
        var comment: [String] = []
        if !transactionType.isEmpty { comment.append("Type: \(transactionType)") }
        if !product.isEmpty { comment.append("Product: \(product)") }
        if fee > 0 { comment.append("Fee: \(revolutFee(fee)) \(currencyCell)") }
        if !state.isEmpty { comment.append("State: \(state)") }
        let productName = upper(product)
        return ParsedBankTransaction(
            day: day, bankAccount: Text.trim("REVOLUT \(productName)"),
            recipient: Text.uppercase(Text.cleanRecipient(cell(parts, 4))),
            memo: Text.uppercase("\(transactionType) - \(product)"), amount: amount,
            currency: Text.isoCurrency(currencyCell), balance: balance.isNaN ? nil : balance, recipientAccount: nil,
            recipientAddress: nil, recipientBankName: nil, comment: Text.comment(comment), rawData: Text.rawData(record))
    }

    private static func revolut(_ bytes: [UInt8]) throws -> ParsedBankTransactions {
        var options = CSVParse.Options()
        options.skipEmptyLines = true
        options.relaxColumnCount = true
        let output = try Text.records(Text.decode(bytes), options)
        var parsed = ParsedBankTransactions(skipped: 0, excluded: 0)
        var completed: [String] = []
        for (index, record) in output.records.enumerated() {
            let parts = record.cells
            if index == 0, let first = parts.first, Text.same(Text.trim(first), "Type") { continue }
            if parts.count >= 10, !Text.same(upper(cell(parts, 8)), "COMPLETED") {
                parsed.skipped = (parsed.skipped ?? 0) + 1
                parsed.excluded = (parsed.excluded ?? 0) + 1
            } else if let row = try revolutRow(record) {
                parsed.rows.append(row)
                // `2026-02-02 11:28:17`, checked by `flexibleDay`: the text sorts by time.
                completed.append(cell(parts, 3))
            } else {
                parsed.skipped = (parsed.skipped ?? 0) + 1
            }
        }
        // Every row of another file counts as not completed, which stops no import.
        if parsed.rows.isEmpty, !output.records.isEmpty,
            !output.records.contains(where: { $0.cells.contains { Text.same(upper(Text.trim($0)), "STATE") } })
        {
            throw unrecognised(.revolut)
        }
        parsed.rows = try oldestFirst(parsed.rows, times: completed)
        return parsed
    }

    // MARK: SABB

    private static let sabbNotCompleted = ["pending", "declin", "reject", "refus", "revers", "fail", "cancel"]

    private static func isASCIILetter(_ unit: UInt16) -> Bool {
        (unit >= 0x41 && unit <= 0x5A) || (unit >= 0x61 && unit <= 0x7A)
    }

    private static func sabbRow(_ record: CSVParse.Record) -> ParsedBankTransaction? {
        let status = field(record, "Status")
        if mentions(status, anyOf: sabbNotCompleted) { return nil }
        let dateText = Text.units(field(record, "Transaction date"))
        if dateText.isEmpty { return nil }
        // `/^\d{2}\/\d{2}\/\d{4}/`.
        let dayFirst =
            dateText.count >= 10
            && (0..<10).allSatisfy { $0 == 2 || $0 == 5 ? dateText[$0] == 0x2F : Text.isDigit(dateText[$0]) }
        guard let day = dayFirst ? Text.dayMonthYear(Text.text(dateText.prefix(10))) : Text.flexibleDay(Text.text(dateText))
        else { return nil }
        let amountRaw = field(record, "Amount(SAR)")
        if amountRaw.isEmpty { return nil }
        let rawUnits = Text.units(amountRaw)
        let amount = Text.amount(Text.text(rawUnits.filter { !isASCIILetter($0) && !Text.isSpace($0) }))
        if amount.isNaN { return nil }
        let description = field(record, "Description")
        var cleaned = Text.units(description)
        if cleaned.count >= 16, cleaned.prefix(16).allSatisfy(Text.isDigit) { cleaned.removeFirst(16) }
        let recipientText = Text.trim(Text.text(cleaned))
        var comment: [String] = []
        if !status.isEmpty { comment.append("Status: \(status)") }
        if !field(record, "Posting date").isEmpty { comment.append("Posting Date: \(field(record, "Posting date"))") }
        if !field(record, "Amount(Other Currency)").isEmpty {
            comment.append("Other Currency: \(field(record, "Amount(Other Currency)"))")
        }
        // `/[A-Z]{3}/`: the first three capitals in a row.
        var currency = "SAR"
        if rawUnits.count >= 3 {
            for start in 0...(rawUnits.count - 3)
            where rawUnits[start..<(start + 3)].allSatisfy({ $0 >= 0x41 && $0 <= 0x5A }) {
                currency = Text.text(rawUnits[start..<(start + 3)])
                break
            }
        }
        return ParsedBankTransaction(
            day: day, bankAccount: "SABB",
            recipient: recipientText.isEmpty ? "UNKNOWN" : Text.uppercase(Text.cleanRecipient(recipientText)),
            memo: description.isEmpty ? "" : Text.uppercase(description), amount: amount, currency: currency, balance: nil,
            recipientAccount: nil, recipientAddress: nil, recipientBankName: nil, comment: Text.comment(comment),
            rawData: Text.rawData(record))
    }

    private static func sabb(_ bytes: [UInt8]) throws -> ParsedBankTransactions {
        let output = try Text.records(Text.decode(bytes), namedColumnOptions)
        var parsed = ParsedBankTransactions(skipped: 0, excluded: 0)
        for record in output.records {
            if mentions(field(record, "Status"), anyOf: sabbNotCompleted) {
                parsed.skipped = (parsed.skipped ?? 0) + 1
                parsed.excluded = (parsed.excluded ?? 0) + 1
            } else if let row = sabbRow(record) {
                parsed.rows.append(row)
            } else {
                parsed.skipped = (parsed.skipped ?? 0) + 1
            }
        }
        return parsed
    }

    // MARK: Vision

    private struct VisionRowIssue: Error { let reason: String }

    /// A cell by column name, whatever the case of the header: detection takes any case, and an
    /// unread `currency` column would book every amount in EUR (Astra report 12 #5). Swift only.
    private static func visionCell(_ record: CSVParse.Record, _ name: String) -> String? {
        if let exact = record[name] { return exact }
        let wanted = UnicodeCase.lowercased(name)
        return record.fields.filter { Text.same(UnicodeCase.lowercased(Text.trim($0.key)), wanted) }
            .min { $0.key < $1.key }?.value
    }

    private static func withoutApostrophes(_ text: String) -> String {
        Text.text(Text.units(text).filter { $0 != 0x27 })
    }

    private static func visionRow(_ record: CSVParse.Record) throws -> ParsedBankTransaction {
        let dateText = Text.trim(visionCell(record, "Date") ?? "")
        if dateText.isEmpty { throw VisionRowIssue(reason: "Date is required") }
        guard let day = Text.flexibleDay(dateText) else { throw VisionRowIssue(reason: "Date is invalid") }
        let amount = Text.amount(Text.trim(withoutApostrophes(visionCell(record, "Amount") ?? "")))
        if !amount.isFinite { throw VisionRowIssue(reason: "Amount is invalid") }
        let accountCell = visionCell(record, "Bank Account") ?? ""
        let recipient = Text.trim(visionCell(record, "Recipient") ?? "")
        let memoCell = visionCell(record, "Memo") ?? ""
        let balanceText = Text.trim(withoutApostrophes(visionCell(record, "Balance") ?? ""))
        let balance = balanceText.isEmpty ? Double.nan : Text.amount(balanceText)
        let category = Text.trim(visionCell(record, "Category") ?? "")
        var comment: [String] = []
        if !category.isEmpty { comment.append("Imported Category: \(category)") }
        let note = Text.trim(visionCell(record, "Comment") ?? "")
        if !note.isEmpty { comment.append(note) }
        return ParsedBankTransaction(
            day: day, bankAccount: Text.uppercase(Text.trim(accountCell.isEmpty ? "VISION" : accountCell)),
            recipient: recipient.isEmpty ? "UNKNOWN" : Text.uppercase(Text.cleanRecipient(recipient)),
            memo: memoCell.isEmpty ? "" : Text.uppercase(Text.trim(memoCell)), amount: amount,
            currency: Text.isoCurrency(visionCell(record, "Currency")) ?? "EUR", balance: balance.isNaN ? nil : balance,
            recipientAccount: nil, recipientAddress: nil, recipientBankName: nil, comment: Text.comment(comment),
            rawData: Text.rawData(record))
    }

    private static func vision(_ bytes: [UInt8]) throws -> ParsedBankTransactions {
        let output = try Text.records(Text.decode(bytes), namedColumnOptions)
        var parsed = ParsedBankTransactions(skipped: 0, issues: [])
        for (index, record) in output.records.enumerated() {
            do {
                parsed.rows.append(try visionRow(record))
            } catch let issue as VisionRowIssue {
                parsed.skipped = (parsed.skipped ?? 0) + 1
                if (parsed.issues?.count ?? 0) < 10 { parsed.issues?.append("Data row \(index + 1): \(issue.reason)") }
            }
        }
        parsed.rows = try oldestFirst(parsed.rows)
        return parsed
    }

    // MARK: Wise

    /// The side of a transfer to book: the one that left or reached this account, with its own
    /// currency. The other side stands in for a blank amount or currency only while both can be
    /// the same money; 120 USD is not 120 EUR, so such a row is not read (Astra report 12 #3).
    /// Swift only.
    private static func wiseSide(
        own: (amount: String, currency: String), other: (amount: String, currency: String)
    ) -> (amount: String, currency: String)? {
        let currencies = Set([own.currency, other.currency].filter { !$0.isEmpty })
        if own.amount.isEmpty {
            guard !other.amount.isEmpty, currencies.count <= 1 else { return nil }
            return (other.amount, currencies.first ?? "USD")
        }
        if !own.currency.isEmpty { return own }
        guard other.amount.isEmpty || other.currency.isEmpty || Text.amount(own.amount) == Text.amount(other.amount)
        else { return nil }
        return (own.amount, other.currency.isEmpty ? "USD" : other.currency)
    }

    /// Wise writes the source amount without its fee, which left the account as well. Swift only.
    private static func wiseAmountWithFee(
        _ amount: Double, _ fee: (amount: String, currency: String), booked: String
    ) throws -> Double {
        let charge = Text.amount(fee.amount)
        guard charge > 0, fee.currency.isEmpty || Text.same(upper(fee.currency), booked) else { return -abs(amount) }
        guard amount.isFinite, charge.isFinite else { throw StatementImportError.contract(adapter: Bank.wise.rawValue) }
        return try PrecisionDecimal(-abs(amount)).minus(try PrecisionDecimal(charge)).toNumber
    }

    /// What earlier versions booked for an outgoing Wise row: the amount without the fee, which the
    /// comment names. Rows booked before the fingerprints are recognised by their amount.
    static func wiseAmountBeforeFee(_ amount: String?, currency: String, comment: String?) -> String? {
        let mark = "Fee: "
        guard let amount, let part = Text.split(comment ?? "", " | ").first(where: { Text.hasPrefix($0, mark) }),
            let fee = Text.splitOnSpaces(String(part.dropFirst(mark.count))).first,
            let booked = try? PrecisionDecimal(amount), let left = try? PrecisionDecimal(fee), booked.lt(.zero)
        else { return nil }
        let feeCurrency = Text.isoCurrency(String(part.dropFirst(mark.count + fee.count)))
        guard feeCurrency.map({ Text.same($0, currency) }) ?? true else { return nil }
        return booked.plus(left).description
    }

    /// The transactions of one record: one, or both sides of a conversion between two own
    /// balances. Nil when the record cannot be read.
    private static func wiseRows(_ record: CSVParse.Record) throws -> [ParsedBankTransaction]? {
        guard Text.same(upper(field(record, "Status")), "COMPLETED") else { return nil }
        let finished = record["Finished on"] ?? ""
        let dateText = Text.trim(finished.isEmpty ? record["Created on"] ?? "" : finished)
        guard !dateText.isEmpty, let day = Text.flexibleDay(dateText) else { return nil }
        let direction = upper(field(record, "Direction"))
        let targetAmount = field(record, "Target amount (after fees)")
        let sourceAmount = field(record, "Source amount (after fees)")
        let targetCurrency = upper(field(record, "Target currency"))
        let sourceCurrency = upper(field(record, "Source currency"))
        // An outgoing transfer books the side that left this account, any other the side that
        // arrived.
        let outgoing = Text.same(direction, "OUT")
        let source = (amount: sourceAmount, currency: sourceCurrency)
        let target = (amount: targetAmount, currency: targetCurrency)
        guard let side = outgoing ? wiseSide(own: source, other: target) : wiseSide(own: target, other: source) else {
            return nil
        }
        let identifier = field(record, "ID")
        let fee = (amount: field(record, "Source fee amount"), currency: field(record, "Source fee currency"))
        var amount = Text.amount(side.amount)
        if amount.isNaN { return nil }
        guard let currency = Text.isoCurrency(side.currency) else { return nil }
        if outgoing {
            // A row without an ID is told from others by its amount, so that keeps the form the
            // ledger knows it by; Wise writes an ID on every row.
            amount = identifier.isEmpty ? -abs(amount) : try wiseAmountWithFee(amount, fee, booked: currency)
        } else if Text.same(direction, "IN") {
            amount = abs(amount)
        }
        let targetName = field(record, "Target name")
        let sourceName = field(record, "Source name")
        let incoming = Text.same(direction, "IN")
        let firstName = incoming ? sourceName : targetName
        let recipient = firstName.isEmpty ? (incoming ? targetName : sourceName) : firstName
        let memoParts = [field(record, "Reference"), field(record, "Category"), field(record, "Note")]
            .filter { !$0.isEmpty }
        let rate = field(record, "Exchange rate")
        var comment: [String] = []
        if !identifier.isEmpty { comment.append("ID: \(identifier)") }
        if !direction.isEmpty { comment.append("Direction: \(direction)") }
        if !fee.amount.isEmpty, Text.parseFloat(fee.amount) > 0 { comment.append("Fee: \(fee.amount) \(fee.currency)") }
        if !rate.isEmpty, Text.parseFloat(rate) > 0 { comment.append("Rate: \(rate)") }
        if !Text.same(sourceCurrency, targetCurrency), !sourceCurrency.isEmpty, !targetCurrency.isEmpty {
            comment.append("\(sourceAmount) \(sourceCurrency) → \(targetAmount) \(targetCurrency)")
        }
        if !field(record, "Batch").isEmpty { comment.append("Batch: \(field(record, "Batch"))") }
        let row = ParsedBankTransaction(
            day: day, bankAccount: "WISE \(currency)",
            recipient: recipient.isEmpty ? "UNKNOWN" : Text.uppercase(Text.cleanRecipient(recipient)),
            memo: Text.uppercase(memoParts.isEmpty ? "WISE TRANSFER" : memoParts.joined(separator: " - ")), amount: amount,
            currency: currency, balance: nil, recipientAccount: nil, recipientAddress: nil, recipientBankName: nil,
            comment: Text.comment(comment), rawData: Text.rawData(record), sourceReference: .some(orNil(identifier)))
        // A conversion: the money that arrives is booked above, the money that leaves the other
        // own balance here. The same ID tells both apart by account and currency.
        guard Text.same(direction, "NEUTRAL"), let left = Text.isoCurrency(sourceCurrency), !Text.same(left, currency),
            !targetAmount.isEmpty, !targetCurrency.isEmpty, !sourceAmount.isEmpty
        else { return [row] }
        let converted = Text.amount(sourceAmount)
        if converted.isNaN { return nil }
        var leaving = row
        leaving.bankAccount = "WISE \(left)"
        leaving.currency = left
        leaving.amount = try wiseAmountWithFee(converted, fee, booked: left)
        return [leaving, row]
    }

    private static func wise(_ bytes: [UInt8]) throws -> ParsedBankTransactions {
        let output = try Text.records(Text.decode(bytes), namedColumnOptions)
        // Every row of another file counts as not completed, which stops no import.
        if !output.records.isEmpty, output.records.allSatisfy({ $0["Status"] == nil }) { throw unrecognised(.wise) }
        var parsed = ParsedBankTransactions(skipped: 0, excluded: 0)
        for record in output.records {
            if !Text.same(upper(field(record, "Status")), "COMPLETED") {
                parsed.skipped = (parsed.skipped ?? 0) + 1
                parsed.excluded = (parsed.excluded ?? 0) + 1
            } else if let rows = try wiseRows(record) {
                parsed.rows += rows
            } else {
                parsed.skipped = (parsed.skipped ?? 0) + 1
            }
        }
        return parsed
    }

    // MARK: Generic

    private static func genericRow(
        _ record: CSVParse.Record, _ config: CustomBankParserConfig, format: Text.NumberFormat, bankAccount: String,
        rowNumber: Int
    ) throws -> ParsedBankTransaction? {
        let columns = config.columns
        let dateText = field(record, columns.date)
        guard !dateText.isEmpty, let day = Text.day(dateText, format: config.dateFormat ?? "") else { return nil }
        let amount = try Text.customAmount(
            record[columns.amount] ?? "", format, rowNumber: rowNumber, column: columns.amount)
        if amount.isNaN { return nil }
        func mapped(_ column: String?) -> String? { column.flatMap { $0.isEmpty ? nil : $0 } }
        var balance: Double?
        if let column = mapped(columns.balance) {
            let value = try Text.customAmount(record[column] ?? "", format, rowNumber: rowNumber, column: column)
            if !value.isNaN { balance = value }
        }
        return ParsedBankTransaction(
            day: day, bankAccount: bankAccount, recipient: field(record, columns.recipient),
            memo: mapped(columns.memo).map { field(record, $0) } ?? "", amount: amount,
            currency: mapped(columns.currency).flatMap { Text.isoCurrency(record[$0]) }, balance: balance,
            recipientAccount: nil, recipientAddress: nil, recipientBankName: nil, comment: nil,
            rawData: Text.rawData(record),
            sourceReference: .some(mapped(columns.sourceReference).flatMap { orNil(field(record, $0)) }))
    }

    private static func generic(_ bytes: [UInt8], _ config: CustomBankParserConfig) throws -> ParsedBankTransactions {
        let format = try Text.numberFormat(config.numberFormat)
        let dateFormat = config.dateFormat ?? ""
        guard Text.supportedDateFormats.contains(where: { Text.same($0, dateFormat) }) else {
            throw StatementImportError.failed(
                "Unsupported date_format \"\(dateFormat)\". Supported: "
                    + Text.supportedDateFormats.joined(separator: ", "))
        }
        var options = CSVParse.Options()
        options.columns = .firstRecord
        options.skipEmptyLines = true
        options.delimiter = config.separator.flatMap { $0.isEmpty ? nil : $0 } ?? ","
        options.fromLine = config.skipRows + 1
        options.relaxColumnCount = true
        options.trim = true
        let content = Text.decode(bytes, try Text.encoding(config.encoding))
        let output = try Text.records(content, options)
        // The form offers the column names without the spaces around them, so they are found
        // without them (A03-15).
        var written = config
        written.columns = config.columns.found(in: output.columns ?? [])
        let bankName = config.bankName.flatMap { $0.isEmpty ? nil : $0 } ?? "CUSTOM"
        let accountType = config.accountType.flatMap { $0.isEmpty ? nil : $0 }
        let bankAccount = Text.uppercase(accountType.map { "\(bankName) \(upper($0))" } ?? bankName)
        var parsed = ParsedBankTransactions(skipped: 0)
        for (index, record) in output.records.enumerated() {
            if let row = try genericRow(record, written, format: format, bankAccount: bankAccount, rowNumber: index + 1) {
                parsed.rows.append(row)
            } else {
                parsed.skipped = (parsed.skipped ?? 0) + 1
            }
        }
        parsed.rows = try oldestFirst(parsed.rows)
        return parsed
    }
}
