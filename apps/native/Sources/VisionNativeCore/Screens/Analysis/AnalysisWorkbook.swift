import Foundation

/// A cell of an imported workbook sheet: the value kinds `importAnalysisWorkbook` can return.
enum WorkbookCell: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
}

struct ImportedAnalysisWorkbook: Equatable, Sendable {
    var columns: [String]
    var rows: [[String: WorkbookCell]]
    var formulaCells: Int
}

/// Swift port of packages/shared-utils/src/analysis/workbook.ts: a stored-ZIP, value-only XLSX
/// writer for a captured Analysis result and a bounded reader for the files Vision itself wrote.
/// Formulas are definitions only and never execute.
enum AnalysisWorkbook {
    private static let resultsPath = "xl/worksheets/sheet1.xml"
    private static let provenancePath = "xl/worksheets/sheet3.xml"

    private static let sheetNames = ["Results", "Assumptions", "Provenance", "Formula definitions", "Summary results"]

    // MARK: Export

    static func exportWorkbook(result: InterchangeJSON, context: InterchangeJSON) throws -> [UInt8] {
        let resultRows = result["rows"]?.arrayValue ?? []
        if resultRows.count > 100_000 { throw AnalysisInterchangeError("Workbook exceeds 100,000 rows") }
        let declared = result["declaredColumns"]?.arrayValue ?? []
        let columns = declared.isEmpty ? (result["columns"]?.arrayValue ?? []) : declared
        let columnIDs = columns.map { $0["id"]?.stringValue }

        let header: [InterchangeJSON?] = columns.map { (column: InterchangeJSON) -> InterchangeJSON? in
            // lint:allow string-literal-compare a key of the result document
            if let label = column.members?.first(where: { $0.key == "label" }) { return label.value }
            return column["id"]
        }

        let provenance = provenanceRows(result: result, context: context, columns: columns)
        let assumptions = try assumptionRows(context["assumptions"])
        let formulas = try formulaRows(context["formulas"])
        var summaries: [[InterchangeJSON?]] = [[.string("Identifier"), .string("Value")]]
        for member in result["formulaSummaries"]?.members ?? [] { summaries.append([.string(member.key), member.value]) }

        // The result rows are projected one at a time while the sheet is written.
        let sheets: [Sheet] = [
            Sheet(rowCount: resultRows.count + 1, types: columns.map { $0["type"]?.stringValue }) { index in
                index == 0 ? header : resultRows[index - 1].values(for: columnIDs)
            },
            Sheet(assumptions, types: ["string", "string", "decimal"]),
            Sheet([[.string("Property"), .string("Value")]] + provenance, types: []),
            Sheet(formulas, types: []),
            Sheet(summaries, types: ["string", "decimal"]),
        ]
        let contentTypes = sheetNames.indices.map {
            "<Override PartName=\"/xl/worksheets/sheet\($0 + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }.joined()
        let sheetEntries = sheetNames.enumerated().map {
            "<sheet name=\"\($0.element)\" sheetId=\"\($0.offset + 1)\" r:id=\"rId\($0.offset + 1)\"/>"
        }.joined()
        let relationships = sheetNames.indices.map {
            "<Relationship Id=\"rId\($0 + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\($0 + 1).xml\"/>"
        }.joined()
        let files: [(String, String)] = [
            (
                "[Content_Types].xml",
                "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>\(contentTypes)</Types>"
            ),
            (
                "_rels/.rels",
                "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"
            ),
            (
                "xl/workbook.xml",
                "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets>\(sheetEntries)</sheets></workbook>"
            ),
            (
                "xl/_rels/workbook.xml.rels",
                "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(relationships)<Relationship Id=\"rId\(sheetNames.count + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/></Relationships>"
            ),
            (
                "xl/styles.xml",
                "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><fonts count=\"1\"><font><sz val=\"11\"/><name val=\"Calibri\"/></font></fonts><fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills><borders count=\"1\"><border/></borders><cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs><cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/><xf numFmtId=\"14\" fontId=\"0\" fillId=\"0\" borderId=\"0\" applyNumberFormat=\"1\"/></cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"
            ),
        ]
        return zip(
            files.map { file in (file.0, { $0.append(contentsOf: file.1.utf8) }) }
                + sheets.enumerated().map { index, sheet in
                    ("xl/worksheets/sheet\(index + 1).xml", { sheet.write(into: &$0) })
                })
    }

    /// `Object.entries({...context, assumptions: undefined, formulas: undefined, requestId, ...})`
    /// without the undefined values, objects (and null) as `JSON.stringify` text.
    private static func provenanceRows(result: InterchangeJSON, context: InterchangeJSON, columns: [InterchangeJSON])
        -> [[InterchangeJSON?]]
    {
        var entries: [(key: String, value: InterchangeJSON?)] = (context.members ?? []).map { ($0.key, $0.value) }
        func set(_ key: String, _ value: InterchangeJSON?) {
            if let index = entries.firstIndex(where: { $0.key == key }) {
                entries[index].value = value
            } else {
                entries.append((key, value))
            }
        }
        set("assumptions", nil)
        set("formulas", nil)
        set("requestId", result["requestId"])
        set("completedAt", result["completedAt"])
        set("window", result["window"])
        set("complete", result["complete"])
        set("financialCoverage", result["coverage"])
        set("transformationCoverage", result["transformationCoverage"])
        set("preparationLineage", result["preparationLineage"])
        set("transformationErrors", result["transformationErrors"])
        set("formulaErrors", result["formulaErrors"])
        set("columns", .array(columns))
        set(
            "precision",
            .string(
                "Numeric values exceeding 15 significant digits are text. Dates use Excel 1900 calendar. Formulas are definitions only and never execute."
            ))
        set("refresh", .string("Static snapshot. Refresh in Vision and export again."))
        return entries.compactMap { entry in
            guard let value = entry.value else { return nil }
            return [.string(entry.key), value.isPlainObject ? .string(value.stringified()) : value]
        }
    }

    private static func isTruthy(_ value: InterchangeJSON?) -> Bool {
        switch value {
        case nil, .null?: return false
        case .bool(let flag)?: return flag
        case .number(let number)?: return number != 0 && !number.isNaN
        case .string(let text)?: return !text.isEmpty
        case .array?, .object?: return true
        }
    }

    private static func assumptionRows(_ assumptions: InterchangeJSON?) throws -> [[InterchangeJSON?]] {
        var rows: [[InterchangeJSON?]] = [[.string("Identifier"), .string("Label"), .string("Value")]]
        func nullish(_ value: InterchangeJSON?) -> InterchangeJSON? {
            if case .null? = value { return nil }
            return value
        }
        if let definitions = assumptions?["definitions"]?.arrayValue {
            let values = assumptions?["values"]
            for definition in definitions {
                if definition.isNull { throw AnalysisInterchangeError("Invalid assumption definition") }
                let id = definition["id"]
                let valueByID = id?.stringValue.flatMap { values?[$0] }
                rows.append([
                    id, nullish(definition["label"]) ?? id,
                    nullish(valueByID) ?? nullish(definition["defaultValue"]) ?? InterchangeJSON.null,
                ])
            }
        } else if let assumptions, assumptions.members != nil || assumptions.arrayValue != nil {
            if let members = assumptions.members {
                for member in members { rows.append([.string(member.key), .string(member.key), member.value]) }
            } else {
                for (index, item) in (assumptions.arrayValue ?? []).enumerated() {
                    rows.append([.string(String(index)), .string(String(index)), item])
                }
            }
        }
        return rows
    }

    private static func formulaRows(_ formulas: InterchangeJSON?) throws -> [[InterchangeJSON?]] {
        var rows: [[InterchangeJSON?]] = [
            [.string("Identifier"), .string("Label"), .string("Scope"), .string("Expression (text only)"), .string("Unit")]
        ]
        for definition in formulas?.arrayValue ?? [] {
            if definition.isNull { throw AnalysisInterchangeError("Invalid formula definition") }
            let unit = definition["unit"]
            rows.append([
                definition["id"], definition["label"], definition["scope"], definition["expression"],
                .string(isTruthy(unit) ? unit?.stringified() ?? "" : ""),
            ])
        }
        return rows
    }

    // MARK: Sheet XML

    private static func appendEscaped(_ text: String, to out: inout [UInt8]) {
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "&"): out.append(contentsOf: "&amp;".utf8)
            case UInt8(ascii: "<"): out.append(contentsOf: "&lt;".utf8)
            case UInt8(ascii: ">"): out.append(contentsOf: "&gt;".utf8)
            case UInt8(ascii: "\""): out.append(contentsOf: "&quot;".utf8)
            case UInt8(ascii: "'"): out.append(contentsOf: "&apos;".utf8)
            case 0..<9, 11, 12, 14..<32: continue
            default: out.append(byte)
            }
        }
    }

    private static func columnName(_ index: Int) -> String {
        var name = ""
        var n = index + 1
        while n > 0 {
            name = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + name
            n = (n - 1) / 26
        }
        return name
    }

    /// `^-?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$` (case-insensitive).
    private static func looksNumeric(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        var index = 0
        func digits() -> Int {
            var count = 0
            while index < scalars.count, scalars[index].value >= 0x30, scalars[index].value <= 0x39 {
                index += 1
                count += 1
            }
            return count
        }
        if index < scalars.count, scalars[index] == "-" { index += 1 }
        let whole = digits()
        if whole > 0 {
            if index < scalars.count, scalars[index] == "." {
                index += 1
                _ = digits()
            }
        } else {
            guard index < scalars.count, scalars[index] == "." else { return false }
            index += 1
            guard digits() > 0 else { return false }
        }
        if index < scalars.count, scalars[index] == "e" || scalars[index] == "E" {
            index += 1
            if index < scalars.count, scalars[index] == "+" || scalars[index] == "-" { index += 1 }
            guard digits() > 0 else { return false }
        }
        return index == scalars.count
    }

    private static func appendCell(
        _ value: InterchangeJSON?, column: String, row: String, type: String?, to out: inout [UInt8]
    ) {
        func put(_ text: String) { out.append(contentsOf: text.utf8) }
        put("<c r=\"")
        put(column)
        put(row)
        guard let value, !value.isNull else { return put("\"/>") }
        if type == AnalysisValueType.date, case .string(let text) = value, let day = InterchangeCalendar.realDate(text) {
            let days =
                CivilCalendar.dayNumber(year: day.year, month: day.month, day: day.day)
                - CivilCalendar.dayNumber(year: 1899, month: 12, day: 30)
            let serial = days < 61 ? days - 1 : days
            return put("\" s=\"1\"><v>\(serial)</v></c>")
        }
        if case .bool(let flag) = value { return put("\" t=\"b\"><v>\(flag ? 1 : 0)</v></c>") }
        let text = value.coercedText()
        var isNumber = false
        if case .number = value { isNumber = true }
        let typeIsNumeric = ["decimal", "number", "integer", "numeric", "float", "double"].contains {
            (type ?? "").contains($0)
        }
        if isNumber || typeIsNumeric, looksNumeric(text) {
            let digits = text.utf8.filter { UInt8(ascii: "0")...UInt8(ascii: "9") ~= $0 }
            let significant = digits.drop { $0 == UInt8(ascii: "0") }
            if significant.count <= 15, JSNumber.decimalLiteral(text)?.isFinite == true {
                put("\"><v>")
                put(text)
                return put("</v></c>")
            }
        }
        put("\" t=\"inlineStr\"><is><t xml:space=\"preserve\">")
        appendEscaped(value.isPlainObject ? value.stringified() : text, to: &out)
        put("</t></is></c>")
    }

    /// The rows of one worksheet, asked for one at a time while its XML is written.
    private struct Sheet {
        let rowCount: Int
        let types: [String?]
        let row: (Int) -> [InterchangeJSON?]

        init(rowCount: Int, types: [String?], row: @escaping (Int) -> [InterchangeJSON?]) {
            self.rowCount = rowCount
            self.types = types
            self.row = row
        }

        init(_ rows: [[InterchangeJSON?]], types: [String?]) {
            self.init(rowCount: rows.count, types: types) { rows[$0] }
        }

        func write(into out: inout [UInt8]) {
            var names: [String] = []
            out.append(
                contentsOf:
                    "<?xml version=\"1.0\" encoding=\"UTF-8\"?><worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
                    .utf8)
            for index in 0..<rowCount {
                let number = String(index + 1)
                out.append(contentsOf: "<row r=\"\(number)\">".utf8)
                for (column, value) in row(index).enumerated() {
                    if column == names.count { names.append(columnName(column)) }
                    appendCell(
                        value, column: names[column], row: number,
                        type: index > 0 && column < types.count ? types[column] : nil, to: &out)
                }
                out.append(contentsOf: "</row>".utf8)
            }
            out.append(contentsOf: "</sheetData></worksheet>".utf8)
        }
    }

    // MARK: Stored ZIP

    /// Each entry's bytes are written straight into the archive; its checksum and size are filled
    /// in behind them.
    private static func zip(_ files: [(path: String, write: (inout [UInt8]) -> Void)]) -> [UInt8] {
        func put16(_ bytes: inout [UInt8], _ offset: Int, _ value: Int) {
            bytes[offset] = UInt8(value & 0xFF)
            bytes[offset + 1] = UInt8((value >> 8) & 0xFF)
        }
        func put32(_ bytes: inout [UInt8], _ offset: Int, _ value: UInt32) {
            for shift in 0..<4 { bytes[offset + shift] = UInt8((value >> UInt32(8 * shift)) & 0xFF) }
        }
        var archive: [UInt8] = []
        var central: [UInt8] = []
        for (path, write) in files {
            let name = Array(path.utf8)
            let offset = archive.count
            archive.append(contentsOf: [UInt8](repeating: 0, count: 30))
            archive.append(contentsOf: name)
            let start = archive.count
            write(&archive)
            let size = UInt32(archive.count - start)
            var checksum = CRC32()
            checksum.update(archive[start...])
            let crc = checksum.value
            put32(&archive, offset, 0x0403_4B50)
            put16(&archive, offset + 4, 20)
            put16(&archive, offset + 6, 0x800)
            put32(&archive, offset + 14, crc)
            put32(&archive, offset + 18, size)
            put32(&archive, offset + 22, size)
            put16(&archive, offset + 26, name.count)
            var entry = [UInt8](repeating: 0, count: 46)
            put32(&entry, 0, 0x0201_4B50)
            put16(&entry, 4, 20)
            put16(&entry, 6, 20)
            put16(&entry, 8, 0x800)
            put32(&entry, 16, crc)
            put32(&entry, 20, size)
            put32(&entry, 24, size)
            put16(&entry, 28, name.count)
            put32(&entry, 42, UInt32(offset))
            central += entry
            central += name
        }
        var end = [UInt8](repeating: 0, count: 22)
        put32(&end, 0, 0x0605_4B50)
        put16(&end, 8, files.count)
        put16(&end, 10, files.count)
        put32(&end, 12, UInt32(central.count))
        put32(&end, 16, UInt32(archive.count))
        archive += central
        archive += end
        return archive
    }

    // MARK: Import

    /// Bounded value-only import of the Results sheet of a Vision-generated stored-ZIP workbook.
    static func importWorkbook(_ bytes: [UInt8]) throws -> ImportedAnalysisWorkbook {
        if bytes.count > 10_000_000 { throw AnalysisInterchangeError("Workbook exceeds 10 MB") }
        func u16(_ at: Int) -> Int {
            let low = Int(bytes[at])
            let high = Int(bytes[at + 1])
            return low | (high << 8)
        }
        func u32(_ at: Int) -> UInt32 {
            var value: UInt32 = 0
            for shift in 0..<4 { value |= UInt32(bytes[at + shift]) << UInt32(8 * shift) }
            return value
        }
        var offset = 0
        var source = ""
        var provenance = ""
        while offset + 30 <= bytes.count, u32(offset) == 0x0403_4B50 {
            let method = u16(offset + 8)
            let size = Int(u32(offset + 18))
            let nameLength = u16(offset + 26)
            let extra = u16(offset + 28)
            let start = offset + 30 + nameLength + extra
            if start + size > bytes.count { throw AnalysisInterchangeError("Invalid ZIP entry") }
            let path = String(decoding: bytes[offset + 30..<offset + 30 + nameLength], as: UTF8.self)
            if path == resultsPath || path == provenancePath {
                if method != 0 {
                    throw AnalysisInterchangeError("Import supports Vision-generated uncompressed XLSX only")
                }
                let data = Array(bytes[start..<start + size])
                if CRC32.checksum(data) != u32(offset + 14) {
                    throw AnalysisInterchangeError("Workbook checksum mismatch")
                }
                if path == resultsPath {
                    source = interchangeDecodeUTF8(data)
                } else {
                    provenance = interchangeDecodeUTF8(data)
                }
            }
            offset = start + size
        }
        if source.isEmpty { throw AnalysisInterchangeError("Results sheet missing or workbook format unsupported") }
        let sheet = try WorkbookSheetReader.read(source)
        let formulaCells = sheet.formulaCells
        var rows = sheet.rows
        if sheet.rowCount > WorkbookSheetReader.maximumRows { throw AnalysisInterchangeError("Import exceeds 10,000 rows") }
        var columns: [String] = (rows.isEmpty ? [] : rows.removeFirst()).map(headerText)
        if !provenance.isEmpty, let metadata = WorkbookXML.parse(provenance) {
            let declaration = metadata.descendants(named: "row")
                // lint:allow string-literal-compare a row name Vision writes into the workbook
                .first { $0.descendants(named: "t").first?.textContent == "columns" }
                .flatMap { row -> String? in
                    let cells = row.descendants(named: "t")
                    return cells.count > 1 ? cells[1].textContent : nil
                }
            if let declaration, !declaration.isEmpty {
                guard let declared = try? InterchangeJSON.parse(declaration), let list = declared.arrayValue,
                    list.count == columns.count, list.allSatisfy({ $0["id"]?.stringValue != nil })
                else { throw AnalysisInterchangeError("Invalid workbook column provenance") }
                columns = list.compactMap { $0["id"]?.stringValue }
            }
        }
        if columns.isEmpty || columns.count > 128 || Set(columns).count != columns.count {
            throw AnalysisInterchangeError("Invalid or duplicate workbook columns")
        }
        return ImportedAnalysisWorkbook(
            columns: columns,
            rows: rows.map { row in
                var record: [String: WorkbookCell] = [:]
                for (index, column) in columns.enumerated() { record[column] = index < row.count ? row[index] : .null }
                return record
            }, formulaCells: formulaCells)
    }

    /// `String(cell)` of a header cell.
    private static func headerText(_ cell: WorkbookCell) -> String {
        switch cell {
        case .null: return "null"
        case .bool(let flag): return flag ? "true" : "false"
        case .number(let number): return JSNumber.string(number)
        case .string(let text): return text
        }
    }
}

