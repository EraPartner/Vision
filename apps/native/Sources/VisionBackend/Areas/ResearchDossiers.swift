import Foundation
import VisionNativeCore

/// `routes/researchDossiers.ts` and `services/researchDossierService.ts`: the local,
/// versioned research dossiers — never sent to a provider. The strict content schema and
/// its issue messages (the 400 `INVALID_DOSSIER` with `path: message` text), the evidence
/// document provenance checks (`DOSSIER_SOURCE_MISMATCH`), the live link resolution
/// (`INVALID_DOSSIER_LINK`), the versioned writes with their conflict semantics, and the
/// portable JSON exports.
enum ResearchDossiersArea {
    /// The schema's bounds, from `researchDossierService.ts`.
    static let textMax = 8_000
    static let thesisMax = 16_000
    static let listIdMax = 100
    static let assumptionMax = 50
    static let evidenceMax = 30

    static let workspaces = ["budgeting", "portfolio", "research", "cross-workspace"]
    static let stances = ["support", "oppose", "context"]
    static let origins = ["user", "ai-draft"]

    /// The link kinds, and the live column each writes.
    static let categoryLink = "category"
    static let investmentLink = "investment"
    static let analysisLink = "saved-analysis"
    static let categoryColumn = "category_id"
    static let investmentColumn = "investment_id"
    static let analysisColumn = "saved_analysis_id"

    // MARK: - The content schema (`dossierContentSchema` and its pieces)

    /// `date`: the pattern issue first, the calendar-day refine after it (both fire for a
    /// wrong day, as both checks continue).
    static let dateSchema = ValidationSchema.checked(
        .string,
        [
            .format("Invalid string: must match pattern /^\\d{4}-\\d{2}-\\d{2}$/") { text in
                Self.dayPattern(text)
            },
            .refine("Invalid calendar date") { value in
                guard let text = value?.stringValue else { return true }
                return ValidationSchema.isISODate(text)
            },
        ])

    /// `nonempty(max)`: `z.string().trim().min(1).max(max)`, the bounds on the trimmed text.
    static func nonempty(_ max: Int) -> ValidationSchema {
        .checked(
            .transform(.string) { value, _ in
                guard let text = value?.stringValue else { return value }
                return .string(TextWhitespace.trim(text))
            },
            [.minLength(1), .maxLength(max)])
    }

    /// `optionalText(max)`: `z.string().max(max).default("")`.
    static func optionalText(_ max: Int) -> ValidationSchema {
        ValidationSchema.string(max: max).defaulted(.string(""))
    }

    /// `z.uuid()`: the hex-and-dashes shape, either case.
    static let uuid = ValidationSchema.checked(
        .string,
        [.format("Invalid UUID") { text in
            let bytes = Array(text.utf8)
            guard bytes.count == 36,
                [8, 13, 18, 23].allSatisfy({ bytes[$0] == 45 })
            else { return false }
            for (index, byte) in bytes.enumerated() {
                if [8, 13, 18, 23].contains(index) { continue }
                guard (48...57).contains(byte) || (97...102).contains(byte)
                    || (65...70).contains(byte)
                else { return false }
            }
            // zod's version 1-8 and RFC variant nibbles, or the nil and max UUIDs (Astra
            // audit-102 #81).
            let lowered = text.lowercased()
            if lowered == "00000000-0000-0000-0000-000000000000"  // lint:allow string-literal-compare the nil UUID zod accepts
                || lowered == "ffffffff-ffff-ffff-ffff-ffffffffffff"  // lint:allow string-literal-compare the max UUID zod accepts
            {
                return text == lowered
            }
            return (49...56).contains(bytes[14]) && [56, 57, 97, 98, 65, 66].contains(bytes[19])
        }])

    /// `z.number().int().positive()`.
    static let positiveInt = ValidationSchema.checked(
        .number,
        [
            .int,
            ValidationCheck(when: nil) { value in
                guard let number = Self.number(value), number <= 0 else { return [] }
                return [ValidationIssue(message: "Too small: expected number to be >0", continues: true)]
            },
        ])

    /// `z.iso.datetime({ offset: true })`: `YYYY-MM-DDTHH:MM[:SS[.f*]]` with a `Z` or an
    /// `±HH:MM` offset.
    static let datetime = ValidationSchema.checked(
        .string,
        [.format("Invalid ISO datetime") { text in
            Self.isOffsetDatetime(text)
        }])

