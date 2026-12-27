public import Foundation

/// One request to the in-process backend, as the routing transport sees it.
public struct APIRequest: Equatable, Sendable {
    public var method: HTTPMethod
    public var url: URL
    public var headers: [String: String]
    public var body: Data?

    public init(method: HTTPMethod, url: URL, headers: [String: String], body: Data?) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

public struct APIResponse: Equatable, Sendable {
    private enum Content: Sendable {
        case bytes(Data)
        case json(JSONValue)
        case answer(any InProcessAnswer)
    }

    public var status: Int
    private let content: Content
    /// The response headers, names lowercased (a bulk export's `x-exported-count`).
    public var headers: [String: String]

    public init(status: Int, body: Data, headers: [String: String] = [:]) {
        self.status = status
        content = .bytes(body)
        self.headers = headers
    }

    /// An answer whose body stays a JSON value. Throws for a value JSON cannot hold (NaN).
    public init(status: Int, json: JSONValue, headers: [String: String] = [:]) throws {
        try JSONValueDecoder.requireFinite(json)
        self.status = status
        content = .json(json)
        self.headers = headers
    }

    /// A success answer held as a Swift value (ADR-292).
    public init(status: Int, answer: any InProcessAnswer, headers: [String: String] = [:]) {
        self.status = status
        content = .answer(answer)
        self.headers = headers
    }

    public static func == (lhs: APIResponse, rhs: APIResponse) -> Bool {
        lhs.status == rhs.status && lhs.headers == rhs.headers && lhs.json == rhs.json && lhs.bytes == rhs.bytes
    }

    /// The answer when the backend made it as a Swift value.
    public var answer: (any InProcessAnswer)? {
        if case .answer(let answer) = content { return answer }
        return nil
    }

    /// The body as a JSON value, when the answer was made in this process (ADR-283). A typed
    /// answer builds it on each read.
    public var json: JSONValue? {
        switch content {
        case .bytes: return nil
        case .json(let value): return value
        case .answer(let answer): return answer.envelope
        }
    }

    private var bytes: Data {
        if case .bytes(let data) = content { return data }
        return Data()
    }

    /// The body's bytes. A JSON value is written out on each read.
    public var body: Data {
        guard let json else { return bytes }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return (try? encoder.encode(json)) ?? Data()
    }

    /// Whether the answer has no body at all.
    var isEmpty: Bool {
        if case .bytes(let data) = content { return data.isEmpty }
        return false
    }

    /// Decodes the body, from the value when there is one.
    func decodeBody<T: Decodable>(_ type: T.Type, userInfo: [CodingUserInfoKey: any Sendable] = [:]) throws -> T {
        if let json { return try JSONValueDecoder.decode(type, from: json, userInfo: userInfo) }
        let decoder = JSONDecoder()
        decoder.userInfo = userInfo
        return try decoder.decode(type, from: bytes)
    }
}

/// A decoded success value and its original envelope metadata (provider, cache source, request id).
public struct APIDataSnapshot<Value: Sendable>: Sendable {
    public let data: Value
    public let meta: JSONValue?

    public init(data: Value, meta: JSONValue? = nil) {
        self.data = data
        self.meta = meta
    }
}

/// Sends one request. Tests use a fake; the app routes to the in-process backend.
public protocol APITransport: Sendable {
    /// Throws `APIError` or `CancellationError`.
    func send(_ request: APIRequest) async throws -> APIResponse
}

/// A request no ported operation serves, or one sent before the database is open, finds no
/// backend (ADR-272, ADR-275); nothing else is sent anywhere.
public struct UnavailableAPITransport: APITransport {
    public init() {}

    public func send(_ request: APIRequest) async throws -> APIResponse {
        throw APIError.backendUnavailable
    }
}

/// `ApiErrorCode` in packages/types/src/errors.ts.
public enum APIErrorCode: String, Sendable, CaseIterable {
    case validationError = "VALIDATION_ERROR"
    case notFound = "NOT_FOUND"
    case conflict = "CONFLICT"
    case unauthorized = "UNAUTHORIZED"
    case forbidden = "FORBIDDEN"
    case rateLimited = "RATE_LIMITED"
    case internalServerError = "INTERNAL_SERVER_ERROR"
    case badGateway = "BAD_GATEWAY"
    case gatewayTimeout = "GATEWAY_TIMEOUT"
    case serviceUnavailable = "SERVICE_UNAVAILABLE"
    case appError = "APP_ERROR"
}

/// `ApiClientError`: a non-2xx response, from the ADR-026 failure envelope.
public struct APIClientError: Error, Equatable, Sendable {
    public let status: Int
    public let code: APIErrorCode
    public let message: String
    public let details: JSONValue?
    public let requestId: String?

