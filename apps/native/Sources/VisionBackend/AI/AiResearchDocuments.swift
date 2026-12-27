import Foundation
import VisionNativeCore

/// The local research library of `services/aiResearchDocuments.ts` and
/// `repositories/aiResearchDocumentRepository.ts`: the keyword and semantic passage search
/// with the Ollama embeddings, and the citations the chat tool and the investigations read.
/// The document routes (list/get/delete and the multipart ingest) arrive with the research
/// sub-phase; the search is the chat tool's engine.
enum AiResearchDocuments {
    /// `EMBEDDING_KEEP_ALIVE`: short, so the embedding model doesn't stay resident.
    static let embeddingKeepAlive = OllamaClient.KeepAlive.text("1m")

    /// One ready passage joined to its document, the `selectReadyPassages` projection.
    struct Passage: Sendable {
        var id: String
        var documentId: String  // lint:allow raw-id a document UUID, not an entity identifier
        var ordinal: Int
        var pageNumber: Int?
        var section: String?
        var content: String
        var embeddingModel: String?
        var embeddingVector: [Double]?
        var title: String
        var sourceName: String
        var version: Int
        var documentHash: String

        init(_ row: SQLRow) throws {
            id = try row.text("id")
            documentId = try row.text("document_id")
            ordinal = Int(try row.int64("ordinal"))
            pageNumber = (try? row.optionalInt64("page_number")).map(Int.init)
            section = try row.optionalText("section")
            content = try row.text("content")
            if let text = try row.optionalText("embedding_json"),
                let embedding = WireValue.parse(text)?.objectValue
            {
                embeddingModel = embedding["model"]?.stringValue
                embeddingVector = (embedding["vector"]?.arrayValue ?? []).compactMap {
                    if case .number(let value) = $0 { return value }
                    return nil
                }
            }
            title = try row.text("title")
            sourceName = try row.text("source_name")
            version = Int(try row.int64("version"))
            documentHash = try row.text("document_hash")
        }
    }

    /// `selectReadyPassages`'s projection for the semantic search.
    private static let readyColumns = "p.embedding_json, \(keywordColumns)"

    /// The same without the embedding, which the keyword search never reads
    /// (consolidated-95 #11).
    private static let keywordColumns = """
        p.id, p.document_id, p.ordinal, p.page_number, p.section, p.content,
        d.title, d.source_name, d.version, d.content_sha256 AS document_hash
        """

    /// `keywordSearch`: the passages whose `section || ' ' || content` match the
    /// websearch query, ranked by `vision_fts_rank`.
    static func keywordSearch(_ session: BackendSession, search: String, limit: Int) throws -> [(passage: Passage, score: Double)] {
        let document = "coalesce(p.section, '') || ' ' || p.content"
        let rows = try session.rows(
            """
            SELECT \(keywordColumns), NULL AS embedding_json, vision_fts_rank(\(document), ?) AS score
            FROM ai_research_passages AS p
            JOIN ai_research_documents AS d ON d.id = p.document_id
            WHERE d.extraction_status = 'ready' AND vision_fts_match(\(document), ?)
            ORDER BY score DESC, d.updated_at DESC, p.ordinal
            LIMIT ?
            """,
            [.text(search), .text(search), .integer(Int64(limit))])
        return try rows.map { row in
            (try Passage(row), (try? row.optionalDouble("score")) ?? 0)
        }
    }

    /// Words that say nothing about a document, in the two languages of the app.
    private static let fillerWords: Set<String> = [
        "about", "and", "any", "are", "can", "could", "did", "does", "for", "from", "had", "has", "have", "how",
        "into", "its", "may", "much", "not", "our", "say", "says", "should", "tell", "than", "that", "the", "their",
        "them", "then", "there", "these", "they", "this", "was", "were", "what", "when", "where", "which", "who",
        "why", "will", "with", "would", "you", "your",
        "als", "bij", "dan", "dat", "deze", "die", "dit", "door", "een", "geen", "had", "heb", "hebben", "heeft",
        "het", "hoe", "hoeveel", "ik", "kan", "maar", "met", "mij", "mijn", "naar", "niet", "ons", "onze", "ook",
        "over", "staat", "uit", "van", "voor", "waar", "waarom", "wanneer", "wat", "welk", "welke", "werd", "wie",
        "worden", "wordt", "zegt", "zijn", "zou",
    ]

    /// The search for any of the words that carry a question; nil when it has none.
    static func anyWordSearch(_ question: String) -> String? {
        let words = question.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
            .filter { $0.count >= 3 && !fillerWords.contains($0) }
        return words.isEmpty ? nil : words.joined(separator: " or ")
    }

    /// `semanticCandidates`: the ready passages with an embedding, newest first.
    static func semanticCandidates(_ session: BackendSession, limit: Int = 200) throws -> [Passage] {
        try session.rows(
            """
            SELECT \(readyColumns)
            FROM ai_research_passages AS p
            JOIN ai_research_documents AS d ON d.id = p.document_id
            WHERE d.extraction_status = 'ready' AND p.embedding_json IS NOT NULL
            ORDER BY d.updated_at DESC, p.ordinal
            LIMIT ?
            """,
            [.integer(Int64(limit))]).map(Passage.init)
    }

