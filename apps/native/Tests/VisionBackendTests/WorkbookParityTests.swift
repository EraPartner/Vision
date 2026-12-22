import Foundation
import Testing

@testable import VisionBackend

/// Replays `parity/plans/workbook.jsonl`: the XLSX reader (`packages/shared-utils/src/xlsx`),
/// the workbook checks of `portfolioUpload.ts`, and the adapters that read a workbook, with
/// what the TypeScript answered (the retired TypeScript plan recorder (frozen, ADR-280)). A workbook travels as base64.
@Suite struct WorkbookParityTests {
    static let corpus = PortfolioImportPlanParityTests.corpus
        .deletingLastPathComponent().appendingPathComponent("workbook.jsonl")

    private struct UnknownOperation: Error { let name: String }

    private static func text(_ units: [UInt16]) -> WireValue { .string(String(decoding: units, as: UTF16.self)) }

    private static func bytes(_ value: WireValue?) -> [UInt8] {
        Array(Data(base64Encoded: value?.stringValue ?? "") ?? Data())
    }

    private static func number(_ value: Double) -> WireValue {
        value.isFinite ? .number(value) : .string(NumberText.text(value))
    }

    private static func cell(_ cell: XLSXCell?) -> WireValue {
        switch cell {
        case nil: return .null
        case .text(let text): return .string(text)
        case .number(let raw): return .object(WireObject([("type", .string("number")), ("raw", .string(raw))]))
        case .boolean(let value): return .bool(value)
        case .date(let time): return .object(WireObject([("date", number(time))]))
        }
    }

    private static func items(_ value: WireValue?) -> [WireValue] {
        if case .array(let items)? = value { return items }
        return []
    }

    private static func grid(_ rows: [[XLSXCell?]]) -> WireValue { .array(rows.map { .array($0.map(cell)) }) }

    private static func failure(_ kind: String, _ message: String? = nil) -> WireValue {
        .object(WireObject([("error", .string(kind))] + (message.map { [("message", .string($0))] } ?? [])))
    }

    static func evaluate(_ op: [WireValue], recorded: WireValue?) throws -> WireValue {
        func at(_ index: Int) -> WireValue? { op.count > index && op[index] != .null ? op[index] : nil }
        let name = op.first?.stringValue ?? ""
        do {
            switch name {
            case "xml":
                var events: [WireValue] = []
                var handlers = XLSXMarkup.Handlers()
                handlers.open = { tag, attributes in
                    let entries = attributes.names.map { WireValue.array([text($0), text(attributes[units: $0] ?? [])]) }
                    events.append(.array([.string("open"), text(tag), .array(entries)]))
                }
                handlers.close = { tag in events.append(.array([.string("close"), text(tag)])) }
                handlers.text = { value in events.append(.array([.string("text"), text(value)])) }
                do {
                    try XLSXMarkup.parse(Array((at(1)?.stringValue ?? "").utf16), handlers)
                } catch is XLSXMarkup.Failure {
                    return .object(WireObject([("error", .string("invalid")), ("events", .array(events))]))
                }
                return .object(WireObject([("events", .array(events))]))
            case "dateFormat": return .bool(XLSXWorkbook.isDateFormat(Array((at(1)?.stringValue ?? "").utf16)))
            case "serial":
                let serial = at(1).map { $0.stringValue.map(NumberText.fromString) ?? $0.wireNumber } ?? .nan
                return number(XLSXWorkbook.serialTime(serial, epoch1904: at(2) == .bool(true)))
            case "sheets":
                guard let sheets = try? XLSXWorkbook.read(bytes(at(1)), trim: at(2) != .bool(false)) else {
                    return failure("unreadable")
                }
                return .array(sheets.map { .object(WireObject([("sheet", .string($0.name)), ("data", grid($0.rows))])) })
            case "bounded":
                try PortfolioUpload.assertBounded(bytes(at(1)))
                return .bool(true)
            case "portfolioWorkbook":
                let read = try PortfolioUpload.workbook(bytes(at(1)))
                return .array(
                    read.sheets.map {
                        .object(
                            WireObject([
                                ("sheet", .string($0.name)), ("sourceFileHash", .string(read.sourceFileHash)),
                                ("data", grid($0.rows)),
                            ]))
                    })
            case "saxo":
                return try PortfolioAdapters.parse(
                    bytes(at(1)), PortfolioParserConfig(format: .saxoTransactionHistory)
                ).jsonValue
            case "ibkrFunding":
                let sheets = try StatementWorkbook.fundingSheets(bytes(at(1)))
                var result: WireValue
                do {
                    result = try IbkrFundingHistory.parse(sheets).jsonValue
                } catch let error as StatementImportError {
                    guard case .validation(let message) = error else { throw error }
                    result = failure("validation", message)
                }
                let wire = sheets.map { sheet -> WireValue in
                    let rows = sheet.rows.map { row in WireValue.array(row.map(IbkrFundingHistory.json)) }
                    return .object(
                        WireObject([
                            ("sheet", .string(sheet.name)), ("data", .array(rows)),
                            ("sourceFileHash", .string(sheet.sourceFileHash)), ("sourceFormat", .string(sheet.sourceFormat)),
                        ]))
                }
                return .object(WireObject([("sheets", .array(wire)), ("result", result)]))
            default: throw UnknownOperation(name: name)
            }
        } catch let error as StatementImportError {
            switch error {
            case .validation(let message): return failure("validation", message)
            case .failed(let message): return failure("failed", message)
            case .contract: return failure("contract")
            }
        }
    }

    @Test func everyRecordedAnswerIsReproduced() throws {
        let lines = try String(contentsOf: Self.corpus, encoding: .utf8).split(separator: "\n")
        var failures: [String] = []
        var mismatches = 0
        for (index, line) in lines.enumerated() {
            let recorded = try PlanFixture.object(String(line))
            guard case .array(let op)? = recorded["op"] else { continue }
            let got = PlanFixture.canonical(try Self.evaluate(op, recorded: recorded["r"]))
            let want = PlanFixture.canonical(recorded["r"] ?? .null)
            // By code unit: Swift's `==` takes canonically equivalent text for equal.
            if !got.utf8.elementsEqual(want.utf8) {
                mismatches += 1
                if failures.count < 12 {
                    failures.append(
                        "line \(index + 1) \(String(line.prefix(160)))\n  want \(want.prefix(700))\n  got  \(got.prefix(700))")
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(lines.count)\n\(failures.joined(separator: "\n"))")
        #expect(lines.count > 300)
    }
}
