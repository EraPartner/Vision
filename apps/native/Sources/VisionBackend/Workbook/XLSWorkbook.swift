import Foundation

/// The legacy XLS reader (BIFF8, [MS-XLS]): every sheet's cells, and the facts that make a
/// workbook unsafe as a statement. It replaces SheetJS, which the TypeScript backend uses for
/// the IBKR funding workbook only. BIFF5 and older files are unreadable here.
enum XLSWorkbook {
    typealias Unreadable = CompoundFile.Unreadable

    /// [MS-XLS] 2.3 record numbers.
    private enum Record {
        static let formula = 0x0006
        static let endOfFile = 0x000A
        static let filePass = 0x002F
        static let `continue` = 0x003C
        static let worksheetOptions = 0x0081
        static let boundSheet = 0x0085
        static let multipleRK = 0x00BD
        static let richString = 0x00D6
        static let mergedCells = 0x00E5
        static let sharedStrings = 0x00FC
        static let sharedStringCell = 0x00FD
        static let dimensions = 0x0200
        static let number = 0x0203
        static let label = 0x0204
        static let booleanOrError = 0x0205
        static let rk = 0x027E
        static let beginningOfFile = 0x0809
    }

    private static let biff8 = 0x0600
    private static let worksheetSubstream = 0x0010

    static func read(_ bytes: [UInt8]) throws -> StatementWorkbook {
        let file = try CompoundFile(bytes)
        guard let stream = try file.stream("Workbook") else { throw Unreadable(reason: "no Workbook stream") }
        var records = Records(stream)
        guard let first = try records.next(), first.type == Record.beginningOfFile, first.u16(0) == biff8 else {
            throw Unreadable(reason: "not BIFF8")
        }
        var bound: [(position: Int, hidden: Bool, name: String)] = []
        var strings: [String] = []
        globals: while let record = try records.next() {
            switch record.type {
            case Record.endOfFile: break globals
            case Record.filePass: throw Unreadable(reason: "encrypted")
            case Record.boundSheet:
                guard let position = record.u32(0), let state = record.u8(4), let count = record.u8(6) else {
                    throw Unreadable(reason: "short sheet record")
                }
                var text = TextReader([record.data.dropFirst(7)])
                bound.append((Int(position), state & 3 != 0, try text.characters(count)))
            case Record.sharedStrings:
                strings = try sharedStrings([record.data] + (try records.continuations()))
            default: break  // lint:allow switch-default the file holds many more record types
            }
        }
        // Sheets stand in the order of their position in the stream, as SheetJS lists them.
        // Many names can point at one position, so the limit counts the cells of all of them.
        var cells = 0
        let sheets = try bound.sorted { $0.position < $1.position }.map { entry in
            var sheet = try self.sheet(stream, at: entry.position, strings: strings)
            cells += sheet.cells.count
            guard cells <= PortfolioUpload.maxWorkbookCells else { throw StatementWorkbook.TooManyCells() }
            sheet.name = entry.name
            sheet.isHidden = entry.hidden
            return sheet
        }
        return StatementWorkbook(hasMacros: file.contains("_VBA_PROJECT_CUR"), sheets: sheets)
    }

    private static func sheet(_ stream: [UInt8], at position: Int, strings: [String]) throws -> StatementWorkbook.Sheet {
        var records = Records(stream, at: position)
        guard let first = try records.next(), first.type == Record.beginningOfFile, first.u16(0) == biff8 else {
            throw Unreadable(reason: "sheet outside the stream")
        }
        var sheet = StatementWorkbook.Sheet()
        sheet.isWorksheet = first.u16(2) == worksheetSubstream
        var depth = 1
        while depth > 0 {
            guard let record = try records.next() else { throw Unreadable(reason: "sheet without an end") }
            switch record.type {
            // An embedded chart is a substream of its own inside the sheet.
            case Record.beginningOfFile: depth += 1
            case Record.endOfFile: depth -= 1
            default: if depth == 1 { try read(record, &records, strings, into: &sheet) }  // lint:allow switch-default the file holds many more record types
            }
        }
        return sheet
    }

    private static func read(
        _ record: Records.Record, _ records: inout Records, _ strings: [String], into sheet: inout StatementWorkbook.Sheet
    ) throws {
        func required<T>(_ value: T?) throws -> T {
            guard let value else { throw Unreadable(reason: "short record") }
            return value
        }
        func place(_ value: StatementWorkbook.Cell) throws {
            try sheet.set(value, row: try required(record.u16(0)), column: try required(record.u16(2)))
        }
        switch record.type {
        case Record.worksheetOptions:
            // `fDialog`: a dialog sheet is written as a worksheet with this flag.
            if try required(record.u16(0)) & 0x10 != 0 { sheet.isWorksheet = false }
        case Record.dimensions:
            let rows = (Int(try required(record.u32(0))), Int(try required(record.u32(4))))
            let columns = (try required(record.u16(8)), try required(record.u16(10)))
            // The last row and column are exclusive; an empty sheet has none.
            if rows.1 > 0, columns.1 > 0 {
                sheet.extend(row: rows.0, column: columns.0)
                sheet.extend(row: rows.1 - 1, column: columns.1 - 1)
            }
        case Record.mergedCells: if try required(record.u16(0)) > 0 { sheet.hasMergedCells = true }
        case Record.formula: try place(.formula)
        case Record.number: try place(.number(Double(bitPattern: try required(record.u64(6)))))
        case Record.rk: try place(.number(rk(try required(record.u32(6)))))
        case Record.multipleRK:
            let count = (record.data.count - 6) / 6
            for index in 0..<max(0, count) {
                try sheet.set(
                    .number(rk(try required(record.u32(4 + index * 6 + 2)))), row: try required(record.u16(0)),
                    column: try required(record.u16(2)) + index)
            }
        case Record.booleanOrError:
            let value = try required(record.u8(6))
            try place(try required(record.u8(7)) == 0 ? .boolean(value != 0) : .unsupported)
        case Record.sharedStringCell:
            let index = Int(try required(record.u32(6)))
            guard index < strings.count else { throw Unreadable(reason: "string outside the table") }
            try place(.text(strings[index]))
        case Record.label, Record.richString:
            let count = try required(record.u16(6))
            var text = TextReader([record.data.dropFirst(8)] + (try records.continuations()))
            try place(.text(count == 0 ? "" : try text.characters(count)))
        default: break  // lint:allow switch-default the file holds many more record types
        }
    }

