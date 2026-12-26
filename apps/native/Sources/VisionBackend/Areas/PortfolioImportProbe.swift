import Foundation
import VisionNativeCore

/// `POST /api/portfolio/import/probe` (`routes/portfolioImportProbeRoutes.ts` and
/// `services/portfolioImportProbe.ts`, P29): the read-only statement probe. It detects a
/// maintained statement (`detectPortfolioImportRecords`) and previews the first `PEEK_BYTES`
/// of the file (`parseCsvText`); nothing is staged or written.
enum PortfolioImportProbeArea {
    /// `PEEK_BYTES` of `@vision/shared-utils/csv-separator`.
    static let peekBytes = 16_384
    /// `MAX_PREVIEW_ROWS` of `@vision/shared-utils/csv-preview`.
    static let maximumPreviewRows = 5
    static let separators = [",", ";", "\t", "|"]

    struct Options: Equatable {
        var separator: String?
        var encoding: String
        var skipRows: Int
    }

    struct Detected: Equatable {
        var source: String
        var sourceAccountIdentities: [String]
        /// Set when the statement has a parser of its own beside its source's usual one.
        var preset: PortfolioParserConfig.Format?
    }

    struct Preview: Equatable {
        var headers: [String]
        var rows: [[String]]
    }

    static func register(_ backend: inout InProcessBackend) {
        backend.serve(PortfolioImportProbeRequest.self) { request in
            let form = try PortfolioImportUploadsArea.form(request)
            let file = try PortfolioImportUploadsArea.requireFile(form.file)
            let options = try parseOptions(form.fields)
            return HandlerResult(data: probe(file.bytes, filename: file.originalName, options: options))
        }
    }

    // MARK: - The option schema