/// Reads the rows of a worksheet while its XML is parsed, without a tree of the document. Rows
/// past the import's limit are counted, not kept.
private final class WorkbookSheetReader: NSObject, XMLParserDelegate {
    static let maximumRows = 10_001

    private struct Cell {
        let depth: Int
        let type: String?
        let style: String?
        var isFormula = false
        /// The text of the first `v` and the first `t` inside the cell; nil before one starts.
        var value: String?
        var text: String?
    }
    private(set) var rows: [[WorkbookCell]] = []
    private(set) var rowCount = 0
    private(set) var formulaCells = 0
    private var row: [WorkbookCell]?
    private var rowDepth = 0
    private var cell: Cell?
    private var depth = 0
    /// The depth of the `v` or `t` element whose text is being read.
    private var valueDepth: Int?
    private var textDepth: Int?
    private var failed = false
    private var failure: AnalysisInterchangeError?

    static func read(_ source: String) throws -> WorkbookSheetReader {
        let reader = WorkbookSheetReader()
        let parser = XMLParser(data: Data(source.utf8))
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), !reader.failed, reader.depth == 0 else {
            throw AnalysisInterchangeError("Invalid worksheet XML")
        }
        if let failure = reader.failure { throw failure }
        return reader
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        depth += 1
        guard row != nil else {
            if elementName == "row" {  // lint:allow string-literal-compare a name of the XLSX format
                row = []
                rowDepth = depth
            }
            return
        }
        guard let open = cell else {
            if elementName == "c" { cell = Cell(depth: depth, type: attributeDict["t"], style: attributeDict["s"]) }
            return
        }
        if elementName == "f" {
            cell?.isFormula = true
        } else if elementName == "v", open.value == nil {
            cell?.value = ""
            valueDepth = depth
        } else if elementName == "t", open.text == nil {
            cell?.text = ""
            textDepth = depth
        }
    }
    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        if valueDepth == depth { valueDepth = nil }
        if textDepth == depth { textDepth = nil }
        if let finished = cell, finished.depth == depth {
            cell = nil
            if finished.isFormula { formulaCells += 1 }
            do {
                row?.append(try Self.value(of: finished))
            } catch {
                failure = failure ?? error
            }
        }
        if let finished = row, rowDepth == depth {
            row = nil
            rowCount += 1
            if rowCount <= Self.maximumRows { rows.append(finished) }
        }
        depth -= 1
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { append(string) }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        append(String(decoding: CDATABlock, as: UTF8.self))
    }
    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) { failed = true }

    private func append(_ string: String) {
        if valueDepth != nil { cell?.value?.append(string) }
        if textDepth != nil { cell?.text?.append(string) }
    }

    private static func value(of cell: Cell) throws(AnalysisInterchangeError) -> WorkbookCell {
        if cell.isFormula { return .null }
        let value = cell.value ?? ""
        // lint:allow string-literal-compare a name of the XLSX format
        if cell.type == "inlineStr" { return .string(cell.text ?? "") }
        if cell.type == "b" { return .bool(value == "1") }
        if value.isEmpty { return .null }
        let number = JSNumber.parse(value)
        guard cell.style == "1" else { return .number(number) }
        let serial = number < 60 ? number + 1 : number
        guard let date = InterchangeCalendar.isoDatePrefix(milliseconds: -2_209_161_600_000 + serial * 86_400_000)
        else { throw AnalysisInterchangeError("Invalid time value") }
        return .string(date)
    }
}