    /// `RkNumber`: a 30-bit integer or the high bits of a double, optionally in hundredths.
    private static func rk(_ raw: UInt32) -> Double {
        let value =
            raw & 2 != 0 ? Double(Int32(bitPattern: raw) >> 2) : Double(bitPattern: UInt64(raw & 0xFFFF_FFFC) << 32)
        return raw & 1 != 0 ? value / 100 : value
    }

    private static func sharedStrings(_ segments: [ArraySlice<UInt8>]) throws -> [String] {
        var reader = TextReader(segments)
        _ = try reader.number(4)
        let count = try reader.number(4)
        var strings: [String] = []
        while strings.count < count, !reader.isAtEnd { strings.append(try reader.richString()) }
        return strings
    }

    // MARK: - Records

    /// The records of a workbook stream: a type, a length and that many bytes.
    private struct Records {
        struct Record {
            var type: Int
            var data: ArraySlice<UInt8>

            func u8(_ at: Int) -> Int? { at < data.count ? Int(data[data.startIndex + at]) : nil }
            func u16(_ at: Int) -> Int? {
                guard let low = u8(at), let high = u8(at + 1) else { return nil }
                return low | high << 8
            }
            func u32(_ at: Int) -> UInt32? {
                guard let low = u16(at), let high = u16(at + 2) else { return nil }
                return UInt32(low) | UInt32(high) << 16
            }
            func u64(_ at: Int) -> UInt64? {
                guard let low = u32(at), let high = u32(at + 4) else { return nil }
                return UInt64(low) | UInt64(high) << 32
            }
        }

        private let stream: [UInt8]
        private var offset: Int

        init(_ stream: [UInt8], at offset: Int = 0) {
            self.stream = stream
            self.offset = offset
        }

        /// The next record, or nil at the end of the stream.
        mutating func next() throws -> Record? {
            guard offset + 4 <= stream.count else { return nil }
            let start = offset + 4
            let end = start + LittleEndian.u16(stream, offset + 2)
            guard end <= stream.count else { throw Unreadable(reason: "record outside the stream") }
            defer { offset = end }
            return Record(type: LittleEndian.u16(stream, offset), data: stream[start..<end])
        }

        /// The data of the `Continue` records that follow, each a segment of its own.
        mutating func continuations() throws -> [ArraySlice<UInt8>] {
            var segments: [ArraySlice<UInt8>] = []
            while offset + 4 <= stream.count, LittleEndian.u16(stream, offset) == XLSWorkbook.Record.continue,
                let record = try next()
            { segments.append(record.data) }
            return segments
        }
    }

    // MARK: - Text

    /// Reads strings that can run on into `Continue` records. A character run that does so has
    /// its width given again by a flag byte at the start of the next segment.
    private struct TextReader {
        private var segments: [ArraySlice<UInt8>]
        private var segment = 0

        init(_ segments: [ArraySlice<UInt8>]) { self.segments = segments }

        private mutating func advance() {
            while segment < segments.count, segments[segment].isEmpty { segment += 1 }
        }

        var isAtEnd: Bool { segments[min(segment, segments.count)...].allSatisfy(\.isEmpty) }

        private mutating func byte() throws -> UInt8 {
            advance()
            guard segment < segments.count, let byte = segments[segment].popFirst() else {
                throw Unreadable(reason: "string outside its record")
            }
            return byte
        }

        mutating func number(_ width: Int) throws -> Int {
            var value = 0
            for position in 0..<width { value |= Int(try byte()) << (8 * position) }
            return value
        }

        private mutating func skip(_ count: Int) throws {
            var left = count
            while left > 0 {
                advance()
                guard segment < segments.count else { throw Unreadable(reason: "string outside its record") }
                let taken = min(left, segments[segment].count)
                segments[segment].removeFirst(taken)
                left -= taken
            }
        }

        /// A flag byte and `count` characters.
        mutating func characters(_ count: Int) throws -> String {
            try characters(count, isWide: try byte() & 1 != 0)
        }

        private mutating func characters(_ count: Int, isWide: Bool) throws -> String {
            var isWide = isWide
            var units: [UInt16] = []
            while units.count < count {
                if segment < segments.count, segments[segment].isEmpty { isWide = try byte() & 1 != 0 }
                units.append(UInt16(try number(isWide ? 2 : 1)))
            }
            return String(decoding: units, as: UTF16.self)
        }

        /// `XLUnicodeRichExtendedString`: the text, without its formatting runs and phonetic data.
        mutating func richString() throws -> String {
            let count = try number(2)
            let flags = try byte()
            let runs = flags & 0x08 != 0 ? try number(2) : 0
            let extended = flags & 0x04 != 0 ? try number(4) : 0
            let text = try characters(count, isWide: flags & 1 != 0)
            try skip(runs * 4 + extended)
            return text
        }
    }
}
