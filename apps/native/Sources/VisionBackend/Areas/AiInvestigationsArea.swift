import Foundation
import VisionNativeCore

/// The AI investigation routes of `routes/aiResearch.ts`: the create with its strict request
/// schema, the read with the steps, the resume with its waiting and scope guards, the
/// cancel and the delete. The create and the resume answer the queued row and start the run beside
/// it, the way the Bun backend's background task did.
/// `GET /investigations` is not in the native client's allow-list and stays on Bun.
enum AiInvestigationsArea {
    /// `z.uuid()`'s own message, `parseInput(uuid, req.params.id)` throws.
    private static func pathId(_ request: InProcessRequest) throws -> String {
        guard let id = request.pathParameters["id"], PortfolioTransactionsArea.isWireUUID(id) else {
            throw BackendHTTPError.validation("Invalid UUID")
        }
        return id
    }

    static func register(_ backend: inout InProcessBackend, service: AiInvestigationService) {
        backend.serve(OpenAPIOperations.CreateAiInvestigation.self) { request in
            let parsed = try AiInvestigationService.Request.parse(
                try RequestBody.parseWire(request.body))
            let job = try await service.create(parsed)
            await service.start(id: job.id)
            return HandlerResult(status: 202, data: job.json)
        }
        backend.serve(OpenAPIOperations.GetAiInvestigation.self) { request in
            let id = try pathId(request)
            guard let found = try await service.get(id: id) else {
                throw BackendHTTPError.notFound("Investigation not found")
            }
            var job = found.job.json
            guard case .object(var fields) = job else { return HandlerResult(data: job) }
            fields["steps"] = found.steps
            job = .object(fields)
            return HandlerResult(data: job)
        }
        backend.serve(OpenAPIOperations.ResumeAiInvestigation.self) { request in
            let id = try pathId(request)
            let body = try RequestBody.parseWire(request.body) ?? .object(WireObject())
            let parsed: WireValue
            switch AiInvestigationService.resumeSchema.parse(body) {
            case .failure(let failure):
                throw BackendHTTPError.validation(failure.message)
            case .success(let value):
                parsed = value ?? .object(WireObject())
            }
            let fields = parsed.objectValue ?? WireObject()
            let clarification = fields["clarification"] == .null ? nil : fields["clarification"]?.stringValue
            let scope = fields["scope"] == .null ? nil : fields["scope"]
            let job: AiInvestigationRepository.Job
            do {
                guard let found = try await service.resume(
                    id: id, clarification: clarification, scope: scope)
                else {
                    throw BackendHTTPError.notFound("Investigation not found")
                }
                job = found
            } catch let failure as AiInvestigationService.Failure {
                if let forwarded = failure.forwarded { throw forwarded }
                throw failure
            }
            // The runner itself leaves a job that is done untouched.
            await service.start(id: id, skipAttemptedExternal: true)
            return HandlerResult(status: 202, data: job.json)
        }
        backend.serve(OpenAPIOperations.CancelAiInvestigation.self) { request in
            let id = try pathId(request)
            guard let job = try await service.cancel(id: id) else {
                throw BackendHTTPError.notFound("Investigation is not active")
            }
            return HandlerResult(data: job.json)
        }
        backend.serve(OpenAPIOperations.DeleteAiInvestigation.self) { request in
            let id = try pathId(request)
            guard try await service.delete(id: id) else {
                throw BackendHTTPError.notFound("Investigation not found")
            }
            return HandlerResult(status: 204, data: .null)
        }
    }
}
