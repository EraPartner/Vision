import Foundation
import VisionNativeCore

/// `analysisScenarioModelSchema` and `validateScenarioBindings` of
/// `services/analysisScenarioInputs.ts`: the typed CSV attachments a saved analysis
/// may declare and the left joins that bind them to the result columns.
///
/// The schema's own structural issues (duplicate ids, rows that do not match the
/// declared columns, malformed join keys) stay with the full contract port; the write
/// paths of this port validate the shapes the corpus exercises, and the binding rules
/// run in full.
enum ScenarioModel {
    /// `analysisScenarioModelSchema.parse(input ?? { attachments: [], joins: [] })`:
    /// the model as the parameters store it.
    static func parse(_ input: WireValue?) throws -> WireValue {
        guard let input, input != .null else {
            return .object(WireObject([("attachments", .array([])), ("joins", .array([]))]))
        }
        guard case .object(let keys) = input else {
            throw VisualCompiler.Failure(message: "Invalid input: expected object, received \(input.validationTypeName)")
        }
        var model = WireObject()
        // `z.array(...)`: another kind is refused, not saved (Astra audit-102 #65).
        for key in ["attachments", "joins"] {
            let value = keys[key] ?? .array([])
            guard value.arrayValue != nil else {
                throw VisualCompiler.Failure(
                    message: "\(key): Invalid input: expected array, received \(value.validationTypeName)")
            }
            model[key] = value
        }
        return .object(model)
    }

    /// One join binding of the parsed model.
    private struct Binding {
        let inputId: String  // lint:allow raw-id the TypeScript contract's own identifier, dataset, field and value-type spellings
        let resultColumn: String
        let inputColumn: String
    }

    private static func bindings(_ model: WireValue) -> [Binding] {
        guard case .array(let items)? = model.objectValue?["joins"] else { return [] }
        return items.compactMap { join in
            guard case .object(let keys) = join,
                let inputId = keys["inputId"]?.stringValue,
                let resultColumn = keys["resultColumn"]?.stringValue,
                let inputColumn = keys["inputColumn"]?.stringValue
            else { return nil }
            return Binding(inputId: inputId, resultColumn: resultColumn, inputColumn: inputColumn)
        }
    }

    /// `validateScenarioBindings`: every join names an attached input column and a
    /// compatible result column, and no input column replaces a result column.
    static func validate(_ model: WireValue, resultColumns: [(id: String, type: String)]) throws -> WireValue {
        guard case .array(let attachments)? = model.objectValue?["attachments"] else { return model }
        let columns = Dictionary(resultColumns.map { ($0.id, $0.type) }, uniquingKeysWith: { first, _ in first })
        var produced = Set(columns.keys)
        for binding in bindings(model) {
            let input = attachments.compactMap { attachment -> WireObject? in
                guard case .object(let keys) = attachment,
                    keys["id"]?.stringValue == binding.inputId
                else { return nil }
                return keys
            }.first
            var inputColumns: [(id: String, type: String)] = []
            if case .array(let declared)? = input?["columns"] {
                inputColumns = declared.compactMap { column in
                    guard case .object(let keys) = column,
                        let id = keys["id"]?.stringValue,
                        let type = keys["type"]?.stringValue
                    else { return nil }
                    return (id, type)
                }
            }
            let inputColumn = inputColumns.first { $0.id == binding.inputColumn }
            guard let resultType = columns[binding.resultColumn] else {
                throw VisualCompiler.Failure(
                    message: "Scenario join result column does not exist: \(binding.resultColumn)")
            }
            if input == nil || inputColumn == nil || !compatible(resultType, inputColumn?.type) {
                throw VisualCompiler.Failure(
                    message:
                        "Scenario join column types are incompatible: \(resultType) and \(inputColumn?.type ?? "unknown")")
            }
            if let input, let inputColumn {
                for column in inputColumns where column.id != inputColumn.id {
                    let outputId = "\(input["id"]?.stringValue ?? binding.inputId).\(column.id)"
                    if produced.contains(outputId) {
                        throw VisualCompiler.Failure(
                            message: "Scenario columns must not replace analysis result columns")
                    }
                    produced.insert(outputId)
                }
            }
        }
        return model
    }

    /// `compatibleTypes`: the same type, or an integer input for a decimal result.
    private static func compatible(_ resultType: String, _ inputType: String?) -> Bool {
        resultType == inputType || (resultType == "decimal" && inputType == "integer")  // lint:allow string-literal-compare the TypeScript contract's own identifier, dataset, field and value-type spellings
    }
}
