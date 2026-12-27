import Foundation
import Testing
import VisionNativeTestSupport

@testable import VisionNativeCore

/// Collects what a `@Sendable` progress callback received.
actor ProgressLog {
    private(set) var items: [ImportProgress] = []
    func append(_ item: ImportProgress) { items.append(item) }
}

enum PlumbingFixture {
    static let base = URL(string: "http://127.0.0.1:54331")!

    static func client(transport: FakeTransport = FakeTransport([])) -> APIClient {
        APIClient(baseURL: { base }, transport: transport, requestId: { "req-1" })
    }

    static let file = ImportFile(name: "bank.csv", data: Data("Date,Payee,Amount\n".utf8), mimeType: "text/csv")
}

@Suite struct ImportClientOperationTests {
    @Test func theTypedOperationsUseTheirPaths() async throws {
        let transport = FakeTransport([
            .response(
                200,
                #"{"ok":true,"data":{"items":[{"key":"kbc","name":"KBC","adapter_class":"KbcAdapter"}],"total":1}}"#),
            .response(200, #"{"ok":true,"data":{"deleted":4,"recipientsRemoved":1}}"#),
            .response(200, #"{"ok":true,"data":{"total":0,"limit":10,"offset":20,"items":[]}}"#),
        ])
        let client = PlumbingFixture.client(transport: transport)
        #expect(
            try await client.supportedAdapters() == [ImportAdapter(key: "kbc", name: "KBC", adapterClass: "KbcAdapter")]
        )
        #expect(try await client.rollbackImportBatch(id: "12") == 4)
        let page: ImportBatchPage = try await client.importBatches(limit: 10, offset: 20)
        #expect(page.offset == 20)
        let urls = await transport.requests.map { request in request.method.rawValue + " " + request.url.absoluteString
        }
        #expect(
            urls == [
                "GET http://127.0.0.1:54331/api/info/supported-adapters",
                "DELETE http://127.0.0.1:54331/api/import/batches/12",
                "GET http://127.0.0.1:54331/api/import/batches?limit=10&offset=20",
            ])
    }
}