    /// `sourceSchema`'s shape.
    static let sourceShape: [(String, ValidationSchema)] = [
        ("title", nonempty(500)),
        ("reference", nonempty(2000)),
        ("sourceDate", ValidationSchema.nullableOf(dateSchema).defaulted(.null)),
        ("accessedAt", ValidationSchema.nullableOf(datetime).defaulted(.null)),
        ("documentId", uuid.optional),
        ("documentVersion", positiveInt.optional),
        ("passageOrdinal", ValidationSchema.checked(.number, [.int, .min(0)]).optional),
        (
            "contentSha256",
            ValidationSchema.checked(
                .string,
                [.format("Invalid string: must match pattern /^[0-9a-f]{64}$/") { text in
                    let bytes = Array(text.utf8)
                    return bytes.count == 64
                        && bytes.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
                }]
            ).optional
        ),
    ]

    /// `sourceSchema`: the strict source object with its document-metadata rule.
    static let sourceSchema = ValidationSchema.strictObject(sourceShape)
        .check(.superRefine { value in
            guard let object = value?.objectValue else { return [] }
            let metadata = object["documentVersion"] != nil || object["passageOrdinal"] != nil
                || object["contentSha256"] != nil
            let hasDocument = object["documentId"]?.stringValue?.isEmpty == false
            if metadata && !hasDocument {
                return [ValidationIssue(message: "Document metadata requires documentId")]
            }
            return []
        })

    /// `evidenceSchema`.
    static let evidenceSchema = ValidationSchema.strictObject([
        ("id", uuid.optional),
        ("stance", .errored(.enumeration(stances), enumMessage(stances))),
        ("origin", .errored(.enumeration(origins), enumMessage(origins))),
        ("claim", nonempty(textMax)),
        ("source", sourceSchema),
        ("notes", optionalText(textMax)),
    ])

    /// The link id lists: positive integers, and trimmed non-empty texts for the analyses.
    static let idList = ValidationSchema.array(positiveInt, max: listIdMax)
    static let analysisList = ValidationSchema.array(nonempty(100), max: listIdMax)

    /// `dossierContentSchema`'s shape, in the schema's field order.
    static let contentShape: [(String, ValidationSchema)] = [
        ("title", nonempty(300)),
        ("workspace", .errored(.enumeration(workspaces), enumMessage(workspaces))),
        ("question", nonempty(textMax)),
        ("userThesis", optionalText(thesisMax)),
        ("assumptions", ValidationSchema.array(nonempty(2000), max: assumptionMax).defaulted(.array([]))),
        ("openQuestions", ValidationSchema.array(nonempty(2000), max: assumptionMax).defaulted(.array([]))),
        ("conclusion", optionalText(thesisMax)),
        ("reviewDate", ValidationSchema.nullableOf(dateSchema).defaulted(.null)),
        ("evidence", ValidationSchema.array(evidenceSchema, max: evidenceMax).defaulted(.array([]))),
        (
            "links",
            ValidationSchema.strictObject([
                ("categoryIds", idList.defaulted(.array([]))),
                ("investmentIds", idList.defaulted(.array([]))),
                ("savedAnalysisIds", analysisList.defaulted(.array([]))),
            ])
            .defaulted(
                .object(
                    WireObject([
                        ("categoryIds", .array([])), ("investmentIds", .array([])),
                        ("savedAnalysisIds", .array([])),
                    ])))
        ),
    ]

    /// `dossierContentSchema`.
    static let contentSchema = ValidationSchema.strictObject(contentShape)

    /// `dossierContentSchema.extend({ expectedVersion })`.
    static let updateSchema = ValidationSchema.strictObject(contentShape + [("expectedVersion", positiveInt)])

    /// `z.enum(values)`'s own message, which replaces every issue of the enum.
    static func enumMessage(_ values: [String]) -> String {
        "Invalid option: expected one of " + values.map { "\"\($0)\"" }.joined(separator: "|")
    }

