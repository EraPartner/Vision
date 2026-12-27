import Foundation

public protocol DossiersService: Sendable {
    func listDossiers(offset: Int) async throws -> ResearchDossierListPage
    func getDossier(id: ResearchDossierID) async throws -> ResearchDossier
    func createDossier(_ content: ResearchDossierContent) async throws -> ResearchDossier
    func updateDossier(id: ResearchDossierID, content: ResearchDossierContent, expectedVersion: Int) async throws
        -> ResearchDossier
    func deleteDossier(id: ResearchDossierID) async throws
    func dossierVersions(id: ResearchDossierID) async throws -> [ResearchDossierVersion]
    func restoreDossier(id: ResearchDossierID, version: Int, expectedVersion: Int) async throws -> ResearchDossier
    func exportDossiers(id: ResearchDossierID?) async throws -> ResearchDossierExport
    func dossierCategories() async throws -> [ResearchDossierPickerItem<CategoryID>]
    func dossierInvestments() async throws -> [ResearchDossierPickerItem<InvestmentID>]
    func dossierAnalyses() async throws -> [ResearchDossierPickerItem<SavedAnalysisID>]
    func dossierDocuments() async throws -> [ResearchDossierDocument]
}
