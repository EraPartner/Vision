import CryptoKit
import Foundation
import VisionNativeCore

/// The research document persistence of `repositories/aiResearchDocumentRepository.ts`:
/// the document rows, the duplicate and version rules of `createDocument`'s single
/// transaction, and the passage inserts with their canonical `embedding_json`.
enum AiResearchDocumentRepository {
    /// `DOCUMENT_COLUMNS` (camelCase aliases).
    static let columns = """
        id, title, source_name AS sourceName, media_type AS mediaType,
        content_sha256 AS contentSha256, version, extraction_status AS extractionStatus,
        extraction_error AS extractionError, created_at AS createdAt, updated_at AS updatedAt
        """

    /// One `ai_research_documents` row as `res.json` writes it (`researchDocumentRowSchema`).
    static func documentJSON(_ row: SQLRow) throws -> JSONValue {
        let extractionError: String? = try row.optionalText("extractionError")
        var fields: [String: JSONValue] = [:]
        fields["id"] = .string(try row.text("id"))
        fields["title"] = .string(try row.text("title"))
        fields["sourceName"] = .string(try row.text("sourceName"))
        fields["mediaType"] = .string(try row.text("mediaType"))
        fields["contentSha256"] = .string(try row.text("contentSha256"))
        fields["version"] = .int(Int(try row.int64("version")))
        fields["extractionStatus"] = .string(try row.text("extractionStatus"))
        fields["extractionError"] = extractionError.map { JSONValue.string($0) } ?? .null
        fields["createdAt"] = .string(try row.instant("createdAt").text)
        fields["updatedAt"] = .string(try row.instant("updatedAt").text)
        return .object(fields)
    }

    /// `listDocuments`, newest first.
    static func listDocuments(_ session: BackendSession) throws -> [SQLRow] {
        try session.rows("SELECT \(columns) FROM ai_research_documents ORDER BY updated_at DESC")
    }

    /// `getDocument`.
    static func getDocument(_ session: BackendSession, id: String) throws -> SQLRow? {
        try session.row("SELECT \(columns) FROM ai_research_documents WHERE id = ?", [.text(id)])
    }

    /// One extracted passage of `ResearchPassageInput`, with its optional embedding.
    struct PassageInput: Sendable {
        var ordinal: Int
        var pageNumber: Int?
        var section: String?
        var content: String
        var embedding: JSValue?

        init(ordinal: Int, section: String?, content: String, embedding: JSValue? = nil) {
            self.ordinal = ordinal
            pageNumber = nil
            self.section = section
            self.content = content
            self.embedding = embedding
        }
    }

    /// `createDocument`: the duplicate check, the version read and the inserts share one
    /// `withTransaction` on the single writer, so a concurrent upload of the same source
    /// serializes as the advisory lock did.
    static func createDocument(
        _ session: BackendSession,
        title: String, sourceName: String, mediaType: String, contentSha256: String,
        extractionStatus: String, extractionError: String?, passages: [PassageInput]
    ) throws -> SQLRow {
        try session.transaction {
            if let existing = try session.row(
                "SELECT \(columns) FROM ai_research_documents WHERE source_name = ? AND content_sha256 = ?",
                [.text(sourceName), .text(contentSha256)])
            {
                return existing
            }
            guard let next = try session.row(
                "SELECT COALESCE(MAX(version),0)+1 AS version FROM ai_research_documents WHERE source_name = ?",
                [.text(sourceName)])
            else {
                throw SQLRowDecodingError(column: "version", problem: "the version query returned no row")
            }
            guard
                let document = try session.row(
                    """
                    INSERT INTO ai_research_documents
                      (title, source_name, media_type, content_sha256, version, extraction_status, extraction_error)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    RETURNING \(columns)
                    """,
                    [
                        .text(title), .text(sourceName), .text(mediaType), .text(contentSha256),
                        .integer(try next.int64("version")), .text(extractionStatus),
                        extractionError.map(SQLValue.text) ?? .null,
                    ])
            else {
                throw SQLRowDecodingError(column: "ai_research_documents", problem: "the insert returned no row")
            }
            for passage in passages {
                try session.write(
                    """
                    INSERT INTO ai_research_passages
                      (document_id, ordinal, page_number, section, content, embedding_json)
                    VALUES (?, ?, ?, ?, ?, vision_jsonb(?))
                    """,
                    [
                        .text(try document.text("id")), .integer(Int64(passage.ordinal)),
                        passage.pageNumber.map { SQLValue.integer(Int64($0)) } ?? .null,
                        passage.section.map(SQLValue.text) ?? .null,
                        .text(passage.content),
                        passage.embedding.map { SQLValue.text($0.jsonText) } ?? .null,
                    ])
            }
            return document
        }
    }

    /// `deleteDocument`.
    static func deleteDocument(_ session: BackendSession, id: String) throws -> Bool {
        try session.row("DELETE FROM ai_research_documents WHERE id = ? RETURNING id", [.text(id)]) != nil
    }
}

