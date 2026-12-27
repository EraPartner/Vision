public import Foundation
public import VisionNativeCore

/// An error the TypeScript backend raises as an `AppError` subclass
/// (`middleware/errorHandler.ts`): its status, code and message reach the client.
public struct BackendHTTPError: Error, Equatable, Sendable, ProviderFailure {
    public let status: Int
    public let code: String
    public let message: String
    public let details: JSONValue?
    public var failureMessage: String { message }

    public init(status: Int, code: String, message: String, details: JSONValue? = nil) {
        self.status = status
        self.code = code
        self.message = message
        self.details = details
    }

    /// `ValidationError`.
    public static func validation(_ message: String) -> Self {
        Self(status: 400, code: "VALIDATION_ERROR", message: message)
    }

    /// `NotFoundError`.
    public static func notFound(_ message: String) -> Self {
        Self(status: 404, code: "NOT_FOUND", message: message)
    }

    /// `ConflictError`.
    public static func conflict(_ message: String) -> Self {
        Self(status: 409, code: "CONFLICT", message: message)
    }

    /// The failure `error` reports to a client, nil for one that is masked.
    init?(visible error: any Error) {
        if let error = error as? BackendHTTPError {
            self = error
        } else if let error = error as? NetworkBlockedError {
            self = Self(status: 503, code: "SERVICE_UNAVAILABLE", message: error.failureMessage)
        } else {
            return nil
        }
    }

    /// A typed `DomainError` (ADR-275) in the envelope's failure shape, so the typed core's
    /// errors keep their corpus parity. The masked 500 message matches `BackendEnvelope.failure`.
    public init(_ error: DomainError) {
        switch error {
        case .validation(let message): self = .validation(message)
        case .notFound(let message): self = .notFound(message)
        case .conflict(let message): self = .conflict(message)
        case .unavailable(let message):
            self = Self(status: 503, code: "SERVICE_UNAVAILABLE", message: message)
        case .internal:
            self = Self(
                status: 500, code: "INTERNAL_SERVER_ERROR",
                message: "An internal server error occurred. Please try again later.")
        }
    }
}

/// The envelope's failure as the typed error a native screen service reports (ADR-275): a
/// refusal by an upstream or a capacity limit (502 to 504) says why, a 500 does not.
public extension DomainError {
    init(_ error: BackendHTTPError) {
        if error.status == 400 || error.status == 422 {
            self = .validation(error.message)
        } else if error.status == 404 {
            self = .notFound(error.message)
        } else if error.status == 409 {
            self = .conflict(error.message)
        } else if (502...504).contains(error.status) {
            self = .unavailable(error.message)
        } else {
            self = .internal(error.message)
        }
    }
}

public struct HandlerResult: Sendable {
    public let status: Int
    public let data: JSONValue
    /// The typed answer; `data` does not apply.
    let answer: (any InProcessAnswer)?
    /// Headers the route sets beside the envelope's, such as `Idempotent-Replay`.
    public let headers: [String: String]
    /// `res.sendFile`: the raw bytes of a file answer, served with `headers`; the
    /// envelope and `data` do not apply.
    public let file: Data?
    /// Route-specific envelope metadata (`res.ok(data, meta)`), spread after the
    /// request id, as `wrapResponse` merges it.
    public let meta: [String: JSONValue]

    public init(
        status: Int = 200, data: JSONValue, headers: [String: String] = [:], file: Data? = nil,
        meta: [String: JSONValue] = [:]
    ) {
        self.status = status
        self.data = data
        self.headers = headers
        self.file = file
        self.meta = meta
        answer = nil
    }

    init(status: Int, headers: [String: String], meta: [String: JSONValue], answer: any InProcessAnswer) {
        self.status = status
        data = .null
        self.headers = headers
        file = nil
        self.meta = meta
        self.answer = answer
    }

    /// The `items` of a list answer.
    func items() throws -> JSONValue {
        guard let items = data["items"] else { throw DomainError.internal("a list answer lost its items") }
        return items
    }

    /// `res.status(204).send()`: no envelope and no body.
    public static let noContent = HandlerResult(status: 204, data: .null)

    /// `res.sendFile`: the file's bytes with the route's own headers, no envelope.
    public static func fileAnswer(_ bytes: Data, headers: [String: String]) -> HandlerResult {
        HandlerResult(status: 200, data: .null, headers: headers, file: bytes)
    }
}

