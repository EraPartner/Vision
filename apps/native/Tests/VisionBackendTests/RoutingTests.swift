import VisionNativeTestSupport
import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The routing transport of ADR-272/ADR-275: every operation in-process, no fallback.
@Suite struct RoutingTests {
    static func request(_ method: HTTPMethod, _ path: String) throws -> APIRequest {
        APIRequest(
            method: method, url: try #require(URL(string: "http://127.0.0.1:3001\(path)")), headers: [:], body: nil)
    }

    /// The multipart and event-stream routes and the report download have no generated struct
    /// (`native-openapi.ts` writes JSON bodies only); their hand-written route descriptors
    /// carry the id too.
    static let handWrittenUploadIds: Set<String> = [
        AttachmentUploadRequest.operationId,
        ImportCsvRequest.operationId,
        ImportCsvCustomRequest.operationId,
        ImportCsvStreamRequest.operationId,
        ImportRecipientsRequest.operationId,
        ImportCategoriesRequest.operationId,
        PortfolioImportCsvCustomRequest.operationId,
        PortfolioImportCsvStreamRequest.operationId,
        AIChatStreamRequest.operationId,
        AIUploadResearchDocumentRequest.operationId,
        PortfolioImportProbeRequest.operationId,
        // The app posts every report type through one templated operation
        // (`/api/reports/{type}`) where the spec names one operation per type.
        NativeReportPDFOperation.operationId,
    ]

    /// Spec operations the app reaches through a hand-written operation of its own.
    static let servedAs: [String: String] = [
        "generateFinancialReport": NativeReportPDFOperation.operationId,
        "generatePortfolioReport": NativeReportPDFOperation.operationId,
        "generateTaxReport": NativeReportPDFOperation.operationId,
    ]

    @Test func liveHandlersAreExactlyThePortedList() {
        #expect(InProcessBackend.live(.init(database: BackendDatabase())).operationIds == PortedOperations.ids)
        #expect(
            PortedOperations.ids.isSubset(of: Set(OpenAPIOperations.operationIds).union(Self.handWrittenUploadIds)))
    }

    /// Finding 16: a literal path wins over a `{id}` capture, and the literal paths no ported
    /// operation serves are not mistaken for an ID.
    @Test func literalPathsAreNotMistakenForIDs() async throws {
        let backend = InProcessBackend.live(.init(database: BackendDatabase()))
        #expect(backend.match(try Self.request(.get, "/api/investments/providers"))?.0.operationId == "listInvestmentProviders")
        #expect(backend.match(try Self.request(.get, "/api/investments/7"))?.0.operationId == "getInvestment")
        #expect(backend.match(try Self.request(.get, "/api/transactions/transfer-suggestions")) == nil)
        #expect(backend.match(try Self.request(.get, "/api/recipients/clusters")) == nil)

        let database = BackendDatabase()
        await database.resume(databasePath: ":memory:")
        let transport = RoutingAPITransport(backend: .live(.init(database: database)))
        await #expect(throws: APIError.self) {
            try await transport.send(try Self.request(.get, "/api/recipients/clusters"))
        }
    }

    /// Every literal path in `openapi.yaml` reaches its own operation: in-process when ported,
    /// else none. Keeps `InProcessBackend.unportedLiteralPaths` complete as routes are ported.
    @Test func everyLiteralSpecPathReachesItsOwnOperation() throws {
        let spec = try String(
            contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("openapi.yaml"), encoding: .utf8)
        var path: String?
        var method: HTTPMethod?
        var checked = 0
        let backend = InProcessBackend.live(.init(database: BackendDatabase()))
        for line in spec.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("  /"), !line.hasPrefix("   "), line.hasSuffix(":") {
                path = String(line.dropFirst(2).dropLast())
                method = nil
            } else if line.hasPrefix("    "), !line.hasPrefix("     "), line.hasSuffix(":") {
                method = HTTPMethod(rawValue: line.trimmingCharacters(in: .whitespaces).dropLast().uppercased())
            } else if line.hasPrefix("      operationId: "), let currentPath = path, let currentMethod = method,
                !currentPath.contains("{")
            {
                let id = line.dropFirst("      operationId: ".count).trimmingCharacters(in: .whitespaces)
                let matched = backend.match(try Self.request(currentMethod, currentPath))?.0.operationId
                let servingId = Self.servedAs[id] ?? id
                #expect(
                    matched == (PortedOperations.ids.contains(servingId) ? servingId : nil),
                    "\(currentMethod.rawValue) \(currentPath) (\(id)) matched \(matched ?? "nothing")")
                checked += 1
            }
        }
        #expect(checked > 100)
    }

    @Test func requestsNoOperationServesFailAsBackendUnavailable() async throws {
        let database = BackendDatabase()
        await database.resume(databasePath: ":memory:")
        let transport = RoutingAPITransport(backend: .live(.init(database: database)))
        await #expect(throws: APIError.self) {
            try await transport.send(try Self.request(.get, "/api/transactions/transfer-suggestions"))
        }
    }

    @Test func portedOperationsFailWithoutADatabaseFile() async throws {
        let transport = RoutingAPITransport(backend: .live(.init(database: BackendDatabase())))
        await #expect(throws: APIError.self) { try await transport.send(try Self.request(.get, "/api/tags")) }
    }

    @Test func aSuspendedDatabaseFailsLikeAStoppedBackend() async throws {
        let database = BackendDatabase()
        await database.resume(databasePath: ":memory:")
        await database.suspend()
        let transport = RoutingAPITransport(backend: .live(.init(database: database)))
        await #expect(throws: DomainError.self) { try await transport.send(try Self.request(.get, "/api/tags")) }
    }

    @Test func portedOperationsRunInProcessWithTheirPathParameters() async throws {
        var backend = InProcessBackend()
        backend.register(OpenAPIOperations.GetTransaction.self) { request in
            let id = request.pathParameters["id"] ?? "?"
            return APIResponse(status: 200, body: Data("swift \(id) \(request.query("x") ?? "-")".utf8))
        }
        let transport = RoutingAPITransport(backend: backend)
        let template = OpenAPIOperations.GetTransaction.pathTemplate
        let path = template.replacingOccurrences(of: "{id}", with: "42") + "?x=a%20b"
        let response = try await transport.send(try Self.request(.get, path))
        #expect(response.body == Data("swift 42 a b".utf8))
        // Another method on the same path, and a longer path, serve no operation and fail.
        await #expect(throws: APIError.self) {
            try await transport.send(try Self.request(.delete, template.replacingOccurrences(of: "{id}", with: "42")))
        }
        await #expect(throws: APIError.self) {
            try await transport.send(
                try Self.request(.get, template.replacingOccurrences(of: "{id}", with: "42") + "/x"))
        }
    }
}