    static func dayPattern(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return false }
        return [0, 1, 2, 3, 5, 6, 8, 9].allSatisfy { (48...57).contains(bytes[$0]) }
    }

    static func isOffsetDatetime(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        func digits(_ range: ClosedRange<Int>) -> Bool {
            range.allSatisfy { (48...57).contains(bytes[$0]) }
        }
        // Two digits read as a number, within zod's ranges: an hour 0-23, a minute or second
        // 0-59, so `25:61` is not a time (Astra audit-102 #80).
        func number(_ at: Int) -> Int { Int(bytes[at] - 48) * 10 + Int(bytes[at + 1] - 48) }
        guard bytes.count >= 17, dayPattern(String(decoding: bytes[0...9], as: UTF8.self)),
            bytes[10] == 84, digits(11...12), bytes[13] == 58, digits(14...15),
            number(11) <= 23, number(14) <= 59,
            (try? CalendarDays.epochDay(String(decoding: bytes[0...9], as: UTF8.self))) != nil
        else { return false }
        var index = 16
        if index < bytes.count, bytes[index] == 58 {
            guard index + 2 < bytes.count, digits(index + 1...index + 2), number(index + 1) <= 59 else { return false }
            index += 3
            if index < bytes.count, bytes[index] == 46 {
                // The fraction after the dot: one digit or more.
                index += 1
                var fraction = 0
                while index < bytes.count, (48...57).contains(bytes[index]) {
                    fraction += 1
                    index += 1
                }
                guard fraction >= 1 else { return false }
            }
        }
        let remaining = bytes.count - index
        if remaining == 1 { return bytes[index] == 90 }
        guard remaining == 6, bytes[index] == 43 || bytes[index] == 45,
            bytes[index + 3] == 58, digits(index + 1...index + 2), digits(index + 4...index + 5),
            number(index + 1) <= 23, number(index + 4) <= 59
        else { return false }
        return true
    }

    // MARK: - The service's own errors

    /// `parse`'s 400 `INVALID_DOSSIER`: `<path>: <message>` (`body` at the root), joined
    /// with `"; "`.
    static func invalidDossier(_ issues: [ValidationIssue]) -> BackendHTTPError {
        BackendHTTPError(
            status: 400, code: "INVALID_DOSSIER",
            message: issues
                .map { issue in
                    (issue.path.isEmpty ? "body" : issue.path.map(\.text).joined(separator: "."))
                        + ": " + issue.message
                }
                .joined(separator: "; "))
    }

    /// `normalizeContent`'s own refusals.
    static func invalidDossier(_ message: String) -> BackendHTTPError {
        BackendHTTPError(status: 400, code: "INVALID_DOSSIER", message: message)
    }

    static func sourceMismatch(_ message: String) -> BackendHTTPError {
        BackendHTTPError(status: 400, code: "DOSSIER_SOURCE_MISMATCH", message: message)
    }

    static func invalidLink(_ message: String) -> BackendHTTPError {
        BackendHTTPError(status: 400, code: "INVALID_DOSSIER_LINK", message: message)
    }

    static let notFound = BackendHTTPError(
        status: 404, code: "DOSSIER_NOT_FOUND", message: "Research dossier not found")

    static let versionNotFound = BackendHTTPError(
        status: 404, code: "DOSSIER_VERSION_NOT_FOUND", message: "Dossier version not found")

    static let versionConflict = BackendHTTPError(
        status: 409, code: "DOSSIER_VERSION_CONFLICT",
        message: "Dossier version changed; reload before saving")

    // MARK: - Parsing

    /// `parse(schema, input)`: the parsed output, or the 400 `INVALID_DOSSIER`.
    static func parse(_ schema: ValidationSchema, _ input: WireValue?) throws -> WireValue? {
        let payload = schema.run(ValidationPayload(value: input))
        guard payload.issues.isEmpty else { throw invalidDossier(payload.issues) }
        return payload.value
    }

    /// `normalizeContent`: the parsed content with its evidence ids assigned and the
    /// duplicate refusals.
    static func normalizeContent(_ input: WireValue?) throws -> WireObject {
        guard let parsed = try parse(contentSchema, input)?.objectValue else {
            throw invalidDossier("body: Invalid input: expected object, received undefined")
        }
        var content = parsed
        var evidence = content["evidence"]?.arrayValue ?? []
        var seen = Set<String>()
        for index in evidence.indices {
            guard var item = evidence[index].objectValue else { continue }
            let id = item["id"]?.stringValue ?? randomUUID()
            if seen.contains(id) { throw invalidDossier("Duplicate evidence id") }
            seen.insert(id)
            item["id"] = .string(id)
            evidence[index] = .object(item)
        }
        content["evidence"] = .array(evidence)
        if let links = content["links"]?.objectValue {
            for key in ["categoryIds", "investmentIds", "savedAnalysisIds"] {
                let ids = links[key]?.arrayValue ?? []
                if Set(ids.map(\.jsonText)).count != ids.count {
                    throw invalidDossier("Duplicate dossier link")
                }
            }
        }
        return content
    }

    /// One parsed number leaf of the content document.
    static func number(_ value: WireValue?) -> Double? {
        if case .number(let number)? = value { return number }
        return nil
    }

    /// `randomUUID()`: the lowercase form the UUID columns and the corpus token expect.
    static func randomUUID() -> String {
        UUID().uuidString.lowercased()
    }

    /// `content_json` keeps its own key order, so an unchanged citation comes back in another one
    /// than the request has.
    private static func hasSameProperties(_ one: WireObject, _ other: WireObject) -> Bool {
        one.count == other.count && one.keys.allSatisfy { one[$0] == other[$0] }
    }

    /// `validateDocuments`: the provenance checks over the cited documents, pinning the
    /// version and digest of a live citation into the content that is stored. A citation
    /// identical to the stored one is a provenance snapshot and stays editable.
    static func validateDocuments(_ content: inout WireObject, previous: WireObject?, _ session: BackendSession)
        throws
    {
        let previousEvidence = previous?["evidence"]?.arrayValue ?? []
        var evidence = content["evidence"]?.arrayValue ?? []
        // Citations of one document read it once (consolidated-95 #50).
        var documents: [String: SQLRow?] = [:]
        func document(_ id: String) throws -> SQLRow? {
            if let known = documents[id] { return known }
            let row = try session.row(
                "SELECT id, title, version, content_sha256 FROM ai_research_documents WHERE id = ?", [.text(id)])
            documents[id] = .some(row)
            return row
        }
        for index in evidence.indices {
            guard var item = evidence[index].objectValue,
                var source = item["source"]?.objectValue,
                let documentId = source["documentId"]?.stringValue
            else { continue }
            let id = item["id"]?.stringValue
            let previouslySaved = previousEvidence.contains { stored in
                guard let storedItem = stored.objectValue else { return false }
                return storedItem["id"]?.stringValue == id
                    && storedItem["source"]?.objectValue.map { Self.hasSameProperties($0, source) } == true
            }
            if previouslySaved { continue }
            guard let document = try document(documentId) else {
                throw sourceMismatch(
                    "Document source is unavailable; only an unchanged saved citation may be retained")
            }
            let version = try document.integerId("version")
            let digest = try document.text("content_sha256")
            var mismatch = false
            if let storedVersion = Self.number(source["documentVersion"]),
                Int(storedVersion) != version
            {
                mismatch = true
            }
            if !mismatch, let storedDigest = source["contentSha256"]?.stringValue,
                storedDigest != digest
            {
                mismatch = true
            }
            if !mismatch, let storedPassage = Self.number(source["passageOrdinal"]),
                (try session.row(
                    """
                    SELECT 1 AS found FROM ai_research_passages
                    WHERE document_id = ? AND ordinal = ?
                    """,
                    [.text(documentId), .integer(Int64(storedPassage))])) == nil
            {
                mismatch = true
            }
            if mismatch {
                throw sourceMismatch(
                    "Document source no longer matches its saved version, digest, or passage")
            }
            source["documentVersion"] = .number(Double(version))
            source["contentSha256"] = .string(digest)
            item["source"] = .object(source)
            evidence[index] = .object(item)
        }
        content["evidence"] = .array(evidence)
    }

    // MARK: - Links

    /// One `resolvedLinks` entry: the live column the link writes.
    struct LinkEntry: Sendable {
        let kind: String
        let ordinal: Int
        let historicalId: String  // lint:allow raw-id the stored link snapshot, not an entity identifier
        let label: String
        let column: String?
        let number: Int?
        let text: String?
    }

    /// `resolvedLinks`: the live link targets, with the `INVALID_DOSSIER_LINK` refusal of
    /// an unknown one.
    static func resolvedLinks(_ content: WireObject, _ session: BackendSession) throws -> [LinkEntry] {
        let links = content["links"]?.objectValue ?? WireObject()
        let definitions: [(kind: String, ids: [WireValue], sql: String, bind: (WireValue) -> SQLValue, column: String, number: (WireValue) -> Int, text: (WireValue) -> String?)] = [
            (
                Self.categoryLink, links["categoryIds"]?.arrayValue ?? [],
                "SELECT path_name AS label FROM categories WHERE id = ?",
                { .integer(Int64(Self.number($0) ?? 0)) }, Self.categoryColumn,
                { Int(Self.number($0) ?? 0) }, { _ in nil }
            ),
            (
                Self.investmentLink, links["investmentIds"]?.arrayValue ?? [],
                "SELECT name AS label FROM investments WHERE id = ?",
                { .integer(Int64(Self.number($0) ?? 0)) }, Self.investmentColumn,
                { Int(Self.number($0) ?? 0) }, { _ in nil }
            ),
            (
                Self.analysisLink, links["savedAnalysisIds"]?.arrayValue ?? [],
                "SELECT name AS label FROM saved_analyses WHERE id = ?",
                { .text($0.wireString) }, Self.analysisColumn, { _ in 0 }, { $0.wireString }
            ),
        ]
        var entries: [LinkEntry] = []
        for definition in definitions {
            for (ordinal, id) in definition.ids.enumerated() {
                let historical = id.wireString
                guard let row = try session.row(definition.sql, [definition.bind(id)]) else {
                    throw invalidLink("Unknown \(definition.kind) link: \(historical)")
                }
                entries.append(
                    LinkEntry(
                        kind: definition.kind, ordinal: ordinal, historicalId: historical,
                        label: try row.text("label"), column: definition.column,
                        number: definition.text(id) == nil ? definition.number(id) : nil,
                        text: definition.text(id)))
            }
        }
        return entries
    }

    /// `replaceLinks`: the live links rewritten, the unavailable ones kept after them with
    /// their ordinals continuing per kind.
    static func replaceLinks(_ session: BackendSession, dossier: String, entries: [LinkEntry]) throws {
        let unavailable = try session.rows(
            """
            SELECT link_type, historical_id, label_snapshot FROM research_dossier_links
            WHERE dossier_id = ? AND category_id IS NULL AND investment_id IS NULL
              AND saved_analysis_id IS NULL
            ORDER BY link_type, ordinal
            """,
            [.text(dossier)])
        try session.write(
            "DELETE FROM research_dossier_links WHERE dossier_id = ?", [.text(dossier)])
        for entry in entries {
            var columns = "dossier_id, link_type, ordinal, historical_id, label_snapshot"
            var arguments: [SQLValue] = [
                .text(dossier), .text(entry.kind), .integer(Int64(entry.ordinal)),
                .text(entry.historicalId), .text(entry.label),
            ]
            if let column = entry.column {
                columns += ", \(column)"
                arguments.append(
                    entry.text.map(SQLValue.text) ?? .integer(Int64(entry.number ?? 0)))
            }
            let placeholders = Array(repeating: "?", count: arguments.count).joined(separator: ", ")
            try session.write(
                "INSERT INTO research_dossier_links (\(columns)) VALUES (\(placeholders))", arguments)
        }
        var nextOrdinal: [String: Int] = [:]
        for entry in entries { nextOrdinal[entry.kind] = entry.ordinal + 1 }
        for link in unavailable {
            let kind = try link.text("link_type")
            let ordinal = nextOrdinal[kind] ?? 0
            nextOrdinal[kind] = ordinal + 1
            try session.write(
                """
                INSERT INTO research_dossier_links
                  (dossier_id, link_type, ordinal, historical_id, label_snapshot)
                VALUES (?, ?, ?, ?, ?)
                """,
                [
                    .text(dossier), .text(kind), .integer(Int64(ordinal)),
                    .text(try link.text("historical_id")), .text(try link.text("label_snapshot")),
                ])
        }
    }

    // MARK: - Reading

    /// `hydrate`: the content spread over the row's identity, the live links rebuilt, and
    /// every link's snapshot detail.
    static func hydrate(_ session: BackendSession, _ row: SQLRow) throws -> [String: JSONValue] {
        let id = try row.text("id")
        guard let content = WireValue.parse(try row.text("content_json"))?.objectValue else {
            throw SQLRowDecodingError(column: "content_json", problem: "not an object")
        }
        var out: [String: JSONValue] = [
            "id": .string(id),
            "version": .int(try row.integerId("version")),
        ]
        for (key, value) in content.entries { out[key] = value.envelopeValue }
        var categoryIds: [JSONValue] = []
        var investmentIds: [JSONValue] = []
        var savedAnalysisIds: [JSONValue] = []
        var details: [JSONValue] = []
        var seenLive = Set<String>()
        let rows = try session.rows(
            """
            SELECT link_type, historical_id, label_snapshot, category_id, investment_id,
              saved_analysis_id
            FROM research_dossier_links WHERE dossier_id = ? ORDER BY link_type, ordinal
            """,
            [.text(id)])
        for link in rows {
            let kind = try link.text("link_type")
            let liveNumber: Int? = try kind == Self.categoryLink
                ? link.optionalInt64(Self.categoryColumn).map(Int.init)
                : kind == Self.investmentLink
                    ? link.optionalInt64(Self.investmentColumn).map(Int.init) : nil
            let liveText = try kind == Self.analysisLink
                ? link.optionalText(Self.analysisColumn) : nil
            if let liveText {
                let key = "\(kind):\(liveText)"
                if !seenLive.contains(key) {
                    seenLive.insert(key)
                    savedAnalysisIds.append(.string(liveText))
                }
            } else if let liveNumber {
                let key = "\(kind):\(liveNumber)"
                if !seenLive.contains(key) {
                    seenLive.insert(key)
                    if kind == Self.categoryLink { categoryIds.append(.int(liveNumber)) }
                    else { investmentIds.append(.int(liveNumber)) }
                }
            }
            let liveId = liveText.map(JSONValue.string)
                ?? liveNumber.map(JSONValue.int) ?? JSONValue.null
            details.append(
                .object([
                    "kind": .string(kind),
                    "historicalId": .string(try link.text("historical_id")),
                    "labelSnapshot": .string(try link.text("label_snapshot")),
                    "liveId": liveId,
                    "status": .string(liveText == nil && liveNumber == nil ? "deleted" : "live"),
                ]))
        }
        out["links"] = .object([
            "categoryIds": .array(categoryIds),
            "investmentIds": .array(investmentIds),
            "savedAnalysisIds": .array(savedAnalysisIds),
        ])
        out["linkDetails"] = .array(details)
        out["createdAt"] = .string(try row.instant("created_at").text)
        out["updatedAt"] = .string(try row.instant("updated_at").text)
        return out
    }

    /// `getRow`: the row or the route's 404.
    static func getRow(_ session: BackendSession, id: String) throws -> SQLRow {
        guard
            let row = try session.row(
                """
                SELECT id, version, workspace, title, content_json, created_at, updated_at
                FROM research_dossiers WHERE id = ?
                """,
                [.text(id)])
        else { throw notFound }
        return row
    }

    /// `listResearchDossierVersions`'s items.
    static func versions(_ session: BackendSession, dossier: String) throws -> [JSONValue] {
        let rows = try session.rows(
            """
            SELECT version, snapshot_json, created_at FROM research_dossier_versions
            WHERE dossier_id = ? ORDER BY version DESC
            """,
            [.text(dossier)])
        return try rows.map { row in
            .object([
                "version": .int(try row.integerId("version")),
                "snapshot": WireValue.parse(try row.text("snapshot_json"))?.envelopeValue ?? .null,
                "createdAt": .string(try row.instant("created_at").text),
            ])
        }
    }

    // MARK: - Writing

    /// `writeVersion`: the version check, the document validation against the stored
    /// content, the update with its new version row, and the link rewrite.
    static func writeVersion(
        _ session: BackendSession, id: String, expectedVersion: Int, content: inout WireObject
    ) throws -> [String: JSONValue] {
        // `withTransaction`: a failed version insert or link rewrite rolls the update back.
        try session.transaction { () throws -> [String: JSONValue] in
            try writeVersionInTransaction(session, id: id, expectedVersion: expectedVersion, content: &content)
        }
    }

    private static func writeVersionInTransaction(
        _ session: BackendSession, id: String, expectedVersion: Int, content: inout WireObject
    ) throws -> [String: JSONValue] {
        let current = try getRow(session, id: id)
        if try current.integerId("version") != expectedVersion { throw versionConflict }
        try validateDocuments(
            &content, previous: WireValue.parse(try current.text("content_json"))?.objectValue, session)
        let entries = try resolvedLinks(content, session)
        guard
            let updated = try session.row(
                """
                UPDATE research_dossiers
                SET version = version + 1, workspace = ?, title = ?, content_json = vision_jsonb(?),
                  updated_at = now()
                WHERE id = ?
                RETURNING id, version, workspace, title, content_json, created_at, updated_at
                """,
                [
                    .text(content["workspace"]?.stringValue ?? ""),
                    .text(content["title"]?.stringValue ?? ""),
                    .text(WireValue.object(content).jsonText), .text(id),
                ])
        else {
            throw SQLRowDecodingError(column: "research_dossiers", problem: "the update returned no row")
        }
        try session.write(
            """
            INSERT INTO research_dossier_versions (dossier_id, version, snapshot_json, created_at)
            VALUES (?, ?, ?, now())
            """,
            // The update stored this content in its canonical form already (consolidated-95 #48).
            [
                .text(id), .integer(Int64(try updated.integerId("version"))),
                .text(try updated.text("content_json")),
            ])
        try replaceLinks(session, dossier: id, entries: entries)
        return try hydrate(session, updated)
    }
}