/// The ingest of `services/aiResearchDocuments.ts`: the extraction of an uploaded buffer
/// (`extractDocument`, `cleanHtml`, `decodeUtf8`), the Ollama embeddings of `addEmbeddings`,
/// and the `ingestResearchDocument` guards the route's multipart fields feed.
enum AiResearchIngest {
    /// `SUPPORTED_TYPES`.
    static let supportedTypes: Set<String> = ["text/plain", "text/markdown", "text/html"]

    /// `MAX_BYTES`.
    static let maxBytes = 5 * 1024 * 1024

    /// `MAX_PASSAGES`.
    static let maxPassages = 512

    /// `TARGET_CHARS`.
    static let targetChars = 1800

    /// `EMBEDDING_BATCH_SIZE`.
    static let embeddingBatchSize = 16

    struct Extracted: Sendable {
        var status: String
        var error: String?
        var passages: [AiResearchDocumentRepository.PassageInput]
    }

    /// `cleanHtml`: the tag and entity chain, `&amp;` decoded last so `&amp;lt;` stays the
    /// literal `&lt;`.
    static func cleanHtml(_ value: String) -> String {
        var text = replace(
            value, "<(script|style|noscript|iframe)[^>]*>[\\s\\S]*?</\\1>", " ", caseInsensitive: true)
        text = replace(text, "<br\\s*/?>", "\n", caseInsensitive: true)
        text = replace(text, "</p>|</div>|</h[1-6]>", "\n", caseInsensitive: true)
        text = replace(text, "<[^>]+>", " ", caseInsensitive: false)
        text = replace(text, "&nbsp;", " ", caseInsensitive: true)
        text = replace(text, "&lt;", "<", caseInsensitive: true)
        text = replace(text, "&gt;", ">", caseInsensitive: true)
        return replace(text, "&amp;", "&", caseInsensitive: true)
    }

