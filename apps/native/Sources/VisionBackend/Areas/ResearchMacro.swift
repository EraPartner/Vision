import Foundation
import VisionNativeCore

/// `routes/research.ts`'s macro routes (ADR-082): the curated catalog search fanned out over
/// the keyless macro providers and unioned, and the provider-pinned series fetch (never a
/// race) with the route's own provider and seriesId shape validation.
enum ResearchMacroArea {
    /// `macroProviderSchema`'s enum issue.
    static let providerMessage = "provider must be one of: fred, eurostat, dbnomics"

    /// `isValidSeriesId`'s cross-field guard.
    static let seriesIdMessage = "valid series_id required for the given provider"

    static func register(_ backend: inout InProcessBackend, stack: ResearchStack) {
        backend.serve(OpenAPIOperations.ResearchMacroSearch.self) { request in
            let q = try ResearchReadsArea.single(request, "q")
            guard !q.isEmpty else {
                return HandlerResult(
                    data: .object(["items": .array([])]),
                    meta: ["provider": .null, "source": .string(ResearchStack.Source.live.rawValue)])
            }
            let result = await stack.searchMacro(q)
            return HandlerResult(
                data: .object(["items": .array(result.items.map { $0.envelopeValue })]),
                meta: ["provider": .null, "source": .string(result.source.rawValue)])
        }
        backend.serve(OpenAPIOperations.ResearchMacroSeries.self) { request in
            let provider = try ResearchReadsArea.single(request, "provider")
            guard MacroCatalog.providers.contains(provider) else {
                throw BackendHTTPError.validation(Self.providerMessage)
            }
            let seriesId = try ResearchReadsArea.single(request, "series_id")
            guard MacroCatalog.isValidSeriesId(provider, seriesId) else {
                throw BackendHTTPError.validation(Self.seriesIdMessage)
            }
            let range = try ResearchReadsArea.single(request, "range")
            let result = await stack.fetchMacroSeries(
                provider: provider, seriesId: seriesId, range: range.isEmpty ? "5y" : range)
            let data =
                result.source == .unavailable
                ? JSONValue.object([
                    "provider": .string(provider),
                    "seriesId": .string(seriesId),
                    "title": .string(seriesId),
                    "points": .array([]),
                ])
                : (result.data.map { $0.envelopeValue } ?? .null)
            return HandlerResult(
                data: data,
                meta: [
                    "provider": result.provider.map(JSONValue.string) ?? .string(provider),
                    "source": .string(result.source.rawValue),
                ])
        }
    }
}
