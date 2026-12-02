import Foundation
import VisionNativeCore

/// `POST /api/ai-research/documents` (operationId `createAiResearchDocument`): the multipart
/// upload the client calls by path, not through a generated operation, over the same
/// `APIOperation` surface the generated ones use.
struct AIUploadResearchDocumentRequest: APIOperation {
    public typealias Response = JSONValue
    public static let operationId = "createAiResearchDocument"
    public static let method = HTTPMethod.post
    public static let pathTemplate = "/api/ai-research/documents"
    public var path: String { Self.pathTemplate }
    public var queryItems: [URLQueryItem] { [] }
    public func encodedBody() throws -> Data? { nil }
    public var contentType: String { "multipart/form-data" }
}

/// The research document routes of `routes/aiResearchDocuments.ts`: the list, the multipart
/// ingest and the delete, each answer shaped as the recorded corpus pins it. GET `/:id` is
/// not in the native client's allow-list and stays on Bun.
enum AiResearchDocumentsArea {
    static func register(_ backend: inout InProcessBackend, database: BackendDatabase, stack: AiChatStack) {
        backend.serve(OpenAPIOperations.ListAiResearchDocuments.self) { _ in
            try await database.run { session in
                let rows = try AiResearchDocumentRepository.listDocuments(session)
                return HandlerResult(
                    data: .object([
                        "items": .array(try rows.map { try AiResearchDocumentRepository.documentJSON($0).envelopeValue }),
                        "total": .int(rows.count),
                    ]))
            }
        }
        backend.serve(AIUploadResearchDocumentRequest.self) { request in
            let parts = MultipartParts.parse(headers: request.headers, body: request.body) ?? []
            guard let file = parts.first(where: { $0.filename != nil && $0.name == "file" }) else {  // lint:allow string-literal-compare the upload form field name, as multer reads it
                throw BackendHTTPError.validation("A file is required")
            }
            // `uploadFieldsSchema`: the text fields as optional strings, an array (a
            // repeated field) fails its own 400.
            var issues = InputIssues()
            let fields = ObjectInput(fields: textFields(parts))
            let title = fields.optionalString("title", issues: &issues)
            let sourceName = fields.optionalString("source_name", issues: &issues)
            try issues.check()
            let originalname = file.filename ?? ""
            let mediaType = file.contentType.isEmpty
                ? "application/octet-stream"  // the busboy default the route falls back to
                : file.contentType
            do {
                let row = try await database.run { session in
                    try await AiResearchIngest.ingest(
                        session, stack: stack,
                        title: title ?? originalname,
                        sourceName: sourceName ?? originalname,
                        mediaType: mediaType,
                        buffer: file.data)
                }
                return HandlerResult(
                    status: 201, data: try AiResearchDocumentRepository.documentJSON(row).envelopeValue)
            } catch let error as BackendHTTPError {
                throw error
            } catch {
                throw BackendHTTPError.validation("The research document could not be ingested")
            }
        }
        backend.serve(OpenAPIOperations.DeleteAiResearchDocument.self) { request in
            guard
                let id = request.pathParameters["id"],
                id.range(
                    of: "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$",
                    options: .regularExpression) != nil
            else {
                throw BackendHTTPError.validation("Invalid research document id")
            }
            return try await database.run { session in
                guard try AiResearchDocumentRepository.deleteDocument(session, id: id) else {
                    throw BackendHTTPError.notFound("Research document not found")
                }
                return HandlerResult(status: 204, data: .null)
            }
        }
    }

    /// The multipart text fields, as multer leaves them in `req.body`: the last value of a
    /// repeated field wins, as busboy's default keeps the latest one.
    private static func textFields(_ parts: [MultipartParts.Part]) -> [String: JSONValue] {
        var fields: [String: JSONValue] = [:]
        for part in parts where part.filename == nil {
            fields[part.name] = .string(String(decoding: part.data, as: UTF8.self))
        }
        return fields
    }
}
