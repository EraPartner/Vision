import Foundation
import Testing

@testable import VisionBackend
@testable import VisionNativeCore

/// The Analysis page over the in-process backend (bug sweep, area A25).
@MainActor @Suite struct BugSweepAnalysisScreensTests {
    typealias Library = BugSweepAnalysisLibraryTests.Library

    static func model(_ seed: [String] = BugSweepAnalysisLibraryTests.rows) async throws -> AnalysisModel {
        let model = AnalysisModel(service: try Library(seed).service)
        model.resetForVisit()
        await model.loadCatalog()
        try #require(model.catalog != nil)
        return model
    }

    /// The error of a query run in the sandbox without any data.
    static func failure(_ sql: String, _ params: [SQLValue]) -> String? {
        let request = AnalysisSandboxRequest(
            sql: sql, params: params, limit: 500, offset: 0, statementTimeoutMs: 5000,
            startedAt: "2026-01-10T12:00:00.000Z", tables: [])
        guard case .failure(let message, _) = AnalysisSandbox.run(request).last?.body else { return nil }
        return message
    }

    // MARK: - The order of a removed column (A25-1)

    @Test func everyDataSourceRunsAfterItIsChosen() async throws {
        let model = try await Self.model()
        for dataset in model.datasets where dataset.id != "benchmark-history" {
            model.startBlank()
            model.applyTemplate(AnalysisTemplate.all[0])
            model.selectDataset(dataset.id)
            let field = try #require(dataset.fields.first)
            model.toggleField(field.id, true)
            if !model.plan.measures.isEmpty { model.toggleGroup(field.id, true) }
            #expect(await model.run(), "\(dataset.id): \(model.error ?? "")")
        }
    }

    @Test func untickingTheSortedColumnKeepsTheAnalysisRunning() async throws {
        let model = try await Self.model()
        #expect(model.plan.orderBy.map(\.id) == ["month"])
        model.toggleField("month", false)
        #expect(model.plan.orderBy.isEmpty)
        #expect(await model.run(), "\(model.error ?? "")")
        model.plan.orderBy = [.init(id: "sum_spending")]
        model.toggleMeasure("sum_spending", false)
        #expect(model.plan.orderBy.isEmpty)
    }

    // MARK: - A visual analysis as SQL (A25-2, A25-3)

    @Test func aTemplateOpenedAsSqlGivesTheSameRows() async throws {
        let model = try await Self.model()
        #expect(await model.run(), "\(model.error ?? "")")
        let rows = try #require(model.result?.rows)
        #expect(rows.count == 3)
        model.setMode(.sql)
        #expect(model.sqlValues == "[false,true]")
        #expect(await model.run(), "\(model.error ?? "")")
        #expect(model.result?.rows == rows)
    }

    /// The same for the stored result of a saved analysis.
    @Test func aSavedVisualAnalysisOpenedAsSqlGivesTheSameRows() async throws {
        let library = try Library()
        _ = try await library.service.analysisRunSaved(id: try await library.save(since: "2025-01-01").id)
        let model = AnalysisModel(service: library.service)
        model.resetForVisit()
        await model.loadCatalog()
        model.selectSaved(try await library.only())
        let rows = try #require(model.displayedResult?.rows)
        model.setMode(.sql)
        #expect(model.sqlValues == #"["2025-01-01"]"#)
        #expect(await model.run(), "\(model.error ?? "")")
        #expect(model.result?.rows == rows)
    }

    @Test func sqlNeedsAValueForEveryParameter() {
        #expect(Self.failure("SELECT 1 AS one WHERE 1 = $1", [])?.contains("1 parameters") == true)
        #expect(Self.failure("SELECT 1 AS one WHERE 1 = $1", [.integer(1), .integer(2)]) != nil)
        #expect(Self.failure("SELECT 1 AS one WHERE 1 = $1 OR 2 = $1", [.integer(1)]) == nil)
        #expect(Self.failure("SELECT 1 AS one", []) == nil)
    }

    @Test func anotherAnalysisNeverShowsTheSqlBefore() async throws {
        let library = try Library()
        let first = try await library.save(name: "First", since: "2024-01-01")
        let model = AnalysisModel(service: library.service)
        model.resetForVisit()
        await model.loadCatalog()
        model.selectSaved(first)
        #expect(await model.run(), "\(model.error ?? "")")
        model.setMode(.sql)
        #expect(model.sql.contains("sum_amount"))

        model.selectSaved(try await library.save(name: "Second", since: "2025-01-01"))
        model.setMode(.sql)
        #expect(model.sql.isEmpty && model.sqlValues == "[]")

        // A changed query that did not run has no SQL either; SQL the user wrote stays.
        model.selectSaved(first)
        #expect(await model.run())
        model.plan.filters = []
        model.setMode(.sql)
        #expect(model.sql.isEmpty)
        model.sql = "SELECT 1 AS mine"
        model.setMode(.visual)
        model.setMode(.sql)
        #expect(model.sql == "SELECT 1 AS mine")
    }

    // MARK: - Sorting and paging (A25-9, A25-10)

    @Test func aFormulaColumnDoesNotBreakTheSort() async throws {
        let model = try await Self.model()
        model.formulasJson =
            #"[{"id":"formula_1","label":"Share","scope":"row","expression":"row.sum_spending * 2"}]"#
        #expect(await model.run(), "\(model.error ?? "")")
        await model.sortResult(column: "formula_1")
        #expect(model.plan.orderBy.map(\.id) == ["month"])
        #expect(await model.run(), "\(model.error ?? "")")
        await model.sortResult(column: "sum_spending")
        #expect(model.plan.orderBy.map(\.id) == ["sum_spending"] && model.error == nil)
    }