/// The ADR-026 envelope as the data plane's middleware writes it: `requestId`, `wrapResponse`
/// and the production error handler.
enum BackendEnvelope {
    /// `SAFE_REQUEST_ID` of `middleware/requestId.ts`.
    static func isSafeRequestId(_ value: String) -> Bool {
        let scalars = value.unicodeScalars
        guard (8...128).contains(scalars.count) else { return false }
        return scalars.allSatisfy { scalar in
            switch scalar {
            case "A"..."Z", "a"..."z", "0"..."9", ".", "_", "-": return true
            default: return false
            }
        }
    }

    /// The incoming `X-Request-Id` when it is a safe token, else a new lowercase UUID.
    static func requestId(_ headers: [String: String]) -> String {
        // lint:allow string-literal-compare an HTTP header name
        if let incoming = headers.first(where: { $0.key.lowercased() == "x-request-id" })?.value,
            isSafeRequestId(incoming)
        {
            return incoming
        }
        return UUID().uuidString.lowercased()
    }

    // lint:allow raw-id the envelope's opaque request correlation token
    static func response(status: Int, body: JSONValue, requestId: String) throws -> APIResponse {
        try APIResponse(
            status: status, json: body,
            headers: ["content-type": "application/json; charset=utf-8", "x-request-id": requestId])
    }

    /// `res.ok(data)`: `{ ok: true, data, meta: { requestId } }`.
    // lint:allow raw-id the envelope's opaque request correlation token
    static func success(_ result: HandlerResult, requestId: String) throws -> APIResponse {
        if result.status == 204 {
            return APIResponse(status: 204, body: Data(), headers: ["x-request-id": requestId])
        }
        if let file = result.file {
            return APIResponse(
                status: result.status, body: file,
                headers: ["x-request-id": requestId].merging(result.headers) { _, route in route })
        }
        var meta: [String: JSONValue] = ["requestId": .string(requestId)]
        for (key, value) in result.meta { meta[key] = value }
        if let answer = result.answer {
            return APIResponse(
                status: result.status, answer: EnvelopedAnswer(answer: answer, meta: meta),
                headers: [
                    "content-type": "application/json; charset=utf-8", "x-request-id": requestId,
                ].merging(result.headers) { _, route in route })
        }
        let body: JSONValue = .object(["ok": .bool(true), "data": result.data, "meta": .object(meta)])
        var response = try response(status: result.status, body: body, requestId: requestId)
        if !result.headers.isEmpty {
            response = try APIResponse(
                status: response.status, json: body,
                headers: response.headers.merging(result.headers) { _, route in route })
        }
        return response
    }

    /// `createErrorHandler(() => true)`: a `BackendHTTPError` keeps its status, code and
    /// message; anything else is a 500 whose message is masked, as the packaged backend runs
    /// in production.
    // lint:allow raw-id the envelope's opaque request correlation token
    static func failure(_ error: any Error, requestId: String) throws -> APIResponse {
        let status: Int
        var fields: [String: JSONValue]
        if let error = BackendHTTPError(visible: error) {
            status = error.status
            fields = ["code": .string(error.code), "message": .string(error.message)]
            if let details = error.details { fields["details"] = details }
        } else {
            status = 500
            fields = [
                "code": .string("INTERNAL_SERVER_ERROR"),
                "message": .string("An internal server error occurred. Please try again later."),
            ]
        }
        return try response(
            status: status,
            body: .object([
                "ok": .bool(false), "error": .object(fields), "meta": .object(["requestId": .string(requestId)]),
            ]),
            requestId: requestId)
    }
}

/// A typed answer with the envelope's own metadata.
private struct EnvelopedAnswer: InProcessAnswer {
    let answer: any InProcessAnswer
    let meta: [String: JSONValue]

    var screenValue: any Sendable { answer.screenValue }
    func wireData() throws -> JSONValue { try answer.wireData() }
}

extension InProcessBackend {
    /// Serves `Operation` behind the data plane's envelope: a thrown `BackendHTTPError`
    /// becomes its failure envelope and any other error a masked 500. A suspended database
    /// fails the way a stopped Bun backend did.
    mutating func serve<Operation: APIOperation, Body: BackendAnswer>(
        _ operation: Operation.Type, _ body: @escaping @Sendable (InProcessRequest) async throws -> Body
    ) {
        register(operation) { request in
            let requestId = BackendEnvelope.requestId(request.headers)
            do {
                return try BackendEnvelope.success(try await body(request).handlerResult(), requestId: requestId)
            } catch let error as DomainError where error == .notReady {
                throw DomainError.notReady
            } catch let error as CancellationError {
                throw error
            } catch {
                if BackendHTTPError(visible: error) == nil {
                    DiagnosticLog.shared.failure(Operation.operationId, error)
                }
                return try BackendEnvelope.failure(error, requestId: requestId)
            }
        }
    }
}
