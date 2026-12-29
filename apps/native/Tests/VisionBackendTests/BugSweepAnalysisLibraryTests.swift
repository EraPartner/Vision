import Foundation
import Testing
@testable import VisionBackend
@testable import VisionNativeCore

/// The library of saved analyses, the edits a local model proposes for them, and the monitors
/// (bug sweep, area A11), through the service the app uses.
@Suite struct BugSweepAnalysisLibraryTests {
    typealias Seed = BugSweepAccountsTests
    typealias Payees = BugSweepPayeesTests

    /// Three rows of one account: 24,000 out in 2024, 100 and 30 out in 2025.
    static let rows = [
        Seed.account(1), Payees.transaction(1, "2024-03-01", "-24000"), Payees.transaction(2, "2025-03-01", "-100"),
        Payees.transaction(3, "2025-04-01", "-30"),
    ]
    static let named = "UPDATE accounts SET display_name = 'Main ' || id"

    struct Library {
        let database: BackendDatabase
        let service: BackendAnalysisService
        /// Noon in Brussels on 2026-06-15, moved by hand.
        let clock = ParityTests.StepClock(noon)
        static let noon: Int64 = 1_781_517_600_000

        init(_ seed: [String] = rows) throws {
            let file = try ParityTests.migratedDatabase(seed: [AstraReport4BackendTests.recipients] + seed)
            let clock = clock
            database = BackendDatabase(path: file.path, time: ParityTests.recorderTime, wall: { clock.instant() })
            service = BackendAnalysisService(
                dependencies: InProcessBackend.AppDependencies(
                    database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
        }

        /// The total of the money spent since a day, or the fields given.
        @discardableResult func save(
            _ id: SavedAnalysisID? = nil, name: String = "Spending", since day: String = "2024-01-01",
            with fields: String = ""
        ) async throws -> AnalysisSaved {
            try await service.analysisSave(
                id: id,
                input: BugSweepAnalysisLibraryTests.value(
                    #"{"name":"\#(name)","workspace":"budgeting","refreshMode":"live","sourceReferences":["note"],"#
                        + #""parameters":{"formulaModel":{"formulas":[],"assumptions":[],"assumptionValues":{}}},"#
                        + #""charts":[{"kind":"bar","x":"currency","y":["sum_amount"]}],\#(fields)"#
                        + #""querySpec":{"mode":"visual","plan":{"datasetId":"transactions","fields":["currency"],"#
                        + #""groups":["currency"],"measures":["sum_amount"],"limit":50,"#
                        + #""filters":[{"fieldId":"transaction_date","operator":"gte","value":"\#(day)"}]}}}"#))
        }

        func only() async throws -> AnalysisSaved {
            let all = try await service.analysisSaved(workspace: nil)
            #expect(all.count == 1)
            return try #require(all.first)
        }

        func proposal(_ saved: AnalysisSaved, _ operations: String) throws -> AnalysisEditProposal {
            try BugSweepAnalysisLibraryTests.value(
                #"{"schemaVersion":1,"savedAnalysisId":"\#(saved.id.rawValue)","baseVersion":\#(saved.version),"#
                    + #""rationale":"As asked","operations":[\#(operations)]}"#
            ).decode(AnalysisEditProposal.self)
        }
    }

    static func value(_ json: String) throws -> TaxValue {
        try JSONDecoder().decode(TaxValue.self, from: Data(json.utf8))
    }

    // MARK: - A null in a proposal (A11-3)

    /// "Remove the chart" answered with a null: the preview shows no charts, the applied analysis has
    /// none, and the library still opens.
    @Test(arguments: [
        #"{"op":"replace","path":"/charts","value":null}"#, #"{"op":"add","path":"/charts","value":null}"#,
        #"{"op":"remove","path":"/charts"}"#,
    ])
    func aProposalWithoutChartsKeepsTheLibrary(operation: String) async throws {
        let library = try Library()
        let proposal = try library.proposal(try await library.save(), operation)
        let preview = try await library.service.analysisPreviewProposal(proposal)
        #expect(preview.proposal == proposal)
        #expect(preview.after["charts"] == .array([]))
        #expect(try await library.service.analysisApplyProposal(proposal).charts.isEmpty)
        #expect(try await library.only().charts.isEmpty)
    }

    /// The same for the formulas, which the update would keep.
    @Test(arguments: [
        #"{"op":"replace","path":"/parameters/formulaModel/formulas","value":null}"#,
        #"{"op":"remove","path":"/parameters/formulaModel/formulas"}"#,
    ])
    func aProposalWithoutFormulasRemovesThem(operation: String) async throws {
        let library = try Library()
        let saved = try await library.save(
            with: #""formulas":[{"id":"double","label":"Double","scope":"row","expression":"sum_amount * 2","#
                + #""resultType":"decimal"}],"#)
        #expect(saved.parameters["formulaModel"]?["formulas"]?.arrayValue?.count == 1)
        let applied = try await library.service.analysisApplyProposal(library.proposal(saved, operation))
        #expect(applied.parameters["formulaModel"]?["formulas"] == .array([]))
    }

    /// An add or replace without a value is not a null: it is refused, also from the local model.
    @Test func aProposalNeedsAValue() async throws {
        let library = try Library()
        let saved = try await library.save()
        for operation in [#"{"op":"replace","path":"/charts"}"#, #"{"op":"add","path":"/charts/-"}"#] {
            await #expect(throws: (any Error).self) {
                try await library.service.analysisPreviewProposal(library.proposal(saved, operation))
            }
            #expect(throws: BackendHTTPError.self) {
                try AnalysisProposals.contractProposal(
                    #"{"rationale":"r","operations":[\#(operation)]}"#, savedAnalysisId: "a", baseVersion: 1)
            }
        }
        #expect(try await library.only().charts.count == 1)
    }

    /// A row that an earlier version stored with nulls opens again, and saving it stores lists.
    @Test func aStoredNullReadsAsAnEmptyList() async throws {
        let library = try Library()
        let saved = try await library.save()
        try await library.database.run { session in
            _ = try session.write("UPDATE saved_analyses SET charts_json = 'null', source_references_json = 'null'")
        }
        let read = try await library.only()
        #expect(read.charts.isEmpty)
        #expect(read.sourceReferences.isEmpty)
        let renamed = try await library.service.analysisSave(
            id: saved.id,
            input: Self.value(
                #"{"name":"Renamed","charts":null,"querySpec":{"mode":"visual","plan":{"datasetId":"accounts","#
                    + #""fields":["display_name"]}}}"#))
        #expect(renamed.charts.isEmpty)
        let stored = try await library.database.run { session in
            try session.row("SELECT charts_json AS v FROM saved_analyses")?.optionalText("v")
        }
        #expect(stored == "[]")
    }

    // MARK: - The result of an older version (A11-4)

    static func total(_ saved: AnalysisSaved) throws -> Decimal? {
        let value = try #require(saved.lastResult?.rows.first?["sum_amount"])
        return Decimal(string: value.stringValue ?? "")
    }

    /// After an edit or a restore the library still holds the older version's numbers: opened, they
    /// are marked as outdated and the chart keeps its columns. A new run makes them current, a rename
    /// leaves them so.
    @MainActor @Test func anOlderVersionsResultIsOutdated() async throws {
        let library = try Library()
        let id = try await library.save().id
        func open() async throws -> (outdated: Bool, total: Decimal?, chart: TaxValue) {
            let model = AnalysisModel(service: library.service)
            let saved = try await library.only()
            model.selectSaved(saved)
            return (model.queryOutdated, try Self.total(saved), model.chartSpec["x"] ?? .null)
        }
        _ = try await library.service.analysisRunSaved(id: id)
        #expect(try await open() == (false, -24130, .string("currency")))
        try await library.save(id, since: "2025-01-01")
        #expect(try await open() == (true, -24130, .string("currency")))
        _ = try await library.service.analysisRunSaved(id: id)
        #expect(try await open() == (false, -130, .string("currency")))
        try await library.save(id, name: "This year", since: "2025-01-01")
        #expect(try await open() == (false, -130, .string("currency")))
        _ = try await library.service.analysisRestore(id: id, version: 1, expectedVersion: 3)
        #expect(try await open() == (true, -130, .string("currency")))
        _ = try await library.service.analysisRestore(id: id, version: 2, expectedVersion: 4)
        #expect(try await open() == (false, -130, .string("currency")))
        try await library.save(
            id, since: "2025-01-01",
            with: #""formulas":[{"id":"double","label":"Double","scope":"row","expression":"sum_amount * 2","#
                + #""resultType":"decimal"}],"#)
        #expect(try await open() == (true, -130, .string("currency")))
    }

    /// A result stored without its query text, as every run stored it before, still shows.
    @Test func aStoredResultWithoutItsQueryShows() async throws {
        let library = try Library()
        let id = try await library.save().id
        let run = try await library.service.analysisRunSaved(id: id)
        #expect(run.lastResult?.generatedSql.contains("SELECT") == true)
        try await library.database.run { session in
            _ = try session.write(
                "UPDATE saved_analysis_runs SET result_json = vision_jsonb(json_remove(result_json, '$.generatedSql'))")
        }
        let read = try await library.only()
        #expect(read.lastResult?.generatedSql.isEmpty == true)
        #expect(try Self.total(read) == -24130)
    }

    // MARK: - A filter over Accounts (A11-5)

    /// The filter of a saved analysis over Accounts keeps its own field, so it runs again as it was
    /// saved; a joined account column over transactions keeps its prefix.
    @MainActor @Test(arguments: [
        #""datasetId":"accounts","fields":["display_name"],"filters":[{"fieldId":"currency","operator":"eq","value":"EUR"}]"#,
        #""datasetId":"transactions","fields":["memo"],"joins":["transactions.account"],"filters":[{"fieldId":"account.display_name","operator":"eq","value":"Main 1"}]"#,
    ])
    func aSavedAccountFilterRunsAgain(plan: String) async throws {
        let library = try Library([
            Seed.account(1), Seed.account(2, currency: "USD"), Self.named, Payees.transaction(1, "2025-03-01", "-100"),
            Payees.transaction(2, "2025-03-01", "-1", account: 2),
        ])
        let saved = try await library.service.analysisSave(
            id: nil,
            input: Self.value(#"{"name":"A","workspace":"budgeting","querySpec":{"mode":"visual","plan":{\#(plan)}}}"#))
        let model = AnalysisModel(service: library.service)
        model.selectSaved(saved)
        #expect(await model.run())
        #expect(model.error == nil)
        #expect(model.result?.rows.count == 1)
        await model.save()
        #expect(model.savedFeedback?.error == false)
    }

    // MARK: - An edited monitor (A11-6)

    /// A rename or a shorter interval, sent by the form with the whole rule, keeps the baseline: the
    /// next check still tells that the total fell below the limit. Another limit starts again.
    @Test(arguments: [("-200", AnalysisMonitorStatus.triggered, "threshold-crossed"), ("-200.0", .triggered, "threshold-crossed"), ("-190", .baseline, "baseline")])
    func anEditedMonitorKeepsItsBaseline(limit: String, status: AnalysisMonitorStatus, reason: String) async throws {
        let library = try Library()
        let service = library.service
        let saved = try await library.save(since: "2025-01-01")
        var draft = AnalysisMonitorDraft()
        draft.title = "Low"
        draft.savedAnalysisId = saved.id
        draft.fieldId = "sum_amount"
        draft.operator = .below
        draft.threshold = "-200"
        let rule = try await service.monitorCreate(draft.createPayload())
        #expect(try await service.monitorCheck(id: rule.id).status == .baseline)
        library.clock.set(Library.noon + 3_600_000)
        _ = try await library.database.run { session in
            try session.write(Payees.transaction(4, "2025-05-01", "-100"))
        }
        var edit = AnalysisMonitorDraft(rule: rule)
        edit.title = "Low balance"
        edit.intervalMinutes = "60"
        edit.threshold = limit
        let edited = try await service.monitorUpdate(id: rule.id, patch: edit.editPayload())
        #expect(edited.title == "Low balance")
        #expect(edited.nextDueAt == (reason == "baseline" ? "2026-06-15T11:00:00.000Z" : "2026-06-15T12:00:00.000Z"))
        library.clock.set(Library.noon + 7_200_000)
        let check = try await service.monitorCheck(id: rule.id)
        #expect(check.status == status)
        #expect(check.reasonCode == reason)
        #expect(try await service.monitorNotifications(offset: 0).items.count == (status == .triggered ? 1 : 0))
    }

    // MARK: - Text filters (A11-7)

    /// "Contains" and "starts with" take the text as typed.
    @Test(arguments: [("starts-with", "A_1", "1"), ("contains", "\\\\", "1"), ("contains", "5%", "1"), ("contains", "a", "4")])
    func aTextFilterTakesTheTextAsTyped(filter: String, text: String, count: String) async throws {
        var seed = [Seed.account(1)]
        for (index, memo) in ["A_1 shop", "AB1 parking", "C:\\data", "5% tax", "50 euro"].enumerated() {
            seed.append(Payees.transaction(index + 1, "2025-03-01", "-1"))
            seed.append("UPDATE transactions SET memo = '\(memo)' WHERE id = \(index + 1)")
        }
        let result = try await Library(seed).service.analysisExecute(
            Self.value(
                #"{"requestId":"text-filter-1","mode":"visual","plan":{"datasetId":"transactions","measures":["count"],"#
                    + #""filters":[{"fieldId":"memo","operator":"\#(filter)","value":"\#(text)"}]}}"#))
        #expect(result.rows.map { $0["count"] } == [.string(count)])
    }

    // MARK: - Files (A11-8, A11-9)

    static let export = #"{"name":"A","timezone":"UTC","workspace":"budgeting","datasetIds":["transactions"],"sourceReferences":[]}"#

    /// A result exported as a workbook, read back as a scenario input.
    static func workbook(_ library: Library, _ query: String) async throws -> AnalysisAttachment {
        let result = try await library.service.analysisExecute(value(#"{"requestId":"workbook-1",\#(query)}"#))
        let file = try await library.service.analysisExport(result: result, context: value(export), format: .xlsx)
        return try await library.service.analysisImport(file: .init(name: "input.xlsx", data: file.data), format: .xlsx)
    }

    /// The columns of a workbook get ids a run accepts, also a joined account column, and its
    /// currency column matches a currency of the result.
    @Test func aWorkbookWithAnAccountColumnRuns() async throws {
        let library = try Library(Self.rows + [Self.named])
        let input = try await Self.workbook(
            library,
            #""mode":"visual","plan":{"datasetId":"transactions","joins":["transactions.account"],"#
                + #""fields":["currency","account.display_name"],"groups":["currency","account.display_name"],"measures":["count"]}"#)
        #expect(input.columns.map(\.id) == ["currency", "account_display_name", "count"])
        #expect(input.columns.map(\.label) == ["currency", "account.display_name", "count"])
        let model = try TaxValue.object([
            "attachments": .array([input.raw]),
            "joins": .array([
                Self.value(#"{"inputId":"\#(input.id)","resultColumn":"currency","inputColumn":"currency"}"#)
            ]),
        ])
        var query = try Self.value(
            #"{"requestId":"scenario-1","mode":"visual","plan":{"datasetId":"transactions","fields":["currency"],"#
                + #""groups":["currency"],"measures":["sum_amount"]}}"#)
        query["scenarioModel"] = model
        let row = try #require(try await library.service.analysisExecute(query).rows.first)
        #expect(row["\(input.id).account_display_name"] == .string("Main 1"))
    }

    /// A number under a millionth, and a column of numbers and words, are inputs a run accepts.
    @Test func aWorkbookWithSmallNumbersAndWordsRuns() async throws {
        let library = try Library(Self.rows)
        let input = AnalysisInterchange.workbookScenarioAttachment(
            ImportedAnalysisWorkbook(
                columns: ["key", "small", "mixed"],
                rows: [
                    ["key": .string("EUR"), "small": .number(0.000_000_1), "mixed": .number(0.5)],
                    ["key": .string("USD"), "small": .number(2.5), "mixed": .string("none")],
                ], formulaCells: 0), id: "workbook_1", fileName: "input.xlsx", importedAt: "2025-01-01T00:00:00Z",
            sha256: String(repeating: "a", count: 64))
        var query = try Self.value(
            #"{"requestId":"scenario-2","mode":"visual","plan":{"datasetId":"transactions","fields":["currency"],"#
                + #""groups":["currency"],"measures":["sum_amount"]}}"#)
        query["scenarioModel"] = try .object([
            "attachments": .array([input]),
            "joins": .array([Self.value(#"{"inputId":"workbook_1","resultColumn":"currency","inputColumn":"key"}"#)]),
        ])
        let row = try #require(try await library.service.analysisExecute(query).rows.first)
        #expect(row["workbook_1.mixed"] == .string("0.5"))
        #expect(row["workbook_1.small"]?.decimalValue ?? 0 > 0)
    }

    /// Two columns never get one id, an id that fits stays, and a column of codes is text.
    @Test func workbookColumnIdsAreUnique() async throws {
        let input = try await Self.workbook(
            Library(Self.rows + ["UPDATE transactions SET memo = '007'"]),
            #""mode":"sql","datasetIds":["transactions"],"sql":"SELECT 1 AS \"a.b\", 2 AS a_b, memo AS \"Total\" FROM vision_analysis.transactions_v2 LIMIT 1""#)
        #expect(input.columns.map(\.id) == ["a_b_2", "a_b", "total"])
        #expect(input.columns.map(\.type).last == "string")
        #expect(input.rows.first?["total"] == .string("007"))
    }

    /// The export of the last page tells that it is one page.
    @Test(arguments: [(0, 500, "complete"), (0, 2, "page:0:2"), (2, 2, "page:2:1")])
    func theLastPageIsNotTheWholeResult(offset: Int, limit: Int, window: String) async throws {
        let library = try Library()
        let result = try await library.service.analysisExecute(
            Self.value(
                #"{"requestId":"last-page-1","mode":"visual","offset":\#(offset),"limit":\#(limit),"plan":{"datasetId":"transactions","#
                    + #""fields":["transaction_id"],"orderBy":[{"id":"transaction_id","direction":"asc"}],"limit":\#(limit)}}"#))
        let file = try await library.service.analysisExport(result: result, context: Self.value(Self.export), format: .csv)
        #expect(String(decoding: file.data, as: UTF8.self).contains("# result_window,\(window)\r\n"))
    }

    // MARK: - Proposals (A11-10, A11-11)

    /// An added chart or filter at a position leaves the one that is there.
    @Test func anAddedItemReplacesNothing() async throws {
        let library = try Library()
        let saved = try await library.save(since: "2025-01-01")
        let applied = try await library.service.analysisApplyProposal(
            library.proposal(
                saved,
                #"{"op":"add","path":"/charts/0","value":{"kind":"line"}},{"op":"add","path":"/charts/2","value":{"kind":"scatter"}},"#
                    + #"{"op":"add","path":"/querySpec/plan/filters/0","value":{"fieldId":"currency","operator":"eq","value":"EUR"}}"#))
        #expect(applied.charts.map { $0["kind"] } == [.string("line"), .string("bar"), .string("scatter")])
        #expect(try Self.total(try await library.service.analysisRunSaved(id: saved.id)) == -130)
        await #expect(throws: (any Error).self) {
            try await library.service.analysisPreviewProposal(
                library.proposal(applied, #"{"op":"add","path":"/charts/4","value":{"kind":"line"}}"#))
        }
    }

    /// A report over the exchange rates of 2024 and 2025, from 2024 on, newest first.
    static func rates() async throws -> (library: Library, saved: AnalysisSaved) {
        let library = try Library([
            BugSweepSnapshotsTests.rate("USD", "2024-06-03", "0.9"), BugSweepSnapshotsTests.rate("USD", "2025-06-02", "0.8"),
            BugSweepSnapshotsTests.rate("GBP", "2025-06-02", "1.2"),
        ])
        let saved = try await library.service.analysisSave(
            id: nil,
            input: value(
                #"{"name":"Rates","workspace":"portfolio","querySpec":{"mode":"visual","plan":{"datasetId":"fx-history","#
                    + #""fields":["date","currency"],"filters":[{"fieldId":"currency","operator":"eq","value":"USD"}],"#
                    + #""orderBy":[{"id":"date","direction":"desc"}],"from":"2024-01-01"}}}"#))
        return (library, saved)
    }

    static func dates(_ saved: AnalysisSaved) -> [String] {
        (saved.lastResult?.rows ?? []).map { "\($0["date"]?.stringValue ?? "") \($0["currency"]?.stringValue ?? "")" }
    }

    /// A proposal that sets the period of a report, in its plan or in its parameters, changes the
    /// period of its runs, and the preview shows the new one in both places.
    @Test(arguments: [
        #"{"op":"replace","path":"/querySpec/plan/from","value":"2025-01-01"}"#,
        #"{"op":"add","path":"/querySpec/plan/from","value":"2025-01-01"}"#,
        #"{"op":"replace","path":"/parameters/financialPlan/from","value":"2025-01-01"}"#,
    ])
    func aProposalSetsThePeriod(operation: String) async throws {
        let (library, saved) = try await Self.rates()
        let proposal = try library.proposal(saved, operation)
        let preview = try await library.service.analysisPreviewProposal(proposal)
        #expect(preview.before["querySpec"]?["plan"]?["from"] == .string("2024-01-01"))
        #expect(preview.after["querySpec"]?["plan"]?["from"] == .string("2025-01-01"))
        #expect(preview.after["parameters"]?["financialPlan"]?["from"] == .string("2025-01-01"))
        _ = try await library.service.analysisApplyProposal(proposal)
        #expect(Self.dates(try await library.service.analysisRunSaved(id: saved.id)) == ["2025-06-02 USD"])
    }

    /// A period that the proposal removes is gone from the runs too.
    @Test func aProposalRemovesThePeriod() async throws {
        let (library, saved) = try await Self.rates()
        let later = try await library.service.analysisApplyProposal(
            library.proposal(saved, #"{"op":"replace","path":"/querySpec/plan/from","value":"2025-01-01"}"#))
        _ = try await library.service.analysisApplyProposal(
            library.proposal(later, #"{"op":"remove","path":"/querySpec/plan/from"}"#))
        #expect(
            Self.dates(try await library.service.analysisRunSaved(id: saved.id)) == ["2025-06-02 USD", "2024-06-03 USD"])
    }

    /// A saved financial report keeps its filters and its order, for the refresh and when it opens.
    @MainActor @Test func aSavedReportKeepsItsFilters() async throws {
        let (library, saved) = try await Self.rates()
        #expect(
            Self.dates(try await library.service.analysisRunSaved(id: saved.id)) == ["2025-06-02 USD", "2024-06-03 USD"])
        let model = AnalysisModel(service: library.service)
        model.selectSaved(try await library.only())
        #expect(model.plan.filters.map(\.fieldId) == ["currency"])
        #expect(model.plan.orderBy.map(\.direction) == ["desc"])
    }

    // MARK: - Names with accents (A11-12)

    @Test func aNameCountsCharacters() async throws {
        let library = try Library()
        let name = String(repeating: "é", count: 150)
        let saved = try await library.save(name: name)
        #expect(saved.name == name)
        await #expect(throws: (any Error).self) { try await library.save(name: name + name) }
        var draft = AnalysisMonitorDraft()
        draft.title = name
        draft.savedAnalysisId = saved.id
        draft.fieldId = "sum_amount"
        draft.threshold = "1"
        let rule = try await library.service.monitorCreate(draft.createPayload())
        #expect(rule.title == name)
        #expect(try await library.service.monitorUpdate(id: rule.id, patch: draft.editPayload()).title == name)
    }

    // MARK: - A run that a crash cut off (A11-13)

    @Test func aRunThatNeverCameBackIsFailed() async throws {
        let library = try Library()
        let id = try await library.save().id
        _ = try await library.service.analysisRunSaved(id: id)
        let left = try await library.database.run { session -> Int in
            try session.write(
                "INSERT INTO saved_analysis_runs (id, saved_analysis_id, definition_version, status, started_at)"
                    + " VALUES ('cut-off', ?, 1, 'running', now())", [.text(id.rawValue)])
            try session.write("UPDATE saved_analyses SET refresh_status = 'running'")
            SavedAnalysisRuns.settleInterrupted(session)
            return try session.rows("SELECT id FROM saved_analysis_runs WHERE status = 'running'").count
        }
        #expect(left == 0)
        let saved = try await library.only()
        #expect(saved.refreshStatus == .failed)
        #expect(saved.lastError?["message"] == .string(SavedAnalysisRuns.interruptedMessage))
        #expect(try Self.total(saved) == -24130)
    }
}