    @Test func nextAfterAChangedQueryStartsAtItsFirstPage() async throws {
        let model = try await Self.model()
        model.plan.limit = 1
        #expect(await model.run())
        await model.turnPage(forward: true)
        #expect(model.offset == 1 && model.result?.rows.count == 1)
        model.plan.filters.append(.init(fieldId: "month", operator: "eq", value: .string("2025-03-01")))
        await model.turnPage(forward: true)
        #expect(model.offset == 0, "\(model.error ?? "")")
    }

    // MARK: - Run preferences (A25-13)

    @Test func aFinancialSourceUsesTheRunCurrency() async throws {
        let model = try await Self.model()
        model.configure(settings: .init(defaultCurrency: ReportingFallbackCurrency.euro))
        model.startBlank()
        model.selectDataset("positions")
        model.toggleField(try #require(model.dataset?.fields.first?.id), true)
        #expect(await model.run(), "\(model.error ?? "")")
        #expect(model.result?.provenance?["reportingCurrency"] == .string("EUR"))
        model.runCurrency = "USD"
        #expect(model.queryOutdated)
        #expect(await model.run(), "\(model.error ?? "")")
        #expect(model.result?.provenance?["reportingCurrency"] == .string("USD"))
        // The analysis's own currency wins, and a saved one comes back as it ran.
        model.plan.reportingCurrency = "GBP"
        #expect(try model.executionInput(requestId: "analysis-1")["plan"]?["reportingCurrency"] == .string("GBP"))
        model.plan.reportingCurrency = nil
        model.name = "Positions"
        await model.save()
        #expect(model.selectedSaved?.parameters["financialPlan"]?["reportingCurrency"] == .string("USD"))
        let saved = try #require(model.selectedSaved)
        model.selectSaved(saved)
        #expect(try model.executionInput(requestId: "analysis-1")["plan"]?["reportingCurrency"] == .string("USD"))
        model.runCurrency = "GBP"
        #expect(try model.executionInput(requestId: "analysis-1")["plan"]?["reportingCurrency"] == .string("GBP"))
    }

    // MARK: - Unsaved work and the link (A25-4, A25-6, A25-15)

    @Test func onlyTheUsersOwnChangesAreUnsaved() async throws {
        let model = try await Self.model()
        #expect(!model.hasUnsavedChanges)
        #expect(await model.run())
        await model.sortResult(column: "currency")
        model.setMode(.sql)
        model.setMode(.visual)
        model.workspace = .portfolio
        #expect(!model.hasUnsavedChanges)
        model.setMode(.sql)
        model.sql += " LIMIT 1"
        #expect(model.leaveGuard.hasUnsavedChanges())
        #expect(await model.run(), "\(model.error ?? "")")
        #expect(model.hasUnsavedChanges)
        model.name = "Mine"
        await model.save()
        #expect(model.savedFeedback?.error == false)
        #expect(!model.hasUnsavedChanges)
        model.formulasJson = #"[{"id":"formula_1"}]"#
        #expect(model.hasUnsavedChanges)
        model.applyTemplate(AnalysisTemplate.all[2])
        #expect(!model.hasUnsavedChanges)
    }

    @Test func aNewAnalysisHasNothingOfTheOneBefore() async throws {
        let model = try await Self.model()
        model.formulasJson = #"[{"id":"formula_1"}]"#
        model.scenarioModel["attachments"] = .array([.object(["id": .string("a")])])
        model.sourceReferences = "note"
        model.runCurrency = "USD"
        model.applyTemplate(AnalysisTemplate.all[1])
        #expect(model.formulasJson == "[]" && model.sourceReferences.isEmpty && model.runCurrency.isEmpty)
        #expect(model.scenarioModel["attachments"] == .array([]))
        model.workbench = .object(["steps": .array([.object([:])])])
        model.startBlank()
        #expect(model.workbench == .object([:]))
    }

    @Test func theSameLinkAgainKeepsTheAnalysisBeingEdited() async throws {
        let library = try Library()
        let first = try await library.save(name: "First")
        let second = try await library.save(name: "Second")
        let model = AnalysisModel(service: library.service)
        model.resetForVisit()
        await model.load(destination: .analysis(savedAnalysis: first.id))
        #expect(model.selectedSaved?.id == first.id)
        model.selectSaved(second)
        model.name = "Edited"
        await model.load(destination: .analysis(savedAnalysis: first.id))
        #expect(model.selectedSaved?.id == second.id && model.name == "Edited")
        // Another link still opens.
        await model.load(destination: .analysis(savedAnalysis: nil))
        await model.load(destination: .analysis(savedAnalysis: first.id))
        #expect(model.selectedSaved?.id == first.id)
    }

    // MARK: - Numbers in the user's format (A25-8)

    @Test func aFilterTakesTheUsersNumberFormat() async throws {
        let model = try await Self.model()
        model.configure(settings: .init(numberFormat: .eu))
        model.selectDataset("transactions")
        model.plan.orderBy = []
        model.plan.fields = ["amount"]
        model.plan.filters = [.init(fieldId: "amount", operator: "lt")]
        model.setFilterValue(index: 0, text: "-1.000")
        #expect(model.plan.filters[0].value == .string("-1000"))
        #expect(await model.run(), "\(model.error ?? "")")
        #expect(model.result?.rows.count == 1)
        model.setFilterValue(index: 0, text: "-50,5")
        #expect(await model.run(), "\(model.error ?? "")")
        #expect(model.result?.rows.count == 2)
        model.setFilterValue(index: 0, text: "none")
        #expect(await model.run() == false)
        #expect(model.error == "analysis.filterNumberInvalid")
    }
}
