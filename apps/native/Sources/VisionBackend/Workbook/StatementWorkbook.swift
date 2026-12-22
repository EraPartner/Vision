import Foundation

/// A workbook read as primary financial evidence: its cells as the file stores them, and
/// everything that disqualifies it (`readIbkrFundingWorkbook` of `lib/portfolioUpload.ts`,
/// which reads the file with SheetJS). `XLSXWorkbook` reads the Saxo workbook and does not
/// report formulas, merged cells, hidden sheets or macros; this does.
struct StatementWorkbook: Equatable, Sendable {
    enum Cell: Equatable, Sendable {
        case text(String)
        case number(Double)
        case boolean(Bool)
        case formula
        /// An error value, or a type no statement uses.
        case unsupported
    }

    struct Position: Hashable, Sendable {
        var row: Int
        var column: Int
    }

    struct Sheet: Equatable, Sendable {
        var name = ""
        var isHidden = false
        var isWorksheet = true
        var hasMergedCells = false
        /// The range the sheet declares; an XLS sheet's grows with its cells.
        private(set) var first: Position?
        private(set) var last: Position?
        private(set) var cells: [Position: Cell] = [:]

        mutating func extend(row: Int, column: Int) {
            first = Position(row: min(first?.row ?? row, row), column: min(first?.column ?? column, column))
            last = Position(row: max(last?.row ?? row, row), column: max(last?.column ?? column, column))
        }

        mutating func set(_ cell: Cell, row: Int, column: Int, extending: Bool = true) throws {
            if extending { extend(row: row, column: column) }
            cells[Position(row: row, column: column)] = cell
            guard cells.count <= PortfolioUpload.maxWorkbookCells else { throw TooManyCells() }
        }
    }

    struct TooManyCells: Error {}

    var hasMacros: Bool
    var sheets: [Sheet]

    /// The highest number of columns a funding sheet can declare.
    static let maximumColumns = 100

    // MARK: - The funding workbook

    /// `readIbkrFundingWorkbook(filePath)`: the sheets of an original XLS or XLSX export.
    static func fundingSheets(_ bytes: [UInt8]) throws -> [IbkrFundingHistory.Sheet] {
        func fail(_ message: String) -> StatementImportError { .validation(message) }
        let format = PortfolioUpload.format(of: bytes)
        guard format != .csv else { throw fail("IBKR funding history requires an original XLS or XLSX workbook") }
        guard bytes.count <= PortfolioUpload.maxUploadBytes else { throw fail("File size exceeds maximum of 50MB") }
        let workbook: StatementWorkbook
        do {
            workbook = try read(bytes)
        } catch let error as StatementImportError {
            throw error
        } catch is TooManyCells {
            throw fail("IBKR funding workbook exceeds safe cell limits")
        } catch {
            throw fail("IBKR funding workbook could not be read safely")
        }
        guard workbook.hasSupportedSheets else {
            throw fail("IBKR funding workbook contains unsupported sheets or macros")
        }
        let hash = SHA256Digest.hex(bytes)
        var cellCount = 0
        return try workbook.sheets.map { sheet in
            guard let last = sheet.last, sheet.isWorksheet, !sheet.hasMergedCells else {
                throw fail("IBKR funding workbook contains an unsupported sheet layout")
            }
            guard sheet.isWithinLimits(&cellCount) else {
                throw fail("IBKR funding workbook exceeds safe cell limits")
            }
            guard !sheet.cells.contains(where: { $0.value == .formula || $0.key.row > last.row || $0.key.column > last.column })
            else { throw fail("IBKR funding workbook contains formulas or cells outside its declared range") }
            let rows = try sheet.grid { cell -> IbkrFundingHistory.Cell in
                switch cell {
                case .text(let text): return .text(text)
                case .boolean(let flag): return .boolean(flag)
                case .number(let number) where number.isFinite: return .number(NumberText.text(number))
                case .number, .formula, .unsupported:
                    throw fail("IBKR funding workbook contains an unsupported cell type")
                }
            }
            return IbkrFundingHistory.Sheet(
                name: sheet.name, rows: rows, sourceFileHash: hash, sourceFormat: format == .xls ? "xls" : "xlsx")
        }
    }