// MARK: - Route registration

extension ResearchDossiersArea {
    /// The list query's coerced numbers: `z.coerce.number()` over the query value, with
    /// the int check and bounds behind it. An absent key reads its default.
    static func listPage(_ request: InProcessRequest) throws -> (limit: Int, offset: Int) {
        // Every field's first issue, joined with `"; "` as `parseInput` reports the object.
        var issues: [String] = []
        func bounded(_ name: String, _ min: Double, _ max: Double, fallback: Double) -> Int {
            guard let raw = MarketLookupArea.raw(request, name) else { return Int(fallback) }
            let coerced = raw.wireNumber
            let issue: String?
            if !coerced.isFinite {
                issue = "Invalid input: expected number, received NaN"
            } else if coerced.rounded(.towardZero) != coerced {
                issue = "Invalid input: expected int, received number"
            } else if coerced < min {
                issue = "Too small: expected number to be >=\(SQLArguments.wireText(min))"
            } else if coerced > max {
                issue = "Too big: expected number to be <=\(SQLArguments.wireText(max))"
            } else if coerced > 9_007_199_254_740_991 {
                // zod's `int()` bound; `Int(1e20)` would trap (Astra report 6 #44).
                issue = "Too big: expected int to be <=9007199254740991"
            } else {
                issue = nil
            }
            if let issue {
                issues.append("\(name): \(issue)")
                return 0
            }
            return Int(coerced)
        }
        let limit = bounded("limit", 1, 500, fallback: 100)
        let offset = bounded("offset", 0, .infinity, fallback: 0)
        if !issues.isEmpty { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return (limit, offset)
    }

    /// `dossierId`: the path segment as a UUID.
    static func dossierId(_ request: InProcessRequest) throws -> String {
        guard let raw = request.pathParameters["id"] else {
            throw BackendHTTPError.validation("Invalid input: expected string, received undefined")
        }
        let payload = uuid.run(ValidationPayload(value: .string(raw)))
        guard payload.issues.isEmpty else {
            throw BackendHTTPError.validation(
                payload.issues.map(\.formatted).joined(separator: "; "))
        }
        return raw
    }

    /// One dossier's export item.
    static func exportItem(_ session: BackendSession, row: SQLRow) throws -> [String: JSONValue] {
        var item = try hydrate(session, row)
        item["versions"] = .array(try versions(session, dossier: try row.text("id")))
        return item
    }

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.ListResearchDossiers.self) { request in
            let page = try Self.listPage(request)
            return try await database.run { session in
                let rows = try session.rows(
                    """
                    SELECT id, version, workspace, title,
                      content_json ->> 'question' AS question,
                      content_json ->> 'reviewDate' AS review_date,
                      created_at, updated_at
                    FROM research_dossiers ORDER BY updated_at DESC, id DESC LIMIT ? OFFSET ?
                    """,
                    [.integer(Int64(page.limit)), .integer(Int64(page.offset))])
                let items: [JSONValue] = try rows.map { row in
                    .object([
                        "id": .string(try row.text("id")),
                        "version": .int(try row.integerId("version")),
                        "workspace": .string(try row.text("workspace")),
                        "title": .string(try row.text("title")),
                        "question": (try? row.optionalText("question")).map(JSONValue.string) ?? .null,
                        "reviewDate": (try? row.optionalText("review_date")).map(JSONValue.string) ?? .null,
                        "createdAt": .string(try row.instant("created_at").text),
                        "updatedAt": .string(try row.instant("updated_at").text),
                    ])
                }
                let total = try TagsArea.countValue(
                    try session.row("SELECT CAST(count(*) AS TEXT) AS count FROM research_dossiers"),
                    "dossier count")
                return HandlerResult(
                    data: .object([
                        "items": .array(items),
                        "total": .int(total),
                        "limit": .int(page.limit),
                        "offset": .int(page.offset),
                    ]))
            }
        }
        backend.serve(OpenAPIOperations.CreateResearchDossier.self) { request in
            let normalized = try Self.normalizeContent(
                RequestBody.parseWire(request.body) ?? .object(WireObject()))
            return try await database.run { session in
                var content = normalized
                let id = Self.randomUUID()
                let created = try session.transaction { () throws -> SQLRow in
                    try Self.validateDocuments(&content, previous: nil, session)
                    let entries = try Self.resolvedLinks(content, session)
                    guard
                        let inserted = try session.row(
                            """
                            INSERT INTO research_dossiers (id, workspace, title, content_json)
                            VALUES (?, ?, ?, vision_jsonb(?))
                            RETURNING id, version, workspace, title, content_json,
                              created_at, updated_at
                            """,
                            [
                                .text(id),
                                .text(content["workspace"]?.stringValue ?? ""),
                                .text(content["title"]?.stringValue ?? ""),
                                .text(WireValue.object(content).jsonText),
                            ])
                    else {
                        throw SQLRowDecodingError(
                            column: "research_dossiers", problem: "the insert returned no row")
                    }
                    try session.write(
                        """
                        INSERT INTO research_dossier_versions
                          (dossier_id, version, snapshot_json, created_at)
                        VALUES (?, 1, vision_jsonb(?), now())
                        """,
                        [.text(id), .text(WireValue.object(content).jsonText)])
                    try Self.replaceLinks(session, dossier: id, entries: entries)
                    return inserted
                }
                return HandlerResult(status: 201, data: .object(try Self.hydrate(session, created)))
            }
        }
        backend.serve(OpenAPIOperations.ExportResearchDossiers.self) { _ in
            try await database.run { session in
                let rows = try session.rows(
                    """
                    SELECT id, version, workspace, title, content_json, created_at, updated_at
                    FROM research_dossiers ORDER BY created_at, id
                    """)
                let dossiers = try rows.map { row in
                    JSONValue.object(try Self.exportItem(session, row: row))
                }
                return HandlerResult(
                    data: .object([
                        "schemaVersion": .int(1),
                        "exportedAt": .string(AnalysisFinancialDatasets.nowISO(session)),
                        "dossiers": .array(dossiers),
                    ]))
            }
        }
        backend.serve(OpenAPIOperations.GetResearchDossier.self) { request in
            let id = try Self.dossierId(request)
            return try await database.run { session in
                HandlerResult(data: .object(try Self.hydrate(session, try Self.getRow(session, id: id))))
            }
        }
        backend.serve(OpenAPIOperations.UpdateResearchDossier.self) { request in
            let id = try Self.dossierId(request)
            guard var content = try Self.parse(
                Self.updateSchema, RequestBody.parseWire(request.body) ?? .object(WireObject())
            )?.objectValue else {
                throw Self.invalidDossier("body: Invalid input: expected object, received undefined")
            }
            guard let expectedVersion = Self.number(content["expectedVersion"]) else {
                throw Self.invalidDossier(
                    "expectedVersion: Invalid input: expected number, received undefined")
            }
            content["expectedVersion"] = nil
            // `writeVersion(id, expectedVersion, normalizeContent(content))`.
            let normalized = try Self.normalizeContent(.object(content))
            return try await database.run { session in
                var content = normalized
                return HandlerResult(
                    data: .object(
                        try Self.writeVersion(
                            session, id: id, expectedVersion: Int(expectedVersion), content: &content)))
            }
        }
        backend.serve(OpenAPIOperations.DeleteResearchDossier.self) { request in
            let id = try Self.dossierId(request)
            return try await database.run { session in
                let deleted = try session.row(
                    "DELETE FROM research_dossiers WHERE id = ? RETURNING id", [.text(id)])
                guard deleted != nil else { throw Self.notFound }
                return HandlerResult(status: 204, data: .null)
            }
        }
        backend.serve(OpenAPIOperations.ListResearchDossierVersions.self) { request in
            let id = try Self.dossierId(request)
            return try await database.run { session in
                _ = try Self.getRow(session, id: id)
                return HandlerResult(
                    data: .object(["items": .array(try Self.versions(session, dossier: id))]))
            }
        }
        backend.serve(OpenAPIOperations.RestoreResearchDossier.self) { request in
            let id = try Self.dossierId(request)
            let parsed = try Self.parse(
                ValidationSchema.strictObject([("version", positiveInt), ("expectedVersion", positiveInt)]),
                RequestBody.parseWire(request.body) ?? .object(WireObject()))
            guard let object = parsed?.objectValue,
                let version = Self.number(object["version"]),
                let expectedVersion = Self.number(object["expectedVersion"])
            else {
                throw Self.invalidDossier(
                    "expectedVersion: Invalid input: expected number, received undefined")
            }
            return try await database.run { session in
                guard
                    let snapshot = try session.row(
                        """
                        SELECT snapshot_json FROM research_dossier_versions
                        WHERE dossier_id = ? AND version = ?
                        """,
                        [.text(id), .integer(Int64(version))])
                else { throw Self.versionNotFound }
                var content = try Self.normalizeContent(
                    WireValue.parse(try snapshot.text("snapshot_json")))
                return HandlerResult(
                    data: .object(
                        try Self.writeVersion(
                            session, id: id, expectedVersion: Int(expectedVersion), content: &content)))
            }
        }
        backend.serve(OpenAPIOperations.ExportResearchDossier.self) { request in
            let id = try Self.dossierId(request)
            return try await database.run { session in
                let item = try Self.exportItem(session, row: try Self.getRow(session, id: id))
                return HandlerResult(
                    data: .object([
                        "schemaVersion": .int(1),
                        "exportedAt": .string(AnalysisFinancialDatasets.nowISO(session)),
                        "dossiers": .array([.object(item)]),
                    ]))
            }
        }
    }
}
