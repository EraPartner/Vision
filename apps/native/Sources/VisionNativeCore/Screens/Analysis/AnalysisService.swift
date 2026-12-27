import Foundation

public protocol AnalysisService: AnalysisInterchangeService {
    func analysisCatalog() async throws -> AnalysisCatalog
    func analysisExecute(_ input: TaxValue) async throws -> AnalysisResult
    func analysisCancel(requestId: String) async throws -> TaxValue  // lint:allow raw-id client-generated correlation token for an in-flight request, not a stored entity
    func analysisDrill(plan: AnalysisPlan, row: AnalysisRow, requestId: String) async throws -> AnalysisResult  // lint:allow raw-id client-generated correlation token for an in-flight request, not a stored entity
    func analysisPivot(plan: AnalysisPlan, config: AnalysisPivotConfig, requestId: String) async throws  // lint:allow raw-id client-generated correlation token for an in-flight request, not a stored entity
        -> AnalysisPivotResult
    func evaluateExtension(_ input: TaxValue) async throws -> AnalysisExtensionOutput
    func analysisSaved(workspace: AnalysisWorkspace?) async throws -> [AnalysisSaved]
    func analysisSave(id: SavedAnalysisID?, input: TaxValue) async throws -> AnalysisSaved
    func analysisRunSaved(id: SavedAnalysisID) async throws -> AnalysisSaved
    func analysisDeleteSaved(id: SavedAnalysisID) async throws
    func analysisVersions(id: SavedAnalysisID) async throws -> [AnalysisSavedVersion]
    func analysisRestore(id: SavedAnalysisID, version: Int, expectedVersion: Int) async throws -> AnalysisSaved
    func analysisPreviewProposal(_ proposal: AnalysisEditProposal) async throws -> AnalysisProposalPreview
    func analysisApplyProposal(_ proposal: AnalysisEditProposal) async throws -> AnalysisSaved
    func analysisGenerateProposal(id: SavedAnalysisID, instruction: String, model: String?) async throws
        -> AnalysisProposalPreview
}
