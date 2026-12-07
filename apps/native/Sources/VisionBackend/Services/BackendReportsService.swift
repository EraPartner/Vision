public import Foundation
public import VisionNativeCore

/// The native reports service of ADR-275: the print pipeline's report document comes from the
/// in-process `ReportsArea` behind its concurrency slots — Swift values in and out,
/// `DomainError` failures, no envelope, no path, no status.
public struct BackendReportsService: Sendable, NativeReportService {
    private let database: BackendDatabase
    private let render: NativeReportPDFRenderer

    public init(dependencies: InProcessBackend.AppDependencies, render: @escaping NativeReportPDFRenderer) {
        self.init(database: dependencies.database, render: render)
    }

    init(database: BackendDatabase, render: @escaping NativeReportPDFRenderer) {
        self.database = database
        self.render = render
    }

    public func generate(_ request: NativeReportRequest) async throws -> NativeReportFile {
        let document: NativeReportDocument = try await call { session in
            guard let kind = ReportKind(rawValue: request.type.rawValue) else {
                throw DomainError.notFound("No report of type \(request.type.rawValue)")
            }
            let body = try ReportsArea.parseBody(try RequestBody.parseJavaScript(try NativeRequest.body(request.body)))
            let document = try ReportsArea.generate(session, kind: kind, body: body)
            return try document.envelopeValue.decode(NativeReportDocument.self)
        }
        return NativeReportFile(filename: document.filename, pdf: try await render(document))
    }

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await ReportSlots.shared.run { try await self.database.run(body) }
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }
}
