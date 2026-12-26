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
                        "items": .array(try rows.map { try AiResearchDocumentRepository.documentJSON($0) }),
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
            let document = try await upload(
                database, stack: stack, title: title, sourceName: sourceName, filename: file.filename ?? "",
                contentType: file.contentType, data: file.data)
            return HandlerResult(status: 201, data: document)
        }
        backend.serve(OpenAPIOperations.DeleteAiResearchDocument.self) { request in
            let id = request.pathParameters["id"] ?? ""
            try await database.run { try delete($0, id: id) }
            return HandlerResult(status: 204, data: .null)
        }
    }

    static func delete(_ session: BackendSession, id: String) throws {
        // `z.uuid()`: versions 1–8 with the RFC variant, or the nil and max UUIDs.
        guard PortfolioTransactionsArea.isWireUUID(id) else {
            throw BackendHTTPError.validation("Invalid research document id")
        }
        guard try AiResearchDocumentRepository.deleteDocument(session, id: id) else {
            throw BackendHTTPError.notFound("Research document not found")
        }
    }

    /// One research document upload over its typed file (ADR-276): the title and source
    /// fall back to the file name when empty, the media type is read as busboy reads the
    /// part's type, and a failed ingest that is not a typed failure is the route's 400.
    static func upload(
        _ database: BackendDatabase, stack: AiChatStack, title: String?, sourceName: String?, filename: String,
        contentType: String, data: Data
    ) async throws -> JSONValue {
        // `fields.title || originalname`: an empty field falls back to the file name.
        let resolvedTitle = (title?.isEmpty ?? true) ? filename : title
        let resolvedSource = (sourceName?.isEmpty ?? true) ? filename : sourceName
        do {
            let row = try await AiResearchIngest.ingest(
                database, stack: stack,
                title: resolvedTitle,
                sourceName: resolvedSource,
                mediaType: busboyMimeType(contentType),
                buffer: data)
            return try AiResearchDocumentRepository.documentJSON(row)
        } catch let error as BackendHTTPError {
            throw error
        } catch {
            throw BackendHTTPError.validation("The research document could not be ingested")
        }
    }

    /// `req.file.mimetype` as busboy sets it: `type/subtype` lowercased, parameters dropped,
    /// and `text/plain` when the part's `Content-Type` is missing, empty or unparseable, so
    /// the route's `|| "application/octet-stream"` never applies.
    static func busboyMimeType(_ header: String) -> String {
        func isToken(_ scalar: Unicode.Scalar) -> Bool {
            guard scalar.isASCII, scalar.value > 32, scalar.value < 127 else { return false }
            return !"()<>@,;:\\\"/[]?={}".unicodeScalars.contains(scalar)
        }
        let scalars = Array(header.unicodeScalars)
        var index = 0
        while index < scalars.count, isToken(scalars[index]) { index += 1 }
        guard index > 0, index < scalars.count, scalars[index] == "/" else { return "text/plain" }  // lint:allow string-literal-compare the media type separator
        let type = String(String.UnicodeScalarView(scalars[0..<index]))
        let subtypeStart = index + 1
        index = subtypeStart
        while index < scalars.count, isToken(scalars[index]) { index += 1 }
        guard index > subtypeStart else { return "text/plain" }
        let subtype = String(String.UnicodeScalarView(scalars[subtypeStart..<index]))
        return "\(type)/\(subtype)".lowercased()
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
