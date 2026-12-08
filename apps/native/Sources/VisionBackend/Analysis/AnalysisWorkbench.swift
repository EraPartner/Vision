import Foundation

/// `AnalysisResultLike`, the fields of a result the workbench pipeline reads. The
/// route builds one from the request; a run result (P27) will build one from the
/// executed analysis.
struct AnalysisWorkbenchResult: Sendable {
    var rows: [WireObject]
    var columns: [WireObject]
    var declaredColumns: [WireObject]?
    var window: WireObject
    var coverage: WireObject?
    var complete: Bool?
    var transformationErrors: [WireValue] = []
    var transformationCoverage: [WireValue] = []
    var preparationLineage: [WireValue] = []

    /// The columns the pipeline works on: the declared ones when there are any.
    var workingColumns: [WireObject] {
        if let declaredColumns, !declaredColumns.isEmpty { return declaredColumns }
        return columns
    }

    /// `isCompleteAnalysisResult`: population completeness includes value coverage,
    /// not merely pagination.
    var isComplete: Bool {
        complete != false
            && window["kind"] == .string("page")
            && window["hasMore"] != .bool(true)
            && (window["offset"]?.wireNumber ?? 0) == 0
            && coverage?["complete"] != .bool(false)
            && coverage?["status"] != .string("partial")
            && transformationErrors.isEmpty
            && transformationCoverage.allSatisfy { $0.objectValue?["complete"] != .bool(false) }
    }
}

/// The workbench pipeline of `services/analysisWorkbenchService.ts` (ADR-270): the
/// preparation steps and the calendar comparison a result is transformed through,
/// with the lineage, coverage and errors each stage reports.
enum AnalysisWorkbench {
    /// `applyAnalysisWorkbench`: the same repeatable pipeline for fresh and saved runs.
    static func apply(_ result: AnalysisWorkbenchResult, _ workbench: WireObject) throws -> AnalysisWorkbenchResult {
        var output = result
        var rows = result.rows
        var columns = result.workingColumns
        var complete = result.isComplete
        let steps = workbench["steps"]?.arrayValue?.compactMap(\.objectValue) ?? []
        if !steps.isEmpty {
            let prepared = try AnalysisExtensions.prepare(
                rows: rows, columns: columns, complete: complete, steps: steps)
            rows = prepared["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
            columns = prepared["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []
            output.preparationLineage += prepared["lineage"]?.arrayValue ?? []
            output.transformationCoverage += prepared["coverage"].map { [$0] } ?? []
            let errors = prepared["errors"]?.arrayValue ?? []
            output.transformationErrors += errors
            complete =
                complete
                && (prepared["coverage"]?.objectValue?["complete"] == .bool(true))
                && errors.isEmpty
        }
        if let time = workbench["time"]?.objectValue,
            time["dateColumn"]?.stringValue != nil,
            let valueColumns = time["valueColumns"]?.arrayValue, !valueColumns.isEmpty {
            let compared = try AnalysisExtensions.compareTime(time, rows: rows, columns: columns, complete: complete)
            rows = compared["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
            columns = compared["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []
            output.preparationLineage += compared["lineage"]?.arrayValue ?? []
            output.transformationCoverage += compared["coverage"].map { [$0] } ?? []
            let errors = compared["errors"]?.arrayValue ?? []
            output.transformationErrors += errors
            complete =
                complete
                && (compared["coverage"]?.objectValue?["complete"] == .bool(true))
                && errors.isEmpty
        }
        output.rows = rows
        output.columns = columns
        output.declaredColumns = columns
        output.window = result.window
        output.window["returnedRows"] = .int(rows.count)
        output.complete = complete
        var coverage = result.coverage ?? WireObject()
        coverage["complete"] = .bool(complete)
        coverage["status"] = .string(complete ? "complete" : "partial")
        output.coverage = coverage
        return output
    }
}