    public init(status: Int, code: APIErrorCode, message: String, details: JSONValue? = nil, requestId: String? = nil) {
        self.status = status
        self.code = code
        self.message = message
        self.details = details
        self.requestId = requestId
    }
}

/// `ApiContractError`: a success body that does not decode as the generated model.
/// `issues` holds `path: problem` strings only, never the offending values.
public struct APIContractError: Error, Equatable, Sendable {
    public let endpoint: String
    public let issues: [String]

    public init(endpoint: String, issues: [String]) {
        self.endpoint = endpoint
        self.issues = issues
    }
}

public enum APIError: Error, Equatable, Sendable, LocalizedError {
    case client(APIClientError)
    case contract(APIContractError)
    case network(String)
    /// No backend: the request reached no operation (ADR-272, ADR-275).
    case backendUnavailable
    case invalidRequest(String)

    public var errorDescription: String? {
        switch self {
        case .client(let error): return error.message
        case .contract(let error):
            return "Response contract violation for \(error.endpoint): \(error.issues.joined(separator: "; "))"
        case .network(let message): return message
        case .backendUnavailable: return "The Vision backend is not running."
        case .invalidRequest(let label): return "Invalid request: \(label)"
        }
    }
}

extension DomainError {
    /// A failure of the request layer as a screen holds it. Only tests send requests; this goes
    /// with `APIClient`.
    public init(_ error: APIError) {
        switch error {
        case .client(let failure):
            switch failure.status {
            case 400, 422: self = .validation(failure.message)
            case 404: self = .notFound(failure.message)
            case 409: self = .conflict(failure.message)
            case ..<500: self = .unavailable(failure.message)
            case 502...504: self = .unavailable(failure.message)
            default:  // lint:allow switch-default any other status is a server failure
                self = .internal(failure.message)
            }
        case .contract, .invalidRequest: self = .internal(error.localizedDescription)
        case .network(let message): self = .unavailable(message)
        case .backendUnavailable: self = .notReady
        }
    }
}

/// The Swift counterpart of `apiRequest` in apps/frontend/src/lib/api/client.ts: the same
/// headers, envelope unwrapping and error shape, over the generated `APIOperation`s. The
/// transport is in-process (ADR-272): one attempt per request, no retry, no timeout.
public struct APIClient: Sendable {
    private let baseURL: @Sendable () async -> URL?
    private let transport: any APITransport
    private let sharedAIReadFlights = NativeSettingsAIReadFlights()
    private let makeRequestId: @Sendable () -> String
    private let callLog: ServiceCallLog

    /// - Parameters:
    ///   - baseURL: the backend origin, kept as the app's stable origin (ADR-272); `nil` until
    ///     the runtime is ready.
    ///   - callLog: where each operation is recorded by its operation id (ADR-278).
    public init(
        baseURL: @escaping @Sendable () async -> URL?,
        transport: any APITransport = UnavailableAPITransport(),
        requestId: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
        callLog: ServiceCallLog = .shared
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.makeRequestId = requestId
        self.callLog = callLog
    }

    private static let clientService = "APIClient"

    /// `${API_BASE_URL}${endpoint}`: the path is appended to the base URL's path, and query
    /// values are escaped like `URLSearchParams`, so a `+` stays a plus sign.
    public static func url(base: URL, path: String, queryItems: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false), path.hasPrefix("/") else {
            return nil
        }
        var prefix = components.percentEncodedPath
        while prefix.hasSuffix("/") { prefix.removeLast() }
        components.percentEncodedPath = prefix + path
        components.percentEncodedQuery = nil
        if !queryItems.isEmpty {
            components.percentEncodedQueryItems = queryItems.map { item in
                URLQueryItem(name: queryEscape(item.name), value: item.value.map(queryEscape))
            }
        }
        components.fragment = nil
        return components.url
    }

