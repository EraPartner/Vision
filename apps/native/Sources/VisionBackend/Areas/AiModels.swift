import Foundation
import VisionNativeCore

/// The model routes of `routes/ai.ts`: the Ollama status, the installed models, the memory
/// advisor facts of `GET /model/fit`, and the best-effort warm/release residency hints. The
/// warm and release routes answer 204 whenever there is nothing to do or Ollama can't be
/// reached, so the chat page never sees an error for a hint.
enum AiModelsArea {
    static func register(_ backend: inout InProcessBackend, stack: AiChatStack) {
        backend.serve(OpenAPIOperations.GetAiStatus.self) { _ in HandlerResult(data: await status(stack)) }
        backend.serve(OpenAPIOperations.GetAiModels.self) { _ in
            do {
                let items = try await models(stack)
                return HandlerResult(data: .object(["items": .array(items), "total": .int(items.count)]))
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
            HandlerResult(data: await fit(stack, model: try modelQuery(request) ?? AiSettings.defaultModel))
        }
        backend.serve(OpenAPIOperations.WarmAiModel.self) { request in
            // The body parse is the route's own 400; only the Ollama calls are best-effort.
            await warm(stack, model: try modelBody(request)?.model ?? AiSettings.defaultModel)
            return HandlerResult.noContent
        }
        backend.serve(OpenAPIOperations.ReleaseAiModel.self) { request in
            await release(stack, model: try modelBody(request)?.model ?? AiSettings.defaultModel)
            return HandlerResult.noContent
        }
    }

    /// Whether Ollama answers, and with which default model.
    static func status(_ stack: AiChatStack) async -> JSONValue {
        let health = await stack.client.healthCheck()
        return .object([
            "ok": .bool(health.reachable),
            "baseUrl": .string(health.baseUrl),
            "displayUrl": .string(health.baseUrl),
            "modelCount": .int(health.modelCount ?? 0),
            "error": health.error.map(JSONValue.string) ?? .null,
            "code": health.code.map(JSONValue.string) ?? .null,
            "hint": .null,
            "defaultModel": .string(AiSettings.defaultModel),
            "enabled": .bool(AiSettings.aiChatEnabled),
        ])
    }

    /// The installed models.
    static func models(_ stack: AiChatStack) async throws -> [JSONValue] {
        try await stack.client.listModels().map(modelJSON)
    }

    /// The memory facts of one model.
    static func fit(_ stack: AiChatStack, model: String) async -> JSONValue {
        let summary = await stack.tuner.profileSummary(model)
        return .object([
            "model": .string(summary.model),
            "totalMemoryBytes": WireValue.number(summary.totalMemoryBytes).envelopeValue,
            "weightBytes": summary.weightBytes.map { WireValue.number($0).envelopeValue } ?? .null,
            "kvBytesPerToken": summary.kvBytesPerToken.map { WireValue.number($0).envelopeValue } ?? .null,
            "maxNumCtx": summary.maxNumCtx.map { .int($0) } ?? .null,
        ])
    }

    /// One installed model as `listModels` maps it.
    static func modelJSON(_ model: OllamaClient.ModelSummary) -> JSONValue {
        .object([
            "name": model.name.map(JSONValue.string) ?? .null,
            "size": model.size.map { WireValue.number($0).envelopeValue } ?? .null,
            "family": model.family.map(JSONValue.string) ?? .null,
            "parameterSize": model.parameterSize.map(JSONValue.string) ?? .null,
            "quantization": model.quantization.map(JSONValue.string) ?? .null,
            "modifiedAt": model.modifiedAt.map(JSONValue.string) ?? .null,
        ])
    }

    /// `modelQuerySchema` (`omitPaths`): an optional non-blank `model` query parameter.
    static func modelQuery(_ request: InProcessRequest) throws -> String? {
        guard let raw = request.query("model") else { return nil }
        guard !TextWhitespace.trim(raw).isEmpty else {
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
        guard case .string(let model) = value, !TextWhitespace.trim(model).isEmpty else {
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

    /// `residencyRoute`'s warm: loads the model before its first question. A hint: a disabled chat
    /// or an Ollama that does not answer makes it a no-op.
    static func warm(_ stack: AiChatStack, model: String) async {
        guard hasResidency(model) else { return }
        let residency = await stack.tuner.residencyFor(model)
        let window = await stack.tuner.warmWindow(model)
        // lint:allow discarded-error the first question loads the model and reports its failure
        try? await stack.client.setModelResidency(model: model, keepAlive: residency.active, numCtx: window)
    }

    /// `residencyRoute`'s release: lets a loaded model leave the memory. A hint, as `warm`.
    static func release(_ stack: AiChatStack, model: String) async {
        guard hasResidency(model) else { return }
        do {
            let residency = await stack.tuner.residencyFor(model)
            guard try await stack.client.listRunningModels().contains(where: { sameModel($0.model, model) })
            else { return }
            try await stack.client.setModelResidency(model: model, keepAlive: residency.release)
            if case .seconds(0) = residency.release { stack.tuner.forget(model) }
        } catch {
            return
        }
    }

    private static func hasResidency(_ model: String) -> Bool {
        AiSettings.aiChatEnabled && model != AppleFoundationModel.name
    }
}
