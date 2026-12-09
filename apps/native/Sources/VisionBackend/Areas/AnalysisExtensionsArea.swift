import Foundation
import VisionNativeCore

/// `/extensions/evaluate` of `routes/analysis.ts`: the route schema, the operation
/// dispatch of `evaluateAnalysisExtension` and its error mapping. The bounded
/// operations themselves are `AnalysisExtensions`; the workbench pipeline that
/// runs first for the formula-model operations is `AnalysisWorkbench`.
enum AnalysisExtensionsArea {
    static let operations: Set<String> = ["prepare", "time", "scenarios", "sensitivity", "goal", "formulas"]

    static func register(_ backend: inout InProcessBackend) {
        backend.serve(OpenAPIOperations.EvaluateAnalysisExtension.self) { request in
            let body = try RequestBody.parseWire(request.body) ?? .null
            return HandlerResult(data: try evaluate(body).envelopeValue)
        }
    }

    // MARK: - The route schema

    /// `extensionBodySchema`: a loose object, so unknown keys pass through to the
    /// operations that read them untyped.
    static func validated(_ body: WireValue) throws -> WireObject {
        guard case .object(let object) = body else {
            throw BackendHTTPError.validation(
                "body: Invalid input: expected object, received \(body.validationTypeName)")
        }
        var issues: [String] = []
        func received(_ value: WireValue?) -> String {
            value?.validationTypeName ?? "undefined"
        }
        func requireObject(_ key: String, _ value: WireValue?, _ kind: String) {
            guard let value, value.objectValue == nil else { return }
            issues.append("\(key): Invalid input: expected \(kind), received \(value.validationTypeName)")
        }
        func requireArray(_ key: String, _ value: WireValue?) {
            guard let value, value.arrayValue == nil else { return }
            issues.append("\(key): Invalid input: expected array, received \(received(value))")
        }
        func requireString(_ key: String, _ value: WireValue?) {
            guard let value, value.stringValue == nil else { return }
            issues.append("\(key): Invalid input: expected string, received \(received(value))")
        }
        func requireBoolean(_ key: String, _ value: WireValue?) {
            guard let value, value.boolValue == nil else { return }
            issues.append("\(key): Invalid input: expected boolean, received \(received(value))")
        }
        func requireRecords(_ key: String, _ value: WireValue?, _ kind: String) {
            guard let list = value?.arrayValue else { return }
            for (index, item) in list.enumerated() where item.objectValue == nil {
                issues.append("\(key).\(index): Invalid input: expected \(kind), received \(received(item))")
            }
        }
        if let operation = object["operation"], operation != .null,
            let name = operation.stringValue, operations.contains(name) {
        } else {
            issues.append(
                "operation: Invalid option: expected one of \"prepare\"|\"time\"|\"scenarios\"|\"sensitivity\"|\"goal\"|\"formulas\"")
        }
        let rows = object["rows"]
        if rows?.arrayValue == nil {
            issues.append("rows: Invalid input: expected array, received \(received(rows))")
        } else {
            requireRecords("rows", rows, "record")
        }
        requireArray("columns", object["columns"])
        if let columns = object["columns"]?.arrayValue {
            for (index, column) in columns.enumerated() {
                if column.objectValue == nil {
                    issues.append(
                        "columns.\(index): Invalid input: expected object, received \(received(column))")
                } else if column.objectValue?["id"]?.stringValue == nil
                    && column.objectValue?["id"] != .null {
                    issues.append(
                        "columns.\(index).id: Invalid input: expected string, received \(received(column.objectValue?["id"]))")
                }
            }
        }
        requireBoolean("complete", object["complete"])
        requireBoolean("inputComplete", object["inputComplete"])
        requireObject("window", object["window"], "record")
        requireObject("coverage", object["coverage"], "record")
        if let workbench = object["workbench"] {
            requireObject("workbench", workbench, "record")
            if workbench.objectValue != nil {
                requireArray("workbench.steps", workbench.objectValue?["steps"])
                requireRecords("workbench.steps", workbench.objectValue?["steps"], "record")
                requireObject("workbench.time", workbench.objectValue?["time"], "record")
            }
        }
        requireArray("formulas", object["formulas"])
        requireRecords("formulas", object["formulas"], "record")
        requireObject("assumptions", object["assumptions"], "record")
        requireObject("assumptionUnits", object["assumptionUnits"], "record")
        requireString("dateColumn", object["dateColumn"])
        requireArray("valueColumns", object["valueColumns"])
        if let valueColumns = object["valueColumns"]?.arrayValue {
            for (index, item) in valueColumns.enumerated() where item.stringValue == nil {
                issues.append(
                    "valueColumns.\(index): Invalid input: expected string, received \(received(item))")
            }
        }
        requireString("outcomeId", object["outcomeId"])
        requireString("variableId", object["variableId"])
        for key in ["target", "lower", "upper"] {
            guard let value = object[key] else { continue }
            var number = false
            if case .number = value { number = true }
            if value.stringValue == nil && !number {
                issues.append("\(key): Invalid input")
            }
        }
        if !issues.isEmpty {
            throw BackendHTTPError.validation(issues.joined(separator: "; "))
        }
        return object
    }