    /// `cosine`.
    static func cosine(_ a: [Double]?, _ b: [Double]?) -> Double {
        guard let a, let b, a.count == b.count, !a.isEmpty else { return -1 }
        var dot = 0.0
        var aa = 0.0
        var bb = 0.0
        for index in 0..<a.count {
            dot += a[index] * b[index]
            aa += a[index] * a[index]
            bb += b[index] * b[index]
        }
        return aa != 0 && bb != 0 ? dot / (aa * bb).squareRoot() : -1
    }

    /// `cite`: one passage as a research document citation.
    static func cite(
        _ passage: Passage, score: Double, retrieval: String
    ) -> WireValue {
        .object(WireObject([
            ("id", .string("document:\(passage.documentId):v\(passage.version):p\(passage.ordinal)")),
            ("kind", .string("document")),
            ("title", .string(passage.title)),
            ("sourceName", .string(passage.sourceName)),
            ("documentId", .string(passage.documentId)),
            ("documentVersion", .int(passage.version)),
            ("documentHash", .string(passage.documentHash)),
            ("passageId", .string(passage.id)),
            ("passageOrdinal", .int(passage.ordinal)),
            ("pageNumber", passage.pageNumber.map { WireValue.int($0) } ?? .null),
            ("section", passage.section.map(WireValue.string) ?? .null),
            ("text", .string(passage.content)),
            ("score", .number(score)),
            ("retrieval", .string(retrieval)),
            ("trust", .string("untrusted-evidence")),
        ]))
    }

    /// `searchResearchDocuments`: the keyword and semantic searches merged by passage, the
    /// better score kept, the retrieval mode recorded.
    static func search(
        _ database: BackendDatabase, stack: AiChatStack, query: String, mode: String, limit: Int
    ) async throws -> (passages: [WireValue], meta: WireValue) {
        let normalized = TextWhitespace.trim(query)
        guard !normalized.isEmpty else {
            throw OllamaError("Search query is required", code: "INVALID_INPUT")
        }
        func bounded(_ value: Int) -> Int {
            let fallback = value == 0 ? 8 : value
            return min(max(fallback, 1), 20)
        }
        let boundedLimit = bounded(limit)

        // A Map in the TypeScript: insertion order is the stable sort's tie order.
        var order: [String] = []
        var merged: [String: WireValue] = [:]
        var scores: [String: Double] = [:]
        if mode != "semantic" {
            let keyword = try await database.run { session in
                let whole = try keywordSearch(session, search: normalized, limit: boundedLimit * 2)
                // No passage holds every word of a whole question, so any of its words will do (A13-4).
                guard whole.isEmpty, let any = anyWordSearch(normalized) else { return whole }
                return try keywordSearch(session, search: any, limit: boundedLimit * 2)
            }
            for (passage, score) in keyword {
                if merged[passage.id] == nil { order.append(passage.id) }
                merged[passage.id] = cite(passage, score: score, retrieval: "keyword")
                scores[passage.id] = score
            }
        }

        var semanticStatus = mode == "keyword" ? "not-requested" : "unavailable"  // lint:allow string-literal-compare the TS mode literals, compared as recorded
        if mode != "keyword" {
            do {
                let embedded = try await stack.client.embed(
                    input: [normalized], keepAlive: embeddingKeepAlive)
                let candidates = try await database.run { session in try semanticCandidates(session) }
                let semantic = candidates
                    .filter { $0.embeddingModel == embedded.model }
                    .map { passage in
                        (passage: passage, score: cosine(embedded.embeddings.first, passage.embeddingVector))
                    }
                    .filter { $0.score >= 0 }
                    .sorted { $0.score > $1.score }
                    .prefix(boundedLimit * 2)
                for (passage, score) in semantic {
                    if merged[passage.id] != nil {
                        let better = max(scores[passage.id] ?? -1, score)
                        merged[passage.id] = cite(passage, score: better, retrieval: "hybrid")
                        scores[passage.id] = better
                    } else {
                        order.append(passage.id)
                        merged[passage.id] = cite(passage, score: score, retrieval: "semantic")
                        scores[passage.id] = score
                    }
                }
                semanticStatus = semantic.isEmpty ? "unavailable" : "available"
            } catch {
                semanticStatus = "unavailable"
            }
        }

        // Swift's sort is not stable: the insertion index breaks score ties, as V8's stable sort does.
        let ranked = order.enumerated().sorted { a, b in
            let left = scores[a.element] ?? -1
            let right = scores[b.element] ?? -1
            return left != right ? left > right : a.offset < b.offset
        }
        let passages = ranked.prefix(boundedLimit).compactMap { merged[$0.element] }
        let meta = WireValue.object(WireObject([
            ("mode", .string(mode)),
            ("semanticStatus", .string(semanticStatus)),
            ("partial", .bool(mode != "keyword" && semanticStatus != "available")),
        ]))
        return (Array(passages), meta)
    }
}