    private static let queryCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    private static func queryEscape(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: queryCharacters) ?? ""
    }

    /// Performs the operation and returns the envelope's `data`. Throws `APIError`, or
    /// `CancellationError` when the task is cancelled.
    /// Shares only concurrent status/model reads; callers own their source freshness and invalidation.
    public func coalescedAIRead<Value: Codable & Sendable>(
        key: String, load: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        guard let origin = await baseURL() else { throw APIError.backendUnavailable }
        return try await sharedAIReadFlights.value(origin: origin.absoluteString, key: key, load: load)
    }
    public func invalidateSharedAIReads(keys: [String]) async {
        guard let origin = await baseURL() else { return }
        await sharedAIReadFlights.invalidate(origin: origin.absoluteString, keys: keys)
    }

    public func send<Operation: APIOperation>(_ operation: Operation) async throws -> Operation.Response {
        try await perform(operation, preservingMeta: false).data
    }

    /// Retains metadata from a success envelope with the same transport and decoding.
    public func sendWithMeta<Operation: APIOperation>(_ operation: Operation) async throws
        -> APIDataSnapshot<Operation.Response>
    {
        try await perform(operation, preservingMeta: true)
    }

    private func perform<Operation: APIOperation>(
        _ operation: Operation, preservingMeta: Bool
    ) async throws
        -> APIDataSnapshot<Operation.Response>
    {
        try await callLog.measure(.clientOperation, service: Self.clientService, operation: Operation.operationId) {
            try await performUnlogged(operation, preservingMeta: preservingMeta)
        }
    }

    private func performUnlogged<Operation: APIOperation>(
        _ operation: Operation, preservingMeta: Bool
    ) async throws
        -> APIDataSnapshot<Operation.Response>
    {
        let method = Operation.method
        let label = "\(method.rawValue) \(operation.path)"
        guard let base = await baseURL() else { throw APIError.backendUnavailable }
        guard let url = Self.url(base: base, path: operation.path, queryItems: operation.queryItems) else {
            throw APIError.invalidRequest(label)
        }
        let body: Data?
        do {
            body = try operation.encodedBody()
        } catch {
            throw APIError.invalidRequest(label)
        }
        // One correlation id for the request, like `apiRequest`.
        let headers = requestHeaders(contentType: operation.contentType)
        let request = APIRequest(method: method, url: url, headers: headers, body: body)
        let outcome: Result<APIDataSnapshot<Operation.Response>, APIError>
        do {
            let response = try await transport.send(request)
            outcome = Self.decodeSnapshot(
                response, as: Operation.Response.self, label: label, preservingMeta: preservingMeta)
        } catch let error as APIError {
            outcome = .failure(error)
        } catch let error as DomainError {
            // A transport that answers as a service does; the tests of the screens have them.
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            outcome = .failure(.network(error.localizedDescription))
        }
        switch outcome {
        case .success(let value):
            // The answer's buffers are free by now; relieve once the app goes quiet.
            MemoryRelief.shared.request()
            return value
        case .failure(let error):
            throw error
        }
    }

    /// `requestBlob`: a file the endpoint answers with (an export) instead of a JSON envelope.
    /// One attempt, like the web's `rawFetch`; a non-2xx answer throws its failure envelope
    /// with `fallbackMessage`.
    public func download<Operation: APIOperation>(_ operation: Operation, fallbackMessage: String = "Export failed")
        async throws -> Data
    {
        try await downloadResponse(operation, fallbackMessage: fallbackMessage).body
    }

    /// `requestBlobWithResponse`: `download` with the response headers (a bulk export's
    /// `X-Exported-Count`).
    public func downloadResponse<Operation: APIOperation>(
        _ operation: Operation, fallbackMessage: String = "Export failed"
    ) async throws -> APIResponse {
        try await callLog.measure(.clientOperation, service: Self.clientService, operation: Operation.operationId) {
            try await downloadResponseUnlogged(operation, fallbackMessage: fallbackMessage)
        }
    }

    private func downloadResponseUnlogged<Operation: APIOperation>(
        _ operation: Operation, fallbackMessage: String
    ) async throws -> APIResponse {
        let label = "\(Operation.method.rawValue) \(operation.path)"
        guard let base = await baseURL() else { throw APIError.backendUnavailable }
        guard let url = Self.url(base: base, path: operation.path, queryItems: operation.queryItems) else {
            throw APIError.invalidRequest(label)
        }
        let body: Data?
        do {
            body = try operation.encodedBody()
        } catch {
            throw APIError.invalidRequest(label)
        }
        let headers = requestHeaders(contentType: operation.contentType)
        let request = APIRequest(method: Operation.method, url: url, headers: headers, body: body)
        let response: APIResponse
        do {
            response = try await transport.send(request)
        } catch let error as APIError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw APIError.network(error.localizedDescription)
        }
        guard (200..<300).contains(response.status) else {
            throw APIError.client(
                Self.envelopeError(response, fallbackMessage: fallbackMessage))
        }
        return response
    }

    /// The headers of every request: the body type and one correlation id. The backend answers
    /// loopback requests only and reads no credential (ADR-233).
    func requestHeaders(contentType: String) -> [String: String] {
        ["Content-Type": contentType, "X-Request-Id": makeRequestId()]
    }

    /// A finished response: the unwrapped `data` of a 2xx, else the failure envelope.
    static func decode<Value: Decodable & Sendable>(_ response: APIResponse, as type: Value.Type, label: String)
        -> Result<Value, APIError>
    {
        decodeSnapshot(response, as: type, label: label, preservingMeta: false).map(\.data)
    }

    /// `decode`, plus the envelope's `meta` when `preservingMeta`. An envelope body is parsed
    /// once: `ok`, `data` and `meta` come out of the same pass (a probe pass, a data pass and a
    /// third `JSONValue` pass for the meta each re-read the whole body before).
    static func decodeSnapshot<Value: Decodable & Sendable>(
        _ response: APIResponse, as type: Value.Type, label: String, preservingMeta: Bool
    ) -> Result<APIDataSnapshot<Value>, APIError> {
        guard (200..<300).contains(response.status) else {
            return .failure(.client(envelopeError(response)))
        }
        if response.status == 204 || response.isEmpty && Value.self == APIEmpty.self {
            return decodeNull(as: type, label: label).map { APIDataSnapshot(data: $0) }
        }
        // A typed answer is the value itself. One of another type, or one the screen type
        // refuses, is decoded from its JSON form below and fails as that fails.
        if let answer = response.answer, let value = answer.screenValue as? Value {
            return .success(APIDataSnapshot(data: value, meta: preservingMeta ? .object(answer.meta) : nil))
        }
        let endpoint = label.split(separator: "?").first.map(String.init) ?? label
        // `unwrapEnvelope`: `{ ok: true, data }` yields `data`; any other body is used as is.
        do {
            let envelope = try response.decodeBody(
                EnvelopeData<Value>.self, userInfo: [EnvelopeData<Value>.keepsMeta: preservingMeta])
            if envelope.isEnvelope {
                guard let data = envelope.data else {
                    return decodeNull(as: type, label: label).map { APIDataSnapshot(data: $0, meta: envelope.meta) }
                }
                return .success(APIDataSnapshot(data: data, meta: envelope.meta))
            }
        } catch let error as DecodingError where EnvelopeData<Value>.failedInData(error) {
            return .failure(.contract(APIContractError(endpoint: endpoint, issues: issues(error, dropping: 1))))
        } catch {
            // Not an object (an array or a scalar body): decoded as is below.
        }
        do {
            return .success(APIDataSnapshot(data: try response.decodeBody(Value.self)))
        } catch let error as DecodingError {
            // Only a body that failed to decode is checked for being JSON at all: parsing every
            // answer into Foundation objects first built a transient copy of each large page.
            guard
                response.json != nil
                    || (try? JSONSerialization.jsonObject(with: response.body, options: [.fragmentsAllowed])) != nil
            else {
                // `response.json()` rejects; apiRequest treats that like a network failure.
                return .failure(.network("The response is not JSON"))
            }
            return .failure(.contract(APIContractError(endpoint: endpoint, issues: issues(error, dropping: 0))))
        } catch {
            return .failure(.contract(APIContractError(endpoint: endpoint, issues: ["(root): Invalid value"])))
        }
    }

    /// An absent `data` (or a 204): only types that accept JSON `null` decode.
    private static func decodeNull<Value: Decodable>(as type: Value.Type, label: String) -> Result<Value, APIError> {
        if let value = try? JSONDecoder().decode(Value.self, from: Data("null".utf8)) { return .success(value) }
        let endpoint = label.split(separator: "?").first.map(String.init) ?? label
        return .failure(.contract(APIContractError(endpoint: endpoint, issues: ["(root): Required"])))
    }

    /// `formatIssuePath` for a decoding error; the problem is named, the value is not.
    static func issues(_ error: DecodingError, dropping prefix: Int) -> [String] {
        func path(_ codingPath: [any CodingKey]) -> String {
            var out = ""
            for key in codingPath.dropFirst(prefix) {
                if let index = key.intValue {
                    out += "[\(index)]"
                } else {
                    out += out.isEmpty ? key.stringValue : ".\(key.stringValue)"
                }
            }
            return out.isEmpty ? "(root)" : out
        }
        switch error {
        case .keyNotFound(let key, let context):
            return ["\(path(context.codingPath + [key])): Required"]
        case .valueNotFound(_, let context):
            return ["\(path(context.codingPath)): Required"]
        case .typeMismatch(_, let context):
            return ["\(path(context.codingPath)): Invalid type"]
        case .dataCorrupted(let context):
            return ["\(path(context.codingPath)): Invalid value"]
        @unknown default:
            return ["(root): Invalid value"]
        }
    }

    /// `STATUS_FALLBACK_CODE`.
    static let statusFallbackCodes: [Int: APIErrorCode] = [
        400: .validationError, 401: .unauthorized, 403: .forbidden, 404: .notFound, 409: .conflict,
        422: .validationError, 429: .rateLimited, 502: .badGateway, 503: .serviceUnavailable, 504: .gatewayTimeout,
    ]

    /// `parseEnvelopeError`: the failure envelope when it carries a non-blank code and
    /// message, else the status fallback.
    public static func envelopeError(status: Int, body: Data, fallbackMessage: String = "Request failed")
        -> APIClientError
    {
        envelopeError(APIResponse(status: status, body: body), fallbackMessage: fallbackMessage)
    }

    static func envelopeError(_ response: APIResponse, fallbackMessage: String = "Request failed") -> APIClientError {
        let status = response.status
        let fallbackCode = statusFallbackCodes[status] ?? (status >= 500 ? .internalServerError : .appError)
        let parsed = try? response.decodeBody(JSONValue.self)
        if let parsed, parsed["ok"] == .bool(false), let error = parsed["error"], error.objectValue != nil,
            let code = error["code"]?.stringValue, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let message = error["message"]?.stringValue,
            !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return APIClientError(
                status: status, code: APIErrorCode(rawValue: code) ?? fallbackCode, message: message,
                details: error["details"], requestId: parsed["meta"]?["requestId"]?.stringValue)
        }
        return APIClientError(status: status, code: fallbackCode, message: "\(fallbackMessage) (status \(status))")
    }
}

