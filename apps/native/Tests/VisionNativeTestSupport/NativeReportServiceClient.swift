public import Foundation
public import VisionNativeCore

/// The reports endpoints answer a `NativeReportDocument` in the success envelope. One attempt; the
/// document is then drawn locally.
public struct NativeReportsAPIService: NativeReportService {
    private let client: APIClient
    private let render: NativeReportPDFRenderer
    public init(
        client: APIClient,
        render: @escaping NativeReportPDFRenderer = { _ in
            throw DomainError.defect("Report drawing is unavailable")
        }
    ) {
        self.client = client
        self.render = render
    }
    public func generate(_ request: NativeReportRequest) async throws -> NativeReportFile {
        let operation = NativeReportPDFOperation(request: request)
        let response = try await client.downloadResponse(operation, fallbackMessage: "Report download failed")
        let document = try APIClient.decode(
            response, as: NativeReportDocument.self, label: "POST \(operation.path)"
        ).get()
        return NativeReportFile(filename: document.filename, pdf: try await render(document))
    }
}
