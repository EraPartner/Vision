import Foundation
public import VisionNativeCore

/// The native reports service of ADR-275: the print pipeline's report document comes from the
/// in-process `ReportsArea` behind its concurrency slots — Swift values in and out,
/// `DomainError` failures, no envelope, no path, no status.
public struct BackendReportsService: Sendable, NativeReportService {
    let scope: ServiceScope
    private let render: NativeReportPDFRenderer

    public init(dependencies: InProcessBackend.AppDependencies, render: @escaping NativeReportPDFRenderer) {
        self.init(database: dependencies.database, render: render)
    }

    init(database: BackendDatabase, render: @escaping NativeReportPDFRenderer) {
        scope = ServiceScope(database)
        self.render = render
    }

    public func generate(_ request: NativeReportRequest) async throws -> NativeReportFile {
        try await perform {
            let document: NativeReportDocument = try await run { session in
                guard let kind = ReportKind(rawValue: request.type.rawValue) else {
                    throw DomainError.notFound("No report of type \(request.type.rawValue)")
                }
                let body = try ReportsArea.parseBody(WireValue(request.body))
                let document = try ReportsArea.generate(session, kind: kind, body: body)
                return try document.envelopeValue.decode(NativeReportDocument.self)
            }
            return NativeReportFile(filename: document.filename, pdf: try await render(document))
        }
    }

    /// Report runs share the area's concurrency slots.
    func run<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        try await ReportSlots.shared.run { () async throws -> Value in try await self.database.run(body) }
    }
}
