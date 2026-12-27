import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The IBKR funding workbook from its file to the statement probe. Every file of
/// `parity/plans/ibkr-funding-workbooks.jsonl` is synthetic; `read` and `detected` are what
/// `readIbkrFundingWorkbook` and `detectIbkrFundingWorkbook` answered for it with SheetJS 0.20.3.
@Suite struct IbkrFundingWorkbookTests {
    private struct Recorded {
        var name: String
        var bytes: [UInt8]
        var read: WireValue
        var detected: WireValue
    }

    private static func corpus() throws -> [Recorded] {
        let file = PortfolioImportPlanParityTests.corpus.deletingLastPathComponent()
            .appendingPathComponent("ibkr-funding-workbooks.jsonl")
        return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map { line in
            let object = try PlanFixture.object(String(line))
            let data = try #require(object["file"]?.stringValue.flatMap { Data(base64Encoded: $0) })
            return Recorded(
                name: object["name"]?.stringValue ?? "", bytes: Array(data), read: object["read"] ?? .null,
                detected: object["detected"] ?? .null)
        }
    }

    private static func file(_ name: String) throws -> [UInt8] {
        try #require(try corpus().first { $0.name == name }).bytes
    }

    @Test func everyFileReadsAsItDidWithSheetJS() throws {
        let corpus = try Self.corpus()
        #expect(corpus.count == 17)
        for recorded in corpus {
            let got: WireValue
            do {
                got = .array(
                    try StatementWorkbook.fundingSheets(recorded.bytes).map { sheet in
                        .object(
                            WireObject([
                                ("sheet", .string(sheet.name)),
                                ("data", .array(sheet.rows.map { .array($0.map(IbkrFundingHistory.json)) })),
                            ]))
                    })
            } catch StatementImportError.validation(let message) {
                got = .object(WireObject([("error", .string(message))]))
            }
            #expect(PlanFixture.canonical(got) == PlanFixture.canonical(recorded.read), "\(recorded.name)")
        }
    }