/// The tag, attribute and text access `importAnalysisWorkbook` needs from an XML document.
final class WorkbookXMLNode {
    enum Part {
        case text(String)
        case node(WorkbookXMLNode)
    }
    let name: String
    let attributes: [String: String]
    var parts: [Part] = []
    init(name: String, attributes: [String: String]) {
        self.name = name
        self.attributes = attributes
    }
    var textContent: String {
        parts.map { part -> String in
            switch part {
            case .text(let text): return text
            case .node(let node): return node.textContent
            }
        }.joined()
    }
    /// Descendants named `name` in document order (`getElementsByTagName`).
    func descendants(named name: String) -> [WorkbookXMLNode] {
        var found: [WorkbookXMLNode] = []
        for case .node(let child) in parts {
            if child.name == name { found.append(child) }
            found += child.descendants(named: name)
        }
        return found
    }
}

enum WorkbookXML {
    private final class Builder: NSObject, XMLParserDelegate {
        let root = WorkbookXMLNode(name: "#document", attributes: [:])
        var stack: [WorkbookXMLNode] = []
        var failed = false
        override init() {
            super.init()
            stack = [root]
        }
        func parser(
            _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let node = WorkbookXMLNode(name: elementName, attributes: attributeDict)
            stack.last?.parts.append(.node(node))
            stack.append(node)
        }
        func parser(
            _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
        ) {
            if stack.count > 1 { stack.removeLast() }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.parts.append(.text(string)) }
        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            stack.last?.parts.append(.text(String(decoding: CDATABlock, as: UTF8.self)))
        }
        func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) { failed = true }
    }

    /// The document, or nil when the source is not well-formed XML.
    static func parse(_ source: String) -> WorkbookXMLNode? {
        let builder = Builder()
        let parser = XMLParser(data: Data(source.utf8))
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = builder
        let completed = parser.parse()
        guard completed, !builder.failed, builder.stack.count == 1 else { return nil }
        return builder.root
    }
}
