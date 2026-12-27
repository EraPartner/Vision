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

    /// The document as the dossier screen lists it.
    static func dossierDocument(_ row: SQLRow) throws -> ResearchDossierDocument {
        let version = Int(try row.int64("version"))
        guard version > 0, let status = AIDocumentExtractionStatus(rawValue: try row.text("extractionStatus")) else {
            throw ResearchDecode.failure("Invalid dossier research document")
        }
        return ResearchDossierDocument(
            id: ResearchDocumentID(try row.text("id")), title: try row.text("title"), version: version,
            extractionStatus: status)
    }

    /// `listDocuments`, newest first.
    static func listDocuments(_ session: BackendSession) throws -> [SQLRow] {
        try session.rows("SELECT \(columns) FROM ai_research_documents ORDER BY updated_at DESC")
    }

    /// One extracted passage of `ResearchPassageInput`, with its optional embedding.
    struct PassageInput: Sendable {
        var ordinal: Int
        var pageNumber: Int?
        var section: String?
        var content: String
        var embedding: WireValue?

        init(ordinal: Int, section: String?, content: String, embedding: WireValue? = nil) {
            self.ordinal = ordinal
            pageNumber = nil
            self.section = section
            self.content = content
            self.embedding = embedding
        }
    }

    /// The stored document of the same source with the same content.
    static func existingDocument(
        _ session: BackendSession, sourceName: String, contentSha256: String
    ) throws -> SQLRow? {
        try session.row(
            "SELECT \(columns) FROM ai_research_documents WHERE source_name = ? AND content_sha256 = ?",
            [.text(sourceName), .text(contentSha256)])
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
            if let existing = try existingDocument(session, sourceName: sourceName, contentSha256: contentSha256) {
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
        let text = NSMutableString(string: value)
        for (expression, replacement) in htmlReplacements {
            expression.replaceMatches(
                in: text, range: NSRange(location: 0, length: text.length), withTemplate: replacement)
        }
        return text as String
    }

    /// The chain of `cleanHtml`, in order, compiled once (consolidated-95 #65). No replacement
    /// holds a `$` or a backslash, so each is its own template.
    private static let htmlReplacements: [(expression: NSRegularExpression, replacement: String)] = {
        let chain: [(pattern: String, replacement: String, options: NSRegularExpression.Options)] = [
            ("<(script|style|noscript|iframe)[^>]*>[\\s\\S]*?</\\1>", " ", .caseInsensitive),
            ("<br\\s*/?>", "\n", .caseInsensitive),
            ("</p>|</div>|</h[1-6]>", "\n", .caseInsensitive),
            ("<[^>]+>", " ", []),
            ("&nbsp;", " ", .caseInsensitive),
            ("&lt;", "<", .caseInsensitive),
            ("&gt;", ">", .caseInsensitive),
            ("&amp;", "&", .caseInsensitive),
        ]
        return chain.compactMap { step in
            (try? NSRegularExpression(pattern: step.pattern, options: step.options)).map { ($0, step.replacement) }
        }
    }()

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
            let content = TextWhitespace.trim(replaceWhitespaceRuns(pending))
            if !content.isEmpty {
                passages.append(
                    AiResearchDocumentRepository.PassageInput(
                        ordinal: passages.count, section: section, content: content))
            }
            pending = ""
        }
        var complete = true
        for raw in text.components(separatedBy: "\n") {
            if passages.count >= maxPassages {
                complete = false
                break
            }
            if let heading = heading(of: raw) {
                flush()
                section = String(TextWhitespace.trim(heading).prefix(500))
                continue
            }
            let line = TextWhitespace.trim(raw)
            if line.isEmpty {
                if pending.utf16.count >= targetChars / 2 { flush() }
                continue
            }
            // A paragraph can be one long line, which no passage may hold whole (A13-15).
            for piece in pieces(of: line) {
                if pending.utf16.count + piece.utf16.count + 1 > targetChars { flush() }
                pending += pending.isEmpty ? piece : " " + piece
            }
        }
        flush()
        if passages.count > maxPassages {
            complete = false
            passages.removeLast(passages.count - maxPassages)
        }
        if passages.isEmpty {
            return Extracted(status: "failed", error: "No readable text was extracted", passages: [])
        }
        // `error` on a ready document is the note that its end is missing.
        return Extracted(
            status: "ready", error: complete ? nil : "Only the first \(maxPassages) passages can be searched",
            passages: passages)
    }

    /// The line in parts of at most `targetChars`, cut after a sentence or else at a space.
    static func pieces(of line: String) -> [String] {
        let space: Character = " "
        var out: [String] = []
        var rest = Substring(line)
        while let limit = rest.utf16.index(rest.startIndex, offsetBy: targetChars, limitedBy: rest.endIndex),
            limit < rest.endIndex
        {
            // On a character boundary, so that no character is cut in two.
            var end = limit
            while end > rest.startIndex, String.Index(end, within: rest) == nil { end = rest.utf16.index(before: end) }
            if end == rest.startIndex { end = limit }
            let head = rest[..<end]
            let half = head.index(head.startIndex, offsetBy: head.count / 2)
            let gap = head[half...].lastIndex(of: space)
            let sentence = head[half...].indices.last { index in
                ".!?".contains(head[index]) && rest.index(after: index) < end && rest[rest.index(after: index)] == space
            }
            let cut = sentence.map { rest.index(after: $0) } ?? gap ?? end
            out.append(String(rest[..<cut]))
            rest = rest[cut...].drop { $0 == space }
        }
        if !rest.isEmpty { out.append(String(rest)) }
        return out
    }

    /// `/\s+/g` to a single space.
    private static func replaceWhitespaceRuns(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        var inWhitespace = false
        for scalar in text.unicodeScalars {
            if TextWhitespace.contains(scalar) {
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
        while index < scalars.count, TextWhitespace.contains(scalars[index]), leading < 3 {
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
        while index < scalars.count, TextWhitespace.contains(scalars[index]) {
            index += 1
        }
        guard index > contentStart else { return nil }
        guard index < scalars.count else { return nil }
        // The capture: the shortest cut whose remainder matches `\s*#*$`, found from the end;
        // it holds at least one character.
        var cut = scalars.count
        while cut > index, scalars[cut - 1] == "#" { cut -= 1 }  // lint:allow string-literal-compare the TS literals, compared as recorded
        while cut > index, TextWhitespace.contains(scalars[cut - 1]) { cut -= 1 }
        return String(String.UnicodeScalarView(scalars[index..<max(cut, index + 1)]))
    }

    /// `addEmbeddings`: the Ollama batches of `EMBEDDING_BATCH_SIZE`; a failure of any batch
    /// degrades to the passages without embeddings.
    static func addEmbeddings(
        _ passages: [AiResearchDocumentRepository.PassageInput], stack: AiChatStack,
        model: String? = AiSettings.embeddingModel
    ) async -> [AiResearchDocumentRepository.PassageInput] {
        do {
            var embedded: [AiResearchDocumentRepository.PassageInput] = []
            var index = 0
            while index < passages.count {
                let batch = Array(passages[index..<Swift.min(index + embeddingBatchSize, passages.count)])
                index += embeddingBatchSize
                let result = try await stack.client.embed(
                    input: batch.map(\.content), model: model,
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
                            embedding: WireValue.object(WireObject([
                                ("model", .string(result.model)),
                                ("vector", .array(result.embeddings[offset].map(WireValue.number))),
                            ]))))
                }
            }
            return embedded
        } catch {
            return passages
        }
    }

    /// Embeds the passages of a stored document again when they have no vector of the current model:
    /// it was added while Ollama was off, or before the model was chosen (A13-27).
    private static func fillEmbeddings(
        _ database: BackendDatabase, stack: AiChatStack, document: String, model: String?
    ) async throws {
        guard let model else { return }
        let passages = try await database.run { session in
            try session.rows(
                """
                SELECT ordinal, content, embedding_json FROM ai_research_passages WHERE document_id = ? ORDER BY ordinal
                """, [.text(document)])
        }
        let missing = try passages.filter { row in
            let stored = try row.optionalText("embedding_json").flatMap { WireValue.parse($0)?.objectValue?["model"]?.stringValue }
            return stored != model && stored != "\(model):latest"
        }.map { row in
            AiResearchDocumentRepository.PassageInput(
                ordinal: Int(try row.int64("ordinal")), section: nil, content: try row.text("content"))
        }
        guard !missing.isEmpty else { return }
        let embedded = await addEmbeddings(missing, stack: stack, model: model)
        try await database.run { session in
            try session.transaction {
                for passage in embedded {
                    guard let embedding = passage.embedding else { continue }
                    try session.write(
                        "UPDATE ai_research_passages SET embedding_json = vision_jsonb(?) WHERE document_id = ? AND ordinal = ?",
                        [.text(embedding.jsonText), .text(document), .integer(Int64(passage.ordinal))])
                }
            }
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
        title: String?, sourceName: String?, mediaType: String, buffer: Data,
        embeddingModel: String? = AiSettings.embeddingModel
    ) async throws -> SQLRow {
        guard !buffer.isEmpty else { throw IngestError("A non-empty document is required") }
        guard buffer.count <= maxBytes else { throw IngestError("Research documents are limited to 5 MiB") }
        guard let title, !TextWhitespace.trim(title).isEmpty else {
            throw IngestError("Document title is required")
        }
        guard let sourceName, !TextWhitespace.trim(sourceName).isEmpty else {
            throw IngestError("Source name is required")
        }
        let digest = FixedText.hex(SHA256.hash(data: buffer))
        let source = TextWhitespace.trim(sourceName)
        // A repeated upload answers its stored document before any extraction or embedding
        // (consolidated-95 #10); `createDocument` checks again inside its transaction.
        if let existing = try await database.run({ session in
            try AiResearchDocumentRepository.existingDocument(session, sourceName: source, contentSha256: digest)
        }) {
            try await fillEmbeddings(database, stack: stack, document: try existing.text("id"), model: embeddingModel)
            return existing
        }
        let extracted = extractDocument(buffer, mediaType: mediaType)
        let passages =
            extracted.status == "ready"  // lint:allow string-literal-compare the extraction statuses, compared as recorded
            ? await addEmbeddings(extracted.passages, stack: stack, model: embeddingModel)
            : []
        return try await database.run { session in
            try AiResearchDocumentRepository.createDocument(
                session,
                title: TextWhitespace.trim(title),
                sourceName: source,
                mediaType: mediaType,
                contentSha256: digest,
                extractionStatus: extracted.status,
                extractionError: extracted.error,
                passages: passages)
        }
    }
}
