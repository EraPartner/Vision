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
        query: [URLQueryItem] = [], body: Data? = nil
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
            headers: [:], body: body)
    }

    /// The request of a generated operation with its path already filled in.
    static func make<Operation: APIOperation>(
        _ operation: Operation, body: Data? = nil
    ) throws -> InProcessRequest {
        try make(
            operationId: Operation.operationId, method: Operation.method, template: Operation.pathTemplate,
            path: operation.path, query: operation.queryItems,
            body: body ?? try operation.encodedBody())
    }

    /// A JSON body as the area's JS schemas read it.
    static func body(_ value: some Encodable) throws -> Data {
        try APIBody.encode(value)
    }
}
