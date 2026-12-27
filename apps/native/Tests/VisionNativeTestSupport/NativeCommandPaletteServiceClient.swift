import Foundation
public import VisionNativeCore

extension APIClient: NativeCommandPaletteService {
    public func paletteRecipients(query: String) async throws -> [OpenAPI.Recipient] {
        try await send(OpenAPIOperations.GetRecipients(limit: 5, search: query, active: true)).items
    }
    public func paletteQuote(symbol: String) async throws -> ResearchQuote? {
        try await marketQuotes(symbols: [symbol], detail: "basic").first
    }
}
