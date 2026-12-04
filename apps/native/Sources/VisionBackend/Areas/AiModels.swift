import Foundation
import VisionNativeCore

/// The model routes of `routes/ai.ts`: the Ollama status, the installed models, the memory
/// advisor facts of `GET /model/fit`, and the best-effort warm/release residency hints. The
/// warm and release routes answer 204 whenever there is nothing to do or Ollama can't be
/// reached, so the chat page never sees an error for a hint.
enum AiModelsArea {
    static func register(_ backend: inout InProcessBackend, stack: AiChatStack) {
        backend.serve(OpenAPIOperations.GetAiStatus.self) { _ in
            let health = await stack.client.healthCheck()
            return HandlerResult(data: .object([
                "ok": .bool(health.reachable),
                "baseUrl": .string(health.baseUrl),
                "displayUrl": .string(health.baseUrl),
                "modelCount": .int(health.modelCount ?? 0),
                "error": health.error.map(JSONValue.string) ?? .null,
                "code": health.code.map(JSONValue.string) ?? .null,
                "hint": .null,
                "defaultModel": .string(AiSettings.defaultModel),
                "enabled": .bool(AiSettings.aiChatEnabled),
            ]))
        }
        backend.serve(OpenAPIOperations.GetAiModels.self) { _ in
            do {
                let models = try await stack.client.listModels()
                return HandlerResult(
                    data: .object([
                        "items": .array(models.map(Self.modelJSON)),
                        "total": .int(models.count),
                    ]))
            } catch let error as OllamaError {
                // The Node route's "Ollama not reachable: …" 502 is masked by the production
                // error handler; the Ollama detail survives only in `details.ollamaCode`.
                throw BackendHTTPError(
                    status: 502, code: "BAD_GATEWAY",
                    message: "An internal server error occurred. Please try again later.",
                    details: .object(["ollamaCode": error.code.map(JSONValue.string) ?? .null]))
            }
        }
        backend.serve(OpenAPIOperations.GetAiModelFit.self) { request in
            let model = try Self.modelQuery(request) ?? AiSettings.defaultModel
            let summary = await stack.tuner.profileSummary(model)
            return HandlerResult(data: .object([
                "model": .string(summary.model),
                "totalMemoryBytes": JSValue.number(summary.totalMemoryBytes).envelopeValue,
                "weightBytes": summary.weightBytes.map { JSValue.number($0).envelopeValue } ?? .null,
                "kvBytesPerToken": summary.kvBytesPerToken.map { JSValue.number($0).envelopeValue } ?? .null,
                "maxNumCtx": summary.maxNumCtx.map { .int($0) } ?? .null,
            ]))
        }
        backend.serve(OpenAPIOperations.WarmAiModel.self) { request in
            try await Self.residency(request, stack: stack, warm: true)
            return HandlerResult.noContent
        }
        backend.serve(OpenAPIOperations.ReleaseAiModel.self) { request in
            try await Self.residency(request, stack: stack, warm: false)
            return HandlerResult.noContent
        }
    }

    /// One installed model as `listModels` maps it.
    static func modelJSON(_ model: OllamaClient.ModelSummary) -> JSONValue {
        .object([
            "name": model.name.map(JSONValue.string) ?? .null,
            "size": model.size.map { JSValue.number($0).envelopeValue } ?? .null,
            "family": model.family.map(JSONValue.string) ?? .null,
            "parameterSize": model.parameterSize.map(JSONValue.string) ?? .null,
            "quantization": model.quantization.map(JSONValue.string) ?? .null,
            "modifiedAt": model.modifiedAt.map(JSONValue.string) ?? .null,
        ])
    }

    /// `modelQuerySchema` (`omitPaths`): an optional non-blank `model` query parameter.
    static func modelQuery(_ request: InProcessRequest) throws -> String? {
        guard let raw = request.query("model") else { return nil }
        guard !JavaScriptWhitespace.trim(raw).isEmpty else {
            throw BackendHTTPError.validation("\"model\" must be a non-empty string")
        }
        return raw
    }

    /// `modelBodySchema` (`omitPaths`): an optional non-blank `model` body field, as the
    /// generated residency request.
    static func modelBody(_ request: InProcessRequest) throws -> OpenAPI.AiModelResidencyRequest? {
        guard let body = try RequestBody.parse(request.body) else { return nil }
        guard case .object(let object) = body else {
            throw BackendHTTPError.validation(InputIssues.expected("object", received: body))
        }
        guard let value = object["model"] else { return nil }
        guard case .string(let model) = value, !JavaScriptWhitespace.trim(model).isEmpty else {
            throw BackendHTTPError.validation("\"model\" must be a non-empty string")
        }
        return OpenAPI.AiModelResidencyRequest(model: model)
    }

    /// `sameModel`: Ollama lists `name:tag`; a request may omit the implicit `:latest`.
    static func sameModel(_ listed: String?, _ requested: String) -> Bool {
        guard let listed else { return false }
        func withTag(_ name: String) -> String { name.contains(":") ? name : "\(name):latest" }
        return withTag(listed) == withTag(requested)
    }

    /// `residencyRoute`: the best-effort warm/release hints, 204 whatever happens. Registered
    /// before the enabled check, so a disabled chat is a no-op rather than a 503.
    static func residency(_ request: InProcessRequest, stack: AiChatStack, warm: Bool) async throws {
        // The body parse is the route's own 400; only the Ollama calls below are best-effort.
        let model = try modelBody(request)?.model ?? AiSettings.defaultModel
        guard AiSettings.aiChatEnabled, model != AppleFoundationModel.name else { return }
        do {
            let residency = await stack.tuner.residencyFor(model)
            if warm {
                let window = await stack.tuner.warmWindow(model)
                try await stack.client.setModelResidency(
                    model: model, keepAlive: residency.active, numCtx: window)
            } else {
                let running = try await stack.client.listRunningModels()
                guard running.contains(where: { sameModel($0.model, model) }) else { return }
                try await stack.client.setModelResidency(model: model, keepAlive: residency.release)
                if case .seconds(0) = residency.release { stack.tuner.forget(model) }
            }
        } catch {
            return
        }
    }
}