    /// `assertBoundedWorkbook` for a ZIP archive, then either reader.
    static func read(_ bytes: [UInt8]) throws -> StatementWorkbook {
        guard PortfolioUpload.format(of: bytes) == .xlsx else { return try XLSWorkbook.read(bytes) }
        try PortfolioUpload.assertBounded(bytes)
        return try XLSXWorkbook.statement(bytes)
    }

    /// One or two visible sheets of different names, and no macros.
    var hasSupportedSheets: Bool {
        !hasMacros && (1...2).contains(sheets.count) && !sheets.contains(where: \.isHidden)
            && Set(sheets.map { Array($0.name.utf16) }).count == sheets.count
    }
}

extension StatementWorkbook.Sheet {
    /// Starts at A1 and declares no more cells than a statement can hold, with the sheets before it.
    func isWithinLimits(_ cellCount: inout Int) -> Bool {
        guard let first, let last else { return false }
        cellCount += (last.row + 1) * (last.column + 1)
        return first.row == 0 && first.column == 0 && last.column < StatementWorkbook.maximumColumns
            && cellCount <= PortfolioUpload.maxWorkbookCells
    }

    /// The declared range as rows, nil where the file has no value.
    func grid<Value>(_ value: (StatementWorkbook.Cell) throws -> Value) rethrows -> [[Value?]] {
        guard let last else { return [] }
        return try (0...last.row).map { row in
            try (0...last.column).map { column in
                try cells[StatementWorkbook.Position(row: row, column: column)].map(value)
            }
        }
    }
}

// MARK: - XLSX

extension XLSXWorkbook {
    private static let macroContentType = "application/vnd.ms-office.vbaProject"

    /// The same archive parts as `read`, with the facts a statement is refused for.
    static func statement(_ bytes: [UInt8]) throws -> StatementWorkbook {
        do {
            let parts = try xmlParts(bytes)
            func required(_ name: Units) throws -> Units {
                guard let content = parts[name] else { throw Unreadable(reason: "missing part") }
                return decodeUTF8(content)
            }
            var hasMacros = false
            var handlers = XLSXMarkup.Handlers()
            handlers.open = { _, attributes in
                if attributes.text("ContentType") == macroContentType { hasMacros = true }
            }
            try XLSXMarkup.parse(try required(units("[Content_Types].xml")), handlers)

            var targets: [Units: (path: Units, isWorksheet: Bool)] = [:]
            var stringsPath = units("xl/sharedStrings.xml")
            handlers.open = { name, attributes in
                guard name == units("Relationship"), let type = attributes.text("Type"), let target = attributes["Target"]
                else { return }
                if type.hasSuffix("/sharedStrings") { stringsPath = relationTarget(target) }
                if let relation = attributes["Id"] {
                    targets[relation] = (relationTarget(target), type.hasSuffix("/worksheet"))
                }
            }
            try XLSXMarkup.parse(try required(units("xl/_rels/workbook.xml.rels")), handlers)

            var listed: [(name: String, isHidden: Bool, relation: Units?)] = []
            handlers.open = { name, attributes in
                guard name == units("sheet"), let title = attributes.text("name") else { return }
                listed.append((title, ["hidden", "veryHidden"].contains(attributes.text("state")), attributes["id"]))
            }
            try XLSXMarkup.parse(try required(units("xl/workbook.xml")), handlers)

            let strings = parts[stringsPath] == nil ? [] : try sharedStrings(try required(stringsPath)).map(text)
            let sheets = try listed.map { entry in
                guard let relation = entry.relation, let target = targets[relation] else {
                    throw Unreadable(reason: "sheet without a part")
                }
                var sheet = try statementSheet(try required(target.path), strings: strings)
                sheet.name = entry.name
                sheet.isHidden = entry.isHidden
                sheet.isWorksheet = target.isWorksheet
                return sheet
            }
            return StatementWorkbook(hasMacros: hasMacros, sheets: sheets)
        } catch let error as XLSXMarkup.Failure {
            throw Unreadable(reason: error.message)
        }
    }

    /// The worksheet elements a statement is read from.
    private enum Element: String {
        case dimension, mergeCell, row
        case cell = "c"
        case value = "v"
        case formula = "f"
        case inlineString = "is"
        case text = "t"
        case phonetic = "rPh"
    }

