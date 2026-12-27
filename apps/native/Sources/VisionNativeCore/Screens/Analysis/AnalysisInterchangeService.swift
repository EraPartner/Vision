import Foundation

public protocol AnalysisInterchangeService: Sendable {
    func analysisImport(file: AnalysisInterchangeFile, format: AnalysisInterchangeFormat) async throws -> AnalysisAttachment
    func analysisExport(result: AnalysisResult, context: TaxValue, format: AnalysisInterchangeFormat) async throws -> AnalysisExportFile
}
