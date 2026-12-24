import Foundation
import VisionNativeCore

/// The AI investigation routes of `routes/aiResearch.ts`: the create with its strict request
/// schema, the read with the steps, the resume with its waiting and scope guards, the
/// cancel and the delete. The jobs the create and the resume start run to completion beside
/// the answered row, the way the Bun backend's background task does by the time the next
/// request reads the job, so the corpus replays the finished state on the next step. The app
/// does not wait: `BackendAIInvestigationService` starts the run and answers.
/// `GET /investigations` is not in the native client's allow-list and stays on Bun.
enum AiInvestigationsArea {
    static let notFound = BackendHTTPError.notFound("Investigation not found")
    static let notActive = BackendHTTPError.notFound("Investigation is not active")

    /// `z.uuid()`'s own message, `parseInput(uuid, req.params.id)` throws.
    static func jobId(_ text: String?) throws -> String {
        guard let text, PortfolioTransactionsArea.isWireUUID(text) else {
            throw BackendHTTPError.validation("Invalid UUID")
        }
        return text
    }

    /// The job with its steps, as a read answers it.
    static func answer(_ found: (job: AiInvestigationRepository.Job, steps: JSONValue)?) throws -> JSONValue {
        guard let found else { throw notFound }
        guard case .object(var fields) = found.job.json else { return found.job.json }
        fields["steps"] = found.steps
        return .object(fields)
    }

    /// The strict resume body: what the user answered, and the scope the resumed job should have.
    static func parseResume(_ body: WireValue) throws -> (clarification: String?, scope: WireValue?) {
        switch AiInvestigationService.resumeSchema.parse(body) {
        case .failure(let failure):
            throw BackendHTTPError.validation(failure.message)
        case .success(let value):
            let fields = value?.objectValue ?? WireObject()
            return (fields["clarification"]?.stringValue, fields["scope"] == .null ? nil : fields["scope"])
        }
    }

    static func register(_ backend: inout InProcessBackend, service: AiInvestigationService) {
        backend.serve(OpenAPIOperations.CreateAiInvestigation.self) { request in
            let parsed = try AiInvestigationService.Request.parse(
                try RequestBody.parseWire(request.body))
            let job = try await service.create(parsed)
            let answer = job.json
            // The run the Bun backend starts beside its 202: the corpus reads the finished
            // job on the next step, never between the two.
            _ = try? await service.run(id: job.id)
            return HandlerResult(status: 202, data: answer)
        }
        backend.serve(OpenAPIOperations.GetAiInvestigation.self) { request in
            HandlerResult(data: try answer(await service.get(id: try jobId(request.pathParameters["id"]))))
        }
        backend.serve(OpenAPIOperations.ResumeAiInvestigation.self) { request in
            let id = try jobId(request.pathParameters["id"])
            let input = try parseResume(RequestBody.parseWire(request.body) ?? .object(WireObject()))
            let answer: JSONValue
            do {
                guard let job = try await service.resume(
                    id: id, clarification: input.clarification, scope: input.scope)
                else { throw notFound }
                answer = job.json
            } catch let failure as AiInvestigationService.Failure {
                if let forwarded = failure.forwarded { throw forwarded }
                throw failure
            }
            // The run the resume starts beside its 202; the runner itself returns the
            // terminal job untouched.
            _ = try? await service.run(id: id, skipAttemptedExternal: true)
            return HandlerResult(status: 202, data: answer)
        }
        backend.serve(OpenAPIOperations.CancelAiInvestigation.self) { request in
            guard let job = try await service.cancel(id: try jobId(request.pathParameters["id"])) else {
                throw notActive
            }
            return HandlerResult(data: job.json)
        }
        backend.serve(OpenAPIOperations.DeleteAiInvestigation.self) { request in
            guard try await service.delete(id: try jobId(request.pathParameters["id"])) else { throw notFound }
            return HandlerResult(status: 204, data: .null)
        }
    }
}