    // MARK: - The dispatch

    /// `evaluateAnalysisExtension`: the workbench pipeline first for the formula-model
    /// operations, then the operation itself, with the `formulas` answer shaped.
    static func evaluate(_ body: WireValue) throws -> WireObject {
        let object = try validated(body)
        guard let operation = object["operation"]?.stringValue, operations.contains(operation) else {
            throw BackendHTTPError.validation("Unsupported analysis operation")
        }
        do {
            var request = object
            var prepared = try preparedResult(object)
            if ["time", "formulas", "scenarios", "sensitivity", "goal"].contains(operation) {
                if let workbench = object["workbench"]?.objectValue {
                    if operation == "time" {  // lint:allow string-literal-compare the TypeScript dispatcher's own operation spellings
                        var withoutTime = workbench
                        withoutTime["time"] = nil
                        prepared = try AnalysisWorkbench.apply(prepared, withoutTime)
                    } else {
                        prepared = try AnalysisWorkbench.apply(prepared, workbench)
                    }
                }
                request = object
                request["rows"] = .array(prepared.rows.map(WireValue.object))
                request["columns"] = .array(prepared.columns.map(WireValue.object))
                request["complete"] = .bool(prepared.isComplete && object["inputComplete"] != .bool(false))
            }
            let complete = request["complete"]?.boolValue ?? true
            let rows = request["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
            let columns = request["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []
            switch operation {
            case "prepare":  // lint:allow string-literal-compare the TypeScript dispatcher's own operation spellings
                return try AnalysisExtensions.prepare(
                    rows: rows, columns: columns, complete: complete,
                    steps: request["steps"]?.arrayValue?.compactMap(\.objectValue) ?? [])
            case "time":  // lint:allow string-literal-compare the TypeScript dispatcher's own operation spellings
                return try AnalysisExtensions.compareTime(request, rows: rows, columns: columns, complete: complete)
            case "scenarios":  // lint:allow string-literal-compare the TypeScript dispatcher's own operation spellings
                return try AnalysisExtensions.scenarios(request, rows: rows, columns: columns, complete: complete)
            case "sensitivity":  // lint:allow string-literal-compare the TypeScript dispatcher's own operation spellings
                return try AnalysisExtensions.sensitivity(request, rows: rows, columns: columns, complete: complete)
            case "goal":  // lint:allow string-literal-compare the TypeScript dispatcher's own operation spellings
                return try AnalysisExtensions.goal(request, rows: rows, columns: columns, complete: complete)
            default:
                var engineRequest = AnalysisFormulaRequest(rows: rows)
                engineRequest.formulas = request["formulas"]?.arrayValue?.compactMap(\.objectValue) ?? []
                engineRequest.columns = request["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []
                engineRequest.assumptions = request["assumptions"]?.objectValue ?? WireObject()
                engineRequest.assumptionUnits = request["assumptionUnits"]?.objectValue ?? WireObject()
                engineRequest.inputComplete = complete
                let evaluated = try AnalysisFormulaEngine.evaluate(engineRequest)
                var output = evaluated.jsonValue.objectValue!  // lint:allow force-unwrap the engine's jsonValue builds an object
                let columns = formulaOutputColumns(
                    request["columns"]?.arrayValue?.compactMap(\.objectValue) ?? prepared.columns,
                    request["formulas"]?.arrayValue?.compactMap(\.objectValue) ?? [],
                    evaluated)
                output["complete"] = .bool(complete && evaluated.complete)
                output["columns"] = .array(columns.map(WireValue.object))
                output["declaredColumns"] = .array(columns.map(WireValue.object))
                output["window"] = .object(prepared.windowWith(returnedRows: evaluated.rows.count))
                var coverage = prepared.coverage ?? WireObject()
                coverage["complete"] = .bool(complete && evaluated.complete)
                coverage["status"] = .string(complete && evaluated.complete ? "complete" : "partial")
                output["coverage"] = .object(coverage)
                output["transformationCoverage"] = .array(prepared.transformationCoverage)
                output["transformationErrors"] = .array(prepared.transformationErrors)
                output["preparationLineage"] = .array(prepared.preparationLineage)
                return output
            }
        } catch let failure as AnalysisExtensionFailure {
            throw BackendHTTPError(
                status: 400, code: failure.code ?? "INVALID_ANALYSIS_REQUEST", message: failure.message)
        } catch let error as AnalysisFormulaError {
            throw BackendHTTPError(status: 400, code: error.code.rawValue, message: error.message)
        }
    }

    /// The `AnalysisResultLike` the route builds from the request before the
    /// workbench applies: the rows and columns as sent, the window defaulted, the
    /// coverage and completeness as sent.
    private static func preparedResult(_ object: WireObject) throws -> AnalysisWorkbenchResult {
        let rows = object["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let columns = object["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []
        var window = object["window"]?.objectValue
            ?? WireObject([("kind", .string("page")), ("offset", .int(0))])
        if object["window"]?.objectValue == nil {
            window["hasMore"] = .bool(object["complete"] == .bool(false))
            window["returnedRows"] = .int(rows.count)
        }
        return AnalysisWorkbenchResult(
            rows: rows, columns: columns, window: window,
            coverage: object["coverage"]?.objectValue, complete: object["complete"]?.boolValue)
    }

    /// `formulaOutputColumns`: the base columns with the row formulas appended.
    private static func formulaOutputColumns(
        _ columns: [WireObject], _ formulas: [WireObject], _ evaluated: AnalysisFormulaEvaluation
    ) -> [WireObject] {
        var additions: [WireObject] = []
        for formula in formulas where formula["scope"]?.stringValue == "row" {  // lint:allow string-literal-compare the TypeScript formula contract's own scope spellings
            var column = WireObject()
            column["id"] = formula["id"] ?? .null
            column["label"] = formula["label"].flatMap { $0 == .null ? nil : $0 } ?? formula["id"] ?? .null
            column["type"] = formula["resultType"].flatMap { $0 == .null ? nil : $0 } ?? .string("decimal")
            column["nullable"] = .bool(true)
            if let unit = evaluated.formulaUnits.first(where: { $0.name == formula["id"]?.stringValue })?.unit {
                column["unit"] = .object(unit.fields)
            } else if let unit = formula["unit"], unit != .null {
                column["unit"] = unit
            }
            additions.append(column)
        }
        let ids = Set(additions.compactMap { $0["id"]?.stringValue })
        return columns.filter { !ids.contains($0["id"]?.stringValue ?? "") } + additions
    }
}

extension AnalysisWorkbenchResult {
    /// `{ ...window, returnedRows }` keeping the window's own key order.
    func windowWith(returnedRows: Int) -> WireObject {
        var window = window
        window["returnedRows"] = .int(returnedRows)
        return window
    }
}
