public import Foundation
public import VisionNativeCore

/// The transitional request value of ADR-275's migration: an area core that still parses a
/// route request receives the same value the route parsed, built here from typed inputs —
/// no URL, no envelope, no status, only the parser's input. Each area's typed core removes
/// its builder call; nothing outside the backend sees this type.
enum NativeRequest {
    /// Parses `path` against `template`, capturing the `{name}` segments as parameters.
    static func make(
        // lint:allow raw-id an OpenAPI operationId, not an entity identifier
        operationId: String, method: HTTPMethod, template: String, path: String,
        query: [URLQueryItem] = [], body: Data? = nil, headers: [String: String] = [:]
    ) throws -> InProcessRequest {
        let templateSegments = template.split(separator: "/").map(String.init)
        let pathSegments = path.split(separator: "/").map(String.init)
        guard templateSegments.count == pathSegments.count else {
            throw DomainError.internal("\(operationId): \(path) does not match its template")
        }
        var parameters: [String: String] = [:]
        for (templateSegment, pathSegment) in zip(templateSegments, pathSegments)
        where templateSegment.hasPrefix("{") && templateSegment.hasSuffix("}") {
            parameters[String(templateSegment.dropFirst().dropLast())] =
                pathSegment.removingPercentEncoding ?? pathSegment
        }
        return InProcessRequest(
            operationId: operationId, method: method, pathParameters: parameters, queryItems: query,
            headers: headers, body: body)
    }

    /// The request of an operation with its path already filled in: the body and the body's
    /// `Content-Type` (a multipart upload's boundary) travel with it.
    static func make<Operation: APIOperation>(
        _ operation: Operation, body: Data? = nil, query: [URLQueryItem]? = nil
    ) throws -> InProcessRequest {
        let encoded = body ?? try operation.encodedBody()
        return try make(
            operationId: Operation.operationId, method: Operation.method, template: Operation.pathTemplate,
            path: operation.path, query: query ?? operation.queryItems,
            body: encoded,
            headers: encoded == nil ? [:] : ["Content-Type": operation.contentType])
    }

    /// A JSON body as the area's JS schemas read it.
    static func body(_ value: some Encodable) throws -> Data {
        try APIBody.encode(value)
    }
}
