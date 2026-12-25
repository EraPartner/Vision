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
