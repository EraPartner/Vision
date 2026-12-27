import Foundation
import VisionNativeCore
import VisionNativeTestSupport

@testable import VisionBackend

/// Sends a request to the in-process backend, as the parity corpora do (ADR-272, ADR-275). A request no
/// operation serves — or one sent before the database is open — throws `APIError.backendUnavailable`.
struct RoutingAPITransport: APITransport {
    private let backend: InProcessBackend

    init(backend: InProcessBackend) {
        self.backend = backend
    }

    func send(_ request: APIRequest) async throws -> APIResponse {
        guard let (route, parameters) = backend.match(request), await backend.isActive() else {
            throw APIError.backendUnavailable
        }
        let query = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? ""
        let items = WireQueryCodec.parse(query)
        return try await DatabaseEpoch.$pinned.withValue(backend.epoch()) {
            try await route.handler(
                InProcessRequest(
                    operationId: route.operationId, method: request.method, pathParameters: parameters,
                    queryItems: items, headers: request.headers, body: request.body))
        }
    }
}
