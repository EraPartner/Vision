public import Foundation

/// A picture or PDF the Add transaction sheet puts on the new transaction.
public struct ReceiptFile: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let upload: AttachmentUpload

    init(_ upload: AttachmentUpload) {
        id = UUID()
        self.upload = upload
    }

    /// `ATTACHMENT_MAX_SIZE_BYTES`: the backend refuses a larger file.
    static let sizeLimit = 10 * 1024 * 1024
}

/// What the receipts said and which fields it filled in.
public struct ReceiptOutcome: Equatable, Sendable {
    /// In the order the sheet shows them.
    public internal(set) var filled: [AddTransactionField] = []
    /// The shop's name, while the form has no payee: no known one has it.
    public internal(set) var unknownPayee: String?
    /// The currency of the amount that was filled in.
    public internal(set) var currency: CurrencyCode?
}

extension AddTransactionField {
    /// The field's name in "Filled in from the receipt"; a receipt says nothing of the others.
    public var receiptKey: NativeTextKey? {
        switch self {
        case .amount: .formAddTransactionAmount
        case .currency: .accountsFieldCurrency
        case .recipient: .formAddTransactionRecipient
        case .date: .formAddTransactionDate
        case .account, .toAccount: nil
        }
    }
}

extension AddTransactionModel {
    /// Takes the pictures and PDFs along and returns them; one that is too large is refused.
    func take(_ uploads: [AttachmentUpload]) -> [ReceiptFile] {
        let taken = uploads.filter { upload in
            upload.data.count <= ReceiptFile.sizeLimit && !files.contains { $0.upload == upload }
        }
        .map(ReceiptFile.init)
        filesRefused = uploads.contains { $0.data.count > ReceiptFile.sizeLimit }
        files += taken
        return taken
    }

    /// A file that is no picture or PDF, or cannot be read.
    public func refuseFiles() {
        filesRefused = true
    }

    /// The file does not go along. What it filled in stays.
    public func removeFile(_ id: UUID) {
        files.removeAll { $0.id == id }
        if files.isEmpty { receipt = nil }
    }

    /// Fills in the fields that are still as the sheet opened with them: what was typed or chosen
    /// is never replaced.
    func fill(from reading: ReceiptReading, payee: OpenAPI.Recipient?, format: NumberFormat) async {
        var filled = Set(receipt?.filled ?? [])
        var outcome = receipt ?? ReceiptOutcome()
        if let amount = reading.amount, draft.amount.isEmpty {
            setAmount(LocaleNumber.money(amount, format: format))
            filled.insert(.amount)
            outcome.currency = reading.currency
            if let currency = reading.currency, currency != currencyOrDefault {
                setCurrency(currency.rawValue)
                filled.insert(.currency)
            }
        }
        if let day = reading.day, dateChoice == .today {
            setCustomDay(day)
            filled.insert(.date)
        }
        if draft.kind != .transfer, draft.recipientId == nil, let payee {
            await selectRecipient(payee.id)
            filled.insert(.recipient)
        }
        outcome.unknownPayee = payee == nil ? outcome.unknownPayee ?? reading.merchant : nil
        outcome.filled = AddTransactionField.allCases.filter(filled.contains)
        receipt = outcome
    }

    /// The currency a receipt's amount is in, when the account the form ended up with uses
    /// another one: the amount then needs a look.
    public var receiptCurrencyMismatch: CurrencyCode? {
        guard let printed = receipt?.currency, printed != currencyOrDefault else { return nil }
        return printed
    }

    /// The name to add as a payee, while the form has none.
    public var suggestedPayee: String? {
        draft.kind != .transfer && draft.recipientId == nil ? receipt?.unknownPayee : nil
    }
}

extension TransactionsModel {
    /// Pictures and PDFs for the transaction being added: they go on it once it is added, and
    /// the amount, date and payee they show fill in what is still empty.
    public func addReceipts(_ uploads: [AttachmentUpload]) async {
        guard let form = addForm, !form.isPending else { return }
        let files = form.take(uploads)
        form.filesBeingRead += files.count
        for file in files {
            await read(file, into: form)
            form.filesBeingRead -= 1
        }
    }

    private func read(_ file: ReceiptFile, into form: AddTransactionModel) async {
        let lines = await readText(file.upload)
        let reading = ReceiptReading(
            lines: lines, today: PlannedDay(now(), calendar: calendar),
            monthFirst: settings.dateFormat == .monthDayYearSlash)
        let payee = await payee(on: reading)
        // The sheet may have been sent, or the file taken off, while it was read.
        guard form === addForm, !form.isPending, form.files.contains(file) else { return }
        await form.fill(from: reading, payee: payee, format: settings.numberFormat)
    }

    /// The payee Vision knows whose name is at the top of the receipt.
    private func payee(on reading: ReceiptReading) async -> OpenAPI.Recipient? {
        var found: [OpenAPI.Recipient] = []
        for search in reading.payeeSearches {
            await pickers.searchRecipients(search)
            found += pickers.activeRecipients(matching: search)
        }
        return reading.payee(among: found)
    }

    /// Puts files on a transaction. Returns the ones stored; the others are named in a notice, by
    /// default the one for a transaction that was just added and stays.
    func attach(
        _ files: [ReceiptFile], to id: TransactionID, failure: String = "addTxn.receipt.attachFailed"
    ) async -> Set<AttachmentID> {
        var stored: Set<AttachmentID> = []
        var failed: [String] = []
        for file in files {
            do {
                stored.insert(try await attachmentService.uploadAttachment(transactionId: id, file: file.upload).id)
            } catch {
                failed.append(file.upload.name)
            }
        }
        if !failed.isEmpty { post(.error, failure, detail: failed.joined(separator: ", ")) }
        return stored
    }
}

extension ReceiptReading {
    /// The texts to search the payees for: the shop's name and the words around it.
    var payeeSearches: [String] {
        var searches = merchant.map { [$0] } ?? []
        for word in heading.flatMap({ $0.split { !$0.isLetter } }) where word.count >= 4 {
            if !searches.contains(String(word)) { searches.append(String(word)) }
        }
        return Array(searches.prefix(12))
    }

    /// The payee whose whole name is on the receipt, the longest name first; else the only one
    /// whose name starts with the shop's.
    func payee(among payees: [OpenAPI.Recipient]) -> OpenAPI.Recipient? {
        let text = heading.map(Self.words).joined()
        let named = payees.map { (payee: $0, words: Self.words($0.name)) }.filter { $0.words.count(where: \.isLetter) >= 3 }
        let printed = named.filter { text.contains($0.words) }.max { $0.words.count < $1.words.count }
        if let printed { return printed.payee }
        guard let merchant else { return nil }
        let shop = Self.words(merchant)
        guard shop.count(where: \.isLetter) >= 3 else { return nil }
        let branches = named.filter { $0.words.hasPrefix(shop) }
        guard let first = branches.first, branches.allSatisfy({ $0.payee.id == first.payee.id }) else { return nil }
        return first.payee
    }
}

extension LocaleNumber {
    /// An amount of money for a text field, with its two decimals.
    static func money(_ value: Decimal, format: NumberFormat) -> String {
        let text = VisionFormat.decimal(value, fractionDigits: 2, locale: format.locale)
        return parse(text, format: format) == value ? text : editable(value, format: format)
    }
}