    /// `bareMessages(z.object({ separator, encoding, skipRows }))`: the issues joined with `; `
    /// in field order.
    static func parseOptions(_ fields: WireObject) throws -> Options {
        var issues: [String] = []
        var separator: String?
        if let value = fields["separator"] {
            if case .string(let text) = value, separators.contains(text) {
                separator = text
            } else {
                issues.append(
                    "Invalid option: expected one of \(separators.map { "\"\($0)\"" }.joined(separator: "|"))")
            }
        }
        var encoding = "utf-8"
        if let value = fields["encoding"] {
            encoding = ImportParsersArea.normalizeEncoding(value, issues: &issues)
        }
        var skipRows = 0
        if let value = fields["skipRows"] {
            if case .string(let text) = value {
                if text.range(of: "^[0-9]{1,6}$", options: .regularExpression) != nil, let rows = Int(text) {
                    skipRows = rows
                } else {
                    issues.append("Invalid string: must match pattern /^\\d{1,6}$/")
                }
            } else {
                issues.append("Invalid input: expected string, received \(value.validationTypeName)")
            }
        }
        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return Options(separator: separator, encoding: encoding, skipRows: skipRows)
    }

    // MARK: - The probe

    /// `probePortfolioImport(filePath, filename, options)`: detection and preview fail apart,
    /// each as `parse_error`.
    static func probe(_ bytes: [UInt8], filename: String, options: Options) -> JSONValue {
        var detected: Detected?
        var detectionError: String?
        do {
            detected = try detect(bytes, filename: filename)
        } catch {
            detectionError = "parse_error"
        }
        var preview: Preview?
        var previewError: String?
        var separator = options.separator ?? ","
        do {
            let prefix = Array(bytes.prefix(peekBytes))
            let text = try decodePreviewBytes(prefix, encoding: options.encoding, partial: bytes.count > prefix.count)
            // Header chips use the browser's UTF-8 readAsText sniff independent of the pinned encoding.
            if options.separator == nil {
                let sniffed = String(decoding: prefix, as: UTF8.self)
                let line = BankImportText.lines(keepingByteOrderMark: sniffed).first {
                    !TextWhitespace.trim($0).isEmpty
                }
                separator = detectSeparator(line ?? "")
            }
            preview = try parseCsvText(text, separator: separator, skipRows: options.skipRows)
        } catch {
            previewError = "parse_error"
        }
        func string(_ value: String?) -> JSONValue { value.map(JSONValue.string) ?? .null }
        return .object([
            "detected": detected.map { found -> JSONValue in
                var fields: [String: JSONValue] = [
                    "source": .string(found.source),
                    "sourceAccountIdentities": .array(found.sourceAccountIdentities.map(JSONValue.string)),
                ]
                fields["presetKey"] = found.preset.map { .string($0.rawValue) }
                return .object(fields)
            } ?? .null,
            "detectionError": string(detectionError),
            "preview": preview.map { found in
                .object([
                    "headers": .array(found.headers.map(JSONValue.string)),
                    "rows": .array(found.rows.map { .array($0.map(JSONValue.string)) }),
                ])
            } ?? .null,
            "previewError": string(previewError),
            "separator": .string(separator),
        ])
    }

    /// `detect(bytes, filename)`: a workbook by its name and signature, anything else as CSV.
    static func detect(_ bytes: [UInt8], filename: String) throws -> Detected? {
        let name = UnicodeCase.lowercased(filename)
        if name.hasSuffix(".xls") || name.hasSuffix(".xlsx") {
            switch PortfolioUpload.format(of: bytes) {
            case .csv: return nil
            // The IBKR funding workbook is the only supported legacy XLS statement.
            case .xls: return try StatementWorkbook.read(bytes).fundingDetection()
            case .xlsx: break
            }
            try PortfolioUpload.assertBounded(bytes)
            let sheets: [XLSXSheet]
            do {
                sheets = try XLSXWorkbook.read(bytes, trim: true)
            } catch {
                throw StatementImportError.validation("XLSX workbook could not be read")
            }
            if sheets.contains(where: { IbkrFundingHistory.columns[$0.name] != nil }) {
                return try StatementWorkbook.read(bytes).fundingDetection()
            }
            let matches = sheets.compactMap { sheet in
                detectRecords(sheet.rows.map { row in row.map(cellText) })
            }
            return matches.count == 1 && matches[0].source == "saxo" ? matches[0] : nil  // lint:allow string-literal-compare a detection source
        }
        // `TextDecoder("utf-8", { fatal: true })` (which drops a byte order mark), else windows-1252.
        let text: String
        if let decoded = String(validating: bytes, as: UTF8.self) {
            text = BankImportText.withoutByteOrderMark(decoded)
        } else {
            text = BankImportText.decode(bytes, .windows1252)
        }
        // Detection includes every identity; a preview prefix cannot select a destination account.
        var csv = CSVParse.Options()
        csv.bom = true
        csv.relaxColumnCount = true
        csv.skipEmptyLines = true
        return detectRecords(try CSVParse.parse(text, csv).records.map(\.cells))
    }

    // MARK: - `@vision/shared-utils/portfolio-import-detection`

    static let headerSignatures: [(source: String, fields: [String])] = [
        (
            "kinesis",
            [
                "DateTime", "HIN", "Currency_Code", "Transaction_Type", "Transaction_ID", "Order_ID",
                "Starting_Balance", "Closing_Balance",
            ]
        ),
        (
            "nexo",
            [
                "Transaction", "Type", "Input Currency", "Input Amount", "Output Currency", "Output Amount",
                "USD Equivalent", "Date / Time (UTC)",
            ]
        ),
        (
            "nexo_pro",
            [
                "id", "timestamp", "pair", "side", "type", "executedPrice", "filledAmount", "tradingFee",
                "feeCurrency", "status", "orderId",
            ]
        ),
        (
            "saxo",
            [
                "Transactiedatum", "Rekening-ID", "Transactie-ID", "Transactietype", "Acties", "Boekingsbedrag",
                "Instrumentsymbool", "Instrumentvaluta",
            ]
        ),
    ]

    /// `cell(value)`: the text with no-break spaces as spaces, trimmed.
    static func cell(_ text: String?) -> String {
        TextWhitespace.trim((text ?? "").replacingOccurrences(of: "\u{00A0}", with: " "))
    }

    /// `detectPortfolioImportRecords(records)`: exactly one header signature in the whole file.
    static func detectRecords(_ records: [[String?]]) -> Detected? {
        var matches: [Detected] = []
        for (index, row) in records.enumerated() {
            let header = row.map(cell)
            if header.count > 1, header[0] == "Transaction History", header[1] == "Header",  // lint:allow string-literal-compare the IBKR statement's section markers
                ["Date", "Symbol", "Transaction Type", "Quantity"].allSatisfy(header.contains)
            {
                matches.append(Detected(source: "ibkr", sourceAccountIdentities: []))
            }
            for signature in headerSignatures where signature.fields.allSatisfy(header.contains) {
                let accountColumn =
                    signature.source == "kinesis" ? "HIN" : signature.source == "saxo" ? "Rekening-ID" : ""  // lint:allow string-literal-compare a detection source
                var identities: [String] = []
                // Nexo and Nexo Pro name no account column: an unnamed column is not one, so
                // its cells cannot pick a brokerage by name (Astra report 9 #24).
                if !accountColumn.isEmpty, let accountIndex = header.firstIndex(of: accountColumn) {
                    for record in records.dropFirst(index + 1) {
                        let value = cell(accountIndex < record.count ? record[accountIndex] : nil)
                        if !value.isEmpty, !identities.contains(value) { identities.append(value) }
                    }
                }
                matches.append(Detected(source: signature.source, sourceAccountIdentities: identities))
            }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    /// `stringifyUnknown` of a `readXlsxWorkbook` cell, its numbers kept as raw text.
    static func cellText(_ cell: XLSXCell?) -> String? {
        switch cell {
        case nil: return nil
        case .text(let text)?: return text
        case .number(let raw)?: return raw
        case .boolean(let flag)?: return flag ? "true" : "false"
        case .date(let milliseconds)?: return wireDateString(milliseconds)
        }
    }

    /// `String(date)`: `Date.prototype.toString` in the process time zone.
    static func wireDateString(_ milliseconds: Double) -> String {
        guard milliseconds.isFinite else { return "Invalid Date" }
        // A workbook has one of these per date cell; the key follows a change of time zone.
        let zone = TimeZone.current
        let formatter: DateFormatter = SharedFormatters.shared("portfolio-import-cell|\(zone.identifier)") {
            let made = DateFormatter()
            made.locale = Locale(identifier: "en_US_POSIX")
            made.timeZone = zone
            made.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT'xx (zzzz)"
            return made
        }
        return formatter.string(from: Date(timeIntervalSince1970: milliseconds / 1000))
    }

    // MARK: - `@vision/shared-utils/csv-separator` and `csv-preview`

    /// `detectSeparator(headerLine)`: the candidate that splits the line into the most columns;
    /// a tie keeps the earlier one.
    static func detectSeparator(_ line: String) -> String {
        var best = ","
        var bestCount = 1
        for separator in separators {
            let count = line.components(separatedBy: separator).count
            if count > bestCount {
                best = separator
                bestCount = count
            }
        }
        return best
    }

    struct UnsupportedEncoding: Error {}

    /// `decodePreviewBytes(buffer, encoding, partial)`: Latin-1, windows-1252, or UTF-8 that
    /// falls back to Latin-1 when any replacement character results. A partial slice keeps a
    /// UTF-8 character cut at its end pending (`stream: true`).
    static func decodePreviewBytes(_ bytes: [UInt8], encoding: String, partial: Bool) throws -> String {
        let normalized = UnicodeCase.lowercased(TextWhitespace.trim(encoding))
        if ["latin1", "latin-1", "iso-8859-1"].contains(normalized) { return BankImportText.decode(bytes, .latin1) }
        if normalized == "windows-1252" { return BankImportText.decode(bytes, .windows1252) }  // lint:allow string-literal-compare an encoding name
        guard normalized.isEmpty || normalized == "utf-8" || normalized == "utf8" else { throw UnsupportedEncoding() }  // lint:allow string-literal-compare encoding names
        let complete = partial ? withoutIncompleteTail(bytes) : bytes
        guard let text = String(validating: complete, as: UTF8.self), !text.unicodeScalars.contains("\u{FFFD}") else {
            return BankImportText.decode(bytes, .latin1)
        }
        // `TextDecoder` drops a leading byte order mark.
        return BankImportText.withoutByteOrderMark(text)
    }

    /// The bytes less a UTF-8 sequence that is complete so far but cut off at the end.
    static func withoutIncompleteTail(_ bytes: [UInt8]) -> [UInt8] {
        var index = bytes.count - 1
        var continuation = 0
        while index >= 0, continuation < 3, bytes[index] & 0xC0 == 0x80 {
            index -= 1
            continuation += 1
        }
        guard index >= 0 else { return bytes }
        let lead = bytes[index]
        let length = lead >= 0xF0 && lead <= 0xF4 ? 4 : lead >= 0xE0 && lead < 0xF0 ? 3 : lead >= 0xC2 && lead < 0xE0 ? 2 : 1
        return length > 1 && bytes.count - index < length ? Array(bytes[..<index]) : bytes
    }

    /// `parseCsvText(text, sep, skipRows, parse)`: the header record and up to five rows with
    /// as many fields, every field trimmed. A text cut inside an open quote parses again with
    /// the quote closed at the cut.
    static func parseCsvText(_ text: String, separator: String, skipRows: Int) throws -> Preview {
        var options = CSVParse.Options()
        options.delimiter = separator
        options.recordDelimiters = ["\r\n", "\n", "\r"]
        options.relaxColumnCount = true
        options.relaxQuotes = true
        options.skipEmptyLines = true
        options.trim = true
        options.fromLine = skipRows + 1
        let body = BankImportText.withoutByteOrderMark(text)
        let records: [[String]]
        do {
            records = try CSVParse.parse(body, options).records.map(\.cells)
        } catch let failure as CSVParse.Failure where failure.code == .quoteNotClosed {
            records = try CSVParse.parse(body + "\"", options).records.map(\.cells)
        }
        guard let headerRecord = records.first else { return Preview(headers: [], rows: []) }
        let headers = headerRecord.map(TextWhitespace.trim)
        var rows: [[String]] = []
        for record in records.dropFirst() {
            if rows.count >= maximumPreviewRows { break }
            guard record.count == headers.count else { continue }
            rows.append(record.map(TextWhitespace.trim))
        }
        return Preview(headers: headers, rows: rows)
    }
}

/// `POST /api/portfolio/import/probe` (operationId `probePortfolioImport`): the multipart
/// probe route of the external contract, which the parity corpus replays; the app probes
/// through `BackendPortfolioImportService`.
struct PortfolioImportProbeRequest: APIOperation {
    typealias Response = JSONValue
    static let operationId = "probePortfolioImport"
    static let method = HTTPMethod.post
    static let pathTemplate = "/api/portfolio/import/probe"
    var path: String { Self.pathTemplate }
    var queryItems: [URLQueryItem] { [] }
    func encodedBody() throws -> Data? { nil }
    var contentType: String { "application/json" }
}