/// One pass over a response object: `ok` first, then `data` (and `meta` when asked) only when
/// `ok` is `true`, so a bare object body is not decoded as an envelope.
private struct EnvelopeData<Value: Decodable>: Decodable {
    static var keepsMeta: CodingUserInfoKey {
        // lint:allow force-unwrap a non-empty literal key always makes a CodingUserInfoKey
        CodingUserInfoKey(rawValue: "vision.envelope.keepsMeta")!
    }

    let isEnvelope: Bool
    let data: Value?
    let meta: JSONValue?

    enum CodingKeys: String, CodingKey {
        case ok, data, meta
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        isEnvelope = (try? container.decodeIfPresent(JSONValue.self, forKey: .ok)) == .bool(true)
        guard isEnvelope else {
            data = nil
            meta = nil
            return
        }
        data = try container.decodeIfPresent(Value.self, forKey: .data)
        // `decode`, not `decodeIfPresent`: an explicit `"meta": null` stays `.null`.
        meta =
            decoder.userInfo[Self.keepsMeta] as? Bool == true && container.contains(.meta)
            ? try? container.decode(JSONValue.self, forKey: .meta) : nil
    }

    /// The error came from inside `data` of an `ok: true` envelope (a contract failure), not
    /// from a body that is not an object.
    static func failedInData(_ error: DecodingError) -> Bool {
        let path: [any CodingKey]
        switch error {
        case .keyNotFound(_, let context), .valueNotFound(_, let context), .typeMismatch(_, let context),
            .dataCorrupted(let context):
            path = context.codingPath
        @unknown default:
            return false
        }
        return path.first?.stringValue == CodingKeys.data.stringValue
    }
}