    @Test func theProbeNamesTheFundingParserOnlyWhenEveryRowIsProven() throws {
        for recorded in try Self.corpus() {
            let isXLS = PortfolioUpload.format(of: recorded.bytes) == .xls
            let detected = try PortfolioImportProbeArea.probe(
                recorded.bytes, filename: isXLS ? "transactions.xls" : "transactions.xlsx",
                options: .init(encoding: "utf-8", skipRows: 0)
            ).value.detected
            #expect(detected?.presetKey?.rawValue == recorded.detected.objectValue?["presetKey"]?.stringValue, "\(recorded.name)")
            #expect(
                detected?.source.rawValue == recorded.detected.objectValue?["source"]?.stringValue,
                "\(recorded.name)")
        }
    }

    @Test(arguments: [
        ("Amount", "123.45"), ("Amount", "USD 0.00"), ("Amount", "USD 1,23.45"), ("Amount", "ZZZ 123.45"),
        ("Request Date", "2025-02-30"), ("Date Received", "2024-12-31"), ("Reference Number", ""), ("Account ID", ""),
        ("Account ID", " U0000000"), ("Account ID", "U0000001"), ("Status", ""),
    ])
    func anUnprovenRowIsNotDetected(column: String, value: String) throws {
        var workbook = try StatementWorkbook.read(try Self.file("both sheets biff8"))
        #expect(workbook.fundingDetection()?.sourceAccountIdentities == ["U0000000"])
        let index = try #require(IbkrFundingHistory.columns["Deposit"]?.firstIndex(of: column))
        try workbook.sheets[0].set(.text(value), row: 1, column: index)
        #expect(workbook.fundingDetection() == nil)
    }

    @Test func anOpenRequestIsDetectedAndLeftToTheParser() throws {
        var workbook = try StatementWorkbook.read(try Self.file("both sheets biff8"))
        try workbook.sheets[0].set(.text("Pending"), row: 1, column: 13)
        #expect(workbook.fundingDetection()?.preset == .ibkrFundingHistory)
    }

    @Test(arguments: ["both sheets biff8", "both sheets xlsx"])
    func theUploadIsAcceptedAndParsed(name: String) throws {
        let bytes = try Self.file(name)
        try PortfolioImportUploadsArea.assertUploadSupported(bytes, .ibkrFundingHistory)
        let parsed = try PortfolioAdapters.parse(bytes, PortfolioParserConfig(format: .ibkrFundingHistory))
        #expect(parsed.rows.map(\.typeRaw) == ["Deposit", "Withdrawal"])
        #expect(parsed.rows.map(\.amount) == [1234.56, 25.4])
        #expect(parsed.rows.map(\.sourceReference) == ["SYNTHETIC-DEP-1", "SYNTHETIC-WITH-1"])
    }

    @Test func aFileThatIsNoWorkbookIsRefused() {
        #expect(throws: StatementImportError.validation("IBKR funding history requires an original XLS or XLSX workbook")) {
            try PortfolioImportUploadsArea.assertUploadSupported(Array("<html></html>".utf8), .ibkrFundingHistory)
        }
    }

    /// A small file can name one large sheet hundreds of times. Reading it stops at the cell limit.
    @Test func aSheetNamedManyTimesCountsEveryTime() throws {
        func bytes(_ value: Int, _ width: Int) -> [UInt8] { (0..<width).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }
        func record(_ type: Int, _ data: [UInt8]) -> [UInt8] { bytes(type, 2) + bytes(data.count, 2) + data }
        let end = record(0x000A, [])
        func start(_ kind: Int) -> [UInt8] { record(0x0809, bytes(0x0600, 2) + bytes(kind, 2)) }
        // 2,000 cells in one sheet, named 251 times: 502,000 cells.
        let cells = (0..<2000).flatMap { record(0x027E, bytes($0, 2) + bytes(0, 2) + bytes(0, 2) + bytes(6, 4)) }
        let names = 251
        let position = start(5).count + names * record(0x0085, bytes(0, 8) + [65]).count + end.count
        let name = record(0x0085, bytes(position, 4) + [0, 0, 1, 0, 65])
        var stream = start(5) + (0..<names).flatMap { _ in name } + end + start(0x10) + cells + end
        let sectors = (stream.count + 511) / 512
        stream += [UInt8](repeating: 0, count: sectors * 512 - stream.count)
        // Sector 0 is the allocation table, sector 1 the directory, and the stream follows.
        try #require(sectors + 2 <= 128)
        let free = 0xFFFF_FFFF
        let chainEnd = 0xFFFF_FFFE
        var header = [UInt8](repeating: 0, count: 512)
        header.replaceSubrange(0..<8, with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
        header.replaceSubrange(26..<34, with: bytes(3, 2) + bytes(0xFFFE, 2) + bytes(9, 2) + bytes(6, 2))
        header.replaceSubrange(48..<52, with: bytes(1, 4))
        header.replaceSubrange(60..<64, with: bytes(chainEnd, 4))
        header.replaceSubrange(68..<72, with: bytes(chainEnd, 4))
        header.replaceSubrange(76..<512, with: bytes(0, 4) + [UInt8](repeating: 0xFF, count: 432))
        let table = (0..<128).flatMap { sector -> [UInt8] in
            let isLast = sector < 2 || sector == sectors + 1
            return bytes(sector > sectors + 1 ? free : isLast ? chainEnd : sector + 1, 4)
        }
        func entry(_ name: String, child: Int, start: Int, size: Int) -> [UInt8] {
            let text = name.utf16.flatMap { bytes(Int($0), 2) }
            return text + [UInt8](repeating: 0, count: 64 - text.count) + bytes(text.count + 2, 2) + bytes(0, 2)
                + bytes(free, 4) + bytes(free, 4) + bytes(child, 4) + [UInt8](repeating: 0, count: 36)
                + bytes(start, 4) + bytes(size, 4) + bytes(0, 4)
        }
        let directory = entry("Root Entry", child: 1, start: chainEnd, size: 0)
            + entry("Workbook", child: free, start: 2, size: stream.count) + [UInt8](repeating: 0, count: 256)
        #expect(throws: StatementWorkbook.TooManyCells.self) {
            try StatementWorkbook.read(header + table + directory + stream)
        }
    }

    /// A cut or altered file is refused or read; it never stops the app.
    @Test func damagedFilesAreRefusedWithoutATrap() throws {
        let original = try Self.file("both sheets biff8")
        for count in stride(from: 8, to: original.count, by: 61) {
            _ = try? StatementWorkbook.read(Array(original.prefix(count)))
        }
        var state: UInt64 = 1
        func random(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % bound
        }
        for _ in 0..<1500 {
            var bytes = original
            for _ in 0...random(4) { bytes[8 + random(bytes.count - 8)] = UInt8([0, 1, 0x7F, 0x80, 0xFE, 0xFF][random(6)]) }
            _ = try? StatementWorkbook.fundingSheets(bytes)
            _ = try? StatementWorkbook.read(bytes).fundingDetection()
        }
    }
}