    /// `ST_CellType`, without the error and date types no statement uses.
    private enum CellType: String {
        case number = "n"
        case sharedString = "s"
        case formulaString = "str"
        case inlineString = "inlineStr"
        case boolean = "b"
    }

    /// One `<c>` element while it is open.
    private struct OpenCell {
        var type: String
        var row: Int
        var column: Int
        var value: Units?
        var inline: Units?
        var hasFormula = false
    }

    private static func statementSheet(_ xml: Units, strings: [String]) throws -> StatementWorkbook.Sheet {
        var sheet = StatementWorkbook.Sheet()
        var declared = false
        var cell: OpenCell?
        var row = -1
        var column = -1
        // The element whose text belongs to the cell; phonetic text does not.
        var inValue = false
        var inText = false
        var inPhonetic = false
        var handlers = XLSXMarkup.Handlers()
        handlers.open = { name, attributes in
            switch Element(rawValue: text(name)) {
            case .dimension:
                // A single-cell reference says nothing reliable: many writers leave it at A1.
                let corners = (attributes["ref"] ?? []).split(separator: 58).map { cellAddress(Array($0)) }
                if corners.count == 2, let first = corners[0], let last = corners[1], first.row <= last.row,
                    first.column <= last.column
                {
                    declared = true
                    sheet.extend(row: first.row, column: first.column)
                    sheet.extend(row: last.row, column: last.column)
                }
            case .mergeCell: sheet.hasMergedCells = true
            case .row:
                row = attributes.text("r").flatMap(Int.init).map { $0 - 1 } ?? row + 1
                column = -1
            case .cell:
                let place = attributes["r"].flatMap(cellAddress)
                column = place?.column ?? column + 1
                cell = OpenCell(type: attributes.text("t") ?? "n", row: place?.row ?? row, column: column)
            case .value: inValue = true
            case .formula: cell?.hasFormula = true
            case .inlineString: cell?.inline = []
            case .text: inText = true
            case .phonetic: inPhonetic = true
            case nil: break
            }
        }
        handlers.text = { characters in
            if inValue {
                let value = cell?.value ?? []
                cell?.value = value + characters
            }
            if inText, !inPhonetic { cell?.inline?.append(contentsOf: characters) }
        }
        handlers.close = { name in
            switch Element(rawValue: text(name)) {
            case .value: inValue = false
            case .text: inText = false
            case .phonetic: inPhonetic = false
            case .cell:
                if let open = cell, let value = try statementCell(open, strings: strings) {
                    guard open.row >= 0 else { throw Unreadable(reason: "cell address") }
                    try sheet.set(value, row: open.row, column: open.column, extending: !declared)
                }
                cell = nil
            case .dimension, .mergeCell, .row, .formula, .inlineString, nil: break
            }
        }
        try XLSXMarkup.parse(xml, handlers)
        return sheet
    }

    /// A cell's value, or nil for one that has only a style. A date is the number it is stored as.
    private static func statementCell(_ cell: OpenCell, strings: [String]) throws -> StatementWorkbook.Cell? {
        if cell.hasFormula { return .formula }
        let value = cell.value.map(text)
        switch CellType(rawValue: cell.type) {
        case .inlineString: return .text(text(cell.inline ?? []))
        case .formulaString: return .text(value ?? "")
        case .number: return value.map { .number(NumberText.fromString($0)) }
        case .sharedString:
            guard let value else { return nil }
            guard let index = Int(value), strings.indices.contains(index) else {
                throw Unreadable(reason: "string outside the table")
            }
            return .text(strings[index])
        case .boolean: return .boolean(value == "1" || value == "true")  // lint:allow string-literal-compare an xsd:boolean
        case nil: return .unsupported
        }
    }

    /// "B12" as a row and column from zero, or nil for any other text.
    private static func cellAddress(_ reference: Units) -> (row: Int, column: Int)? {
        let letters = reference.prefix { $0 >= 65 && $0 <= 90 }
        guard (1...3).contains(letters.count), let row = Int(text(Array(reference.dropFirst(letters.count)))),
            (1...1_048_576).contains(row)
        else { return nil }
        return (row - 1, letters.reduce(0) { $0 * 26 + Int($1) - 64 } - 1)
    }
}
