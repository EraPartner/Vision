import Foundation

public protocol ResearchChartBuilderService: ResearchService {
    func researchMacroSearch(query: String) async throws -> ResearchSnapshot<ResearchMacroSearchData>
    func researchMacroSeries(provider: String, seriesId: String, range: String) async throws -> ResearchSnapshot<  // lint:allow raw-id macro data series code of the research provider, not a stored entity
        ResearchMacroSeriesData
    >
}