    private static func replace(_ text: String, _ pattern: String, _ replacement: String, caseInsensitive: Bool) -> String {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive] : []) else {
            return text
        }
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        var out = ""
        var position = 0
        for match in expression.matches(in: text, range: range) {
            out += source.substring(with: NSRange(location: position, length: match.range.location - position))
            out += replacement
            position = match.range.location + match.range.length
        }
        out += source.substring(from: position)
        return out
    }

    /// `decodeUtf8`: the fatal decode and the NUL check, then `\r\n?` to `\n`.
    static func decodeUtf8(_ buffer: Data) throws -> String {
        // `new TextDecoder("utf-8", { fatal: true })`: Bun's own message for invalid bytes,
        // and a leading byte-order mark dropped (`ignoreBOM` is false).
        guard var text = String(data: buffer, encoding: .utf8) else {
            throw IngestError("The encoded data was not valid for encoding utf-8")
        }
        if buffer.starts(with: [0xEF, 0xBB, 0xBF]), text.unicodeScalars.first?.value == 0xFEFF {
            text.unicodeScalars.removeFirst()
        }
        if text.contains("\u{0}") { throw IngestError("Document contains binary data") }
        var normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        normalized = normalized.replacingOccurrences(of: "\r", with: "\n")
        return normalized
    }

    /// `extractDocument`: the unsupported types, the decode, the markdown headings that set
    /// the section, and the passage assembly around `TARGET_CHARS`.
    static func extractDocument(_ buffer: Data, mediaType: String) -> Extracted {
        guard supportedTypes.contains(mediaType) else {
            let error =
                mediaType == "application/pdf"  // lint:allow string-literal-compare the PDF special case, compared as recorded
                ? "PDF extraction is not installed. Export a text or Markdown copy; scanned PDFs require OCR."
                : "Unsupported document type: \(mediaType)"
            return Extracted(status: "unsupported", error: error, passages: [])
        }
        var text: String
        do {
            text = try decodeUtf8(buffer)
            if mediaType == "text/html" { text = cleanHtml(text) }  // lint:allow string-literal-compare the html branch, compared as recorded
        } catch {
            return Extracted(
                status: "failed", error: (error as? IngestError)?.message ?? String(describing: error), passages: [])
        }
        var passages: [AiResearchDocumentRepository.PassageInput] = []
        var section: String? = nil
        var pending = ""
        func flush() {
            let content = JavaScriptWhitespace.trim(replaceWhitespaceRuns(pending))
            if !content.isEmpty {
                passages.append(
                    AiResearchDocumentRepository.PassageInput(
                        ordinal: passages.count, section: section, content: content))
            }
            pending = ""
        }
        for raw in text.components(separatedBy: "\n") {
            if let heading = heading(of: raw) {
                flush()
                section = String(JavaScriptWhitespace.trim(heading).prefix(500))
                continue
            }
            let line = JavaScriptWhitespace.trim(raw)
            if line.isEmpty {
                if pending.utf16.count >= targetChars / 2 { flush() }
                continue
            }
            if pending.utf16.count + line.utf16.count + 1 > targetChars { flush() }
            pending += pending.isEmpty ? line : " " + line
            if passages.count >= maxPassages { break }
        }
        flush()
        if passages.isEmpty {
            return Extracted(status: "failed", error: "No readable text was extracted", passages: [])
        }
        return Extracted(status: "ready", error: nil, passages: passages)
    }

    /// `/\s+/g` to a single space.
    private static func replaceWhitespaceRuns(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var inWhitespace = false
        for scalar in text.unicodeScalars {
            if JavaScriptWhitespace.contains(scalar) {
                if !inWhitespace { out.append(" ") }
                inWhitespace = true
                continue
            }
            inWhitespace = false
            out.append(scalar)
        }
        return String(out)
    }

    /// `/^\s{0,3}#{1,6}\s+(.+?)\s*#*$/`'s capture: the shortest prefix of the line after the
    /// heading marker whose remainder is only trailing whitespace then `#`s.
    static func heading(of line: String) -> String? {
        let scalars = Array(line.unicodeScalars)
        var index = 0
        var leading = 0
        while index < scalars.count, JavaScriptWhitespace.contains(scalars[index]), leading < 3 {
            index += 1
            leading += 1
        }
        var hashes = 0
        while index < scalars.count, scalars[index] == "#", hashes < 6 {  // lint:allow string-literal-compare the TS literals, compared as recorded
            index += 1
            hashes += 1
        }
        guard hashes >= 1, hashes <= 6 else { return nil }
        let contentStart = index
        while index < scalars.count, JavaScriptWhitespace.contains(scalars[index]) {
            index += 1
        }
        guard index > contentStart else { return nil }
        // The capture: the shortest cut whose remainder matches `\s*#*$`.
        for cut in index...scalars.count {
            var scan = cut
            while scan < scalars.count, JavaScriptWhitespace.contains(scalars[scan]) { scan += 1 }
            while scan < scalars.count, scalars[scan] == "#" { scan += 1 }  // lint:allow string-literal-compare the TS literals, compared as recorded
            if scan == scalars.count, cut > index {
                return String(String.UnicodeScalarView(scalars[index..<cut]))
            }
        }
        return nil
    }

    /// `addEmbeddings`: the Ollama batches of `EMBEDDING_BATCH_SIZE`; a failure of any batch
    /// degrades to the passages without embeddings.
    static func addEmbeddings(
        _ passages: [AiResearchDocumentRepository.PassageInput], stack: AiChatStack
    ) async -> [AiResearchDocumentRepository.PassageInput] {
        do {
            var embedded: [AiResearchDocumentRepository.PassageInput] = []
            var index = 0
            while index < passages.count {
                let batch = Array(passages[index..<Swift.min(index + embeddingBatchSize, passages.count)])
                index += embeddingBatchSize
                let result = try await stack.client.embed(
                    input: batch.map(\.content),
                    keepAlive: AiResearchDocuments.embeddingKeepAlive)
                for (offset, passage) in batch.enumerated() {
                    guard offset < result.embeddings.count, !result.embeddings[offset].isEmpty else {
                        throw IngestError("Ollama returned too few embeddings")
                    }
                    embedded.append(
                        AiResearchDocumentRepository.PassageInput(
                            ordinal: passage.ordinal,
                            section: passage.section,
                            content: passage.content,
                            embedding: JSValue.object(JSObject([
                                ("model", .string(result.model)),
                                ("vector", .array(result.embeddings[offset].map(JSValue.number))),
                            ]))))
                }
            }
            return embedded
        } catch {
            return passages
        }
    }

    /// One of the plain `Error`s `ingestResearchDocument` throws, which the route wraps into
    /// its own 400.
    struct IngestError: Error, Sendable {
        let message: String
        init(_ message: String) { self.message = message }
    }

    /// `ingestResearchDocument`: the buffer and field guards, the extraction, the embeddings
    /// of a ready document, and the row `createDocument` returns.
    static func ingest(
        _ database: BackendDatabase, stack: AiChatStack,
        title: String?, sourceName: String?, mediaType: String, buffer: Data
    ) async throws -> SQLRow {
        guard !buffer.isEmpty else { throw IngestError("A non-empty document is required") }
        guard buffer.count <= maxBytes else { throw IngestError("Research documents are limited to 5 MiB") }
        guard let title, !JavaScriptWhitespace.trim(title).isEmpty else {
            throw IngestError("Document title is required")
        }
        guard let sourceName, !JavaScriptWhitespace.trim(sourceName).isEmpty else {
            throw IngestError("Source name is required")
        }
        let extracted = extractDocument(buffer, mediaType: mediaType)
        let passages =
            extracted.status == "ready"  // lint:allow string-literal-compare the extraction statuses, compared as recorded
            ? await addEmbeddings(extracted.passages, stack: stack)
            : []
        let digest = SHA256.hash(data: buffer).map { String(format: "%02x", $0) }.joined()
        return try await database.run { session in
            try AiResearchDocumentRepository.createDocument(
                session,
                title: JavaScriptWhitespace.trim(title),
                sourceName: JavaScriptWhitespace.trim(sourceName),
                mediaType: mediaType,
                contentSha256: digest,
                extractionStatus: extracted.status,
                extractionError: extracted.error,
                passages: passages)
        }
    }
}
